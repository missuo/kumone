import AVFoundation
import Foundation
import OSLog

/// What one deck plays, as the player resolved it.
struct AutoMixTrackSource: Sendable {
    enum Location: Sendable, Equatable {
        /// A complete file on disk: a download, the song cache, the engine cache.
        case file(URL)
        /// A remote URL. As the current track it is played progressively and
        /// mirrored into `EngineAudioCache`; as the next track it is downloaded
        /// whole first, because a hand-over needs every byte before it starts.
        case stream(URL)
    }

    var location: Location
    /// Engine-cache identity, which is also the analysis identity. Nil for a
    /// trial fragment: never cached, so never analyzed or handed over to.
    var key: EngineAudioCache.Key?
    /// The length the service reported, for the scrubber until the deck knows.
    var durationHint: TimeInterval?
}

/// A track resolved for the idle deck: the source plus whatever the player
/// holds to keep its file on disk, which the backend hands back — through
/// `autoMixDidHandOver` when the track plays, `autoMixDiscard` when it never
/// will.
struct AutoMixPreparedTrack {
    let track: Track
    var source: AutoMixTrackSource
    /// The quality the file was served at (`servedQuality`).
    var level: String?
    /// The third-party source's display name, when it came from one.
    var unblockSource: String?
    /// A song-cache (`AudioCache`) lease on the file.
    var cacheLease: UUID?
    /// A download (`OfflineStore`) lease on the file.
    var offlineLease: OfflinePlaybackLease?
}

/// The player the backend works for: it owns the queue, the track state and
/// everything the listener sees; the backend owns the two decks.
@MainActor
protocol AutoMixPlaybackHost: AnyObject {
    /// The track playback would advance to on its own, or nil when the end of
    /// this one must stay a manual decision (repeat-one, a trial fragment, the
    /// end of the queue).
    func autoMixNextTarget() -> Track?
    /// Whether a hand-over may carry playback past the end of this track — no
    /// when the sleep timer is waiting for it to end.
    func autoMixMayHandOver() -> Bool
    /// Resolve `track` for the idle deck. A `.stream` source is downloaded by
    /// the backend into `EngineAudioCache`; nil means it cannot be prepared.
    func autoMixPrepare(_ track: Track) async -> AutoMixPreparedTrack?
    /// The timed lyrics (raw LRC) of `track`, if they can be had, for the
    /// planner's line-end snapping. Nil is fine: the seam plans without them.
    func autoMixLyrics(for track: Track) async -> String?
    /// A prepared track that will never play: give back what it holds.
    func autoMixDiscard(_ prepared: AutoMixPreparedTrack)
    /// The engine crossed a hand-over's midpoint: `prepared` is the audible
    /// track from now on, `position`/`duration` read off its deck.
    func autoMixDidHandOver(to prepared: AutoMixPreparedTrack,
                            position: TimeInterval, duration: TimeInterval)
    /// The outgoing deck of the last hand-over has stopped.
    func autoMixHandOverDidComplete()
    /// The current track's complete file is on disk now — a stream's mirror
    /// committed, or a hand-over adopted a prepared file.
    func autoMixCurrentFileDidLand(_ url: URL)
    /// The current track played out with no hand-over.
    func autoMixCurrentDidFinish()
    /// The current track's stream is waiting for bytes (true) or flowing again.
    func autoMixBufferingChanged(_ buffering: Bool)
    /// The current track's stream failed mid-play.
    func autoMixCurrentDidFail(_ error: Error)
    /// The playback clock, a few times a second while a track is loaded.
    func autoMixTick(position: TimeInterval)
    /// Whether `incoming` directly follows `outgoing` in the queue as listed
    /// (one of the planner's intent-layer facts).
    func autoMixListedAdjacent(_ outgoing: Track, _ incoming: Track) -> Bool
}

