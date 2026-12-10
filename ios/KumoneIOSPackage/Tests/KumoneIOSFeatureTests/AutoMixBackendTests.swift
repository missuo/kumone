#if os(iOS)
import AVFoundation
import Foundation
import Testing
@testable import KumoneCore

// AutoMix on iOS (#222), in two halves.
//
// `AutoMixBackendPipelineTests` drives `AutoMixPlaybackBackend` against a
// scripted engine: the prefetch → arm → midpoint adoption → completion
// bookkeeping, the host calls, the sleep timer and queue edits — everything
// that is the backend's own logic, deterministically and without an audio
// device.
//
// `AutoMixBackendIOSTests` plays two short generated tones end to end through
// the real dual-deck `PlaybackEngine` under an `AVAudioSession` in the
// `.playback` category, and observes the hand-over the way `PlayerService`
// does. It needs a simulator (or device) whose audio output actually renders.
// On a machine whose CoreAudio has stopped running IO cycles, the first touch
// of an `AVAudioEngine` aborts the process from inside AudioToolbox ("RPC
// timeout. Apparently deadlocked") — no probe can skip that gracefully — so
// such a run opts out with `TEST_RUNNER_KUMONE_SKIP_REALTIME_AUDIO_TESTS=1`.
// Network-free either way: the host hands the backend local files.

/// Generated LPCM fixtures, written once per run.
private enum Tones {
    static let dir: URL = {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kumone-automix-ios-tests", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func sine(seconds: Double, hz: Float, name: String) throws -> URL {
        let url = dir.appendingPathComponent("\(name).caf")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let rate = 44_100.0
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk: AVAudioFrameCount = 4096
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
        var frame = 0
        let total = Int(seconds * rate)
        while frame < total {
            let n = min(Int(chunk), total - frame)
            for channel in 0..<2 {
                let data = buffer.floatChannelData![channel]
                for i in 0..<n {
                    data[i] = 0.2 * sinf(2 * .pi * hz * Float(frame + i) / Float(rate))
                }
            }
            buffer.frameLength = AVAudioFrameCount(n)
            try file.write(from: buffer)
            frame += n
        }
        return url
    }

    static func track(id: Int, name: String, seconds: Int) throws -> Track {
        try JSONDecoder().decode(
            Track.self, from: Data("{\"id\":\(id),\"name\":\"\(name)\",\"dt\":\(seconds * 1000)}".utf8))
    }
}

/// Stands in for `PlayerService`: a two-song queue and a record of what the
/// backend reported.
@MainActor
private final class RecordingHost: AutoMixPlaybackHost {
    var next: Track?
    var nextFile: URL?
    var mayHandOver = true
    private(set) var handedOver: [(id: Int, position: TimeInterval)] = []
    private(set) var completed = 0
    private(set) var finished = 0
    private(set) var failures: [String] = []
    private(set) var ticks = 0
    private(set) var discarded: [Int] = []

    func autoMixNextTarget() -> Track? { next }
    func autoMixMayHandOver() -> Bool { mayHandOver }
    func autoMixPrepare(_ track: Track) async -> AutoMixPreparedTrack? {
        guard let nextFile else { return nil }
        return AutoMixPreparedTrack(
            track: track, source: .init(location: .file(nextFile), key: nil, durationHint: nil))
    }
    func autoMixLyrics(for track: Track) async -> String? { nil }
    func autoMixDiscard(_ prepared: AutoMixPreparedTrack) { discarded.append(prepared.track.id) }
    func autoMixDidHandOver(to prepared: AutoMixPreparedTrack,
                            position: TimeInterval, duration: TimeInterval) {
        handedOver.append((prepared.track.id, position))
        // The queue moves on: nothing after the second song.
        next = nil
    }
    func autoMixHandOverDidComplete() { completed += 1 }
    func autoMixCurrentFileDidLand(_ url: URL) {}
    func autoMixCurrentDidFinish() { finished += 1 }
    func autoMixBufferingChanged(_ buffering: Bool) {}
    func autoMixCurrentDidFail(_ error: Error) { failures.append(String(describing: error)) }
    func autoMixTick(position: TimeInterval) { ticks += 1 }
    func autoMixListedAdjacent(_ outgoing: Track, _ incoming: Track) -> Bool { true }
}

