import AVFoundation
import Foundation
import Testing
@testable import KumoneCore

// The platform-neutral half of AutoMix on iOS (#222): the seam rules both
// players share (`AutoMixPlanning`), and the pure decisions
// `AutoMixPlaybackBackend` and the iOS engine's sound-effect node make. The
// playing half runs on the iOS simulator — see
// ios/KumoneIOSPackage/Tests/KumoneIOSFeatureTests/AutoMixBackendTests.swift.

@Suite("AutoMix planning (shared)")
@MainActor
struct AutoMixPlanningTests {
    @Test func aSeamWithoutAnalysesIsAPlainCrossfadeOnlyOnALongEnoughTrack() {
        #expect(AutoMixPlanning.fallbackPlan(outgoingDuration: 45).plan.outPoint == nil)
        #expect(AutoMixPlanning.fallbackPlan(outgoingDuration: 0).plan.outPoint == nil)
        let planned = AutoMixPlanning.fallbackPlan(outgoingDuration: 200)
        guard case .crossfade(let fade, let outPoint, let inPoint) = planned.plan else {
            Issue.record("expected a crossfade, got \(planned.plan)")
            return
        }
        #expect(fade == 6)
        #expect(outPoint == 194)
        #expect(inPoint == 0)
        #expect(planned.style == .plain)
        // A short-but-allowed track keeps its out point in the last 40 %.
        if case .crossfade(_, let early, _) = AutoMixPlanning.fallbackPlan(outgoingDuration: 50).plan {
            #expect(early == 44)
        } else {
            Issue.record("expected a crossfade for a 50 s track")
        }
    }

    @Test func macOSForwardsToTheSharedRules() {
        for master in [false, true] {
            for transitions in [false, true] {
                for order in [false, true] {
                    for loudness in [false, true] {
                        #expect(PlayerService.analysisWanted(
                            master: master, transitions: transitions, order: order, loudness: loudness)
                            == AutoMixPlanning.analysisWanted(
                                master: master, transitions: transitions, order: order,
                                loudness: loudness))
                    }
                }
            }
        }
        for position in stride(from: -1.0, through: 200, by: 7.5) {
            #expect(PlayerService.gaplessPrefetchReady(position: position, duration: 180)
                    == AutoMixPlanning.gaplessPrefetchReady(position: position, duration: 180))
        }
    }

    @Test func aPlanWithoutAScoreIsNeverTouchedByVetting() {
        let planned = PlannedTransition.plain(.crossfade(duration: 6, outPoint: 100, inPoint: 0))
        let vetted = AutoMixPlanning.vettingScore(planned, outgoing: nil, incoming: nil,
                                                  outgoingURL: nil)
        #expect(vetted.refusal == nil)
        #expect(vetted.planned.plan.outPoint == 100)
    }

    @Test func plannerConfigCarriesTheLoudnessSwitch() {
        let off = AutoMixPlanning.plannerConfig(loudnessCompensation: false, overrides: AutoMixOverrides())
        let on = AutoMixPlanning.plannerConfig(loudnessCompensation: true, overrides: AutoMixOverrides())
        #expect(!off.loudnessCompensation)
        #expect(on.loudnessCompensation)
    }
}

@Suite("AutoMix backend decisions")
struct AutoMixBackendDecisionTests {
    @Test func theEngineCacheIsAWorkingSetWithTheSongCacheOff() {
        #expect(AutoMixPlaybackBackend.engineCacheLimitBytes(songCacheEnabled: false, songCacheMB: 5_000)
                == 300_000_000)
        #expect(AutoMixPlaybackBackend.engineCacheLimitBytes(songCacheEnabled: true, songCacheMB: 2_000)
                == 2_000_000_000)
        // Never below what one seam needs, and never 0 — which means unlimited.
        #expect(AutoMixPlaybackBackend.engineCacheLimitBytes(songCacheEnabled: true, songCacheMB: 100)
                == 300_000_000)
        #expect(AutoMixPlaybackBackend.engineCacheLimitBytes(songCacheEnabled: true, songCacheMB: 0) > 0)
    }

    @Test func lyricTimingFromTextMatchesTheSidecarReading() throws {
        let lrc = """
            [00:01.00]作词 : 某人
            [00:12.50]第一行
            [00:16.00]第二行
            [00:20.25]第三行
            [00:58.00]第四行
            """
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("automix-lyrics-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let audio = dir.appendingPathComponent("1.mp3")
        try Data([0]).write(to: audio)
        #expect(LyricsSidecar.write(lrc, for: audio))

        let fromText = AutoMixPlaybackBackend.lyricTiming(fromLRC: lrc)
        #expect(fromText != nil)
        #expect(fromText == Audition.Lyrics.timing(for: audio))
        #expect(AutoMixPlaybackBackend.lyricTiming(fromLRC: nil) == nil)
        #expect(AutoMixPlaybackBackend.lyricTiming(fromLRC: "") == nil)
        #expect(AutoMixPlaybackBackend.lyricTiming(fromLRC: "no timestamps here") == nil)
    }
}

@Suite("iOS sound effect on the engine")
struct UserEqualizerNodeTests {
    @Test func theBandsMatchTheTapEqualizer() {
        // Q 1.4 is very nearly one octave wide.
        #expect(abs(DeckChain.userEqualizerBandwidthOctaves - 1.0099) < 0.001)
        let eq = DeckChain.makeUserEqualizer()
        #expect(eq.bands.count == EqualizerConfiguration.bandCount)
        #expect(eq.bands.map(\.frequency) == EqualizerConfiguration.frequencies)
        #expect(eq.bands.allSatisfy { $0.filterType == .parametric && !$0.bypass })
        #expect(eq.bypass, "born flat, so born bypassed")
    }

    @Test func aPresetSetsGainsAndPreampAndOriginalBypasses() {
        let eq = DeckChain.makeUserEqualizer()
        let rock = SoundEffectParameters(preset: .rock, custom: .flat)
        DeckChain.configureUserEqualizer(eq, rock)
        #expect(!eq.bypass)
        #expect(eq.bands.map(\.gain) == rock.gains)
        #expect(eq.globalGain == rock.preampDB)
        #expect(rock.preampDB < 0, "a boost is paid for with headroom")

        DeckChain.configureUserEqualizer(eq, SoundEffectParameters(preset: .original, custom: .flat))
        #expect(eq.bypass)
        #expect(eq.bands.allSatisfy { $0.gain == 0 })
        #expect(eq.globalGain == 0)
    }
}