/// The slice of `PlaybackEngine` the backend drives — a seam so the
/// pipeline's bookkeeping (prefetch, arming, adoption, the host calls) can be
/// tested without an audio device.
protocol AutoMixDeckEngine: AnyObject {
    var events: AsyncStream<PlaybackEngineEvent> { get }
    var outputVolume: Float { get set }
    var handOverStarted: Bool { get }
    func setVerboseTrace(_ on: Bool)
    func setMasterLimiter(_ enabled: Bool)
    func setHeadLatencyPin(_ milliseconds: Double?)
    func setOutputSampleSink(_ block: (@Sendable (AVAudioPCMBuffer) -> Void)?)
    func loadFile(at url: URL, on deck: Deck, trimDB: Double, peakDBFS: Double?) throws -> TimeInterval
    func startStreaming(from remote: URL, formatHint: String?, writingTo partURL: URL,
                        on deck: Deck, trimDB: Double)
    func play(deck: Deck, from seconds: TimeInterval)
    func pause()
    func resume()
    func seek(deck: Deck, to seconds: TimeInterval)
    func position(of deck: Deck) -> TimeInterval
    func duration(of deck: Deck) -> TimeInterval?
    func stopAll()
    func suspendForExternalPlayer()
    func scheduleTransition(_ planned: PlannedTransition, from: Deck, to: Deck)
    func cancelScheduledTransition()
    @discardableResult func discardPreparedDeck(_ deck: Deck) -> Bool
    func replaceTransitionPlan(_ planned: PlannedTransition)
    @discardableResult func startHandOverNow(fade: TimeInterval) -> Bool
    #if os(iOS)
    func setUserEqualizer(_ parameters: SoundEffectParameters)
    #endif
}

extension PlaybackEngine: AutoMixDeckEngine {}

/// The AutoMix player half of #222: drives the dual-deck `PlaybackEngine` the
/// way macOS's `PlayerService` does — gapless and planned hand-overs between
/// queue tracks, analysis, loudness compensation — for a host player that
/// keeps everything else (queue, lyrics, scrobbling, Now Playing).
///
/// iOS's `PlayerService` switches to it while AutoMix is on and back to its
/// `AVPlayer` when AutoMix is off. The seam rules are `AutoMixPlanning`'s, the
/// same ones macOS plans with. What it deliberately does not carry from macOS:
/// stems (MLX is macOS-only), the score pre-render (scores ship disabled), the
/// AutoMix queue order and the debug panel.
///
/// Pipeline, per track: the current track is loaded (file, or a progressive
/// stream mirrored into `EngineAudioCache`); as soon as it plays the next
/// track is resolved by the host, downloaded whole, analyzed and loaded on the
/// idle deck with a planned hand-over armed. The engine crosses the seam on its
/// own and reports the midpoint, where the host adopts the next track.
@MainActor
final class AutoMixPlaybackBackend {
    /// The settings the backend reads, injectable for tests.
    struct Settings: Equatable {
        /// Seams may be crossfaded / beat-matched (else gapless).
        var transitions: Bool
        /// Each track is trimmed to the house loudness.
        var loudness: Bool
        /// Whether any consumer wants analyses at all.
        var analysis: Bool

        @MainActor static var current: Settings {
            let settings = SettingsManager.shared
            let master = settings.automixEnabled
            return Settings(
                transitions: master && settings.automixTransitionsEnabled,
                loudness: master && settings.loudnessCompensationEnabled,
                // The order is not offered on iOS, so it is not a consumer here.
                analysis: AutoMixPlanning.analysisWanted(
                    master: master, transitions: settings.automixTransitionsEnabled,
                    order: false, loudness: settings.loudnessCompensationEnabled))
        }
    }

    /// The result of loading the current track.
    enum LoadResult: Equatable {
        /// The deck carries the track; the duration is known once it does.
        case loaded(duration: TimeInterval?)
        /// Another load or a stop came first.
        case superseded
        /// The source could not be played.
        case failed(String)
    }

    private struct PreparedNext {
        var prepared: AutoMixPreparedTrack
        let localURL: URL
        var analysis: TrackAnalysis?
        var lyricTiming: TransitionPlanner.PlanContext.LyricTiming?
    }

    private static let log = Logger(subsystem: "sb.moe.kumone", category: "automix")

    weak var host: AutoMixPlaybackHost?
    var settingsProvider: () -> Settings = { Settings.current }
    /// How long before the out point a hand-over is armed without the
    /// incoming analysis, rather than not at all (`tick`).
    var unanalyzedArmLead: TimeInterval = 40

    private(set) var engine: AutoMixDeckEngine
    private let makeEngine: () -> AutoMixDeckEngine
    private var eventsTask: Task<Void, Never>?
    private var timer: Timer?

