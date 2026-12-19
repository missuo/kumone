#if os(iOS)
import Combine
import AVFoundation
import Foundation
import OSLog
import UIKit

enum RepeatMode: String, CaseIterable {
    case off, all, one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

/// Where the current queue came from — used for scrobbling and UI affordances.
enum PlaySource: Codable, Equatable {
    case playlist(Int)
    case album(Int)
    case artist(Int)
    case daily
    case cloud
    case none

    var sourceID: Int {
        switch self {
        case .playlist(let id), .album(let id), .artist(let id): return id
        default: return 0
        }
    }
}

/// Where playback started from — listed under "Recently Played" in the Dock
/// menu, where picking one reloads it and starts playing again.
///
/// This is deliberately separate from `PlaySource`: heartbeat mode plays out
/// of the liked-songs playlist for scrobbling purposes, but as a *place* it is
/// its own thing, and the recents page has no source at all.
struct PlayContext: Codable, Hashable {
    enum Kind: String, Codable {
        /// Reloaded by id.
        case playlist, album, artist
        /// Fixed per-account entry points, each reloaded from its own API.
        case daily, cloud, recents, heartbeat, fm
    }

    let kind: Kind
    /// Zero for the fixed entry points, which have no id of their own.
    let id: Int
    let name: String

    static func playlist(id: Int, name: String) -> PlayContext {
        .init(kind: .playlist, id: id, name: name)
    }

    static func album(id: Int, name: String) -> PlayContext {
        .init(kind: .album, id: id, name: name)
    }

    static func artist(id: Int, name: String) -> PlayContext {
        .init(kind: .artist, id: id, name: name)
    }

    static var daily: PlayContext { .init(kind: .daily, id: 0, name: String(localized: "每日推荐")) }
    static var cloud: PlayContext { .init(kind: .cloud, id: 0, name: String(localized: "音乐云盘")) }
    static var recents: PlayContext { .init(kind: .recents, id: 0, name: String(localized: "最近播放")) }
    static var heartbeat: PlayContext { .init(kind: .heartbeat, id: 0, name: String(localized: "心动模式")) }
    static var fm: PlayContext { .init(kind: .fm, id: 0, name: String(localized: "私人漫游")) }

    /// Identity is the place, not its current title — a renamed playlist is
    /// still the same entry in the recents list.
    static func == (lhs: PlayContext, rhs: PlayContext) -> Bool {
        lhs.kind == rhs.kind && lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(id)
    }
}

enum RightPanel {
    case lyrics, queue
}

/// The playback engine: queue, shuffle/repeat, personal FM, URL resolution,
/// lyrics, scrobbling. Modeled on YesPlayMusic's Player class, backed by AVPlayer.
/// High-frequency playback position, isolated so per-tick updates only
/// re-render the scrubbers/lyrics that observe it — not every view holding
/// the PlayerService.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var progress: TimeInterval = 0
}

/// Which lyric line is current.
///
/// Every lyric view used to derive this itself, which meant observing the clock
/// and re-rendering on every tick just to discover the line hadn't changed —
/// and for the now-playing page, whose body is the whole immersive layout, that
/// was five full re-evaluations a second. Computing it once here and publishing
/// only on a change turns that into one re-render per lyric line.
@MainActor
final class LyricsCursor: ObservableObject {
    @Published var activeIndex: Int?
}

@MainActor
final class PlayerService: ObservableObject {
    static let shared = PlayerService()

    // MARK: - Observable state

