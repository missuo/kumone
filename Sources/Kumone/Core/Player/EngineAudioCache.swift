#if os(macOS)
import Foundation
import os

/// Disk cache for full song audio, with LRU eviction by file mtime and
/// in-flight download coalescing. See docs/automix-spec.md §3.
///
/// Track analyses belong to `AnalysisStore`, which lives outside this cache
/// precisely so that evicting or clearing audio does not throw away the
/// expensive part.
///
/// **The song cache setting** (`SettingsManager.enableAudioCache`, #158). The
/// engine plays from local files whether or not the user wants a cache — the
/// progressive mirror, the gapless prefetch, AutoMix analysis and the stem
/// pre-render all need the bytes on disk. So the setting does not decide
/// *whether* files are written but *where*, and how long they live:
///
/// - On: files land in ``directory`` and stay there as reusable cache, under
///   the LRU limit.
/// - Off: lookups never read ``directory``, and every new file lands in
///   ``temporaryDirectory`` instead. A temporary file lives exactly as long
///   as playback needs it — registered through ``setFilesInUse(_:)``, or
///   younger than ``temporaryGrace`` — and is removed by
///   ``purgeTemporaryFiles(olderThan:)``, which the player runs whenever a
///   track change settles. Whatever is left is removed at quit and, should
///   the app die first, at the next launch. Its `.lrc` and stem sidecars
///   follow it out. Existing cache in ``directory`` is not touched: clearing
///   stays a separate action.
///
/// Where a file ends up is decided when it completes, so flipping the setting
/// mid-song is safe: a stream that started as cache and finishes after the
/// switch is committed as a temporary file, and the other way round.
actor EngineAudioCache {
    static let shared = EngineAudioCache()

    struct Key: Hashable, Sendable {
        let trackID: Int
        let level: String          // served quality level, e.g. "exhigh"
        let source: String         // `Upstream.tag` or "unblock:<source>"
        let fileExtension: String  // "mp3"/"flac"/"m4a", inferred by the caller
    }

    private static let partSuffix = ".part"
    /// Timed lyrics, written by `LyricsSidecar` for the hand-over picker. It
    /// *replaces* the audio extension (the `.lrc` convention
    /// `Audition.Lyrics` reads), so it needs its own path math.
    private static let lyricsExtension = "lrc"

    /// A `.part` touched within this long is a live progressive write and is
    /// left entirely alone by eviction; an older one is an abandoned stream
    /// (skipped mid-song, app quit) that nothing will ever commit.
    static let stalePartAge: TimeInterval = 60 * 60

    /// The reusable cache.
    let directory: URL
    /// Files playback needs while the song cache is off, and trial fragments
    /// always. Never read as cache; see the type's documentation.
    let temporaryDirectory: URL
    /// How long an unused temporary file survives a purge. Covers the gap
    /// between a download landing and the player registering it — the
    /// prefetch analyzes a file before it becomes `prefetchedNext`, and a
    /// lookup touches a file a moment before a deck opens it.
    static let temporaryGrace: TimeInterval = 120
    /// `~/Library/Caches/Kumone/<name>` of the two directories, for storage
    /// accounting without instantiating the shared cache.
    static let cacheSubdirectory = "Audio"
    static let temporarySubdirectory = "AudioTemporary"
    private let persistsAudio: @Sendable () -> Bool
    private var scheduledPurge: Task<Void, Never>?
    private struct Download {
        let id: UUID
        let task: Task<Void, Never>
        var consumers: [UUID: CheckedContinuation<URL?, Error>] = [:]
    }
    private var inflight: [Key: Download] = [:]
    private let fetch: @Sendable (URL) async throws -> (URL, URLResponse)
    private(set) var limitBytes: Int64
    /// Resolved paths of files a deck currently has open (or is about to), as
    /// last reported by the player. Lock-protected rather than actor-isolated
    /// so the player can replace it synchronously, in order, from the main
    /// actor — an async hop per change could land out of order.
    private let inUse = OSAllocatedUnfairLock(initialState: Set<String>())

    private init() {
        directory = KumoneDirectories.caches(Self.cacheSubdirectory)
        temporaryDirectory = KumoneDirectories.caches(Self.temporarySubdirectory)
        fetch = { try await Self.fetch($0) }
        persistsAudio = { Self.songCacheEnabled() }
        if UserDefaults.standard.object(forKey: SettingsManager.Keys.audioCacheLimit) != nil {
            limitBytes = Int64(UserDefaults.standard
                .integer(forKey: SettingsManager.Keys.audioCacheLimit))
        } else {
            limitBytes = SettingsManager.defaultAudioCacheLimit
        }
        // Nothing can be playing before the shared cache exists, so whatever
        // a previous run left here (a crash, a force quit) is all garbage.
        Self.removeContents(of: temporaryDirectory)
    }

    /// A private cache over `directory`, for tests. Does not read or write the
    /// persisted limit or the song cache setting; `persistent` stands in for
    /// the latter and is read on every call, like the setting.
    init(directory: URL, limitBytes: Int64,
         temporaryDirectory: URL? = nil,
         persistent: @escaping @Sendable () -> Bool = { true },
         fetch: @escaping @Sendable (URL) async throws -> (URL, URLResponse) = { try await EngineAudioCache.fetch($0) }) {
        self.directory = directory
        // A sibling, never a child: eviction walks `directory` and would
        // otherwise see the temporary folder as one more entry to delete.
        self.temporaryDirectory = temporaryDirectory
            ?? URL(fileURLWithPath: directory.standardizedFileURL.path + "-temporary", isDirectory: true)
        self.limitBytes = limitBytes
        self.persistsAudio = persistent
        self.fetch = fetch
    }

    // MARK: - Song cache setting

    /// `SettingsManager.enableAudioCache`, read straight from the defaults so
    /// it is current on any thread; unset means on, as in the settings.
    nonisolated static func songCacheEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: SettingsManager.Keys.enableAudioCache) as? Bool ?? true
    }

    /// Whether completed audio is kept as reusable cache right now.
    nonisolated var isPersistent: Bool { persistsAudio() }

    /// Where a file completed now belongs.
    private nonisolated var activeDirectory: URL {
        isPersistent ? directory : temporaryDirectory
    }

    /// The directories a lookup may answer from: the cache and the temporary
    /// files while the cache is on (a file prefetched just before the switch
    /// is still worth playing), the temporary files alone while it is off.
    private nonisolated var lookupDirectories: [URL] {
        isPersistent ? [directory, temporaryDirectory] : [temporaryDirectory]
    }

    // MARK: - Lookup

    /// Returns the cached file URL on hit and touches its mtime so LRU
    /// eviction treats it as recently used. Returns nil on miss.
    ///
    /// With the song cache off only temporary files answer — the ones this
    /// session's playback is still using.
    func cachedFileURL(for key: Key) -> URL? {
        for directory in lookupDirectories {
            let url = directory.appendingPathComponent(fileName(for: key))
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            // The touch also keeps a temporary file clear of a purge in the
            // moment between this lookup and a deck opening it.
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return url
        }
        return nil
    }

    /// Any complete cached file of the track, newest first: offline there is
    /// no network answer to derive a key from.
    func cachedFileURL(trackID: Int) -> URL? {
        let prefix = "\(trackID)-"
        return lookupDirectories.flatMap { files(in: $0) }
            .filter { $0.url.lastPathComponent.hasPrefix(prefix) && !Self.isAuxiliary($0.url) }
            .max { $0.modified < $1.modified }?.url
    }

    /// Tracks with a complete cached file, for offline availability. None
    /// while the song cache is off: a temporary file is gone by the time
    /// anyone would want it offline.
    func cachedTrackIDs() -> Set<Int> {
        guard isPersistent else { return [] }
        return Set(allFiles().compactMap { entry in
            guard !Self.isAuxiliary(entry.url) else { return nil }
            return Int(entry.url.lastPathComponent.prefix { $0 != "-" })
        })
    }

    private static func isAuxiliary(_ url: URL) -> Bool {
        url.lastPathComponent.hasSuffix(partSuffix) || url.pathExtension == lyricsExtension
            || VocalStemCache.isSidecar(url)
    }

    /// Stable temporary path for progressive writes of the same key, in the
    /// directory the setting currently selects. Pure path math (directory
    /// creation is idempotent), so not isolated.
    nonisolated func partFileURL(for key: Key) -> URL {
        ensureDirectory()
        return URL(fileURLWithPath: fileURL(for: key).path + Self.partSuffix)
    }

    /// Where a trial fragment's stream mirror goes: never cache, always a
    /// temporary file with the same lifecycle as any other.
    nonisolated func trialPartFileURL(trackID: Int) -> URL {
        try? FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        return temporaryDirectory.appendingPathComponent("trial-\(trackID)-\(UUID().uuidString)\(Self.partSuffix)")
    }

    /// Atomically promotes the `.part` file to the final cache entry, then
    /// runs LRU eviction (sparing the file just committed).
    @discardableResult
    func commitPartFile(for key: Key) throws -> URL {
        try commitPartFile(partFileURL(for: key), for: key)
    }

    /// Promotes the `.part` mirror at `part` — wherever the stream began
    /// writing it — to the key's complete file in the directory the setting
    /// selects *now*, so a switch made mid-song decides where it lands.
    @discardableResult
    func commitPartFile(_ part: URL, for key: Key) throws -> URL {
        let final = fileURL(for: key)
        ensureDirectory()
        if FileManager.default.fileExists(atPath: final.path) {
            try FileManager.default.removeItem(at: final)
        }
        try FileManager.default.moveItem(at: part, to: final)
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: final.path)
        if isPersistent { evictIfNeeded(sparing: final) }
        return final
    }

    /// Copies a completed external cache file into the engine cache and runs
    /// LRU eviction so AVPlayer-streamed tracks share the macOS audio cache.
    @discardableResult
    func importFile(from sourceURL: URL, for key: Key) -> URL? {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else { return nil }
        ensureDirectory()
        let final = fileURL(for: key)
        if Self.identity(sourceURL) == Self.identity(final) {
            try? FileManager.default.setAttributes(
                [.modificationDate: Date()],
                ofItemAtPath: final.path
            )
            if isPersistent { evictIfNeeded(sparing: final) }
            return final
        }
        do {
            if FileManager.default.fileExists(atPath: final.path) {
                try FileManager.default.removeItem(at: final)
            }
            try FileManager.default.copyItem(at: sourceURL, to: final)
            try? FileManager.default.setAttributes(
                [.modificationDate: Date()],
                ofItemAtPath: final.path
            )
            if isPersistent { evictIfNeeded(sparing: final) }
            return final
        } catch {
            return nil
        }
    }

    // MARK: - Download

    /// Downloads the full file (prefetch path). Concurrent calls for the same
    /// key coalesce into one download. Moves the finished file straight to
    /// its final path — never through the `.part` slot, which belongs to a
    /// possibly concurrent progressive-stream mirror of the same key.
    func download(from remote: URL, key: Key) async throws -> URL {
        guard let url = try await waitForDownload(for: key, startingFrom: remote) else {
            throw URLError(.resourceUnavailable)
        }
        return url
    }

    /// Join an existing transfer as a consumer without exposing its shared
    /// Task. Cancelling this wait cannot cancel another consumer's playback.
    func waitForDownload(for key: Key) async throws -> URL? {
        try await waitForDownload(for: key, startingFrom: nil)
    }

    func downloadConsumerCount(for key: Key) -> Int {
        inflight[key]?.consumers.count ?? 0
    }

    private func waitForDownload(for key: Key, startingFrom remote: URL?) async throws -> URL? {
        try Task.checkCancellation()
        if let cached = cachedFileURL(for: key) { return cached }
        let consumerID = UUID()
        let url: URL? = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if inflight[key] == nil, let remote { startDownload(from: remote, key: key) }
                guard inflight[key] != nil else {
                    continuation.resume(returning: nil)
                    return
                }
                inflight[key]?.consumers[consumerID] = continuation
            }
        } onCancel: {
            Task { await self.cancelDownloadConsumer(consumerID, key: key) }
        }
        try Task.checkCancellation()
        return url
    }

    private func startDownload(from remote: URL, key: Key) {
        let id = UUID()
        let task = Task {
            let result: Result<URL, Error>
            do {
                let (temp, response) = try await fetch(remote)
                defer { try? FileManager.default.removeItem(at: temp) }
                try Task.checkCancellation()
                if let http = response as? HTTPURLResponse,
                   !(200..<300).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }
                let final = fileURL(for: key)
                ensureDirectory()
                if FileManager.default.fileExists(atPath: final.path) {
                    try FileManager.default.removeItem(at: final)
                }
                try FileManager.default.moveItem(at: temp, to: final)
                try? FileManager.default.setAttributes([.modificationDate: Date()],
                                                       ofItemAtPath: final.path)
                if isPersistent { evictIfNeeded(sparing: final) }
                result = .success(final)
            } catch {
                result = .failure(error)
            }
            // An old transfer may finish after a new one for this key starts.
            guard let download = inflight[key], download.id == id else { return }
            inflight[key] = nil
            for consumer in download.consumers.values { consumer.resume(with: result.map(Optional.some)) }
        }
        inflight[key] = Download(id: id, task: task)
    }

    private func cancelDownloadConsumer(_ id: UUID, key: Key) {
        guard var download = inflight[key],
              let consumer = download.consumers.removeValue(forKey: id) else { return }
        if download.consumers.isEmpty {
            inflight[key] = nil
            download.task.cancel()
        } else {
            inflight[key] = download
        }
        consumer.resume(throwing: CancellationError())
    }

    /// Downloads `remote`, starting on its CDN twin when its host failed
    /// recently, and retrying once on the twin when the host cannot be
    /// reached (see `CDNHost`).
    private static func fetch(_ remote: URL) async throws -> (URL, URLResponse) {
        let first = CDNHost.preferred(for: remote)
        do {
            let result = try await URLSession.shared.download(from: first)
            CDNHost.markReachable(first)
            return result
        } catch {
            guard let twin = CDNHost.failover(from: first, after: error) else { throw error }
            do {
                let result = try await URLSession.shared.download(from: twin)
                CDNHost.markReachable(twin)
                return result
            } catch {
                _ = CDNHost.failover(from: twin, after: error)
                throw error
            }
        }
    }

    // MARK: - In use

    /// Replace the set of cached files playback has open: both decks' loaded
    /// files, plus the armed next track and the current one's complete file,
    /// which stem pre-renders and seeks re-open by path. Eviction never
    /// deletes these, however stale their mtime — AutoMix candidate prefetches
    /// touch many files, so LRU order alone does not keep a playing file safe.
    nonisolated func setFilesInUse(_ urls: some Sequence<URL>) {
        let paths = Set(urls.map(Self.identity))
        inUse.withLock { $0 = paths }
    }

    /// One spelling per file (`/var` vs `/private/var`, `..`), so a URL the
    /// player built and one read back from the directory compare equal.
    private static func identity(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    // MARK: - Limits & maintenance

    /// 0 means unlimited. Shrinking the limit evicts immediately.
    func setLimitBytes(_ bytes: Int64) {
        limitBytes = max(0, bytes)
        UserDefaults.standard.set(limitBytes, forKey: SettingsManager.Keys.audioCacheLimit)
        evictIfNeeded(sparing: nil)
    }

    func totalUsageBytes() -> Int64 {
        allFiles().reduce(0) { $0 + $1.size }
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        purgeTemporaryFiles(olderThan: 0)
    }

    // MARK: - Temporary files

    /// Removes temporary files playback no longer needs: everything not
    /// registered through ``setFilesInUse(_:)`` and older than `grace`, plus
    /// the `.lrc` and stem sidecars of every audio file that goes (or is
    /// already gone). Returns whether something unused was spared only for
    /// being younger than `grace` — the caller's cue to look again later.
    @discardableResult
    func purgeTemporaryFiles(olderThan grace: TimeInterval) -> Bool {
        let protected = inUse.withLock { $0 }
        let youngAfter = Date().addingTimeInterval(-grace)
        var sparedForAge = false
        var kept: Set<String> = []
        var sidecars: [Entry] = []
        for entry in files(in: temporaryDirectory) {
            if Self.isSidecarOfAudio(entry.url) {
                sidecars.append(entry)
                continue
            }
            let identity = Self.identity(entry.url)
            if protected.contains(identity) {
                kept.insert(identity)
            } else if entry.modified > youngAfter {
                kept.insert(identity)
                sparedForAge = true
            } else {
                try? FileManager.default.removeItem(at: entry.url)
            }
        }
        // `<audio>.stems-v…` hangs off the full audio path; `<audio stem>.lrc`
        // replaces the extension, so it matches any kept audio of that name.
        let keptStems = Set(kept.map { URL(fileURLWithPath: $0).deletingPathExtension().path })
        for entry in sidecars {
            let path = Self.identity(entry.url)
            let owned: Bool
            if let marker = path.range(of: VocalStemCache.marker) {
                owned = kept.contains(String(path[..<marker.lowerBound]))
            } else if entry.url.lastPathComponent.hasPrefix(".") {
                // `LyricsSidecar`'s write-then-rename staging file.
                owned = entry.modified > youngAfter
            } else {
                owned = keptStems.contains(URL(fileURLWithPath: path).deletingPathExtension().path)
            }
            if !owned { try? FileManager.default.removeItem(at: entry.url) }
        }
        return sparedForAge
    }

    /// Purge now with the standard grace, and again once whatever was spared
    /// for its age has aged out, until nothing unused is left. The player
    /// calls this whenever a track change settles; repeated calls collapse
    /// into one pending follow-up.
    nonisolated func scheduleTemporaryPurge() {
        Task { await self.runScheduledPurge() }
    }

    private func runScheduledPurge() {
        scheduledPurge?.cancel()
        scheduledPurge = nil
        guard purgeTemporaryFiles(olderThan: Self.temporaryGrace) else { return }
        scheduledPurge = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.temporaryGrace + 1))
            guard !Task.isCancelled else { return }
            await self?.runScheduledPurge()
        }
    }

    /// Removes `url` at once when it is a temporary file nothing has
    /// registered as in use — for a one-shot reader (the AutoMix order's
    /// scoring analysis) that is done with its download. A cache file is
    /// left alone.
    func discardTemporaryFile(_ url: URL) {
        let identity = Self.identity(url)
        guard Self.identity(url.deletingLastPathComponent()) == Self.identity(temporaryDirectory),
              !inUse.withLock({ $0.contains(identity) }) else { return }
        try? FileManager.default.removeItem(at: url)
        purgeTemporaryFiles(olderThan: Self.temporaryGrace)
    }

    /// Every temporary file, now, without waiting for the actor: for app
    /// termination, when nothing will play again.
    nonisolated func removeTemporaryFilesNow() {
        Self.removeContents(of: temporaryDirectory)
    }

    private static func removeContents(of directory: URL) {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }

    private static func isSidecarOfAudio(_ url: URL) -> Bool {
        url.pathExtension == lyricsExtension || VocalStemCache.isSidecar(url)
    }

    // MARK: - Paths

    private nonisolated func fileURL(for key: Key) -> URL {
        activeDirectory.appendingPathComponent(fileName(for: key))
    }

    private nonisolated func fileName(for key: Key) -> String {
        "\(key.trackID)-\(Self.sanitize(key.level))-\(Self.sanitize(key.source)).\(Self.sanitize(key.fileExtension))"
    }

    /// Keeps file-name components free of path separators and other
    /// filesystem-hostile characters.
    private static func sanitize(_ component: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let mapped = component.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(mapped)
    }

    private nonisolated func ensureDirectory() {
        try? FileManager.default.createDirectory(at: activeDirectory, withIntermediateDirectories: true)
    }

    // MARK: - LRU eviction

    private struct Entry {
        let url: URL
        let size: Int64
        let modified: Date
    }

    /// The reusable cache's files.
    private func allFiles() -> [Entry] {
        files(in: directory)
    }

    private func files(in directory: URL) -> [Entry] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys) else { return [] }
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return Entry(url: url,
                         size: Int64(values.fileSize ?? 0),
                         modified: values.contentModificationDate ?? .distantPast)
        }
    }

    /// Deletes least-recently-used audio (and its `.lrc`) until usage fits
    /// the limit. Never removed: `spare`, files registered through
    /// ``setFilesInUse(_:)``, and live `.part` files.
    ///
    /// The `.part` rule, and why: a live one (touched within
    /// ``stalePartAge``) is being written by the playing stream and cannot be
    /// deleted, so it is not counted either — counting what may not be
    /// evicted only made every pass strip the whole cache chasing a total it
    /// could never reach. It is counted once it commits. A stale one is an
    /// abandoned stream nothing will ever commit, so it counts and is
    /// evictable like any other file, by age.
    func evictIfNeeded(sparing spare: URL?) {
        guard limitBytes > 0 else { return }
        let staleBefore = Date().addingTimeInterval(-Self.stalePartAge)
        let files = allFiles().filter {
            !($0.url.lastPathComponent.hasSuffix(Self.partSuffix) && $0.modified >= staleBefore)
        }
        var usage = files.reduce(0) { $0 + $1.size }
        guard usage > limitBytes else { return }

        var protected = inUse.withLock { $0 }
        if let spare { protected.insert(Self.identity(spare)) }
        let lyricsSizes = Dictionary(
            uniqueKeysWithValues: files
                .filter { $0.url.pathExtension == Self.lyricsExtension }
                .map { ($0.url.path, $0.size) })
        let candidates = files
            .filter {
                // A `.lrc` is not audio; evicting it on its own would strip
                // a live track of its hand-over words to reclaim a few KB.
                $0.url.pathExtension != Self.lyricsExtension
                    && !protected.contains(Self.identity($0.url))
            }
            .sorted { $0.modified < $1.modified }

        for entry in candidates {
            guard usage > limitBytes else { break }
            try? FileManager.default.removeItem(at: entry.url)
            usage -= entry.size
            // The lyrics follow the audio out; a file left behind would
            // otherwise outlive every track that ever passed through.
            let lyricsPath = entry.url.deletingPathExtension()
                .appendingPathExtension(Self.lyricsExtension).path
            if let lyricsSize = lyricsSizes[lyricsPath] {
                try? FileManager.default.removeItem(atPath: lyricsPath)
                usage -= lyricsSize
            }
        }
    }
}
#endif
