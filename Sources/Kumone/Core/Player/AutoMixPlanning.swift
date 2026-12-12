import Foundation

/// The player-side AutoMix rules both platforms' players follow, stated once.
///
/// macOS's `PlayerService` drives the dual-deck engine itself; iOS drives the
/// same engine through `AutoMixPlaybackBackend` (#222). Everything here is a
/// pure decision about *what* to play at a seam — which settings make an
/// analysis worth computing, what a seam degrades to without one, when a score
/// must be taken off a plan — so neither player can drift from the other.
/// `PlayerService`'s statics of the same names forward here, which keeps their
/// tests pinning this code.
enum AutoMixPlanning {
    /// Whether analysis results would ever be consumed: with the AutoMix
    /// master off, and with every sub-setting that could read an analysis
    /// off, decoding + analyzing the whole track would be pure waste.
    ///
    /// Three consumers, so three terms. Transitions plan against two beat
    /// grids; the AutoMix order scores candidates with the same planner; the
    /// loudness trim reads the integrated LUFS off the same analysis. Stems
    /// are deliberately *not* a term — a stem technique only ever exists
    /// inside a transition, so it can never be the reason an analysis is
    /// computed.
    static func analysisWanted(master: Bool, transitions: Bool,
                               order: Bool, loudness: Bool) -> Bool {
        master && (transitions || order || loudness)
    }

    /// Ordinary gapless playback only buys a download in the last 30 seconds,
    /// or the last quarter of a short track. This is preparation time, not a
    /// guarantee that a slow transfer will finish before the boundary.
    static func gaplessPrefetchReady(position: TimeInterval,
                                     duration: TimeInterval) -> Bool {
        guard duration.isFinite, duration > 0, position.isFinite,
              position >= 0, position < duration else { return false }
        return duration - position <= min(30, duration * 0.25)
    }

    /// The seam to play when either side has no analysis yet (first listen,
    /// current track still streaming): a plain crossfade still beats a hard
    /// cut — but not on a track too short to give one up, and not inside an
    /// album played in sequence, which the planner hands over gapless (#263).
    static func fallbackPlan(
        outgoingDuration duration: TimeInterval,
        albumSequential: Bool = false,
        config: TransitionPlanner.Config = .standard
    ) -> PlannedTransition {
        if albumSequential, config.albumSequentialGapless {
            return TransitionPlanner.albumSequentialPlan
        }
        guard duration > 45 else { return .plain(.gapless) }
        let fade: TimeInterval = 6
        return .plain(.crossfade(duration: fade,
                                 outPoint: max(duration - fade, duration * 0.6),
                                 inPoint: 0))
    }

    /// The planner configuration a player plans and trims with: the shipped
    /// standard, the listener's loudness switch, and whatever the debug panel
    /// overrides (nothing, unless someone opened it).
    static func plannerConfig(loudnessCompensation: Bool,
                              overrides: AutoMixOverrides) -> TransitionPlanner.Config {
        var config = TransitionPlanner.Config.standard
        config.loudnessCompensation = loudnessCompensation
        return AutoMixDebugOverrides.plannerConfig(config, overrides: overrides)
    }

    /// The decision behind `PlayerService.vettingScore`, without the
    /// reporting: the plan that will be armed, and the compiler's sentence
    /// when the score was taken off it.
    ///
    /// The compiler is pure, so a score it was always going to refuse is
    /// refused at arming time rather than by a render that dies on the way;
    /// nothing downstream ever sees a score that cannot be performed.
    static func vettingScore(
        _ planned: PlannedTransition, outgoing: TrackAnalysis?,
        incoming: TrackAnalysis?, outgoingURL: URL?
    ) -> (planned: PlannedTransition, refusal: String?) {
        guard let score = planned.style.score else { return (planned, nil) }
        func strip(_ why: String) -> (PlannedTransition, String?) {
            var style = planned.style
            style.score = nil
            // The **aim stays**, and deliberately. Its arithmetic is already in
            // the plan's entry and cannot be taken back out here; more to the
            // point it is still true — the incoming deck is entered so that the
            // drop falls on the hand-over, which under a blend is the predev's
            // own aimed-blend geometry (§2.3: overlap end on T) rather than an
            // orphan. Keeping it means the panel says "aimed at the drop, score
            // refused" instead of quietly showing an entry nothing explains.
            return (PlannedTransition(plan: planned.plan, style: style,
                                      rideDB: planned.rideDB), why)
        }
        guard let outgoing, let incoming else {
            return strip("乐谱要按两侧的小节网格落点，这次转场手里没有分析。")
        }
        let compiled = ScoreCompiler.compile(
            score, planned: planned, outgoing: outgoing, incoming: incoming,
            outgoingURL: outgoingURL)
        guard compiled.didCompile else {
            return strip(compiled.refusalReason ?? "编译器没有给出理由。")
        }
        return (planned, nil)
    }
}