    private(set) var activeDeck: Deck = .a
    /// The active deck carries a source.
    private(set) var isLoaded = false
    /// That source is a complete file (a stream's mirror does not count until
    /// the deck reloads it), so repeat-one can restart in place.
    private(set) var hasLocalFile = false
    /// Paused by us; resume continues rather than re-issuing play.
    private var isPaused = false
    /// Whether the listener wants sound. A pause that lands while a load is
    /// still resolving or downloading has no deck to pause yet; the load reads
    /// this at the moment it would start the deck.
    private var playWanted = true
    /// The system stopped the engine under us (an audio-session interruption).
    /// What the decks had scheduled is not trusted after that: the next resume
    /// re-cues a file deck at the position first.
    private var needsRecue = false
    private var currentTrack: Track?
    private var currentKey: EngineAudioCache.Key?
    private var currentDurationHint: TimeInterval?
    /// The current track's complete file once there is one (a stream's commit
    /// counts) — the outgoing side's analysis reads it.
    private(set) var currentLocalURL: URL? { didSet { publishFilesInUse() } }
    /// The `.part` mirror the current stream is writing, wherever the song
    /// cache setting put it when the stream began (#241).
    private var streamingPartURL: URL? { didSet { publishFilesInUse() } }
    private(set) var currentAnalysis: TrackAnalysis?
    private var currentLyricTiming: TransitionPlanner.PlanContext.LyricTiming?
    private var loadGeneration = 0
    private var currentAnalysisTask: Task<Void, Never>?

    private var prefetchTask: (trackID: Int, work: Task<Void, Never>)?
    private var prefetched: PreparedNext? { didSet { publishFilesInUse() } }
    /// The plan the engine holds. Stays set through the overlap until
    /// `.transitionCompleted`, so nothing re-arms the deck still sounding.
    private(set) var armedPlan: PlannedTransition?
    /// The track waiting on the idle deck; cleared at the midpoint.
    private(set) var pendingTrack: Track?
    private var deckFiles: [Deck: URL] = [:] { didSet { publishFilesInUse() } }

    private let analysisGate = AnalysisGate()

    var volume: Float = 1 {
        didSet { engine.outputVolume = volume }
    }

    init(host: AutoMixPlaybackHost? = nil,
         makeEngine: @escaping () -> AutoMixDeckEngine = { PlaybackEngine() }) {
        self.host = host
        self.makeEngine = makeEngine
        engine = makeEngine()
        configure(engine)
    }

    // MARK: - Engine lifecycle

    private func configure(_ engine: AutoMixDeckEngine) {
        engine.outputVolume = volume
        let overrides = AutoMixDebugModel.shared.overrides
        engine.setVerboseTrace(overrides.verboseEngineTrace)
        engine.setMasterLimiter(overrides.enableMasterLimiter)
        engine.setHeadLatencyPin(overrides.headLatencyCompensationMS)
        let spectrum = AudioSpectrum.shared
        engine.setOutputSampleSink { buffer in
            spectrum.ingest(buffer)
        }
        eventsTask?.cancel()
        let events = engine.events
        eventsTask = Task { [weak self, weak engine] in
            for await event in events {
                guard let self, let engine, self.engine === engine else { return }
                self.handle(event)
            }
        }
    }

    /// Replace the engine wholesale — after `AVAudioSession`'s media services
    /// were reset, when every audio object the process held is dead. Whatever
    /// was loaded is gone; the host restarts its track.
    func rebuildEngine() {
        stop()
        engine.suspendForExternalPlayer()
        let fresh = makeEngine()
        engine = fresh
        configure(fresh)
        #if os(iOS)
        if let parameters = lastEqualizer { fresh.setUserEqualizer(parameters) }
        #endif
    }

    /// Stop everything and let the output go, for the `AVPlayer` path.
    func suspend() {
        stop()
        engine.suspendForExternalPlayer()
    }

    #if os(iOS)
    private var lastEqualizer: SoundEffectParameters?

    /// The listener's 音效, applied on the engine's master path.
    func setEqualizer(_ parameters: SoundEffectParameters) {
        lastEqualizer = parameters
        engine.setUserEqualizer(parameters)
    }
    #endif

    // MARK: - The current track