/// Whether this run has a real-time audio output at all; without one the
/// engine never renders and the timing assertions below mean nothing. Probed
/// once per process, off the main thread.
private let audioOutputRenders = Task.detached { () -> Bool in
    let engine = AVAudioEngine()
    engine.mainMixerNode.outputVolume = 0
    engine.prepare()
    guard (try? engine.start()) != nil else { return false }
    defer { engine.stop() }
    try? await Task.sleep(for: .milliseconds(300))
    guard let start = engine.outputNode.lastRenderTime, start.isSampleTimeValid else { return false }
    try? await Task.sleep(for: .seconds(1))
    guard let end = engine.outputNode.lastRenderTime, end.isSampleTimeValid else { return false }
    return Double(end.sampleTime - start.sampleTime) / start.sampleRate > 0.5
}

/// Polls (yielding the main actor, which the backend's events need) until
/// `condition` holds or `timeout` passes.
@MainActor
private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}

@Suite("AutoMix backend on iOS (real-time audio)", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["KUMONE_SKIP_REALTIME_AUDIO_TESTS"] != "1",
                "this machine's audio output does not render"))
@MainActor
struct AutoMixBackendIOSTests {

    private func makeBackend(_ host: RecordingHost, transitions: Bool) -> AutoMixPlaybackBackend {
        let backend = AutoMixPlaybackBackend(host: host)
        backend.settingsProvider = {
            .init(transitions: transitions, loudness: false, analysis: false)
        }
        backend.volume = 0
        return backend
    }

    @Test("Gapless: the second song takes over the instant the first one ends")
    func gaplessHandOver() async throws {
        guard await audioOutputRenders.value else { return }
        let host = RecordingHost()
        let a = try Tones.sine(seconds: 6, hz: 440, name: "a6")
        host.nextFile = try Tones.sine(seconds: 6, hz: 660, name: "b6")
        host.next = try Tones.track(id: 2, name: "B", seconds: 6)
        let backend = makeBackend(host, transitions: false)
        defer { backend.suspend() }

        let result = await backend.load(try Tones.track(id: 1, name: "A", seconds: 6),
                                        source: .init(location: .file(a), key: nil, durationHint: 6),
                                        resumeAt: 3)
        #expect(result == .loaded(duration: 6))
        // The next song is prepared and armed without anyone asking.
        #expect(await waitUntil(timeout: 5) { backend.pendingTrack?.id == 2 })
        #expect(backend.armedPlan?.plan.outPoint == nil, "transitions off arms a gapless seam")

        #expect(await waitUntil(timeout: 15) { host.handedOver.count == 1 })
        #expect(host.handedOver.first?.id == 2)
        #expect(host.finished == 0, "a hand-over is not the end of the queue")
        #expect(await waitUntil(timeout: 5) { host.completed == 1 })
        // The incoming deck is the one playing now.
        let early = backend.position ?? -1
        try await Task.sleep(for: .seconds(1))
        let late = backend.position ?? -1
        #expect(late > early + 0.5, "the second song plays on (\(early) → \(late))")
        #expect(host.ticks > 0)
        // And with nothing after it, it ends as the queue does.
        #expect(await waitUntil(timeout: 12) { host.finished == 1 })
    }

    @Test("Transitions on, no analysis yet: the fallback crossfade carries the seam")
    func crossfadeHandOver() async throws {
        guard await audioOutputRenders.value else { return }
        let host = RecordingHost()
        let a = try Tones.sine(seconds: 60, hz: 440, name: "a60")
        host.nextFile = try Tones.sine(seconds: 30, hz: 550, name: "b30")
        host.next = try Tones.track(id: 2, name: "B", seconds: 30)
        let backend = makeBackend(host, transitions: true)
        defer { backend.suspend() }

        let result = await backend.load(try Tones.track(id: 1, name: "A", seconds: 60),
                                        source: .init(location: .file(a), key: nil, durationHint: 60),
                                        resumeAt: 50)
        #expect(result == .loaded(duration: 60))
        #expect(await waitUntil(timeout: 5) { backend.pendingTrack?.id == 2 })
        // `AutoMixPlanning.fallbackPlan`: a 6 s crossfade out of 54 s.
        #expect(backend.armedPlan?.plan.outPoint == 54)

        #expect(await waitUntil(timeout: 15) { host.handedOver.count == 1 })
        // Adopted at the overlap's midpoint, a few seconds into song B.
        let adoptedAt = host.handedOver.first?.position ?? -1
        #expect(adoptedAt > 1 && adoptedAt < 5, "midpoint adoption (B at \(adoptedAt)s)")
        #expect(host.finished == 0)
        #expect(await waitUntil(timeout: 8) { host.completed == 1 })
    }

