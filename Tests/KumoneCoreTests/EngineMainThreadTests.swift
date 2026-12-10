import Dispatch
import Foundation
import Testing
@testable import KumoneCore

/// The main thread must never be held by the engine queue.
///
/// The queue calls into the audio graph, and `AVAudioPlayerNode.stop()`,
/// `play()` and `AVAudioEngine.start()` all wait for the render thread — which
/// does not run while the output device is down (a locked screen). Dev builds
/// froze in `discardPreparedDeck`'s `queue.sync` exactly like that.
/// `stallQueueForTesting` holds the queue the way such a call does, so the
/// contract can be checked on any machine: before the fix every call below
/// waited out the whole stall.
@Suite(.serialized) @MainActor
struct EngineMainThreadTests {
    /// Long enough that "waited for the stall" and "did not" cannot be confused.
    static let stall: TimeInterval = 3
    /// The hand-off budget is 250 ms; anything under this did not wait for
    /// the stall, with plenty of room for a loaded CI machine.
    static let promptly: Duration = .milliseconds(1_500)

    private func timed<T>(_ body: () throws -> T) rethrows -> (T, Duration) {
        let clock = ContinuousClock()
        let start = clock.now
        let value = try body()
        return (value, clock.now - start)
    }

    private func preparedEngine() throws -> PlaybackEngine {
        let engine = PlaybackEngine()
        engine.outputVolume = 0
        _ = try engine.loadFile(at: Fixtures.sixSecondStereoCAF, on: .a)
        _ = try engine.loadFile(at: Fixtures.sixSecondStereoCAF, on: .b)
        engine.scheduleTransition(.plain(.gapless), from: .a, to: .b)
        return engine
    }

    @Test func discardingAPreparedDeckDoesNotWaitForAStuckQueue() throws {
        #expect(Thread.isMainThread)
        let engine = try preparedEngine()
        defer { engine.stopAll() }
        let gate = DispatchSemaphore(value: 0)
        engine.stallQueueForTesting(until: gate, limit: Self.stall)

        let (discarded, elapsed) = timed { engine.discardPreparedDeck(.b) }
        #expect(elapsed < Self.promptly)
        // "Not now": the caller keeps its prepared track and retries later.
        #expect(!discarded)
        #expect(engine.queueIsStalledForTesting)

        // Withdrawn, not postponed — once the queue catches up nothing has been
        // torn down behind the back of a caller that was told no.
        gate.signal()
        #expect(engine.hasPendingTransition)
        #expect(!engine.queueIsStalledForTesting)
        #expect(engine.duration(of: .b) != nil)
    }

    @Test func discardingOnTheMainThreadStillTearsDownAtomically() throws {
        let engine = try preparedEngine()
        defer { engine.stopAll() }
        #expect(engine.discardPreparedDeck(.b))
        #expect(!engine.hasPendingTransition)
        #expect(engine.duration(of: .b) == nil)
        #expect(engine.duration(of: .a) != nil)
    }

    @Test func loadingAFileDoesNotWaitForAStuckQueue() throws {
        let engine = PlaybackEngine()
        defer { engine.stopAll() }
        let gate = DispatchSemaphore(value: 0)
        engine.stallQueueForTesting(until: gate, limit: Self.stall)

        let (duration, loadTime) = try timed {
            try engine.loadFile(at: Fixtures.sixSecondStereoCAF, on: .a)
        }
        #expect(loadTime < Self.promptly)
        #expect(abs(duration - 6) < 0.01)
        // A file that cannot be opened still fails in the caller's hands.
        #expect(throws: (any Error).self) {
            try engine.loadFile(at: URL(fileURLWithPath: "/nonexistent/kumone.caf"), on: .b)
        }

        // Getters answer what they last knew; the first one spends the budget…
        let (reported, firstRead) = timed { engine.duration(of: .a) }
        #expect(firstRead < Self.promptly)
        #expect(reported == duration)
        #expect(engine.queueIsStalledForTesting)
        // …and nobody after it waits again until the queue has caught up.
        let (position, secondRead) = timed { engine.position(of: .a) }
        #expect(secondRead < .milliseconds(100))
        #expect(position == 0)
        let (_, gainsRead) = timed { engine.deckGains() }
        #expect(gainsRead < .milliseconds(100))