    /// Load `source` as the current track and, when `play`, start it at
    /// `resumeAt`. Replaces whatever was loaded.
    func load(_ track: Track, source: AutoMixTrackSource, resumeAt: TimeInterval = 0,
              play: Bool = true) async -> LoadResult {
        stop()
        loadGeneration += 1
        let generation = loadGeneration
        playWanted = play
        currentTrack = track
        currentKey = source.key
        currentDurationHint = source.durationHint
        startTimer()

        switch source.location {
        case .file(let url):
            return await loadFile(url, generation: generation, resumeAt: resumeAt)
        case .stream(let remote):
            if let key = source.key {
                // The engine cache: an earlier prefetch, or a transfer still
                // running for this very key (the next track skipped to).
                var local = await EngineAudioCache.shared.cachedFileURL(for: key)
                guard generation == loadGeneration else { return .superseded }
                if local == nil, await EngineAudioCache.shared.downloadConsumerCount(for: key) > 0 {
                    host?.autoMixBufferingChanged(true)
                    local = try? await EngineAudioCache.shared.waitForDownload(for: key)
                    guard generation == loadGeneration else { return .superseded }
                    host?.autoMixBufferingChanged(false)
                }
                if local == nil, resumeAt > 0 {
                    // A progressive stream cannot seek before its bytes have
                    // arrived; a resume point needs the whole file first.
                    host?.autoMixBufferingChanged(true)
                    do {
                        local = try await EngineAudioCache.shared.download(from: remote, key: key)
                    } catch {
                        guard generation == loadGeneration else { return .superseded }
                        host?.autoMixBufferingChanged(false)
                        return .failed(error.localizedDescription)
                    }
                    guard generation == loadGeneration else { return .superseded }
                    host?.autoMixBufferingChanged(false)
                }
                if let local {
                    return await loadFile(local, generation: generation, resumeAt: resumeAt)
                }
            }
            // A trial fragment is never cache: its mirror is a temporary file.
            let partURL = source.key.map { EngineAudioCache.shared.partFileURL(for: $0) }
                ?? EngineAudioCache.shared.trialPartFileURL(trackID: track.id)
            streamingPartURL = partURL
            // Buffering until the first decoded chunk lands (`streamResumed`).
            host?.autoMixBufferingChanged(true)
            engine.startStreaming(from: remote, formatHint: source.key?.fileExtension
                                    ?? (remote.pathExtension.isEmpty ? "mp3" : remote.pathExtension),
                                  writingTo: partURL, on: activeDeck, trimDB: 0)
            isLoaded = true
            hasLocalFile = false
            isPaused = false
            if playWanted { engine.play(deck: activeDeck, from: 0) }
            AudioSpectrum.shared.markTapped()
            schedulePrefetch()
            EngineAudioCache.shared.scheduleTemporaryPurge()
            return .loaded(duration: source.durationHint)
        }
    }