    @Published private(set) var queue: [Track] = []
    @Published private(set) var shuffledQueue: [Track] = []
    @Published private(set) var playNextList: [Track] = []
    @Published private(set) var currentIndex = -1
    @Published private(set) var currentTrack: Track?
    private var playbackAccountID: Int?
    @Published private(set) var source: PlaySource = .none
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var servedQuality: String?
    @Published private(set) var unblockSource: String?
    @Published private(set) var isTrial = false
    let clock = PlaybackClock()
    let lyricsCursor = LyricsCursor()
    let sleepTimer = SleepTimer()
    /// Passthrough to the clock so existing `progress` reads/writes keep working.
    var progress: TimeInterval {
        get { clock.progress }
        set { clock.progress = newValue }
    }
    @Published var repeatMode: RepeatMode = .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "player.repeat") }
    }

    @Published private(set) var shuffleEnabled = false
    @Published var volume: Float = 1 {
        didSet {
            engine.volume = volume
            autoMixBackend?.volume = volume
            UserDefaults.standard.set(volume, forKey: "player.volume")
        }
    }

    @Published private(set) var isFMMode = false
    @Published private(set) var fmUpcoming: [Track] = []
    /// Where playback was most recently started from, newest first —
    /// surfaced as "Recently Played" in the Dock menu.
    @Published private(set) var recentContexts: [PlayContext] = []
    @Published private(set) var lyrics: ParsedLyrics?
    @Published var activePanel: RightPanel?
    @Published var showNowPlaying = false

    /// The list the player is walking through (shuffled or ordered).
    var activeQueue: [Track] { shuffleEnabled ? shuffledQueue : queue }

    var upcomingTracks: [Track] {
        guard !activeQueue.isEmpty, currentIndex >= 0 else { return playNextList }
        let rest = activeQueue.suffix(from: min(currentIndex + 1, activeQueue.count))
        return playNextList + Array(rest.prefix(200))
    }

    var hasCurrentTrack: Bool { currentTrack != nil }

    // MARK: - Engine

    private let engine = AVPlayer()
    private var lastPlaybackCheckpoint = ContinuousClock.now

    /// Live playback position straight from the player, for smooth per-frame
    /// karaoke highlighting (the published `progress` is intentionally coarse).
    var livePlaybackTime: TimeInterval {
        if usesAutoMixEngine { return autoMixBackend?.position ?? progress }
        let t = engine.currentTime().seconds
        return t.isFinite ? t : progress
    }

    // MARK: - AutoMix engine (#222)

    /// The dual-deck engine that plays while AutoMix is on. Created the first
    /// time AutoMix plays and kept, suspended, after it is turned off — an
    /// AutoMix-off listener never has an `AVAudioEngine` at all.
    private var autoMixBackend: AutoMixPlaybackBackend?
    /// Which player carries the song: the engine while AutoMix is on, the
    /// `AVPlayer` (`engine`) otherwise. Follows the setting through
    /// `handleBackendModeChange`, never on its own.
    private var usesAutoMixEngine = false
    private var autoMixObservations: Set<AnyCancellable> = []
    /// Where the engine is streaming the current track from, and the length
    /// the service gave, for the failure path's one reload.
    private var autoMixRemoteURL: URL?
    private var autoMixDurationMS: Int?
    /// What the track a hand-over just retired held on its file. Its deck is
    /// still sounding until the transition completes.
    private var retiringCacheLease: UUID?
    private var retiringOfflineLease: OfflinePlaybackLease?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var audioResourceLoader: CachingAudioResourceLoader?
    private var pendingAudioResourceLoader: CachingAudioResourceLoader?
    private var audioCacheLease: UUID?
    private var statusObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?
    private var resolveGeneration = 0
    private var consecutiveFailures = 0
    /// Why the last playback URL request failed, when it failed in transit
    /// or the service refused it, rather than answering with no URL. Named
    /// in the 无法播放 toast, as on macOS (#209).
    private var lastResolveFailure: String?
    /// The code the service answered with when it gave no URL, named only
    /// when the song itself shows no reason it can't be played.
    private var lastRefusalCode: Int?
    private static let resolveLog = Logger(subsystem: "sb.moe.kumone", category: "playback")
    private var attemptedUnblockSources: Set<AudioSourceID> = []
    private var currentUnblockSourceID: AudioSourceID?
    /// The resolve generation that already spent its one reload after a
    /// failed item, so a reload that fails too gives up instead of looping.
    private var itemRetryGeneration: Int?
    /// Set when a failure skips to the next song, so that skip keeps counting
    /// toward the stop after five in a row instead of resetting it.
    private var advancingAfterFailure = false
    private var scrobbled = false
    private var startScrobbled = false

    // MARK: - Offline playback (downloads)

    /// The song that could not play because it is not on this device.
    @Published var offlineIssue: OfflinePlaybackIssue?
    /// Held while the player item reads a downloaded file, so the download
    /// cannot be deleted from under it.
    private var offlinePlaybackLease: OfflinePlaybackLease?
    private var offlineScan: Task<Void, Never>?
    private var offlineScanID = UUID()
    private var networkState = DownloadNetworkState.unknown
    private var networkObservation: AnyCancellable?
    private var offlineActivatedScope: String?
    /// Set by an automatic advance and consumed by `startPlaying`: a song that
    /// turns out to be missing offline is skipped rather than reported.
    private var pendingAutoAdvance = false
    private var currentWasAdvanced = false

    // MARK: - Queue prefetch (song cache)

    /// Fills the cache with the next few songs while the network is free.
    private let queuePrefetcher = QueuePrefetcher()
    private var prefetchObservations: Set<AnyCancellable> = []
    private var prefetchUpdateScheduled = false

    private enum ResolvedURLLoadResult {
        case loaded
        case superseded
    }

    /// Reads a cloud upload's own lyrics when the service has none (#209).
    private let embeddedLyrics = EmbeddedLyricsLoader()

    private init() {
        engine.actionAtItemEnd = .pause
        embeddedLyrics.onFound = { [weak self] trackID, found in
            self?.applyEmbeddedLyrics(found, trackID: trackID)
        }
        sleepTimer.onDeadlineReached = { [weak self] in
            self?.pause()
        }
        volume = UserDefaults.standard.object(forKey: "player.volume") as? Float ?? 0.8
        engine.volume = volume
        repeatMode = UserDefaults.standard.string(forKey: "player.repeat")
            .flatMap(RepeatMode.init) ?? .off

        #if os(iOS)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Failed to activate audio session: \(error)")
        }

        // Resume after interruptions (phone calls, WeChat voice messages, …).
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                self?.handleAudioInterruption(note)
            }
        }
        // Pause when the output route disappears (headphones unplugged).
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self,
                      let reasonValue = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue),
                      reason == .oldDeviceUnavailable, self.isPlaying else { return }
                self.pause()
            }
        }
        #endif

        timeObserver = engine.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                self?.handlePlaybackTick(time.seconds)
            }
        }

        statusObservation = engine.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                self?.isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            }
        }

        NowPlayingManager.shared.attach(to: self, avPlayer: engine)
        offlineActivatedScope = AccountStore.shared.offlineScope
        networkObservation = DownloadManager.shared.$network.removeDuplicates().sink { [weak self] network in
            self?.networkState = network
        }
        observePrefetchInputs()
        // The cache keeps its default limit until something writes to it, and
        // trims to that on every release; a cache-only session must not lose
        // songs on the way.
        if SettingsManager.shared.enableAudioCache {
            Task { try? await AudioCache.shared.enforce(maximumSizeMB: await SettingsManager.shared.effectiveAudioCacheSizeMB()) }
        }
        restoreState()
        observeAutoMixSettings()
    }

    /// Set while the user drags the seek bar so the time observer doesn't fight the thumb.
    var isScrubbing = false
    /// Held while an asynchronous `AVPlayer.seek` is in flight on `pendingSeekItem`
    /// so stale periodic time-observer ticks cannot bounce the scrubber back (#267).
    private weak var pendingSeekItem: AVPlayerItem?
    private var pendingSeekGeneration = 0
    private var isSeeking: Bool { pendingSeekItem != nil && pendingSeekItem === engine.currentItem }

    /// The playback clock, from whichever player carries the song.
    private func handlePlaybackTick(_ seconds: TimeInterval) {
        guard !isScrubbing, !isSeeking, seconds.isFinite else { return }

        // Lyrics need this cadence to stay in sync; the cursor itself
        // only publishes when the line actually changes.
        updateLyricsCursor(at: seconds)

        // The scrubber does not. Publishing the position every tick
        // re-renders it — and SwiftUI rebuilds the display list for the
        // whole tree each time — to move the thumb a fraction of a
        // pixel. Half a second is still smoother than the eye needs.
        if abs(seconds - progress) > 0.45 {
            progress = seconds
            NowPlayingManager.shared.updateElapsed(seconds, rate: isPlaying ? 1 : 0)
        }
        if isPlaying, lastPlaybackCheckpoint.duration(to: .now) >= .seconds(20) {
            persistState()
        }
    }

    #if os(iOS)
    private var wasPlayingBeforeInterruption = false

    private func handleAudioInterruption(_ note: Notification) {
        guard let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying
            // The system stopped the engine's output; pause the decks with it
            // so the resume below continues rather than restarts them.
            if usesAutoMixEngine { autoMixBackend?.interruptionBegan() }
            if isPlaying {
                // The system already silenced us; sync our state and UI.
                isPlaying = false
                NowPlayingManager.shared.updateElapsed(progress, rate: 0)
                persistState()
            }
        case .ended:
            let optionsValue = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
            guard wasPlayingBeforeInterruption, options.contains(.shouldResume) else { return }
            wasPlayingBeforeInterruption = false
            try? AVAudioSession.sharedInstance().setActive(true)
            if usesAutoMixEngine {
                autoMixBackend?.resume(from: livePlaybackTime)
            } else {
                engine.play()
            }
            isPlaying = true
            NowPlayingManager.shared.updateElapsed(progress, rate: 1)
        @unknown default:
            break
        }
    }
    #endif

    // MARK: - Entry points

    /// - Parameter context: the place these tracks came from. Supplying it
    ///   lists that place in the Dock menu's recently played section; callers
    ///   playing an ad-hoc selection (search results, a single track) omit it.
    func play(tracks: [Track], source: PlaySource, startAt track: Track? = nil,
              context: PlayContext? = nil) {
        guard !tracks.isEmpty else { return }
        if let context { recordRecent(context) }
        isFMMode = false
        queue = tracks
        self.source = source
        playNextList.removeAll()
        let startTrack = track ?? tracks[0]
        if shuffleEnabled {
            reshuffle(keeping: startTrack)
            currentIndex = 0
        } else {
            currentIndex = tracks.firstIndex(where: { $0.id == startTrack.id }) ?? 0
        }
        startPlaying(activeQueue[currentIndex])
    }

    func playTrack(_ track: Track) {
        if let idx = activeQueue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = idx
            startPlaying(track)
        } else {
            play(tracks: [track], source: .none)
        }
    }

    /// Insert a track right after the current one.
    func addToPlayNext(_ track: Track, playNow: Bool = false) {
        playNextList.append(track)
        if playNow || currentTrack == nil {
            advanceToNext(userInitiated: true)
        } else {
            ToastCenter.shared.show(String(localized: "已添加到下一首播放"))
        }
    }

    /// Appends a track to the end of the queue (添加到播放队列). With nothing
    /// queued, or in 私人漫游, it plays next instead.
    func addToQueue(_ track: Track) {
        guard currentTrack != nil, !isFMMode, !activeQueue.isEmpty else {
            addToPlayNext(track)
            return
        }
        queue.append(track)
        if shuffleEnabled { shuffledQueue.append(track) }
        ToastCenter.shared.show(String(localized: "已添加到播放队列"))
        persistState()
    }

    func togglePlayPause() {
        guard let track = currentTrack else { return }
        if isPlaying {
            pause()
            return
        } else if usesAutoMixEngine {
            guard let backend = autoMixBackend, backend.isLoaded else {
                // Restored session or a player switch while paused.
                startPlaying(track, resumeAt: progress)
                return
            }
            backend.resume(from: progress)
            isPlaying = true
            scrobbleStartIfNeeded()
        } else if engine.currentItem == nil {
            // Restored session: re-resolve the source.
            startPlaying(track, resumeAt: progress)
            return
        } else {
            engine.play()
            isPlaying = true
            scrobbleStartIfNeeded()
        }
        NowPlayingManager.shared.updateElapsed(progress, rate: isPlaying ? 1 : 0)
    }

    func pause() {
        engine.pause()
        if usesAutoMixEngine { autoMixBackend?.pause() }
        isPlaying = false
        AudioSpectrum.shared.reset()
        NowPlayingManager.shared.updateElapsed(progress, rate: 0)
        persistState()
    }

    func next() {
        // AutoMix: next during a prepared hand-over lands on the incoming
        // track through the hand-over, brought forward to now.
        if usesAutoMixEngine, autoMixBackend?.handOverNow() == true { return }
        advanceToNext(userInitiated: true)
    }

    func previous() {
        if isFMMode { return }
        if progress > 4 || activeQueue.isEmpty {
            seek(to: 0)
            return
        }
        var idx = currentIndex - 1
        if idx < 0 {
            guard repeatMode == .all else {
                seek(to: 0)
                return
            }
            idx = activeQueue.count - 1
        }
        currentIndex = idx
        startPlaying(activeQueue[idx])
    }

    /// Recomputes the current lyric line, publishing only on a change.
    /// The lead makes a line light up just before it is sung.
    private func updateLyricsCursor(at seconds: TimeInterval) {
        let index = lyrics?.activeIndex(at: seconds + 0.2)
        if index != lyricsCursor.activeIndex {
            lyricsCursor.activeIndex = index
        }
    }

    func seek(to seconds: TimeInterval, completion: (@MainActor () -> Void)? = nil) {
        progress = seconds
        updateLyricsCursor(at: seconds)
        if usesAutoMixEngine {
            pendingSeekGeneration += 1
            pendingSeekItem = nil
            // The engine seeks synchronously; a deck that is not loaded yet
            // starts from `progress` when it is.
            autoMixBackend?.seek(to: seconds)
            NowPlayingManager.shared.updateElapsed(seconds, rate: isPlaying ? 1 : 0)
            persistState()
            completion?()
            return
        }
        guard let item = engine.currentItem else {
            pendingSeekGeneration += 1
            pendingSeekItem = nil
            NowPlayingManager.shared.updateElapsed(seconds, rate: isPlaying ? 1 : 0)
            persistState()
            completion?()
            return
        }
        pendingSeekGeneration += 1
        let seekGen = pendingSeekGeneration
        pendingSeekItem = item
        engine.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                if let self, self.pendingSeekGeneration == seekGen {
                    self.pendingSeekItem = nil
                }
                completion?()
            }
        }
        NowPlayingManager.shared.updateElapsed(seconds, rate: isPlaying ? 1 : 0)
        persistState()
    }

    func toggleShuffle() {
        guard !isFMMode else { return }
        shuffleEnabled.toggle()
        guard let current = currentTrack else { return }
        if shuffleEnabled {
            reshuffle(keeping: current)
            currentIndex = 0
        } else {
            currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? 0
        }
    }

    func cycleRepeatMode() {
        guard !isFMMode else { return }
        repeatMode = repeatMode.next
    }

    /// Single-button mode cycle for the iOS minimal transport row:
    /// sequential → loop all → loop one → shuffle → sequential.
    func cyclePlaybackMode() {
        guard !isFMMode else { return }
        if shuffleEnabled {
            toggleShuffle()
            repeatMode = .off
        } else {
            switch repeatMode {
            case .off:
                repeatMode = .all
            case .all:
                repeatMode = .one
            case .one:
                repeatMode = .off
                toggleShuffle()
            }
        }
    }

    /// Jump to a track in the upcoming list (queue panel click).
    func jumpTo(_ track: Track) {
        if let nextIdx = playNextList.firstIndex(where: { $0.id == track.id }) {
            playNextList.removeSubrange(0...nextIdx)
            startPlaying(track)
            return
        }
        if let idx = activeQueue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = idx
            startPlaying(track)
        }
    }

    func removeFromUpcoming(_ track: Track) {
        if let idx = playNextList.firstIndex(where: { $0.id == track.id }) {
            playNextList.remove(at: idx)
            return
        }
        if let idx = queue.firstIndex(where: { $0.id == track.id }), idx != currentIndex || shuffleEnabled {
            queue.remove(at: idx)
        }
        if let idx = shuffledQueue.firstIndex(where: { $0.id == track.id }) {
            shuffledQueue.remove(at: idx)
        }
    }

    /// Queue rows carry their occurrence, so a repeated song selects the row
    /// the listener clicked rather than its first occurrence.
    func jumpToUpcoming(at index: Int, matching trackID: Int) {
        guard let selected = upcomingCandidate(at: index, matching: trackID) else { return }
        switch selected.origin {
        case .inserted(let offset):
            playNextList.removeSubrange(0...offset)
        case .queue(let offset):
            if !playNextList.isEmpty { playNextList.removeAll() }
            currentIndex = offset
        case .fm: return
        }
        startPlaying(selected.track)
    }

    /// Removes the row itself: a repeated song leaves the occurrence the
    /// listener chose, not its first one, so the current index stays put.
    func removeUpcoming(at index: Int, matching trackID: Int) {
        guard let selected = upcomingCandidate(at: index, matching: trackID) else { return }
        switch selected.origin {
        case .inserted(let offset): playNextList.remove(at: offset)
        case .queue(let offset): removeQueueRow(at: offset, trackID: selected.track.id)
        case .fm: return
        }
    }

    /// The row sits after the current index in the active order; the other
    /// order drops one copy of the same song so both stay the same length.
    private func removeQueueRow(at offset: Int, trackID: Int) {
        if shuffleEnabled {
            shuffledQueue.remove(at: offset)
            if let idx = queue.firstIndex(where: { $0.id == trackID }) { queue.remove(at: idx) }
        } else {
            queue.remove(at: offset)
            if let idx = shuffledQueue.firstIndex(where: { $0.id == trackID }) { shuffledQueue.remove(at: idx) }
        }
    }

    /// The row at `index` of `upcomingTracks`, if it still shows `trackID`.
    private func upcomingCandidate(at index: Int, matching trackID: Int) -> PlaybackQueueCandidate? {
        let candidates = PlaybackQueuePlan.next(queue: activeQueue, currentIndex: currentIndex, inserted: playNextList,
                                                fm: [], isFM: false, repeatAll: false, limit: max(0, index + 1))
        guard candidates.indices.contains(index), candidates[index].track.id == trackID else { return nil }
        return candidates[index]
    }

    // MARK: - Personal FM

    func startFM() {
        guard !isFMMode || !isPlaying else { return }
        recordRecent(.fm)
        isFMMode = true
        shuffleEnabled = false
        repeatMode = .off
        queue = []
        shuffledQueue = []
        playNextList = []
        currentIndex = -1
        source = .none
        Task { await fmAdvance() }
    }

    func fmNext() {
        guard isFMMode else { return }
        Task { await fmAdvance() }
    }

    func fmTrash() {
        guard isFMMode, let track = currentTrack else { return }
        Task {
            await fmAdvance()
            try? await MusicAPI.fmTrash(id: track.id)
        }
    }

    private func fmAdvance() async {
        if usesOfflineQueue {
            advanceOffline()
            return
        }
        if fmUpcoming.isEmpty {
            for attempt in 0..<3 {
                if let tracks = try? await MusicAPI.personalFM(), !tracks.isEmpty {
                    fmUpcoming = tracks
                    break
                }
                if attempt == 2 {
                    ToastCenter.shared.show(String(localized: "获取私人漫游数据失败"))
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        guard !fmUpcoming.isEmpty else { return }
        let track = fmUpcoming.removeFirst()
        pendingAutoAdvance = true
        startPlaying(track)
        if fmUpcoming.count < 1 {
            if let more = try? await MusicAPI.personalFM() {
                fmUpcoming.append(contentsOf: more)
            }
        }
    }

    // MARK: - Advancing

    private func advanceToNext(userInitiated: Bool) {
        if usesOfflineQueue, !nextCandidates().isEmpty {
            pendingAutoAdvance = !userInitiated
            advanceOffline()
            return
        }
        if isFMMode {
            Task { await fmAdvance() }
            return
        }
        if !playNextList.isEmpty {
            let track = playNextList.removeFirst()
            pendingAutoAdvance = !userInitiated
            startPlaying(track)
            return
        }
        guard !activeQueue.isEmpty else { return }
        var idx = currentIndex + 1
        if idx >= activeQueue.count {
            guard repeatMode == .all else {
                if userInitiated {
                    ToastCenter.shared.show(String(localized: "已经是最后一首了"))
                } else {
                    isPlaying = false
                    NowPlayingManager.shared.updateElapsed(progress, rate: 0)
                }
                return
            }
            idx = 0
        }
        currentIndex = idx
        pendingAutoAdvance = !userInitiated
        startPlaying(activeQueue[idx])
    }

    private func handleItemEnded() {
        scrobbleIfNeeded(completed: true)

        if sleepTimer.consumeEndOfCurrentTrack() {
            progress = duration
            updateLyricsCursor(at: duration)
            pause()
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
            return
        }

        guard isPlaying else { return }

        if repeatMode == .one, !isFMMode {
            scrobbled = false
            if usesAutoMixEngine {
                progress = 0
                updateLyricsCursor(at: 0)
                if autoMixBackend?.restartCurrent() != true, let track = currentTrack {
                    // A drained stream cannot restart in place; the second
                    // pass usually finds the file its mirror committed.
                    startPlaying(track)
                    return
                }
                isPlaying = true
                NowPlayingManager.shared.updateElapsed(0, rate: 1)
                return
            }
            seek(to: 0)
            engine.play()
            isPlaying = true
            return
        }
        advanceToNext(userInitiated: false)
    }

    // MARK: - Source resolution

    private func startPlaying(_ track: Track,
                              localLease: OfflinePlaybackLease? = nil, resumeAt: TimeInterval = 0) {
        offlineScan?.cancel()
        offlineScan = nil
        offlineScanID = UUID()
        offlineIssue = nil
        currentWasAdvanced = pendingAutoAdvance
        pendingAutoAdvance = false
        pendingAudioResourceLoader?.cancel()
        pendingAudioResourceLoader = nil
        scrobbleIfNeeded(completed: false)
        embeddedLyrics.reset(trackID: track.id)
        // Silence the outgoing song now rather than when the next one is
        // ready: resolving its URL can take seconds, and meanwhile the old
        // item would keep playing under the new song's title and lyrics.
        if engine.currentItem != nil || autoMixBackend?.isLoaded == true {
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
        }
        currentTrack = track
        playbackAccountID = AccountStore.shared.profile?.userId
        progress = resumeAt
        duration = track.duration
        servedQuality = nil
        unblockSource = nil
        currentUnblockSourceID = nil
        attemptedUnblockSources.removeAll()
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        isTrial = false
        lyrics = nil
        scrobbled = false
        startScrobbled = false
        isPlaying = true
        lyricsCursor.activeIndex = nil
        // Before the URL is even resolved: holds the bars still rather than
        // letting them fall back to the decorative animation for the moment it
        // takes to find out whether this source can be tapped.
        AudioSpectrum.shared.beginPreparing()
        resolveGeneration += 1
        let generation = resolveGeneration
        if advancingAfterFailure {
            advancingAfterFailure = false
        } else {
            consecutiveFailures = 0
        }

        NowPlayingManager.shared.updateMetadata(for: track, duration: track.duration)
        persistState()

        Task {
            await resolveAndLoad(track, generation: generation, localLease: localLease, resumeAt: resumeAt)
        }
        Task {
            await loadLyrics(for: track, generation: generation)
        }
    }

    /// - Parameter skipsLocalCopies: set when the downloaded or cached copy
    ///   just failed to play, so the reload fetches the song again instead
    ///   of the same file.
    private func resolveAndLoad(_ track: Track, generation: Int,
                                localLease: OfflinePlaybackLease? = nil,
                                skipsLocalCopies: Bool = false,
                                resumeAt: TimeInterval = 0) async {
        let quality = SettingsManager.shared.audioQuality.rawValue
        let allowsUnblock = SettingsManager.shared.canResolveUnblockedTracks
        let cacheEnabled = SettingsManager.shared.enableAudioCache && !skipsLocalCopies
        lastResolveFailure = nil
        lastRefusalCode = nil

        // A downloaded copy beats the network, and is all there is without one.
        if !skipsLocalCopies, let lease = await acquireOfflineLease(for: track, generation: generation, reusing: localLease) {
            await playOfflineFile(lease, for: track, generation: generation, resumeAt: resumeAt)
            return
        }
        guard generation == resolveGeneration else { return }

        if cacheEnabled {
            do {
                // A copy from a third-party source is not played ahead of
                // the service: it was cached when the service once refused
                // the song, often for a moment, and would otherwise stand in
                // for it from then on. It is still played below, once the
                // service refuses again.
                if let cached = try await AudioCache.shared.entry(
                    for: track.id,
                    requestedQuality: quality,
                    allowsUnblock: false
                ) {
                    guard generation == resolveGeneration else { return }
                    let lease = await AudioCache.shared.retain(cached)
                    guard generation == resolveGeneration else {
                        releaseAudioCacheLease(lease)
                        return
                    }
                    servedQuality = cached.metadata.servedQuality
                    if case .unblock(let source) = cached.metadata.source {
                        unblockSource = source
                    }
                    _ = await installResolvedAsset(
                        AVURLAsset(url: cached.fileURL),
                        for: track,
                        generation: generation,
                        durationMS: nil,
                        cacheLease: lease,
                        resumeAt: resumeAt
                    )
                    return
                }
            } catch {
                print("Audio cache lookup failed: \(error)")
            }
        }

        // Without a network, the cache is the last place to look.
        if usesOfflineQueue {
            if cacheEnabled, await loadFallbackCache(for: track, generation: generation, allowsUnblock: allowsUnblock, resumeAt: resumeAt) { return }
            guard generation == resolveGeneration else { return }
            unavailableOffline(track, generation: generation)
            return
        }

        var data: SongURLData?
        do {
            data = try await MusicAPI.songURLRetrying(ids: [track.id], level: quality).first
            if data?.url == nil, quality != AudioQuality.standard.rawValue {
                data = try await MusicAPI.songURLRetrying(ids: [track.id], level: AudioQuality.standard.rawValue).first
            }
        } catch {
            guard generation == resolveGeneration else { return }
            if !(error is CancellationError) {
                lastResolveFailure = error.localizedDescription
                Self.resolveLog.error("Playback URL for \(track.id) failed: \(String(describing: error))")
            }
            // A download covers a request that died on the network. Anything
            // else goes on below: a cached copy, then third-party sources.
            if ConnectivityFailure.matches(error) {
                if let lease = await acquireOfflineLease(for: track, generation: generation, anyQuality: true) {
                    await playOfflineFile(lease, for: track, generation: generation, resumeAt: resumeAt)
                    return
                }
                guard generation == resolveGeneration else { return }
                if usesOfflineQueue {
                    if cacheEnabled, await loadFallbackCache(for: track, generation: generation, allowsUnblock: allowsUnblock, resumeAt: resumeAt) { return }
                    guard generation == resolveGeneration else { return }
                    unavailableOffline(track, generation: generation)
                    return
                }
            }
        }
        guard generation == resolveGeneration else { return }

        var resolvedURL: URL?
        if let urlString = data?.url {
            resolvedURL = URL(string: urlString.replacingOccurrences(of: "http://", with: "https://"))
        } else if let code = data?.code, code != 200 {
            lastRefusalCode = code
        }

        // The service refused, or offers only a trial: a copy already cached,
        // of the service's own at another quality or of a third-party source,
        // plays before third-party sources are asked again. Trials are never
        // cached, so a cached copy of a trial song is the whole song.
        if resolvedURL == nil || data?.freeTrialInfo != nil, cacheEnabled,
           await loadFallbackCache(for: track, generation: generation, allowsUnblock: allowsUnblock, resumeAt: resumeAt) {
            return
        }
        guard generation == resolveGeneration else { return }

        // The service refused — try third-party sources (unblock-style).
        if resolvedURL == nil || data?.freeTrialInfo != nil, allowsUnblock {
            if await resolveAndLoadUnblocked(track, generation: generation, resumeAt: resumeAt) { return }
        }
        guard generation == resolveGeneration else { return }

        // The cache was already searched above, before third-party sources.
        guard let url = resolvedURL else {
            handleUnplayable(track)
            return
        }

        servedQuality = data?.level
        if data?.freeTrialInfo != nil {
            isTrial = true
            ToastCenter.shared.show(String(localized: "VIP 歌曲，当前为试听片段"))
        }
        _ = await loadResolvedURL(track, url: url, durationMS: data?.time, generation: generation, resumeAt: resumeAt)
    }

    private func resolveAndLoadUnblocked(
        _ track: Track,
        generation: Int,
        requiresActivePlayback: Bool = false,
        resumeAt: TimeInterval = 0
    ) async -> Bool {
        // Built-in and imported custom sources, in the user's order.
        let providers = AudioSourceLineup.current()
        guard !providers.isEmpty else { return false }

        guard generation == resolveGeneration,
              !requiresActivePlayback || isPlaying
        else { return false }

        let resolution = await UnblockService.resolve(
            track,
            providers: providers,
            excluding: attemptedUnblockSources
        )
        attemptedUnblockSources.formUnion(resolution.attemptedSources)
        guard let unblocked = resolution.source else { return false }
        guard generation == resolveGeneration,
              !requiresActivePlayback || isPlaying
        else { return false }

        currentUnblockSourceID = unblocked.id
        unblockSource = unblocked.displayName
        servedQuality = nil
        isTrial = false

        let loadResult = await loadResolvedURL(
            track,
            url: unblocked.url,
            durationMS: nil,
            generation: generation,
            resumeAt: resumeAt
        )
        guard case .loaded = loadResult else { return false }

        ToastCenter.shared.show(String(localized: "已使用第三方音源：\(unblocked.displayName)"))
        return true
    }

    private func handleUnplayable(_ track: Track) {
        consecutiveFailures += 1
        let reason = lastResolveFailure
            ?? track.playability(privilege: nil,
                                 isLoggedIn: AccountStore.shared.isLoggedIn,
                                 vipType: AccountStore.shared.vipType).reason
            ?? lastRefusalCode.map { String(localized: "网易云未给出播放地址（\($0)）") }
        ToastCenter.shared.show(String(localized: "《\(track.name)》无法播放\(reason.map { "：\($0)" } ?? "")"))
        guard isPlaying else {
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
            return
        }
        if consecutiveFailures < 5 {
            advancingAfterFailure = true
            advanceToNext(userInitiated: false)
        } else {
            isPlaying = false
        }
    }

    private func loadResolvedURL(
        _ track: Track,
        url: URL,
        durationMS: Int?,
        generation: Int,
        resumeAt: TimeInterval = 0
    ) async -> ResolvedURLLoadResult {
        // Skip a CDN host that just failed to connect (see CDNHost).
        let remote = CDNHost.preferred(for: url)
        if usesAutoMixEngine {
            return await streamOnAutoMix(remote, for: track, durationMS: durationMS,
                                         generation: generation, resumeAt: resumeAt)
        }

        var asset = AVURLAsset(url: remote)
        var resourceLoader: CachingAudioResourceLoader?
        if SettingsManager.shared.enableAudioCache, !isTrial {
            let cacheLimitMB = await SettingsManager.shared.effectiveAudioCacheSizeMB()
            guard generation == resolveGeneration else { return .superseded }
            let source: AudioCacheSource = unblockSource.map(AudioCacheSource.unblock) ?? .origin
            do {
                let loader = try CachingAudioResourceLoader(
                    remoteURL: remote,
                    trackID: track.id,
                    requestedQuality: SettingsManager.shared.audioQuality.rawValue,
                    servedQuality: servedQuality,
                    source: source,
                    maximumCacheSizeMB: cacheLimitMB,
                    onCacheCommitted: { [weak self] committedURL in
                        Task { @MainActor [weak self] in
                            self?.embeddedLyrics.offer(localFile: committedURL, trackID: track.id)
                        }
                    }
                )
                guard generation == resolveGeneration else {
                    loader.cancel()
                    return .superseded
                }
                let cachedAsset = AVURLAsset(url: loader.assetURL)
                loader.attach(to: cachedAsset)
                pendingAudioResourceLoader = loader
                resourceLoader = loader
                asset = cachedAsset
            } catch {
                print("Audio source will play without caching: \(error)")
            }
        }

        return await installResolvedAsset(
            asset,
            for: track,
            generation: generation,
            durationMS: durationMS,
            remoteURL: remote,
            resourceLoader: resourceLoader,
            resumeAt: resumeAt
        )
    }

    private func loadFallbackCache(
        for track: Track,
        generation: Int,
        allowsUnblock: Bool,
        resumeAt: TimeInterval = 0
    ) async -> Bool {
        do {
            guard let cached = try await AudioCache.shared.fallbackEntry(
                for: track.id,
                allowsUnblock: allowsUnblock
            ) else { return false }
            guard generation == resolveGeneration else { return true }
            let lease = await AudioCache.shared.retain(cached)
            guard generation == resolveGeneration else {
                releaseAudioCacheLease(lease)
                return true
            }
            servedQuality = cached.metadata.servedQuality
            if case .unblock(let source) = cached.metadata.source {
                unblockSource = source
            }
            _ = await installResolvedAsset(
                AVURLAsset(url: cached.fileURL),
                for: track,
                generation: generation,
                durationMS: nil,
                cacheLease: lease,
                resumeAt: resumeAt
            )
            return true
        } catch {
            print("Audio cache fallback lookup failed: \(error)")
            return false
        }
    }

    private func installResolvedAsset(
        _ asset: AVURLAsset,
        for track: Track,
        generation: Int,
        durationMS: Int?,
        remoteURL: URL? = nil,
        resourceLoader: CachingAudioResourceLoader? = nil,
        cacheLease: UUID? = nil,
        offlineLease: OfflinePlaybackLease? = nil,
        resumeAt: TimeInterval = 0
    ) async -> ResolvedURLLoadResult {
        if usesAutoMixEngine, asset.url.isFileURL {
            return await installOnAutoMix(file: asset.url, for: track, generation: generation,
                                          durationMS: durationMS, cacheLease: cacheLease,
                                          offlineLease: offlineLease, resumeAt: resumeAt)
        }
        // Resolve the audio track before the item goes live: an audio mix attached
        // after playback starts is silently ignored. The one tap now drives both
        // the spectrum and iOS equalizer, so local/cache/offline assets take the
        // same path as remote streams. Unsupported sources still play untouched.
        let assetTrack = await loadAudioTrack(from: asset, timeout: 2)
        guard generation == resolveGeneration,
              resourceLoader.map({ pendingAudioResourceLoader === $0 }) ?? true else {
            resourceLoader?.cancel()
            if let cacheLease {
                releaseAudioCacheLease(cacheLease)
            }
            if let offlineLease { Task { try? await OfflineStore.shared.release(offlineLease) } }
            return .superseded
        }

        let item = AVPlayerItem(asset: asset)
        if let assetTrack,
           let mix = AudioSpectrum.shared.makeAudioMix(for: assetTrack) {
            item.audioMix = mix
        } else {
            AudioSpectrum.shared.markUntappable()
        }

        itemStatusObservation?.invalidate()
        let sourceID = currentUnblockSourceID
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            switch item.status {
            case .readyToPlay:
                Task { @MainActor in
                    self?.itemBecameReady(generation: generation)
                }
            case .failed:
                let error = item.error
                Task { @MainActor in
                    if let sourceID {
                        self?.handleUnblockItemFailure(track: track, generation: generation, sourceID: sourceID)
                    } else {
                        self?.handleItemFailure(
                            track: track,
                            generation: generation,
                            remoteURL: remoteURL,
                            durationMS: durationMS,
                            error: error
                        )
                    }
                }
            default:
                break
            }
        }

        if let old = endObserver {
            NotificationCenter.default.removeObserver(old)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleItemEnded()
            }
        }
        let previousResourceLoader = audioResourceLoader
        let previousCacheLease = audioCacheLease
        let previousOfflineLease = offlinePlaybackLease
        if resourceLoader != nil {
            pendingAudioResourceLoader = nil
        }
        audioResourceLoader = resourceLoader
        audioCacheLease = cacheLease
        offlinePlaybackLease = offlineLease
        engine.replaceCurrentItem(with: item)
        // A cache entry or a download is a local copy; a stream (possibly
        // through the caching loader's private scheme) has its remote URL.
        if asset.url.isFileURL {
            embeddedLyrics.offer(localFile: asset.url, trackID: track.id)
        } else if let remoteURL {
            embeddedLyrics.offer(remoteURL: remoteURL, trackID: track.id)
        }
        previousResourceLoader?.cancel()
        if let previousCacheLease {
            releaseAudioCacheLease(previousCacheLease)
        }
        if let previousOfflineLease { Task { try? await OfflineStore.shared.release(previousOfflineLease) } }
        if resumeAt > 0 {
            // The item's own length when known; the published duration may
            // still belong to the previous song or be unknown.
            let length = durationMS.map { TimeInterval($0) / 1000 } ?? duration
            let time = CMTime(seconds: length > 0.1 ? min(resumeAt, length - 0.1) : resumeAt, preferredTimescale: 600)
            _ = await engine.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            guard generation == resolveGeneration else { return .superseded }
        }
        if isPlaying {
            engine.play()
            scrobbleStartIfNeeded()
        }

        if let durationMS, durationMS > 0 {
            duration = TimeInterval(durationMS) / 1000
            NowPlayingManager.shared.updateMetadata(for: track, duration: duration)
        }
        return .loaded
    }

    private func handleUnblockItemFailure(
        track: Track,
        generation: Int,
        sourceID: AudioSourceID
    ) {
        guard generation == resolveGeneration,
              currentTrack?.id == track.id,
              currentUnblockSourceID == sourceID
        else { return }

        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        currentUnblockSourceID = nil
        unblockSource = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        AudioSpectrum.shared.beginPreparing()

        guard isPlaying else {
            return
        }

        Task {
            let loaded = await resolveAndLoadUnblocked(
                track,
                generation: generation,
                requiresActivePlayback: true
            )
            guard isPlaying else { return }
            guard loaded else {
                guard generation == resolveGeneration else { return }
                handleUnplayable(track)
                return
            }
        }
    }

    /// The song is playing for real: the failure streak is over.
    private func itemBecameReady(generation: Int) {
        guard generation == resolveGeneration else { return }
        consecutiveFailures = 0
    }

    /// An upstream stream or a cached file failed. The song gets one reload,
    /// resuming where it stopped: on the CDN twin when the host could not be
    /// reached (the caching loader already swaps hosts itself, so this covers
    /// streams that bypass it), otherwise from a freshly resolved URL, since a
    /// signature may have expired, the network changed, or the local file
    /// was bad. With no network at all, or when the reload fails for lack of
    /// one, a downloaded copy takes over; any other second failure goes to the
    /// third-party sources, then skips.
    private func handleItemFailure(
        track: Track,
        generation: Int,
        remoteURL: URL?,
        durationMS: Int?,
        error: Error?
    ) {
        guard generation == resolveGeneration,
              currentTrack?.id == track.id,
              currentUnblockSourceID == nil
        else { return }

        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        let connectivity = error.map(ConnectivityFailure.matches) ?? false

        guard itemRetryGeneration != generation else {
            if connectivity {
                handleConnectivityItemFailure(track: track, generation: generation)
                return
            }
            Task {
                guard SettingsManager.shared.canResolveUnblockedTracks,
                      await resolveAndLoadUnblocked(track, generation: generation) else {
                    guard generation == resolveGeneration else { return }
                    handleUnplayable(track)
                    return
                }
            }
            return
        }
        itemRetryGeneration = generation
        let twin = remoteURL.flatMap { url in
            error.flatMap { CDNHost.failover(from: url, after: $0) }
        }
        // No network at all: the downloaded copy is the only way on.
        if twin == nil, connectivity, usesOfflineQueue {
            handleConnectivityItemFailure(track: track, generation: generation)
            return
        }
        AudioSpectrum.shared.beginPreparing()
        let resumeAt = progress > 1 ? progress : 0
        Task {
            if let twin {
                _ = await loadResolvedURL(track, url: twin, durationMS: durationMS, generation: generation, resumeAt: resumeAt)
            } else {
                await resolveAndLoad(track, generation: generation, skipsLocalCopies: remoteURL == nil, resumeAt: resumeAt)
            }
        }
    }

    private func releaseAudioCacheLease(_ leaseID: UUID) {
        Task {
            do {
                try await AudioCache.shared.release(leaseID)
            } catch {
                print("Audio cache could not release its playback lease: \(error)")
            }
        }
    }

    private func releaseCurrentPlaybackResources() {
        // Every place that empties the AVPlayer comes through here, so this is
        // also where the AutoMix engine lets go of the current track.
        if let backend = autoMixBackend, backend.isLoaded { backend.stop() }
        autoMixRemoteURL = nil
        autoMixDurationMS = nil
        let resourceLoader = audioResourceLoader
        let cacheLease = audioCacheLease
        audioResourceLoader = nil
        audioCacheLease = nil
        resourceLoader?.cancel()
        if let cacheLease {
            releaseAudioCacheLease(cacheLease)
        }
        releaseOfflineLease()
    }

    /// Resolves the asset's audio track, giving up after `timeout` so a slow or
    /// uncooperative source delays playback no longer than it would today.
    private func loadAudioTrack(from asset: AVURLAsset, timeout: TimeInterval) async -> AVAssetTrack? {
        await withTaskGroup(of: AVAssetTrack?.self) { group in
            group.addTask {
                try? await asset.loadTracks(withMediaType: .audio).first
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func loadLyrics(for track: Track, generation: Int) async {
        let scope = offlineAccountScope
        // The saved copy and the service race; the first to answer shows and
        // the service's answer replaces a saved one. The saved lookup waits
        // its turn on the offline store, which can be busy for seconds right
        // after launch — awaiting it first held the lyrics back that long.
        let serviceAnswered = LyricsRace()
        let savedLookup = Task { @MainActor [weak self] in
            guard let scope, let saved = await OfflineMetadataStore.shared.lyrics(trackID: track.id, scope: scope),
                  let self, generation == self.resolveGeneration, !serviceAnswered.done else { return }
            self.lyrics = LyricsParser.parse(saved)
            self.updateLyricsCursor(at: self.progress)
            if self.usesAutoMixEngine { self.autoMixBackend?.setCurrentLyrics(saved.lrc?.lyric) }
        }
        guard !usesOfflineQueue else {
            await savedLookup.value
            guard generation == resolveGeneration else { return }
            lookForEmbeddedLyricsIfNeeded(track)
            return
        }
        let response = try? await MusicAPI.lyric(id: track.id)
        if response != nil { serviceAnswered.done = true } else { await savedLookup.value }
        guard generation == resolveGeneration else { return }
        guard let response else {
            lookForEmbeddedLyricsIfNeeded(track)
            return
        }
        lyrics = LyricsParser.parse(response)
        updateLyricsCursor(at: progress)
        if usesAutoMixEngine { autoMixBackend?.setCurrentLyrics(response.lrc?.lyric) }
        lookForEmbeddedLyricsIfNeeded(track)
        if let scope, SettingsManager.shared.enableAudioCache || DownloadManager.shared.isDownloaded(trackID: track.id) {
            await OfflineMetadataStore.shared.keepPlaybackData(track: track, lyrics: response, scope: scope)
        }
    }

    /// A cloud-drive upload the service has no words for may carry its own
    /// (#209), read off the first local copy or, until one exists, the
    /// stream's first bytes.
    private func lookForEmbeddedLyricsIfNeeded(_ track: Track) {
        guard track.isCloud, currentTrack?.id == track.id,
              lyrics.map({ $0.isEmpty && !$0.isInstrumental }) ?? true else { return }
        embeddedLyrics.serviceHadNoLyrics(trackID: track.id)
    }

    private func applyEmbeddedLyrics(_ found: EmbeddedLyrics, trackID: Int) {
        guard currentTrack?.id == trackID, lyrics?.isEmpty ?? true else { return }
        lyrics = found.parsed
        updateLyricsCursor(at: progress)
        // Timed words are the outgoing side's line ends at the next seam.
        if usesAutoMixEngine, let lrc = found.response?.lrc?.lyric {
            autoMixBackend?.setCurrentLyrics(lrc)
        }
    }

    // MARK: - Offline playback

    /// Downloads belong to one account; see `activateAccount`.
    private var offlineAccountScope: String? { AccountStore.shared.offlineScope }
    private var usesOfflineQueue: Bool { networkState.isKnown && !networkState.connected }

    private func nextCandidates() -> [PlaybackQueueCandidate] {
        PlaybackQueuePlan.next(queue: activeQueue, currentIndex: currentIndex, inserted: playNextList,
                               fm: fmUpcoming, isFM: isFMMode, repeatAll: repeatMode == .all)
    }

    /// Everything the prefetch window depends on. `@Published` fires before
    /// the value lands, so the update itself waits for the next turn.
    private func observePrefetchInputs() {
        let player: [AnyPublisher<Void, Never>] = [
            $queue.map { _ in }.eraseToAnyPublisher(), $shuffledQueue.map { _ in }.eraseToAnyPublisher(),
            $shuffleEnabled.map { _ in }.eraseToAnyPublisher(), $playNextList.map { _ in }.eraseToAnyPublisher(),
            $currentIndex.map { _ in }.eraseToAnyPublisher(), $currentTrack.map { _ in }.eraseToAnyPublisher(),
            $fmUpcoming.map { _ in }.eraseToAnyPublisher(), $isFMMode.map { _ in }.eraseToAnyPublisher(),
            $repeatMode.map { _ in }.eraseToAnyPublisher(), $isPlaying.map { _ in }.eraseToAnyPublisher(),
            $isBuffering.map { _ in }.eraseToAnyPublisher(),
        ]
        let environment: [AnyPublisher<Void, Never>] = [
            DownloadManager.shared.$network.map { _ in }.eraseToAnyPublisher(),
            DownloadManager.shared.$jobs.map { _ in }.eraseToAnyPublisher(),
            SettingsManager.shared.$enableAudioCache.map { _ in }.eraseToAnyPublisher(),
            SettingsManager.shared.$audioQuality.map { _ in }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(player + environment)
            .sink { [weak self] _ in self?.scheduleUpdatePrefetch() }
            .store(in: &prefetchObservations)
    }

    private func scheduleUpdatePrefetch() {
        guard !prefetchUpdateScheduled else { return }
        prefetchUpdateScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.prefetchUpdateScheduled = false
            self.updatePrefetch()
        }
    }

    private func updatePrefetch() {
        if usesAutoMixEngine {
            // The engine prepares the next track itself, whole, into its own
            // cache; the song-cache prefetcher would download it a second time.
            queuePrefetcher.update(nil)
            autoMixBackend?.schedulePrefetch()
            return
        }
        guard isPlaying, !isBuffering, SettingsManager.shared.enableAudioCache, let current = currentTrack,
              QueuePrefetcher.permits(network: networkState, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        else { queuePrefetcher.update(nil); return }
        let upcoming = PrefetchLimits().window(nextCandidates().map(\.track))
        guard !upcoming.isEmpty else { queuePrefetcher.update(nil); return }
        let scope = offlineAccountScope
        let pending = Set(DownloadManager.shared.pendingJobs.filter { $0.accountScope == scope }.map(\.track.id))
        queuePrefetcher.update(.init(scope: scope, currentTrackID: current.id, tracks: upcoming,
                                     quality: SettingsManager.shared.audioQuality.rawValue,
                                     allowsUnblock: SettingsManager.shared.canResolveUnblockedTracks,
                                     pendingDownloadTrackIDs: pending))
    }

    /// A downloaded copy of the track. Online it must match the chosen quality
    /// or better; offline, any quality will do.
    private func acquireOfflineLease(for track: Track, generation: Int, reusing lease: OfflinePlaybackLease? = nil,
                                     anyQuality: Bool = false) async -> OfflinePlaybackLease? {
        let scope = offlineAccountScope
        var lease = lease
        if lease == nil, let scope {
            lease = try? await OfflineStore.shared.acquire(accountScope: scope, trackID: track.id,
                preferredQuality: SettingsManager.shared.audioQuality.rawValue,
                allowLowerQuality: anyQuality || !networkState.connected)
        }
        guard let lease else { return nil }
        guard generation == resolveGeneration, scope == offlineAccountScope,
              lease.descriptor.identity.accountScope == scope else {
            try? await OfflineStore.shared.release(lease)
            return nil
        }
        return lease
    }

    private func playOfflineFile(_ lease: OfflinePlaybackLease, for track: Track, generation: Int,
                                 resumeAt: TimeInterval = 0) async {
        servedQuality = lease.descriptor.identity.quality
        _ = await installResolvedAsset(AVURLAsset(url: lease.url), for: track, generation: generation,
                                       durationMS: Int(lease.descriptor.duration * 1000),
                                       offlineLease: lease, resumeAt: resumeAt)
    }

    /// The stream died for lack of network. A download of the same song picks
    /// up where it stopped; otherwise the song is reported or skipped.
    private func handleConnectivityItemFailure(track: Track, generation: Int) {
        guard generation == resolveGeneration, currentTrack?.id == track.id else { return }
        let position = max(progress, livePlaybackTime)
        resolveGeneration += 1
        let recovery = resolveGeneration
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        Task {
            if let lease = await acquireOfflineLease(for: track, generation: recovery, anyQuality: true) {
                await playOfflineFile(lease, for: track, generation: recovery, resumeAt: position)
                return
            }
            guard recovery == resolveGeneration else { return }
            unavailableOffline(track, generation: recovery, autoAdvance: currentWasAdvanced && position < 0.5)
        }
    }

    private func releaseOfflineLease() {
        guard let lease = offlinePlaybackLease else { return }
        offlinePlaybackLease = nil
        Task { try? await OfflineStore.shared.release(lease) }
    }

    private func unavailableOffline(_ track: Track, generation: Int, autoAdvance: Bool? = nil) {
        guard generation == resolveGeneration else { return }
        if autoAdvance ?? currentWasAdvanced {
            advanceOffline(initialSkipped: 1, excludingFailedCurrent: true)
            return
        }
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        isPlaying = false
        isBuffering = false
        offlineIssue = .init(kind: .missingTrack, trackName: track.name)
        NowPlayingManager.shared.updateElapsed(progress, rate: 0)
    }

    func playNextAvailableOffline() {
        offlineIssue = nil
        advanceOffline()
    }

    /// Walks the upcoming list for the first song that is on this device.
    private func advanceOffline(initialSkipped: Int = 0, excludingFailedCurrent: Bool = false) {
        offlineScan?.cancel()
        let requestID = UUID()
        offlineScanID = requestID
        resolveGeneration += 1
        let generation = resolveGeneration
        let scope = offlineAccountScope
        var candidates = nextCandidates()
        if excludingFailedCurrent { candidates.removeAll { $0.origin == .queue(currentIndex) } }
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        isPlaying = false
        offlineScan = Task { [weak self] in
            guard let self, !Task.isCancelled, self.offlineScanID == requestID else { return }
            let selected = try? await OfflineQueueSelector.firstAvailable(candidates, scope: scope,
                quality: SettingsManager.shared.audioQuality.rawValue, store: .shared,
                isCached: { await self.isCachedForOffline($0) })
            guard !Task.isCancelled, self.offlineScanID == requestID, self.resolveGeneration == generation,
                  self.offlineAccountScope == scope else {
                if let lease = selected?.lease { try? await OfflineStore.shared.release(lease) }
                return
            }
            self.offlineScan = nil
            guard let selected else {
                self.pendingAutoAdvance = false
                self.offlineIssue = .init(kind: .emptyQueue, trackName: nil)
                self.isBuffering = false
                NowPlayingManager.shared.updateElapsed(self.progress, rate: 0)
                return
            }
            // The queue may have been edited while the scan ran.
            guard self.stillHolds(selected.candidate) else {
                if let lease = selected.lease { try? await OfflineStore.shared.release(lease) }
                self.advanceOffline(initialSkipped: initialSkipped, excludingFailedCurrent: excludingFailedCurrent)
                return
            }
            switch selected.candidate.origin {
            case .inserted(let index): self.playNextList.removeSubrange(0...index)
            case .queue(let index):
                if !self.playNextList.isEmpty { self.playNextList.removeAll() }
                self.currentIndex = index
            case .fm(let index): self.fmUpcoming.removeSubrange(0...index)
            }
            let skipped = initialSkipped + selected.skipped
            self.pendingAutoAdvance = true
            self.startPlaying(selected.candidate.track, localLease: selected.lease)
            if skipped > 0 { ToastCenter.shared.show(String(localized: "已跳过 \(skipped) 首未下载歌曲")) }
        }
    }

    /// Whether the song cache can play the track without the network.
    private func isCachedForOffline(_ trackID: Int) async -> Bool {
        guard SettingsManager.shared.enableAudioCache else { return false }
        let allowsUnblock = SettingsManager.shared.canResolveUnblockedTracks
        return (try? await AudioCache.shared.fallbackEntry(for: trackID, allowsUnblock: allowsUnblock)) != nil
    }

    private func stillHolds(_ candidate: PlaybackQueueCandidate) -> Bool {
        switch candidate.origin {
        case .inserted(let index): return playNextList.indices.contains(index) && playNextList[index].id == candidate.track.id
        case .queue(let index): return activeQueue.indices.contains(index) && activeQueue[index].id == candidate.track.id
        case .fm(let index): return fmUpcoming.indices.contains(index) && fmUpcoming[index].id == candidate.track.id
        }
    }

    /// Downloads belong to one account. Audio leased under the previous
    /// account stops, and the offline queue scan starts over.
    func activateAccount(scope: String?) {
        guard offlineActivatedScope != scope else { return }
        offlineActivatedScope = scope
        offlineScan?.cancel()
        offlineScan = nil
        offlineScanID = UUID()
        offlineIssue = nil
        scheduleUpdatePrefetch()
        // A prepared next track may hold a download of the previous account.
        autoMixBackend?.discardPreparedNext()
        guard offlinePlaybackLease != nil else { return }
        resolveGeneration += 1
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        isPlaying = false
        NowPlayingManager.shared.updateElapsed(progress, rate: 0)
    }

    // MARK: - Scrobble

    private func scrobbleStartIfNeeded() {
        guard let track = currentTrack, !startScrobbled else { return }
        startScrobbled = true
        let trackID = track.id
        let sourceID = source.sourceID
        Task.detached {
            await MusicAPI.scrobbleStart(trackID: trackID, sourceID: sourceID)
        }
    }

    private func scrobbleIfNeeded(completed: Bool) {
        guard let track = currentTrack, !scrobbled, progress > 1 else { return }
        scrobbled = true
        let seconds = completed ? Int(duration) : Int(progress)
        let sourceID = source.sourceID
        Task.detached {
            await MusicAPI.scrobbleFinish(trackID: track.id, sourceID: sourceID, seconds: seconds)
        }
    }

    // MARK: - Shuffle helpers

    private func reshuffle(keeping first: Track) {
        var rest = queue
        if let index = rest.firstIndex(where: { $0.id == first.id }) { rest.remove(at: index) }
        rest.shuffle()
        shuffledQueue = [first] + rest
    }

    // MARK: - Persistence

    private static let recentContextsLimit = 6

    private func recordRecent(_ context: PlayContext) {
        recentContexts.removeAll { $0 == context }
        recentContexts.insert(context, at: 0)
        if recentContexts.count > Self.recentContextsLimit {
            recentContexts.removeLast(recentContexts.count - Self.recentContextsLimit)
        }
    }

    /// Reloads a place from the recents list and starts playing it again.
    func play(context: PlayContext) {
        // Personal FM is a stream, not a fixed list — restart it in place.
        guard context.kind != .fm else { return startFM() }
        Task {
            do {
                guard let resolved = try await resolve(context) else { return }
                play(tracks: resolved.tracks, source: resolved.source, context: context)
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    func resolve(_ context: PlayContext) async throws -> (tracks: [Track], source: PlaySource)? {
        try await OfflineContextResolver.resolve(context, offline: usesOfflineQueue) { try await resolveOnline(context) }
    }

    private func resolveOnline(_ context: PlayContext) async throws -> (tracks: [Track], source: PlaySource)? {
        switch context.kind {
        case .fm:
            return nil
        case .album:
            return (try await MusicAPI.album(id: context.id).songs, .album(context.id))
        case .artist:
            return (try await MusicAPI.artist(id: context.id).hotSongs, .artist(context.id))
        case .daily:
            return (try await MusicAPI.dailyRecommendSongs(), .daily)
        case .cloud:
            let songs = try await MusicAPI.cloudSongs().data?.compactMap(\.simpleSong) ?? []
            return (songs, .cloud)
        case .recents:
            guard AccountStore.shared.isLoggedIn else { return nil }
            return (try await MusicAPI.recentSongs().map(\.song), .none)
        case .heartbeat:
            // Regenerated from a fresh seed, the same way the Home card does it.
            guard let liked = AccountStore.shared.likedSongsPlaylist,
                  let seed = AccountStore.shared.likedTrackIDs.randomElement() else { return nil }
            let tracks = try await MusicAPI.intelligenceList(songID: seed, playlistID: liked.id)
            return (tracks, .playlist(liked.id))
        case .playlist:
            let response = try await MusicAPI.playlistDetail(id: context.id)
            var tracks = response.playlist.tracks
            // /v6/playlist/detail only carries the first page of tracks.
            let remaining = response.playlist.trackIds.map(\.id).dropFirst(tracks.count)
            for chunk in stride(from: 0, to: remaining.count, by: 500)
                .map({ Array(remaining.dropFirst($0).prefix(500)) }) {
                guard let more = try? await MusicAPI.songDetails(ids: chunk) else { break }
                tracks += more.songs
            }
            return (tracks, .playlist(context.id))
        }
    }

    var playbackSession: PlaybackSession? {
        guard let currentTrack else { return nil }
        return PlaybackSession(accountID: playbackAccountID, queue: queue, orderedQueue: activeQueue,
                               currentIndex: currentIndex, currentTrack: currentTrack, playNext: playNextList,
                               source: source, repeatMode: repeatMode.rawValue, shuffled: shuffleEnabled,
                               automaticOrder: false, isFM: isFMMode, progress: progress)
    }

    func resume(_ session: PlaybackSession) throws {
        let accountID = AccountStore.shared.authenticatedAccountID
        try session.validateAccess(accountID: accountID)
        scrobbleIfNeeded(completed: false)
        pause()
        applyPlaybackSession(session)
        startPlaying(session.currentTrack, resumeAt: session.progress)
    }

    private func applyPlaybackSession(_ session: PlaybackSession) {
        // Materialize a Mac AutoMix order on iOS, which has no AutoMix engine.
        queue = session.automaticOrder ? session.orderedQueue : session.queue
        shuffledQueue = session.shuffled ? session.orderedQueue : []
        shuffleEnabled = session.shuffled
        currentIndex = session.currentIndex
        currentTrack = session.currentTrack
        playbackAccountID = session.accountID
        playNextList = session.playNext
        source = session.source
        if let mode = RepeatMode(rawValue: session.repeatMode) { repeatMode = mode }
        isFMMode = session.isFM
        fmUpcoming = []
        progress = session.progress
        duration = session.currentTrack.duration
        scrobbled = true
    }

    func checkpointPlayback() { persistState() }

    func suspendForAccountChange() {
        resolveGeneration += 1
        scrobbled = true
        pause()
        pendingAudioResourceLoader?.cancel()
        pendingAudioResourceLoader = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
    }

    private func persistState() {
        lastPlaybackCheckpoint = .now
        let state = PlaybackState(session: playbackSession, recentContexts: recentContexts)
        PlaybackStateStorage.save(state, to: Self.stateFileURL)
    }

    private func restoreState() {
        guard let data = try? Data(contentsOf: Self.stateFileURL),
              let state = try? JSONDecoder().decode(PlaybackState.self, from: data)
        else { return }
        // Recents outlive the queue: restore them before bailing out on an
        // empty queue, or the next played track persists an empty list over
        // them and the Dock menu loses its history for good.
        recentContexts = Array((state.recentContexts ?? []).prefix(Self.recentContextsLimit))
        if let session = state.session {
            do {
                try session.validate()
                applyPlaybackSession(session)
                NowPlayingManager.shared.updateMetadata(for: session.currentTrack, duration: duration)
                // Nothing plays until the user resumes, so load the lyrics
                // now or the now-playing page waits on them until then.
                let generation = resolveGeneration
                Task {
                    await loadLyrics(for: session.currentTrack, generation: generation)
                }
            } catch { ToastCenter.shared.show(error.localizedDescription) }
            return
        }
        guard let legacy = state.legacy, !legacy.queue.isEmpty else { return }
        queue = legacy.queue
        shuffleEnabled = legacy.shuffle
        if shuffleEnabled {
            shuffledQueue = queue.shuffled()
        }
        if let id = legacy.currentID,
           let idx = activeQueue.firstIndex(where: { $0.id == id }) {
            currentIndex = idx
            currentTrack = activeQueue[idx]
            duration = activeQueue[idx].duration
            NowPlayingManager.shared.updateMetadata(for: activeQueue[idx], duration: duration)
            Task {
                await loadLyrics(for: activeQueue[idx], generation: resolveGeneration)
            }
        }
    }

    private static var stateFileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kumone", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("player-state.json")
    }
}

// MARK: - AutoMix on iOS (#222)

/// While AutoMix is on, the song plays through the dual-deck engine
/// (`AutoMixPlaybackBackend`) instead of `AVPlayer`: the same gapless and
/// planned hand-overs as macOS. Everything above stays the player — queue,
/// source resolution (downloads, song cache, third-party sources, the failure
/// retries), lyrics, scrobbling, Now Playing — and only the last step, putting
/// the resolved source on a player, branches. With AutoMix off none of this
/// runs and the `AVPlayer` path is exactly what it was.
extension PlayerService: AutoMixPlaybackHost {

    private func observeAutoMixSettings() {
        let settings = SettingsManager.shared
        usesAutoMixEngine = settings.automixEnabled
        // `@Published` fires before the value lands; act on the stored value.
        settings.$automixEnabled
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleBackendModeChange(toEngine: SettingsManager.shared.automixEnabled)
            }
            .store(in: &autoMixObservations)
        settings.$automixTransitionsEnabled.map { _ in }
            .merge(with: settings.$loudnessCompensationEnabled.map { _ in })
            .dropFirst(2)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.autoMixBackend?.settingsDidChange() }
            .store(in: &autoMixObservations)
        settings.$soundEffectPreset.map { _ in }
            .merge(with: settings.$customEqualizerGains.map { _ in })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.applyAutoMixEqualizer() }
            .store(in: &autoMixObservations)
        settings.$enableAudioCache.map { _ in }
            .merge(with: settings.$audioCacheSizeMB.map { _ in },
                   settings.$audioCacheAutomatic.map { _ in })
            .dropFirst(3)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshAutoMixCacheLimit()
                // Turned off: what the engine kept as temporary files goes
                // as soon as playback is done with it (#241).
                if self?.autoMixBackend != nil { EngineAudioCache.shared.scheduleTemporaryPurge() }
            }
            .store(in: &autoMixObservations)
        sleepTimer.onStateChange = { [weak self] _ in
            guard let self, self.usesAutoMixEngine else { return }
            self.autoMixBackend?.handOverPermissionDidChange()
        }
        // The engine's temporary files (song cache off, trial fragments) are
        // garbage once nothing plays; whatever a killed app leaves is
        // removed when the engine cache is next created (#241).
        NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard self?.autoMixBackend != nil else { return }
                EngineAudioCache.shared.removeTemporaryFilesNow()
            }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMediaServicesReset() }
        }
    }

    @discardableResult
    private func makeAutoMixBackendIfNeeded() -> AutoMixPlaybackBackend {
        if let backend = autoMixBackend { return backend }
        let backend = AutoMixPlaybackBackend(host: self)
        backend.volume = volume
        autoMixBackend = backend
        applyAutoMixEqualizer()
        refreshAutoMixCacheLimit()
        return backend
    }

    private func applyAutoMixEqualizer() {
        guard let backend = autoMixBackend else { return }
        let settings = SettingsManager.shared
        backend.setEqualizer(SoundEffectParameters(
            preset: settings.soundEffectPreset, custom: settings.customEqualizerConfiguration))
    }

    /// Size the engine cache from the song-cache settings; see
    /// `AutoMixPlaybackBackend.engineCacheLimitBytes`.
    private func refreshAutoMixCacheLimit() {
        guard autoMixBackend != nil else { return }
        Task {
            let settings = SettingsManager.shared
            // Off, `EngineAudioCache` writes temporary files only and the
            // cache is neither read nor shrunk (#241).
            guard settings.enableAudioCache else { return }
            let megabytes = await settings.effectiveAudioCacheSizeMB()
            await EngineAudioCache.shared.setLimitBytes(
                AutoMixPlaybackBackend.engineCacheLimitBytes(songCacheMB: megabytes))
        }
    }

    /// AutoMix was turned on or off: hand the song to the other player at the
    /// position it had reached, paused or playing as it was.
    private func handleBackendModeChange(toEngine: Bool) {
        guard toEngine != usesAutoMixEngine else { return }
        let track = currentTrack
        let wasPlaying = isPlaying
        let position = max(0, livePlaybackTime)
        // A download keeps its lease across the switch, so the restart cannot
        // lose the file to a delete in between.
        let capturedLease = offlinePlaybackLease
        offlinePlaybackLease = nil

        resolveGeneration += 1
        pendingAudioResourceLoader?.cancel()
        pendingAudioResourceLoader = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        engine.pause()
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        releaseRetiringLeases()
        if !toEngine { autoMixBackend?.suspend() }
        usesAutoMixEngine = toEngine
        if toEngine { makeAutoMixBackendIfNeeded() }
        scheduleUpdatePrefetch()

        if let track, wasPlaying {
            let resumeAt = duration > 1 ? min(position, duration - 1) : position
            restartPreservingScrobble(track, localLease: capturedLease, resumeAt: resumeAt)
        } else {
            if let capturedLease { Task { try? await OfflineStore.shared.release(capturedLease) } }
            progress = position
            isPlaying = false
            isBuffering = false
            AudioSpectrum.shared.reset()
            NowPlayingManager.shared.updateElapsed(position, rate: 0)
        }
    }

    /// Start the same song over on a fresh player without reporting it as a
    /// new listen: the partial-play scrobble `startPlaying` sends and the
    /// start scrobble it re-arms both belong to a listen still in progress.
    private func restartPreservingScrobble(_ track: Track, localLease: OfflinePlaybackLease? = nil,
                                           resumeAt: TimeInterval) {
        let wasScrobbled = scrobbled
        let wasStartScrobbled = startScrobbled
        scrobbled = true
        startPlaying(track, localLease: localLease, resumeAt: resumeAt)
        scrobbled = wasScrobbled
        startScrobbled = wasStartScrobbled
    }

    /// The audio server restarted: every audio object the app held is dead.
    /// The engine gets a fresh graph and the song resumes where it was. (The
    /// `AVPlayer` path recovers on its own and is left as it was.)
    private func handleMediaServicesReset() {
        guard usesAutoMixEngine, let backend = autoMixBackend else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default,
                                                         policy: .longFormAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        let wasPlaying = isPlaying
        let position = max(0, livePlaybackTime)
        resolveGeneration += 1
        releaseCurrentPlaybackResources()
        releaseRetiringLeases()
        backend.rebuildEngine()
        applyAutoMixEqualizer()
        if let track = currentTrack, wasPlaying {
            restartPreservingScrobble(track, resumeAt: position)
        } else {
            progress = position
            isPlaying = false
            isBuffering = false
            NowPlayingManager.shared.updateElapsed(position, rate: 0)
        }
    }

    // MARK: Loading the current track

    /// The engine-cache (and analysis) identity of a source the player
    /// resolved, from what it knows about it at this point.
    private func autoMixKey(for track: Track, url: URL, level: String?,
                            unblock: String?) -> EngineAudioCache.Key {
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension.lowercased()
        return EngineAudioCache.Key(
            trackID: track.id, level: level ?? SettingsManager.shared.audioQuality.rawValue,
            source: unblock.map { "unblock:\($0)" } ?? Upstream.tag, fileExtension: ext)
    }

    /// `installResolvedAsset`'s engine branch: a complete local file (a
    /// download or the song cache), with the leases that keep it on disk.
    private func installOnAutoMix(file url: URL, for track: Track, generation: Int,
                                  durationMS: Int?, cacheLease: UUID?,
                                  offlineLease: OfflinePlaybackLease?,
                                  resumeAt: TimeInterval) async -> ResolvedURLLoadResult {
        guard generation == resolveGeneration else {
            if let cacheLease { releaseAudioCacheLease(cacheLease) }
            if let offlineLease { Task { try? await OfflineStore.shared.release(offlineLease) } }
            return .superseded
        }
        swapPlaybackLeases(cacheLease: cacheLease, offlineLease: offlineLease)
        embeddedLyrics.offer(localFile: url, trackID: track.id)
        let source = AutoMixTrackSource(
            location: .file(url),
            key: autoMixKey(for: track, url: url, level: servedQuality, unblock: unblockSource),
            durationHint: durationMS.map { TimeInterval($0) / 1000 })
        return await loadOnAutoMix(track, source: source, generation: generation,
                                   remoteURL: nil, resumeAt: resumeAt)
    }

    /// `loadResolvedURL`'s engine branch: a remote URL, streamed (or, to
    /// resume mid-song, downloaded first) into the engine cache.
    private func streamOnAutoMix(_ remote: URL, for track: Track, durationMS: Int?,
                                 generation: Int, resumeAt: TimeInterval) async -> ResolvedURLLoadResult {
        guard generation == resolveGeneration else { return .superseded }
        swapPlaybackLeases(cacheLease: nil, offlineLease: nil)
        autoMixRemoteURL = remote
        autoMixDurationMS = durationMS
        // Until the mirror lands, a cloud upload's tags come off the stream.
        embeddedLyrics.offer(remoteURL: remote, trackID: track.id)
        let source = AutoMixTrackSource(
            location: .stream(remote),
            // A trial fragment is never cached, so it never gets an identity.
            key: isTrial ? nil : autoMixKey(for: track, url: remote, level: servedQuality,
                                            unblock: unblockSource),
            durationHint: durationMS.map { TimeInterval($0) / 1000 })
        return await loadOnAutoMix(track, source: source, generation: generation,
                                   remoteURL: remote, resumeAt: resumeAt)
    }

    /// The previous item's holds go as the new one takes over, exactly as
    /// `installResolvedAsset` swaps them.
    private func swapPlaybackLeases(cacheLease: UUID?, offlineLease: OfflinePlaybackLease?) {
        let previousCacheLease = audioCacheLease
        let previousOfflineLease = offlinePlaybackLease
        audioCacheLease = cacheLease
        offlinePlaybackLease = offlineLease
        if let previousCacheLease, previousCacheLease != cacheLease {
            releaseAudioCacheLease(previousCacheLease)
        }
        if let previousOfflineLease, previousOfflineLease.token != offlineLease?.token {
            Task { try? await OfflineStore.shared.release(previousOfflineLease) }
        }
    }

    private func loadOnAutoMix(_ track: Track, source: AutoMixTrackSource, generation: Int,
                               remoteURL: URL?, resumeAt: TimeInterval) async -> ResolvedURLLoadResult {
        let backend = makeAutoMixBackendIfNeeded()
        let result = await backend.load(track, source: source, resumeAt: resumeAt, play: isPlaying)
        guard generation == resolveGeneration else { return .superseded }
        switch result {
        case .loaded(let length):
            // The song is playing for real: the failure streak is over.
            consecutiveFailures = 0
            if let length, length > 0 {
                duration = length
                NowPlayingManager.shared.updateMetadata(for: track, duration: length)
                NowPlayingManager.shared.updateElapsed(resumeAt, rate: isPlaying ? 1 : 0)
            }
            if isPlaying { scrobbleStartIfNeeded() }
            return .loaded
        case .superseded:
            return .superseded
        case .failed(let reason):
            Self.resolveLog.error("AutoMix could not play \(track.id): \(reason, privacy: .public)")
            // As an `AVPlayerItem` failure arrives: after the load returned.
            Task { @MainActor [weak self] in
                self?.autoMixSourceFailed(track: track, generation: generation,
                                          remoteURL: remoteURL, error: nil)
            }
            return .loaded
        }
    }

    /// The engine could not play the current source: the `AVPlayer` path's
    /// failure policy — one reload, then third-party sources, then skip.
    private func autoMixSourceFailed(track: Track, generation: Int, remoteURL: URL?, error: Error?) {
        guard generation == resolveGeneration, currentTrack?.id == track.id else { return }
        if let sourceID = currentUnblockSourceID {
            handleUnblockItemFailure(track: track, generation: generation, sourceID: sourceID)
        } else {
            handleItemFailure(track: track, generation: generation, remoteURL: remoteURL,
                              durationMS: autoMixDurationMS, error: error)
        }
    }

    private func releaseRetiringLeases() {
        if let lease = retiringCacheLease {
            retiringCacheLease = nil
            releaseAudioCacheLease(lease)
        }
        if let lease = retiringOfflineLease {
            retiringOfflineLease = nil
            Task { try? await OfflineStore.shared.release(lease) }
        }
    }

    // MARK: AutoMixPlaybackHost

    func autoMixNextTarget() -> Track? {
        guard !isTrial, repeatMode != .one else { return nil }
        if isFMMode { return fmUpcoming.first }
        if let next = playNextList.first { return next }
        guard !activeQueue.isEmpty, currentIndex >= 0 else { return nil }
        let index = currentIndex + 1
        if index < activeQueue.count { return activeQueue[index] }
        return repeatMode == .all ? activeQueue.first : nil
    }

    func autoMixMayHandOver() -> Bool {
        sleepTimer.state != .endOfCurrentTrack
    }

    /// The next track's source, in the order the current one is looked up: a
    /// download, the song cache, then the service (and third-party sources).
    /// A trial fragment is never prepared — it cannot be cached or analyzed.
    func autoMixPrepare(_ track: Track) async -> AutoMixPreparedTrack? {
        let settings = SettingsManager.shared
        let quality = settings.audioQuality.rawValue
        if let scope = offlineAccountScope,
           let lease = try? await OfflineStore.shared.acquire(
               accountScope: scope, trackID: track.id, preferredQuality: quality,
               allowLowerQuality: !networkState.connected) {
            guard scope == offlineAccountScope else {
                try? await OfflineStore.shared.release(lease)
                return nil
            }
            let level = lease.descriptor.identity.quality
            return AutoMixPreparedTrack(
                track: track,
                source: .init(location: .file(lease.url),
                              key: autoMixKey(for: track, url: lease.url, level: level, unblock: nil),
                              durationHint: lease.descriptor.duration),
                level: level, offlineLease: lease)
        }
        if settings.enableAudioCache {
            let allowsUnblock = settings.canResolveUnblockedTracks
            let entry = usesOfflineQueue
                ? try? await AudioCache.shared.fallbackEntry(for: track.id, allowsUnblock: allowsUnblock)
                : try? await AudioCache.shared.entry(for: track.id, requestedQuality: quality,
                                                     allowsUnblock: false)
            if let entry {
                let lease = await AudioCache.shared.retain(entry)
                var unblock: String?
                if case .unblock(let source) = entry.metadata.source { unblock = source }
                let level = entry.metadata.servedQuality ?? entry.metadata.requestedQuality
                return AutoMixPreparedTrack(
                    track: track,
                    source: .init(location: .file(entry.fileURL),
                                  key: autoMixKey(for: track, url: entry.fileURL, level: level,
                                                  unblock: unblock),
                                  durationHint: nil),
                    level: level, unblockSource: unblock, cacheLease: lease)
            }
        }
        if usesOfflineQueue {
            // Without a network, a copy an earlier AutoMix session cached is
            // the last place to look.
            guard let file = await EngineAudioCache.shared.cachedFileURL(trackID: track.id) else {
                return nil
            }
            return AutoMixPreparedTrack(
                track: track,
                source: .init(location: .file(file),
                              key: autoMixKey(for: track, url: file, level: nil, unblock: nil),
                              durationHint: nil))
        }
        guard let resolved = await resolveAutoMixRemote(track) else { return nil }
        return AutoMixPreparedTrack(
            track: track,
            source: .init(location: .stream(resolved.url),
                          key: autoMixKey(for: track, url: resolved.url, level: resolved.level,
                                          unblock: resolved.unblock),
                          durationHint: resolved.durationMS.map { TimeInterval($0) / 1000 }),
            level: resolved.level, unblockSource: resolved.unblock)
    }

    /// The service's URL for the next track — quality fallback, https
    /// upgrade, third-party rescue — with no toasts and no player state: it
    /// is not playing yet, and may never.
    private func resolveAutoMixRemote(_ track: Track) async
        -> (url: URL, level: String?, unblock: String?, durationMS: Int?)? {
        let settings = SettingsManager.shared
        let quality = settings.audioQuality.rawValue
        var data = try? await MusicAPI.songURLRetrying(ids: [track.id], level: quality).first
        if data?.url == nil, quality != AudioQuality.standard.rawValue {
            data = try? await MusicAPI.songURLRetrying(
                ids: [track.id], level: AudioQuality.standard.rawValue).first
        }
        guard !Task.isCancelled else { return nil }
        if let urlString = data?.url, data?.freeTrialInfo == nil,
           let url = URL(string: urlString.replacingOccurrences(of: "http://", with: "https://")) {
            return (url, data?.level, nil, data?.time)
        }
        // Refused, or only a trial: third-party sources, as playback does.
        guard settings.canResolveUnblockedTracks else { return nil }
        let resolution = await UnblockService.resolve(
            track, providers: AudioSourceLineup.current(), excluding: [])
        guard let unblocked = resolution.source else { return nil }
        return (unblocked.url, nil, unblocked.displayName, nil)
    }

    func autoMixLyrics(for track: Track) async -> String? {
        if let scope = offlineAccountScope,
           let saved = await OfflineMetadataStore.shared.lyrics(trackID: track.id, scope: scope) {
            return saved.lrc?.lyric
        }
        guard !usesOfflineQueue else { return nil }
        return try? await MusicAPI.lyric(id: track.id).lrc?.lyric
    }

    func autoMixDiscard(_ prepared: AutoMixPreparedTrack) {
        if let lease = prepared.cacheLease { releaseAudioCacheLease(lease) }
        if let lease = prepared.offlineLease {
            Task { try? await OfflineStore.shared.release(lease) }
        }
    }

    /// The hand-over's midpoint: the incoming track is the current one from
    /// here, advanced to the way `advanceToNext` would have.
    func autoMixDidHandOver(to prepared: AutoMixPreparedTrack,
                            position: TimeInterval, duration length: TimeInterval) {
        let next = prepared.track
        // The outgoing file is still sounding under the fade; its holds go
        // when the transition completes.
        releaseRetiringLeases()
        retiringCacheLease = audioCacheLease
        retiringOfflineLease = offlinePlaybackLease
        audioCacheLease = prepared.cacheLease
        offlinePlaybackLease = prepared.offlineLease
        autoMixRemoteURL = nil
        autoMixDurationMS = nil

        // A hand-over is an automatic advance.
        currentWasAdvanced = true
        pendingAutoAdvance = false
        scrobbleIfNeeded(completed: true)
        if isFMMode {
            if fmUpcoming.first?.id == next.id { fmUpcoming.removeFirst() }
        } else if playNextList.first?.id == next.id {
            playNextList.removeFirst()
        } else {
            // Sequentially, like advanceToNext; search only if the queue
            // changed under us, or a duplicated song would jump back.
            var index = currentIndex + 1
            if index >= activeQueue.count { index = 0 }
            if index < activeQueue.count, activeQueue[index].id == next.id {
                currentIndex = index
            } else if let found = activeQueue.firstIndex(where: { $0.id == next.id }) {
                currentIndex = found
            }
        }

        currentTrack = next
        embeddedLyrics.reset(trackID: next.id)
        playbackAccountID = AccountStore.shared.profile?.userId
        servedQuality = prepared.level
        unblockSource = prepared.unblockSource
        currentUnblockSourceID = nil
        attemptedUnblockSources.removeAll()
        isTrial = false
        isBuffering = false
        consecutiveFailures = 0
        isPlaying = true
        progress = position
        duration = length
        lyrics = nil
        lyricsCursor.activeIndex = nil
        scrobbled = false
        startScrobbled = false
        resolveGeneration += 1
        let generation = resolveGeneration
        NowPlayingManager.shared.updateMetadata(for: next, duration: length)
        NowPlayingManager.shared.updateElapsed(position, rate: 1)
        persistState()
        scrobbleStartIfNeeded()
        Task { await loadLyrics(for: next, generation: generation) }

        if isFMMode, fmUpcoming.isEmpty {
            Task {
                if let more = try? await MusicAPI.personalFM() {
                    fmUpcoming.append(contentsOf: more)
                }
            }
        }
    }

    func autoMixHandOverDidComplete() {
        releaseRetiringLeases()
    }

    /// The current track's complete file is on disk: a stream's mirror
    /// committed, or a hand-over adopted a prepared file. A cloud upload's
    /// embedded lyrics read best from it.
    func autoMixCurrentFileDidLand(_ url: URL) {
        guard let track = currentTrack else { return }
        embeddedLyrics.offer(localFile: url, trackID: track.id)
    }

    func autoMixCurrentDidFinish() {
        handleItemEnded()
    }

    func autoMixBufferingChanged(_ buffering: Bool) {
        isBuffering = buffering
    }

    func autoMixCurrentDidFail(_ error: Error) {
        guard let track = currentTrack else { return }
        autoMixSourceFailed(track: track, generation: resolveGeneration,
                            remoteURL: autoMixRemoteURL, error: error)
    }

    func autoMixTick(position: TimeInterval) {
        handlePlaybackTick(position)
    }

    func autoMixListedAdjacent(_ outgoing: Track, _ incoming: Track) -> Bool {
        guard let index = queue.firstIndex(where: { $0.id == outgoing.id }) else { return false }
        return index + 1 < queue.count && queue[index + 1].id == incoming.id
    }
}
#endif