    @Test("Next during a waiting hand-over brings it forward to now")
    func nextBringsTheSeamForward() async throws {
        guard await audioOutputRenders.value else { return }
        let host = RecordingHost()
        let a = try Tones.sine(seconds: 60, hz: 440, name: "a60")
        host.nextFile = try Tones.sine(seconds: 30, hz: 550, name: "b30")
        host.next = try Tones.track(id: 2, name: "B", seconds: 30)
        let backend = makeBackend(host, transitions: true)
        defer { backend.suspend() }

        _ = await backend.load(try Tones.track(id: 1, name: "A", seconds: 60),
                               source: .init(location: .file(a), key: nil, durationHint: 60),
                               resumeAt: 10)
        #expect(await waitUntil(timeout: 5) { backend.pendingTrack?.id == 2 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(backend.handOverNow())
        #expect(await waitUntil(timeout: 5) { host.handedOver.count == 1 })
        #expect(host.finished == 0)
    }

    @Test("Stop after this track: nothing is armed, and the song ends")
    func sleepTimerHoldsTheSeam() async throws {
        guard await audioOutputRenders.value else { return }
        let host = RecordingHost()
        host.mayHandOver = false
        let a = try Tones.sine(seconds: 6, hz: 440, name: "a6")
        host.nextFile = try Tones.sine(seconds: 6, hz: 660, name: "b6")
        host.next = try Tones.track(id: 2, name: "B", seconds: 6)
        let backend = makeBackend(host, transitions: false)
        defer { backend.suspend() }

        _ = await backend.load(try Tones.track(id: 1, name: "A", seconds: 6),
                               source: .init(location: .file(a), key: nil, durationHint: 6),
                               resumeAt: 4)
        #expect(await waitUntil(timeout: 10) { host.finished == 1 })
        #expect(host.handedOver.isEmpty)
        #expect(backend.armedPlan == nil)
    }

    @Test("An interruption pauses the decks and the resume picks up where it left off")
    func interruptionResume() async throws {
        guard await audioOutputRenders.value else { return }
        let host = RecordingHost()
        let a = try Tones.sine(seconds: 60, hz: 440, name: "a60")
        let backend = makeBackend(host, transitions: true)
        defer { backend.suspend() }

        _ = await backend.load(try Tones.track(id: 1, name: "A", seconds: 60),
                               source: .init(location: .file(a), key: nil, durationHint: 60),
                               resumeAt: 20)
        #expect(await waitUntil(timeout: 5) { (backend.position ?? 0) > 20.5 })
        backend.interruptionBegan()
        try await Task.sleep(for: .milliseconds(600))
        let held = backend.position ?? -1
        try await Task.sleep(for: .milliseconds(600))
        #expect(abs((backend.position ?? -1) - held) < 0.05, "paused through the interruption")
        backend.resume(from: held)
        #expect(await waitUntil(timeout: 5) { (backend.position ?? 0) > held + 0.5 })
        #expect(abs(held - 21) < 1.5, "resumed near where it stopped (\(held))")
    }

    @Test("The sound effect rides the engine's master path")
    func equalizerIsAccepted() async throws {
        guard await audioOutputRenders.value else { return }
        let host = RecordingHost()
        let a = try Tones.sine(seconds: 6, hz: 440, name: "a6")
        let backend = makeBackend(host, transitions: false)
        defer { backend.suspend() }
        backend.setEqualizer(SoundEffectParameters(preset: .rock, custom: .flat))
        let result = await backend.load(try Tones.track(id: 1, name: "A", seconds: 6),
                                        source: .init(location: .file(a), key: nil, durationHint: 6))
        #expect(result == .loaded(duration: 6))
        #expect(await waitUntil(timeout: 5) { (backend.position ?? 0) > 1 })
        backend.setEqualizer(SoundEffectParameters(preset: .original, custom: .flat))
        #expect(await waitUntil(timeout: 5) { (backend.position ?? 0) > 1.5 })
    }
}
// MARK: - The pipeline, against a scripted engine

/// Stands in for `PlaybackEngine`: records what the backend asks of it and
/// emits the events a test scripts.
private final class ScriptedEngine: AutoMixDeckEngine, @unchecked Sendable {
    let events: AsyncStream<PlaybackEngineEvent>
    private let continuation: AsyncStream<PlaybackEngineEvent>.Continuation
    var outputVolume: Float = 1
    var handOverStarted = false
    var durations: [URL: TimeInterval] = [:]
    var positions: [Deck: TimeInterval] = [.a: 0, .b: 0]
    private(set) var loaded: [Deck: URL] = [:]
    private(set) var played: [(Deck, TimeInterval)] = []
    private(set) var scheduled: [(plan: PlannedTransition, from: Deck, to: Deck)] = []
    private(set) var replaced: [PlannedTransition] = []
    private(set) var cancelled = 0
    private(set) var discarded: [Deck] = []
    private(set) var broughtForward = 0
    private(set) var equalizer: SoundEffectParameters?