    private func loadFile(_ url: URL, generation: Int, resumeAt: TimeInterval) async -> LoadResult {
        let settings = settingsProvider()
        // A sidecar from an earlier listen opens the deck at its compensated
        // level right away. On a miss the trim stays 0 for this play: the
        // analysis computed below would be an audible jump mid-song.
        let cached: TrackAnalysis?
        if settings.analysis, let key = currentKey {
            cached = await AnalysisStore.shared.loadAnalysis(for: key)
        } else {
            cached = nil
        }
        guard generation == loadGeneration else { return .superseded }
        let duration: TimeInterval
        do {
            duration = try engine.loadFile(at: url, on: activeDeck,
                                           trimDB: trimDB(for: cached, settings: settings),
                                           peakDBFS: cached?.peakDBFS)
        } catch {
            Self.log.error("AutoMix deck would not load \(url.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
            return .failed(error.localizedDescription)
        }
        isLoaded = true
        hasLocalFile = true
        // A file never waits for bytes (and an earlier, superseded load may
        // have said it was).
        host?.autoMixBufferingChanged(false)
        deckFiles[activeDeck] = url
        currentLocalURL = url
        currentAnalysis = cached
        // Loaded without `play`, the deck stays silent and the next
        // `resume(from:)` starts it at the host's position.
        isPaused = false
        if playWanted {
            let start = duration > 0.5 ? min(max(0, resumeAt), duration - 0.5) : 0
            engine.play(deck: activeDeck, from: start)
        }
        AudioSpectrum.shared.markTapped()
        ensureCurrentAnalysis()
        schedulePrefetch()
        EngineAudioCache.shared.scheduleTemporaryPurge()
        return .loaded(duration: duration)
    }

    /// Unload both decks and forget the current and the next track. The
    /// engine keeps running (cheap); `suspend()` lets it go.
    func stop() {
        loadGeneration += 1
        currentAnalysisTask?.cancel()
        currentAnalysisTask = nil
        cancelPrefetch()
        disarm()
        engine.stopAll()
        isLoaded = false
        hasLocalFile = false
        isPaused = false
        needsRecue = false
        currentTrack = nil
        currentKey = nil
        currentDurationHint = nil
        currentLocalURL = nil
        streamingPartURL = nil
        currentAnalysis = nil
        currentLyricTiming = nil
        deckFiles.removeAll()
        stopTimer()
        // With the song cache off, what the decks held is garbage now.
        EngineAudioCache.shared.scheduleTemporaryPurge()
    }

    /// The current track's raw LRC, once the host has it — the outgoing
    /// side's line ends for out-point snapping.
    func setCurrentLyrics(_ lrc: String?) {
        let timing = Self.lyricTiming(fromLRC: lrc)
        guard timing != currentLyricTiming else { return }
        currentLyricTiming = timing
        replanArmedTransition()
    }

    // MARK: - Transport

    var position: TimeInterval? {
        guard isLoaded else { return nil }
        let t = engine.position(of: activeDeck)
        return t.isFinite ? t : nil
    }

    var duration: TimeInterval? {
        guard isLoaded else { return nil }
        return engine.duration(of: activeDeck) ?? currentDurationHint
    }

    func pause() {
        playWanted = false
        guard isLoaded else { return }
        engine.pause()
        isPaused = true
    }

    /// An audio-session interruption began: the system has already stopped
    /// the engine. Pause with it, and re-cue on the way back.
    func interruptionBegan() {
        guard isLoaded else { return }
        pause()
        needsRecue = true
    }

    /// Continue the current track: where the pause left it, or — when the
    /// deck drained or was cued without playing — from `position`.
    func resume(from position: TimeInterval) {
        playWanted = true
        guard isLoaded else { return }
        if needsRecue {
            needsRecue = false
            // A stream re-cues itself from its transfer; seeking one would
            // restart the download and abandon the cache mirror.
            if hasLocalFile { seek(to: position) }
        }
        if isPaused {
            engine.resume()
        } else {
            let end = duration.map { max(0, $0 - 0.1) } ?? position
            engine.play(deck: activeDeck, from: min(position, end))
        }
        isPaused = false
    }

    /// An armed hand-over is anchored to the old timeline: cancel it, seek,
    /// and re-arm from the prepared file. The engine degrades a plan whose out
    /// point the seek jumped past instead of firing it on the spot.
    func seek(to seconds: TimeInterval) {
        guard isLoaded else { return }
        // Past the midpoint the cancel completes the hand-over at once (and
        // reports `.transitionCompleted`); before it, the idle deck keeps its
        // file and is re-armed below.
        let wasArmed = armedPlan != nil
        if wasArmed { disarm() }
        engine.seek(deck: activeDeck, to: seconds)
        if wasArmed { armIfReady() }
    }

    /// Repeat-one: start the current file over in place. False for a stream,
    /// which cannot restart; the host re-resolves it.
    func restartCurrent() -> Bool {
        guard isLoaded, hasLocalFile else { return false }
        engine.play(deck: activeDeck, from: 0)
        playWanted = true
        isPaused = false
        return true
    }

    /// "Next" while a hand-over is prepared: land on the incoming track
    /// through the hand-over. True when that is what happens — the seam is
    /// already sounding, or a waiting one was brought forward to now — and
    /// the host must not also advance.
    func handOverNow() -> Bool {
        guard armedPlan != nil, pendingTrack != nil else { return false }
        if engine.handOverStarted { return true }
        // A gapless plan has no overlap to bring forward.
        guard armedPlan?.plan.outPoint != nil else { return false }
        return engine.startHandOverNow(fade: 1.2)
    }

    // MARK: - Settings and queue changes

    /// Re-evaluate what is prepared next: the queue, repeat mode or a
    /// setting changed. Idempotent — an unchanged target keeps its deck.
    func schedulePrefetch() {
        guard isLoaded else { return }
        // Mid-hand-over: the incoming track has been adopted but the outgoing
        // deck is still sounding. `.transitionCompleted` comes back here.
        if armedPlan != nil, pendingTrack == nil { return }
        let target = host?.autoMixNextTarget()
        if let armed = pendingTrack {
            if armed.id == target?.id { return }
            // An audible hand-over finishes with the track it was armed for.
            guard engine.discardPreparedDeck(activeDeck.other) else { return }
            disarm()
            deckFiles[activeDeck.other] = nil
        }
        if let next = prefetched, next.prepared.track.id == target?.id {
            armIfReady()
            return
        }
        if let task = prefetchTask, task.trackID == target?.id { return }
        cancelPrefetch()
        guard let target else { return }
        // The next track IS the one still streaming into the cache (a
        // one-song repeat-all); a parallel download would race the mirror.
        // `streamDownloadCompleted` comes back here.
        if target.id == currentTrack?.id, !hasLocalFile, currentLocalURL == nil { return }

        let generation = loadGeneration
        let task = Task { [weak self] in
            guard let self else { return }
            await self.prepare(target, generation: generation)
        }
        prefetchTask = (target.id, task)
    }

    /// The transitions / loudness settings changed: re-plan the armed seam.
    func settingsDidChange() {
        if settingsProvider().analysis, currentAnalysis == nil {
            ensureCurrentAnalysis()
        }
        replanArmedTransition()
        schedulePrefetch()
    }

    /// The sleep timer started or stopped waiting for the end of this track.
    func handOverPermissionDidChange() {
        if host?.autoMixMayHandOver() == false {
            guard pendingTrack != nil, engine.discardPreparedDeck(activeDeck.other) else { return }
            disarm()
            deckFiles[activeDeck.other] = nil
        } else {
            armIfReady()
        }
    }

    /// Give back the prepared next track (an account change took its lease's
    /// scope away, for instance). A hand-over already sounding is left alone.
    func discardPreparedNext() {
        if pendingTrack != nil {
            guard engine.discardPreparedDeck(activeDeck.other) else { return }
            disarm()
            deckFiles[activeDeck.other] = nil
        }
        cancelPrefetch()
    }

    // MARK: - Prefetch

    private func prepare(_ target: Track, generation: Int) async {
        defer {
            if prefetchTask?.trackID == target.id, generation == loadGeneration {
                prefetchTask = nil
            }
        }
        guard let host, let prepared = await host.autoMixPrepare(target) else { return }
        guard !Task.isCancelled, generation == loadGeneration else {
            host.autoMixDiscard(prepared)
            return
        }
        let local: URL
        switch prepared.source.location {
        case .file(let url):
            local = url
        case .stream(let remote):
            guard let key = prepared.source.key,
                  let downloaded = try? await EngineAudioCache.shared.download(from: remote, key: key)
            else {
                host.autoMixDiscard(prepared)
                return
            }
            local = downloaded
        }
        guard !Task.isCancelled, generation == loadGeneration,
              host.autoMixNextTarget()?.id == target.id else {
            host.autoMixDiscard(prepared)
            return
        }
        let settings = settingsProvider()
        // The incoming side's words, for the vocal-aware aim. Words are only
        // worth a request when the seam is going to be planned.
        async let lrc: String? = settings.transitions ? host.autoMixLyrics(for: target) : nil
        var next = PreparedNext(prepared: prepared, localURL: local, analysis: nil, lyricTiming: nil)
        // Present the file now: a long analysis must not leave the hand-over
        // un-armed at the end of the song (`tick` arms it unanalyzed if so).
        prefetched = next
        if let key = prepared.source.key, settings.analysis {
            next.analysis = await analysis(for: key, fileURL: local)
        }
        next.lyricTiming = Self.lyricTiming(fromLRC: await lrc)
        guard !Task.isCancelled, generation == loadGeneration,
              prefetched?.prepared.track.id == target.id else { return }
        prefetched?.analysis = next.analysis
        prefetched?.lyricTiming = next.lyricTiming
        if armedPlan != nil, pendingTrack?.id == target.id {
            // Armed early without it: upgrade the waiting plan in place.
            replanArmedTransition()
        } else {
            armIfReady()
        }
    }

    private func cancelPrefetch() {
        prefetchTask?.work.cancel()
        prefetchTask = nil
        if let next = prefetched {
            prefetched = nil
            host?.autoMixDiscard(next.prepared)
        }
    }

    /// Load the prepared track on the idle deck and arm the hand-over.
    private func armIfReady(allowingUnanalyzed: Bool = false) {
        guard isLoaded, armedPlan == nil, let next = prefetched,
              host?.autoMixMayHandOver() ?? false else { return }
        let settings = settingsProvider()
        // Wait for the incoming analysis while there is runway; a transition
        // plan without it is a plain crossfade, and its trim would be lost.
        if settings.analysis, next.prepared.source.key != nil, next.analysis == nil,
           !allowingUnanalyzed {
            return
        }
        let incoming = activeDeck.other
        guard (try? engine.loadFile(at: next.localURL, on: incoming,
                                    trimDB: trimDB(for: next.analysis, settings: settings),
                                    peakDBFS: next.analysis?.peakDBFS)) != nil else {
            Self.log.error("AutoMix idle deck would not load the next track")
            prefetched = nil
            host?.autoMixDiscard(next.prepared)
            return
        }
        deckFiles[incoming] = next.localURL
        let planned = plan(for: next, settings: settings)
        engine.scheduleTransition(planned, from: activeDeck, to: incoming)
        armedPlan = planned
        pendingTrack = next.prepared.track
        PlaybackJournal.note("automix armed id=\(next.prepared.track.id) "
                             + "analysis=\(next.analysis != nil) "
                             + "outPoint=\(planned.plan.outPoint.map { String(format: "%.1f", $0) } ?? "gapless")")
    }

    private func disarm() {
        if armedPlan != nil { engine.cancelScheduledTransition() }
        armedPlan = nil
        pendingTrack = nil
    }

    /// Upgrade a waiting plan in place — an analysis or the words landed
    /// after it was armed. The engine only swaps a plan that has not started,
    /// so audible audio is never cut.
    private func replanArmedTransition() {
        guard armedPlan != nil, pendingTrack != nil, let next = prefetched else { return }
        let planned = plan(for: next, settings: settingsProvider())
        engine.replaceTransitionPlan(planned)
        armedPlan = planned
    }

    private func plan(for next: PreparedNext, settings: Settings) -> PlannedTransition {
        guard settings.transitions else { return .plain(.gapless) }
        let outgoingAlbum = currentTrack?.album.id ?? 0
        let incomingAlbum = next.prepared.track.album.id
        let listedAdjacent = currentTrack.map {
            host?.autoMixListedAdjacent($0, next.prepared.track) ?? false
        } ?? false
        let context = TransitionPlanner.PlanContext(
            outgoingLyricLineEnds: currentLyricTiming?.lineEnds ?? [],
            outgoingLyricTiming: currentLyricTiming,
            incomingLyricTiming: next.lyricTiming,
            sameAlbum: outgoingAlbum != 0 && outgoingAlbum == incomingAlbum,
            listedAdjacent: listedAdjacent)
        let config = plannerConfig(settings)
        guard let outgoing = currentAnalysis, let incoming = next.analysis else {
            // An album in sequence is gapless with or without analyses (#263).
            return AutoMixPlanning.fallbackPlan(outgoingDuration: duration ?? 0,
                                                albumSequential: context.albumSequential,
                                                config: config)
        }
        let planned = TransitionPlanner.plan(
            outgoing: outgoing, incoming: incoming, stems: .none,
            config: config, context: context)
        return AutoMixPlanning.vettingScore(planned, outgoing: outgoing, incoming: incoming,
                                            outgoingURL: currentLocalURL).planned
    }

    private func plannerConfig(_ settings: Settings) -> TransitionPlanner.Config {
        AutoMixPlanning.plannerConfig(loudnessCompensation: settings.loudness,
                                      overrides: AutoMixDebugModel.shared.overrides)
    }

    private func trimDB(for analysis: TrackAnalysis?, settings: Settings) -> Double {
        LoudnessCompensation.trimDB(for: analysis, enabled: settings.loudness,
                                    config: plannerConfig(settings).loudnessConfig)
    }

    // MARK: - Analysis

    private func ensureCurrentAnalysis() {
        guard settingsProvider().analysis, currentAnalysis == nil,
              let key = currentKey, let file = currentLocalURL else { return }
        let generation = loadGeneration
        currentAnalysisTask?.cancel()
        currentAnalysisTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.analysis(for: key, fileURL: file)
            guard !Task.isCancelled, generation == self.loadGeneration, let result else { return }
            self.currentAnalysis = result
            self.replanArmedTransition()
        }
    }

