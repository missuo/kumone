#if os(macOS)
import Foundation
import os
import Testing
@testable import KumoneCore

// The song cache setting on macOS (#158): with it off, playback still writes
// the files the engine needs, but only as temporary files that never answer a
// cache lookup and are purged once nothing uses them. Each test runs on a
// private cache whose setting is a flag the test flips.

/// The setting, flippable mid-test from any thread.
private final class SongCacheSwitch: @unchecked Sendable {
    private let state: OSAllocatedUnfairLock<Bool>
    init(_ on: Bool) { state = OSAllocatedUnfairLock(initialState: on) }
    var isOn: Bool {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
}

private struct Fixture {
    let root: URL
    let directory: URL
    let temporary: URL
    let setting: SongCacheSwitch
    let cache: EngineAudioCache

    init(cacheOn: Bool) {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("engine-cache-lifecycle-\(UUID().uuidString)", isDirectory: true)
        directory = root.appendingPathComponent("Audio", isDirectory: true)
        temporary = root.appendingPathComponent("AudioTemporary", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let setting = SongCacheSwitch(cacheOn)
        self.setting = setting
        cache = EngineAudioCache(
            directory: directory, limitBytes: 0, temporaryDirectory: temporary,
            persistent: { setting.isOn },
            fetch: { _ in
                // A finished transfer, as URLSession hands it over.
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("transfer-\(UUID().uuidString)")
                try Data(repeating: 0x5A, count: 64).write(to: url)
                let response = HTTPURLResponse(url: url, statusCode: 200,
                                               httpVersion: nil, headerFields: nil)!
                return (url, response)
            })
    }

    func names(in url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

private func key(_ id: Int, ext: String = "flac") -> EngineAudioCache.Key {
    EngineAudioCache.Key(trackID: id, level: "exhigh", source: Upstream.tag, fileExtension: ext)
}

private let remote = URL(string: "https://example.invalid/song.flac")!

@Suite struct EngineAudioCacheLifecycleTests {

    // MARK: Setting

    @Test func readsTheSameSettingKeyAsIOS() throws {
        let suite = "engine-cache-setting-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Unset means on, as `SettingsManager` defaults it.
        #expect(EngineAudioCache.songCacheEnabled(defaults))
        defaults.set(false, forKey: SettingsManager.Keys.enableAudioCache)
        #expect(!EngineAudioCache.songCacheEnabled(defaults))
        defaults.set(true, forKey: "settings.enableAudioCache")
        #expect(EngineAudioCache.songCacheEnabled(defaults))
    }

    // MARK: Cache on: unchanged

    @Test func cacheOnKeepsPlayedAudioAsReusableCache() async throws {
        let fx = Fixture(cacheOn: true)
        defer { fx.cleanUp() }
        let file = try await fx.cache.download(from: remote, key: key(1))
        #expect(file.deletingLastPathComponent().lastPathComponent == "Audio")
        #expect(await fx.cache.cachedFileURL(for: key(1)) == file)
        // Read back from the directory listing: compare the file, not the spelling.
        #expect(await fx.cache.cachedFileURL(trackID: 1)?.resolvingSymlinksInPath()
                == file.resolvingSymlinksInPath())
        #expect(await fx.cache.cachedTrackIDs() == [1])
        // A purge of temporary files never touches the cache.
        fx.cache.setFilesInUse([])
        await fx.cache.purgeTemporaryFiles(olderThan: 0)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(fx.names(in: fx.temporary).isEmpty)
    }

    @Test func cacheOnCommitsAStreamMirrorIntoTheCache() async throws {
        let fx = Fixture(cacheOn: true)
        defer { fx.cleanUp() }
        let part = fx.cache.partFileURL(for: key(2))
        #expect(part.deletingLastPathComponent().lastPathComponent == "Audio")
        try Data([1, 2, 3]).write(to: part)
        let final = try await fx.cache.commitPartFile(part, for: key(2))
        #expect(fx.names(in: fx.directory) == [final.lastPathComponent])
        #expect(await fx.cache.cachedTrackIDs() == [2])
    }

    // MARK: Cache off

    @Test func cacheOffNeverReadsExistingCacheAndNeverDeletesIt() async throws {
        let fx = Fixture(cacheOn: true)
        defer { fx.cleanUp() }
        let cached = try await fx.cache.download(from: remote, key: key(3))
        fx.setting.isOn = false

        #expect(await fx.cache.cachedFileURL(for: key(3)) == nil)
        #expect(await fx.cache.cachedFileURL(trackID: 3) == nil)
        #expect(await fx.cache.cachedTrackIDs().isEmpty)
        fx.cache.setFilesInUse([])
        await fx.cache.purgeTemporaryFiles(olderThan: 0)
        // Clearing stays a separate action: the setting deletes nothing.
        #expect(FileManager.default.fileExists(atPath: cached.path))
        fx.setting.isOn = true
        #expect(await fx.cache.cachedFileURL(for: key(3)) == cached)
    }

    /// Streamed playback: the mirror is written as a temporary file, its
    /// lyric and stem sidecars sit next to it, and once the deck lets go the
    /// lot is purged — nothing is left as reusable cache.
    @Test func cacheOffPlaybackLeavesNothingBehind() async throws {
        let fx = Fixture(cacheOn: false)
        defer { fx.cleanUp() }
        let part = fx.cache.partFileURL(for: key(4))
        #expect(part.deletingLastPathComponent().lastPathComponent == "AudioTemporary")
        try Data([1, 2, 3]).write(to: part)
        fx.cache.setFilesInUse([part])
        // Still streaming: the purge must leave the live mirror alone.
        await fx.cache.purgeTemporaryFiles(olderThan: 0)
        #expect(FileManager.default.fileExists(atPath: part.path))

        let final = try await fx.cache.commitPartFile(part, for: key(4))
        fx.cache.setFilesInUse([final])
        #expect(await fx.cache.cachedFileURL(for: key(4)) == final)
        #expect(LyricsSidecar.write("[00:01.00]words", for: final))
        let stem = URL(fileURLWithPath: final.path + "\(VocalStemCache.marker)1-1000-2000.caf")
        try Data([9]).write(to: stem)
        await fx.cache.purgeTemporaryFiles(olderThan: 0)
        #expect(fx.names(in: fx.temporary).count == 3)

        // Track change: the file is no longer in use.
        fx.cache.setFilesInUse([])
        await fx.cache.purgeTemporaryFiles(olderThan: 0)
        #expect(fx.names(in: fx.temporary).isEmpty)
        #expect(fx.names(in: fx.directory).isEmpty)
        #expect(await fx.cache.cachedTrackIDs().isEmpty)
    }

    /// Gapless/AutoMix prefetch: the next track is a temporary file the
    /// hand-over can use, and goes with the transition.
    @Test func cacheOffPrefetchServesTheSessionThenGoes() async throws {
        let fx = Fixture(cacheOn: false)
        defer { fx.cleanUp() }
        let next = try await fx.cache.download(from: remote, key: key(5, ext: "mp3"))
        #expect(next.deletingLastPathComponent().lastPathComponent == "AudioTemporary")
        #expect(fx.names(in: fx.directory).isEmpty)
        // Freshly downloaded and not yet registered (the prefetch is still
        // analyzing it): the standard grace spares it.
        #expect(await fx.cache.purgeTemporaryFiles(olderThan: EngineAudioCache.temporaryGrace))
        #expect(FileManager.default.fileExists(atPath: next.path))
        // Armed, then played: a lookup within the session finds it.
        fx.cache.setFilesInUse([next])
        #expect(await fx.cache.cachedFileURL(for: key(5, ext: "mp3")) == next)
        // Transition complete and the following track playing elsewhere.
        fx.cache.setFilesInUse([])
        #expect(!(await fx.cache.purgeTemporaryFiles(olderThan: 0)))
        #expect(!FileManager.default.fileExists(atPath: next.path))
        #expect(await fx.cache.cachedFileURL(for: key(5, ext: "mp3")) == nil)
    }

    @Test func cacheOffScoringDownloadIsDiscardedAfterAnalysis() async throws {
        let fx = Fixture(cacheOn: false)
        defer { fx.cleanUp() }
        let scored = try await fx.cache.download(from: remote, key: key(6))
        await fx.cache.discardTemporaryFile(scored)
        #expect(!FileManager.default.fileExists(atPath: scored.path))

        // In use by a deck, or a real cache file: left alone.
        let playing = try await fx.cache.download(from: remote, key: key(7))
        fx.cache.setFilesInUse([playing])
        await fx.cache.discardTemporaryFile(playing)
        #expect(FileManager.default.fileExists(atPath: playing.path))
        fx.setting.isOn = true
        let cached = try await fx.cache.download(from: remote, key: key(8))
        await fx.cache.discardTemporaryFile(cached)
        #expect(FileManager.default.fileExists(atPath: cached.path))
    }

    @Test func trialFragmentsAreAlwaysTemporary() async throws {
        let fx = Fixture(cacheOn: true)
        defer { fx.cleanUp() }
        let trial = fx.cache.trialPartFileURL(trackID: 9)
        #expect(trial.deletingLastPathComponent().lastPathComponent == "AudioTemporary")
        try Data([1]).write(to: trial)
        #expect(await fx.cache.cachedTrackIDs().isEmpty)
        fx.cache.setFilesInUse([])
        await fx.cache.purgeTemporaryFiles(olderThan: 0)
        #expect(!FileManager.default.fileExists(atPath: trial.path))
    }

    @Test func quitRemovesEveryTemporaryFile() async throws {
        let fx = Fixture(cacheOn: false)
        defer { fx.cleanUp() }
        let playing = try await fx.cache.download(from: remote, key: key(10))
        fx.cache.setFilesInUse([playing])
        fx.cache.removeTemporaryFilesNow()
        #expect(fx.names(in: fx.temporary).isEmpty)
    }

    @Test func clearingTheCacheAlsoClearsUnusedTemporaryFiles() async throws {
        let fx = Fixture(cacheOn: false)
        defer { fx.cleanUp() }
        let playing = try await fx.cache.download(from: remote, key: key(11))
        let left = try await fx.cache.download(from: remote, key: key(12))
        fx.cache.setFilesInUse([playing])
        await fx.cache.removeAll()
        #expect(FileManager.default.fileExists(atPath: playing.path))
        #expect(!FileManager.default.fileExists(atPath: left.path))
    }

    // MARK: Toggling mid-playback

    @Test func switchingOffMidStreamCommitsATemporaryFile() async throws {
        let fx = Fixture(cacheOn: true)
        defer { fx.cleanUp() }
        let part = fx.cache.partFileURL(for: key(13))
        try Data([1, 2]).write(to: part)
        fx.cache.setFilesInUse([part])
        fx.setting.isOn = false
        let final = try await fx.cache.commitPartFile(part, for: key(13))
        #expect(final.deletingLastPathComponent().lastPathComponent == "AudioTemporary")
        #expect(fx.names(in: fx.directory).isEmpty)
        fx.cache.setFilesInUse([final])
        await fx.cache.purgeTemporaryFiles(olderThan: 0)
        #expect(FileManager.default.fileExists(atPath: final.path))
        fx.cache.setFilesInUse([])
        await fx.cache.purgeTemporaryFiles(olderThan: 0)
        #expect(fx.names(in: fx.temporary).isEmpty)
    }

    @Test func switchingOnMidStreamCommitsIntoTheCache() async throws {
        let fx = Fixture(cacheOn: false)
        defer { fx.cleanUp() }
        let part = fx.cache.partFileURL(for: key(14))
        try Data([1, 2]).write(to: part)
        fx.setting.isOn = true
        let final = try await fx.cache.commitPartFile(part, for: key(14))
        #expect(final.deletingLastPathComponent().lastPathComponent == "Audio")
        #expect(fx.names(in: fx.temporary).isEmpty)
        #expect(await fx.cache.cachedTrackIDs() == [14])
    }

    @Test func switchingOnKeepsAPrefetchedTemporaryFilePlayable() async throws {
        let fx = Fixture(cacheOn: false)
        defer { fx.cleanUp() }
        let next = try await fx.cache.download(from: remote, key: key(15))
        fx.setting.isOn = true
        // Not re-downloaded for the switch, and still a temporary file.
        #expect(await fx.cache.cachedFileURL(for: key(15)) == next)
        #expect(await fx.cache.cachedTrackIDs().isEmpty)
    }

    @Test func aDownloadThatFinishesAfterTheSwitchLandsWhereTheSettingNowSays() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("engine-cache-switch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let setting = SongCacheSwitch(true)
        let gate = CacheLifecycleGate()
        let cache = EngineAudioCache(
            directory: root.appendingPathComponent("Audio"), limitBytes: 0,
            temporaryDirectory: root.appendingPathComponent("AudioTemporary"),
            persistent: { setting.isOn },
            fetch: { _ in
                await gate.wait()
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("transfer-\(UUID().uuidString)")
                try Data([7]).write(to: url)
                return (url, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
        let download = Task { try await cache.download(from: remote, key: key(16)) }
        while await cache.downloadConsumerCount(for: key(16)) == 0 { await Task.yield() }
        setting.isOn = false
        await gate.open()
        let file = try await download.value
        #expect(file.deletingLastPathComponent().lastPathComponent == "AudioTemporary")
    }
}

private actor CacheLifecycleGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
#endif

#if os(macOS)
/// The real engine, end to end, with the song cache off: a progressive stream
/// mirrors into a temporary file and commits there, the next track is
/// prefetched over HTTP, and once playback lets go of both nothing is left on
/// disk — in the cache or out of it.
@Suite struct EngineAudioCacheStreamingLifecycleTests {
    @Test func cacheOffStreamAndPrefetchLeaveNothingBehind() async throws {
        let fixture = try Data(contentsOf: Fixtures.streamShortADTS)
        let server = try TestHTTPServer(serving: fixture)
        defer { server.stop() }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("engine-cache-e2e-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Audio", isDirectory: true)
        let temporary = root.appendingPathComponent("AudioTemporary", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let cache = EngineAudioCache(directory: directory, limitBytes: 0,
                                     temporaryDirectory: temporary, persistent: { false })
        let current = EngineAudioCache.Key(trackID: 21, level: "exhigh", source: Upstream.tag, fileExtension: "aac")
        let next = EngineAudioCache.Key(trackID: 22, level: "exhigh", source: Upstream.tag, fileExtension: "aac")

        let engine = PlaybackEngine()
        defer { engine.stopAll() }
        engine.outputVolume = 0
        let completed = Task {
            for await event in engine.events {
                if case .streamDownloadCompleted(.a) = event { return true }
            }
            return false
        }
        let part = cache.partFileURL(for: current)
        cache.setFilesInUse([part])
        engine.startStreaming(from: server.url, formatHint: "aac", writingTo: part, on: .a)
        engine.play(deck: .a, from: 0)
        let timeout = Task { try await Task.sleep(for: .seconds(30)); completed.cancel() }
        defer { timeout.cancel() }
        #expect(await completed.value, "the stream mirror should complete")

        let file = try await cache.commitPartFile(part, for: current)
        let prefetched = try await cache.download(from: server.url, key: next)
        cache.setFilesInUse([file, prefetched])
        #expect(try Data(contentsOf: file) == fixture)
        #expect(LyricsSidecar.write("[00:01.00]words", for: file))
        await cache.purgeTemporaryFiles(olderThan: 0)
        #expect(FileManager.default.fileExists(atPath: prefetched.path))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).isEmpty)

        // Played through, and the session moved on.
        engine.stopAll()
        cache.setFilesInUse([])
        await cache.purgeTemporaryFiles(olderThan: 0)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []).isEmpty)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).isEmpty)
        #expect(await cache.cachedTrackIDs().isEmpty)
    }
}
#endif