    init() {
        var continuation: AsyncStream<PlaybackEngineEvent>.Continuation!
        events = AsyncStream { continuation = $0 }
        self.continuation = continuation
    }

    func emit(_ event: PlaybackEngineEvent) { continuation.yield(event) }

    func setVerboseTrace(_ on: Bool) {}
    func setMasterLimiter(_ enabled: Bool) {}
    func setHeadLatencyPin(_ milliseconds: Double?) {}
    func setOutputSampleSink(_ block: (@Sendable (AVAudioPCMBuffer) -> Void)?) {}
    func loadFile(at url: URL, on deck: Deck, trimDB: Double, peakDBFS: Double?) throws -> TimeInterval {
        loaded[deck] = url
        return durations[url] ?? 200
    }
    func startStreaming(from remote: URL, formatHint: String?, writingTo partURL: URL,
                        on deck: Deck, trimDB: Double) {
        loaded[deck] = remote
    }
    func play(deck: Deck, from seconds: TimeInterval) {
        played.append((deck, seconds))
        positions[deck] = seconds
    }
    func pause() {}
    func resume() {}
    func seek(deck: Deck, to seconds: TimeInterval) { positions[deck] = seconds }
    func position(of deck: Deck) -> TimeInterval { positions[deck] ?? 0 }
    func duration(of deck: Deck) -> TimeInterval? { loaded[deck].map { durations[$0] ?? 200 } }
    func stopAll() { loaded.removeAll() }
    func suspendForExternalPlayer() {}
    func scheduleTransition(_ planned: PlannedTransition, from: Deck, to: Deck) {
        scheduled.append((planned, from, to))
    }
    func cancelScheduledTransition() { cancelled += 1 }
    func discardPreparedDeck(_ deck: Deck) -> Bool {
        guard !handOverStarted else { return false }
        discarded.append(deck)
        return true
    }
    func replaceTransitionPlan(_ planned: PlannedTransition) { replaced.append(planned) }
    func startHandOverNow(fade: TimeInterval) -> Bool {
        broughtForward += 1
        handOverStarted = true
        return true
    }
    func setUserEqualizer(_ parameters: SoundEffectParameters) { equalizer = parameters }
}

@Suite("AutoMix backend pipeline (scripted engine)", .serialized)
@MainActor
struct AutoMixBackendPipelineTests {
    private let a = URL(fileURLWithPath: "/automix/a.caf")
    private let b = URL(fileURLWithPath: "/automix/b.caf")
    private let c = URL(fileURLWithPath: "/automix/c.caf")

    /// A host whose prepared file is chosen per track.
    @MainActor
    private final class Host: AutoMixPlaybackHost {
        var next: Track?
        var files: [Int: URL] = [:]
        var mayHandOver = true
        private(set) var prepared: [Int] = []
        private(set) var discarded: [Int] = []
        private(set) var handedOver: [Int] = []
        private(set) var completed = 0
        private(set) var finished = 0
        private(set) var failures = 0
        private(set) var buffering: [Bool] = []

        func autoMixNextTarget() -> Track? { next }
        func autoMixMayHandOver() -> Bool { mayHandOver }
        func autoMixPrepare(_ track: Track) async -> AutoMixPreparedTrack? {
            prepared.append(track.id)
            guard let file = files[track.id] else { return nil }
            return AutoMixPreparedTrack(track: track,
                                        source: .init(location: .file(file), key: nil, durationHint: nil),
                                        cacheLease: UUID())
        }
        func autoMixLyrics(for track: Track) async -> String? { nil }
        func autoMixDiscard(_ prepared: AutoMixPreparedTrack) { discarded.append(prepared.track.id) }
        func autoMixDidHandOver(to prepared: AutoMixPreparedTrack,
                                position: TimeInterval, duration: TimeInterval) {
            handedOver.append(prepared.track.id)
            next = nil
        }
        func autoMixHandOverDidComplete() { completed += 1 }
        private(set) var landed: [URL] = []
        func autoMixCurrentFileDidLand(_ url: URL) { landed.append(url) }
        func autoMixCurrentDidFinish() { finished += 1 }
        func autoMixBufferingChanged(_ buffering: Bool) { self.buffering.append(buffering) }
        func autoMixCurrentDidFail(_ error: Error) { failures += 1 }
        func autoMixTick(position: TimeInterval) {}
        func autoMixListedAdjacent(_ outgoing: Track, _ incoming: Track) -> Bool { true }
    }