    /// Sidecar-cached analysis, computing (and persisting) it on a miss.
    ///
    /// One at a time (`AnalysisGate`): a whole-track analysis decodes the song
    /// and builds its feature matrices, and two of them side by side is the
    /// memory peak an iPhone in the background is least able to pay. On iOS
    /// it also runs at background priority, behind the UI and the audio.
    private func analysis(for key: EngineAudioCache.Key, fileURL: URL) async -> TrackAnalysis? {
        if let cached = await AnalysisStore.shared.loadAnalysis(for: key) { return cached }
        guard !Task.isCancelled else { return nil }
        await analysisGate.acquire()
        let analyzed: TrackAnalysis?
        if Task.isCancelled {
            analyzed = nil
        } else if let cached = await AnalysisStore.shared.loadAnalysis(for: key) {
            // Whoever held the gate was analyzing this very file (the next
            // track's prefetch, adopted before it finished).
            await analysisGate.release()
            return cached
        } else {
            analyzed = try? await TrackAnalyzer.analyzeInBackground(
                fileAt: fileURL, priority: Self.analysisPriority)
        }
        await analysisGate.release()
        guard !Task.isCancelled, let analyzed else { return nil }
        await AnalysisStore.shared.storeAnalysis(analyzed, for: key)
        return analyzed
    }