        gate.signal()
        _ = engine.hasPendingTransition  // drain the queue
        #expect(engine.duration(of: .a) == duration)
    }

    @Test func handOverQueriesDoNotWaitForAStuckQueue() throws {
        let engine = try preparedEngine()
        defer { engine.stopAll() }
        let gate = DispatchSemaphore(value: 0)
        engine.stallQueueForTesting(until: gate, limit: Self.stall)

        let (started, startedRead) = timed { engine.handOverStarted }
        #expect(startedRead < Self.promptly)
        #expect(!started)
        let (pulled, pullTime) = timed { engine.startHandOverNow() }
        #expect(pullTime < .milliseconds(100))
        #expect(!pulled)
        let (_, sinkTime) = timed { engine.setOutputSampleSink { _ in } }
        #expect(sinkTime < .milliseconds(100))
        let (_, volumeTime) = timed { engine.outputVolume = 0.5; _ = engine.outputVolume }
        #expect(volumeTime < .milliseconds(100))
        #expect(engine.outputVolume == 0.5)

        gate.signal()
        _ = engine.hasPendingTransition
        engine.setOutputSampleSink(nil)
        // A healthy queue answers the main thread for real.
        #expect(!engine.handOverStarted)
        #expect(engine.startHandOverNow())
    }
}

/// `EngineQueueHandoff` on its own, against a plain serial queue.
@Suite(.serialized)
struct EngineQueueHandoffTests {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func bump() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    private static func onMain<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume(returning: body()) }
        }
    }

    @Test func aWithdrawnAskNeverRuns() async {
        let queue = DispatchQueue(label: "handoff-test")
        let handoff = EngineQueueHandoff(queue: queue, budget: .milliseconds(50))
        let gate = DispatchSemaphore(value: 0)
        // Held until the test signals. Under a loaded suite each hop to the
        // main thread can take seconds (other @MainActor suites hold it), so
        // a short timeout here let the queue come free between the asks and
        // cleared the stall the test is about. The timeout is only a safety
        // valve for a test that fails before signalling.
        queue.async { _ = gate.wait(timeout: .now() + 120) }
        let decided = Counter()
        let acted = Counter()

        let first = await Self.onMain {
            handoff.ask(fallback: -1, { decided.bump(); return 1 }, then: { _ in acted.bump() })
        }
        #expect(first == -1)
        #expect(handoff.isStalled)
        // Stalled: the next main-thread caller does not even queue its work.
        let second = await Self.onMain {
            handoff.ask(fallback: -2, { decided.bump(); return 2 })
        }
        #expect(second == -2)

        gate.signal()
        queue.sync {}
        #expect(decided.count == 0)
        #expect(acted.count == 0)
        #expect(!handoff.isStalled)
        #expect(await Self.onMain { handoff.ask(fallback: -3) { 3 } } == 3)
    }

    @Test func theCallerWaitsForTheAnswerNotTheFollowUp() async {
        let queue = DispatchQueue(label: "handoff-test")
        let handoff = EngineQueueHandoff(queue: queue, budget: .milliseconds(250))
        let gate = DispatchSemaphore(value: 0)
        let acted = Counter()

        // Timed on the main thread around the call itself: the hop there and
        // back can take seconds when the suite is busy, and is not the wait
        // this test is about.
        let (answer, waited) = await Self.onMain { () -> (Bool, Duration) in
            let clock = ContinuousClock()
            let start = clock.now
            let answer = handoff.ask(fallback: false, { true }, then: { value in
                // The part that stops a player node and waits for rendering;
                // held until the test signals (timeout: a safety valve).
                _ = gate.wait(timeout: .now() + 120)
                if value { acted.bump() }
            })
            return (answer, clock.now - start)
        }
        #expect(waited < .milliseconds(1_500))
        #expect(answer)
        #expect(!handoff.isStalled)
        gate.signal()
        queue.sync {}
        #expect(acted.count == 1)
    }

    @Test func offMainCallersStillGetExactAnswers() {
        #expect(!Thread.isMainThread)
        let queue = DispatchQueue(label: "handoff-test")
        let handoff = EngineQueueHandoff(queue: queue, budget: .milliseconds(20))
        queue.async { Thread.sleep(forTimeInterval: 0.2) }
        #expect(handoff.ask(fallback: 0) { 7 } == 7)
        #expect(!handoff.isStalled)
    }
}