    private func make(transitions: Bool = false) throws
        -> (AutoMixPlaybackBackend, ScriptedEngine, Host) {
        let engine = ScriptedEngine()
        engine.durations = [a: 200, b: 180, c: 160]
        let host = Host()
        host.files = [2: b, 3: c]
        let backend = AutoMixPlaybackBackend(host: host, makeEngine: { engine })
        backend.settingsProvider = { .init(transitions: transitions, loudness: false, analysis: false) }
        return (backend, engine, host)
    }

    private func loadA(_ backend: AutoMixPlaybackBackend, resumeAt: TimeInterval = 0) async throws
        -> AutoMixPlaybackBackend.LoadResult {
        await backend.load(try Tones.track(id: 1, name: "A", seconds: 200),
                           source: .init(location: .file(a), key: nil, durationHint: 200),
                           resumeAt: resumeAt)
    }

    @Test("Load, prepare the next song, arm it, adopt it at the midpoint, re-prepare after")
    func fullHandOverCycle() async throws {
        let (backend, engine, host) = try make()
        defer { backend.stop() }
        host.next = try Tones.track(id: 2, name: "B", seconds: 180)
        #expect(try await loadA(backend, resumeAt: 12) == .loaded(duration: 200))
        #expect(engine.loaded[.a] == a)
        #expect(engine.played.first?.0 == .a && engine.played.first?.1 == 12)
        #expect(await waitUntil(timeout: 2) { engine.scheduled.count == 1 })
        #expect(engine.loaded[.b] == b, "the next song waits on the idle deck")
        #expect(engine.scheduled.first?.from == .a && engine.scheduled.first?.to == .b)
        #expect(engine.scheduled.first?.plan.plan.outPoint == nil, "transitions off: gapless")
        #expect(backend.pendingTrack?.id == 2)

        engine.positions[.b] = 3
        engine.emit(.transitionMidpoint(from: .a, to: .b,
                                        via: TransitionOutcome(path: .gapless, plan: .gapless)))
        #expect(await waitUntil(timeout: 2) { host.handedOver == [2] })
        #expect(host.landed == [b], "the adopted file is offered for embedded lyrics")
        #expect(backend.activeDeck == .b)
        #expect(backend.position == 3)
        #expect(backend.pendingTrack == nil)
        #expect(backend.armedPlan != nil, "held until the outgoing deck stops")
        // A queue edit mid-overlap must not prepare onto the sounding deck.
        host.next = try Tones.track(id: 3, name: "C", seconds: 160)
        backend.schedulePrefetch()
        try await Task.sleep(for: .milliseconds(100))
        #expect(!host.prepared.contains(3))

        engine.emit(.transitionCompleted(from: .a, to: .b))
        #expect(await waitUntil(timeout: 2) { host.completed == 1 })
        #expect(await waitUntil(timeout: 2) { engine.scheduled.count == 2 })
        #expect(engine.scheduled.last?.from == .b && engine.scheduled.last?.to == .a)
        #expect(engine.loaded[.a] == c)
        #expect(host.discarded.isEmpty, "nothing prepared was thrown away")
    }

    @Test("Transitions on without analyses: a fallback crossfade six seconds from the end")
    func fallbackCrossfadeIsPlanned() async throws {
        let (backend, engine, host) = try make(transitions: true)
        defer { backend.stop() }
        host.next = try Tones.track(id: 2, name: "B", seconds: 180)
        _ = try await loadA(backend)
        #expect(await waitUntil(timeout: 2) { engine.scheduled.count == 1 })
        guard case .crossfade(let fade, let outPoint, _)? = engine.scheduled.first?.plan.plan else {
            Issue.record("expected a crossfade, got \(String(describing: engine.scheduled.first?.plan.plan))")
            return
        }
        #expect(fade == 6)
        #expect(outPoint == 194)
    }