    private static var analysisPriority: TaskPriority {
        #if os(iOS)
        .background
        #else
        .utility
        #endif
    }

    // MARK: - Engine events

    private func handle(_ event: PlaybackEngineEvent) {
        switch event {
        case .deckFinished(let deck):
            guard deck == activeDeck, isLoaded else { return }
            host?.autoMixCurrentDidFinish()
        case .streamStalled(let deck):
            if deck == activeDeck, isLoaded { host?.autoMixBufferingChanged(true) }
        case .streamResumed(let deck):
            if deck == activeDeck, isLoaded { host?.autoMixBufferingChanged(false) }
        case .streamDownloadCompleted(let deck):
            guard deck == activeDeck, let key = currentKey else { return }
            let generation = loadGeneration
            let part = streamingPartURL
            Task { [weak self] in
                // Committed where the setting says *now*: a switch made
                // mid-song decides where the finished file lands (#241).
                let committed: URL?
                if let part {
                    committed = try? await EngineAudioCache.shared.commitPartFile(part, for: key)
                } else {
                    committed = try? await EngineAudioCache.shared.commitPartFile(for: key)
                }
                guard let final = committed,
                      let self, generation == self.loadGeneration else { return }
                if self.streamingPartURL == part { self.streamingPartURL = nil }
                // The deck keeps playing its stream; everything that reads the
                // *file* — the analysis, the outgoing side of the next seam —
                // can start now instead of with the next track.
                self.currentLocalURL = final
                self.host?.autoMixCurrentFileDidLand(final)
                self.ensureCurrentAnalysis()
                self.schedulePrefetch()
            }
        case .streamFailed(let deck, let error):
            guard deck == activeDeck, isLoaded else { return }
            host?.autoMixCurrentDidFail(error)
        case .transitionMidpoint(_, let to, _):
            adopt(on: to)
        case .transitionCompleted:
            armedPlan = nil
            pendingTrack = nil
            if let stale = deckFiles.keys.first(where: { $0 != activeDeck }) {
                deckFiles[stale] = nil
            }
            host?.autoMixHandOverDidComplete()
            schedulePrefetch()
            EngineAudioCache.shared.scheduleTemporaryPurge()
        }
    }