    @Test("A changed next song replaces the prepared one and gives its lease back")
    func queueEditReplacesThePreparedSong() async throws {
        let (backend, engine, host) = try make()
        defer { backend.stop() }
        host.next = try Tones.track(id: 2, name: "B", seconds: 180)
        _ = try await loadA(backend)
        #expect(await waitUntil(timeout: 2) { backend.pendingTrack?.id == 2 })
        host.next = try Tones.track(id: 3, name: "C", seconds: 160)
        backend.schedulePrefetch()
        #expect(await waitUntil(timeout: 2) { backend.pendingTrack?.id == 3 })
        #expect(engine.discarded == [.b])
        #expect(host.discarded == [2])
        #expect(engine.loaded[.b] == c)
        // Unchanged target: idempotent.
        backend.schedulePrefetch()
        try await Task.sleep(for: .milliseconds(100))
        #expect(host.prepared == [2, 3])
    }

    @Test("Stop after this track holds the seam; cancelling it arms again")
    func sleepTimerPermission() async throws {
        let (backend, engine, host) = try make()
        defer { backend.stop() }
        host.mayHandOver = false
        host.next = try Tones.track(id: 2, name: "B", seconds: 180)
        _ = try await loadA(backend)
        #expect(await waitUntil(timeout: 2) { host.prepared == [2] })
        try await Task.sleep(for: .milliseconds(100))
        #expect(engine.scheduled.isEmpty)
        host.mayHandOver = true
        backend.handOverPermissionDidChange()
        #expect(engine.scheduled.count == 1)
        host.mayHandOver = false
        backend.handOverPermissionDidChange()
        #expect(backend.pendingTrack == nil)
        #expect(engine.discarded == [.b])
        // The deck drains on its own: the host is told the song ended.
        engine.emit(.deckFinished(.a))
        #expect(await waitUntil(timeout: 2) { host.finished == 1 })
    }

    @Test("Next brings a waiting crossfade forward, but not a gapless seam")
    func nextDuringAPreparedHandOver() async throws {
        let (fadeBackend, fadeEngine, fadeHost) = try make(transitions: true)
        defer { fadeBackend.stop() }
        fadeHost.next = try Tones.track(id: 2, name: "B", seconds: 180)
        _ = try await loadA(fadeBackend)
        #expect(await waitUntil(timeout: 2) { fadeEngine.scheduled.count == 1 })
        #expect(fadeBackend.handOverNow())
        #expect(fadeEngine.broughtForward == 1)
        // Already sounding: next lands on it rather than skipping past it.
        #expect(fadeBackend.handOverNow())
        #expect(fadeEngine.broughtForward == 1)

        let (gapBackend, gapEngine, gapHost) = try make(transitions: false)
        defer { gapBackend.stop() }
        gapHost.next = try Tones.track(id: 2, name: "B", seconds: 180)
        _ = try await loadA(gapBackend)
        #expect(await waitUntil(timeout: 2) { gapEngine.scheduled.count == 1 })
        #expect(!gapBackend.handOverNow())
    }

    @Test("A seek re-arms; a stop hands every hold back; a dead stream is reported")
    func seekStopAndFailure() async throws {
        let (backend, engine, host) = try make()
        host.next = try Tones.track(id: 2, name: "B", seconds: 180)
        _ = try await loadA(backend)
        #expect(await waitUntil(timeout: 2) { engine.scheduled.count == 1 })
        backend.seek(to: 100)
        #expect(engine.cancelled == 1)
        #expect(engine.scheduled.count == 2, "re-armed from the prepared file")
        #expect(engine.positions[.a] == 100)

        engine.emit(.streamFailed(.a, URLError(.networkConnectionLost)))
        #expect(await waitUntil(timeout: 2) { host.failures == 1 })
        engine.emit(.streamStalled(.a))
        #expect(await waitUntil(timeout: 2) { host.buffering.last == true })

        backend.stop()
        #expect(host.discarded == [2])
        #expect(!backend.isLoaded)
        // A stale event from the stopped deck is ignored.
        engine.emit(.deckFinished(.a))
        try await Task.sleep(for: .milliseconds(100))
        #expect(host.finished == 0)
    }

    @Test("The sound effect reaches the engine, and survives an engine rebuild")
    func equalizerAndRebuild() async throws {
        var engines: [ScriptedEngine] = []
        let backend = AutoMixPlaybackBackend(host: nil, makeEngine: {
            let engine = ScriptedEngine()
            engines.append(engine)
            return engine
        })
        let rock = SoundEffectParameters(preset: .rock, custom: .flat)
        backend.setEqualizer(rock)
        #expect(engines.last?.equalizer == rock)
        backend.rebuildEngine()
        #expect(engines.count == 2)
        #expect(engines.last?.equalizer == rock)
    }
}
#endif