    /// The incoming deck is the audible one from here on.
    private func adopt(on deck: Deck) {
        guard let next = prefetched, pendingTrack?.id == next.prepared.track.id else { return }
        activeDeck = deck
        isLoaded = true
        hasLocalFile = true
        isPaused = false
        currentTrack = next.prepared.track
        currentKey = next.prepared.source.key
        currentDurationHint = next.prepared.source.durationHint
        currentLocalURL = next.localURL
        streamingPartURL = nil
        currentAnalysis = next.analysis
        currentLyricTiming = next.lyricTiming
        pendingTrack = nil
        prefetched = nil
        // Ownership of the prepared track's holds passes to the host here.
        let position = engine.position(of: deck)
        let duration = engine.duration(of: deck) ?? next.prepared.track.duration
        host?.autoMixDidHandOver(to: next.prepared, position: position, duration: duration)
        host?.autoMixCurrentFileDidLand(next.localURL)
        // An analysis that arrived only now (armed unanalyzed) still feeds the
        // *next* seam's outgoing side.
        ensureCurrentAnalysis()
    }

    // MARK: - Clock

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard isLoaded, let position else { return }
        host?.autoMixTick(position: position)
        // A next track whose analysis is still running when the seam is near
        // is armed without it — a crossfade with no loudness trim — rather
        // than missing the seam entirely. The analysis upgrades the plan if it
        // lands before the hand-over starts.
        if armedPlan == nil, let next = prefetched, next.analysis == nil,
           let duration, duration - position < unanalyzedArmLead {
            armIfReady(allowingUnanalyzed: true)
        }
    }

    // MARK: - Helpers

    /// Tell the engine cache which of its files the decks have open, so
    /// eviction never deletes one mid-song.
    private func publishFilesInUse() {
        var urls = Set(deckFiles.values)
        if let currentLocalURL { urls.insert(currentLocalURL) }
        if let streamingPartURL { urls.insert(streamingPartURL) }
        if let next = prefetched?.localURL { urls.insert(next) }
        EngineAudioCache.shared.setFilesInUse(urls)
    }

    /// The planner's lyric clock from a raw LRC body — the same parse and the
    /// same line-end grid `Audition.Lyrics.timing(for:)` reads off a sidecar,
    /// without writing one next to a cached or downloaded file.
    nonisolated static func lyricTiming(fromLRC lrc: String?)
        -> TransitionPlanner.PlanContext.LyricTiming? {
        guard let lrc, !lrc.isEmpty else { return nil }
        let lines = Audition.Lyrics.parse(lrc)
        guard !lines.isEmpty else { return nil }
        return .init(lineStarts: lines.map(\.time), lineEnds: Audition.Lyrics.lineEnds(lines))
    }

    /// The engine cache's size on iOS while the song cache is on: the
    /// listener's budget (the `AVPlayer` song cache is not written while
    /// AutoMix plays), but never below what one seam needs. With the song
    /// cache off `EngineAudioCache` keeps only temporary files, removed once
    /// playback is done with them, and this limit is not touched (#241).
    nonisolated static func engineCacheLimitBytes(songCacheMB: Int) -> Int64 {
        Int64(max(songCacheMB, 300)) * 1_000_000
    }
}

/// One analysis at a time.
private actor AnalysisGate {
    private var running = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard running else {
            running = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            running = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
