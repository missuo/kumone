import Foundation
import os

/// **How the main thread talks to `PlaybackEngine`'s queue without ever being
/// held hostage by it.**
///
/// The engine queue is the one thread that calls into the audio graph, and
/// several of those calls wait for the *render* thread: `AVAudioPlayerNode
/// .stop()` waits for pending render/tap callbacks, `play()` waits for an IO
/// cycle, `AVAudioEngine.start()` waits for the output unit to come up. When
/// the output device is not running — this Mac with its screen locked, a
/// device that has gone to sleep, a route change in flight — that render cycle
/// does not come, and the queue sits inside the call for as long as the
/// device stays down.
///
/// That used to be the main thread's problem too. Every getter and every
/// command that answered (`loadFile`, `discardPreparedDeck`,
/// `startHandOverNow`, `position(of:)`…) was a `queue.sync`, so the UI froze
/// behind a deck reset waiting for audio that was never going to render — and
/// because `sync` on a serial queue runs its block *on the calling thread*,
/// the main thread was sometimes the one inside `stop()` itself.
///
/// The contract now:
///
/// - **Off the main thread** nothing changes: a plain `queue.sync`, exact
///   answers, every guarantee the tests rely on.
/// - **On the main thread** the work is handed to the queue (`async`, so it
///   never runs on main) and the caller waits at most `budget` for the
///   *answer*. Only the answer — anything after it (`act`) runs on the queue
///   after the caller has already been released.
/// - **A wait that runs out withdraws the work.** Whoever reaches the shared
///   `QueueReply` first decides: the queue claiming it means the answer is
///   microseconds away (the `decide` half never touches the graph), the
///   caller withdrawing it means the work will never run. A caller is never
///   told "no" about something that later happens behind its back.
/// - **Once the queue is known to be stuck, callers stop waiting at all.** A
///   timed-out wait marks the queue stalled and leaves a probe on it; until
///   the probe runs, main-thread calls return their fallback immediately
///   instead of each spending another budget.
final class EngineQueueHandoff: @unchecked Sendable {
    /// How long the main thread may wait for an answer. Far above anything
    /// the queue takes when the device renders (a deck reset is ~1 ms), far
    /// below a beach ball.
    static let defaultBudget: DispatchTimeInterval = .milliseconds(250)

    private let queue: DispatchQueue
    let budget: DispatchTimeInterval
    private let stall = OSAllocatedUnfairLock(initialState: Stall())

    private struct Stall {
        /// When a main-thread wait last ran out with the queue still busy.
        var since: UInt64?
        /// How many main-thread calls fell back during this stall.
        var fallbacks = 0
    }

    init(queue: DispatchQueue, budget: DispatchTimeInterval = EngineQueueHandoff.defaultBudget) {
        self.queue = queue
        self.budget = budget
    }

    /// Whether the last main-thread wait ran out and the queue has not caught
    /// up since.
    var isStalled: Bool { stall.withLock { $0.since != nil } }

    /// Ask the queue for an answer.
    ///
    /// `decide` runs on the queue and must not call into the audio graph in a
    /// way that can wait for the render thread — it is the part a timed-out
    /// caller may still be waiting on. `act` runs right after it, in the same
    /// queue turn (so nothing else on the queue can come between the two), and
    /// may do anything; the caller does not wait for it.
    ///
    /// Returns `fallback` (on the main thread only) when the queue did not take
    /// the work up within `budget`; neither `decide` nor `act` runs then.
    func ask<T>(fallback: @autoclosure () -> T,
                _ decide: @escaping () -> T,
                then act: ((T) -> Void)? = nil) -> T {
        guard Thread.isMainThread else {
            return queue.sync {
                let value = decide()
                act?(value)
                return value
            }
        }
        if isStalled {
            noteFallback()
            return fallback()
        }
        let reply = QueueReply<T>()
        queue.async {
            guard reply.claim() else { return }
            let value = decide()
            reply.answer(value)
            act?(value)
        }
        if let value = reply.wait(budget: budget) { return value }
        beginStall()
        return fallback()
    }

    private func noteFallback() {
        stall.withLock { $0.fallbacks += 1 }
    }

    /// Mark the queue stalled and leave the probe that clears it. The probe
    /// runs once everything ahead of it has — i.e. exactly when the queue has
    /// caught up — and journals how long the main thread was kept out.
    private func beginStall() {
        let first = stall.withLock { state -> Bool in
            state.fallbacks += 1
            guard state.since == nil else { return false }
            state.since = mach_absolute_time()
            return true
        }
        guard first else { return }
        queue.async { [stall] in
            let ended = stall.withLock { state -> (UInt64, Int)? in
                guard let since = state.since else { return nil }
                let result = (since, state.fallbacks)
                state = Stall()
                return result
            }
            guard let (since, fallbacks) = ended else { return }
            let seconds = Self.seconds(fromHostTicks: mach_absolute_time() &- since)
            PlaybackJournal.note(String(
                format: "engine queue stall ended after=%.3fs mainThreadFallbacks=%d",
                seconds, fallbacks))
        }
    }

    private static func seconds(fromHostTicks ticks: UInt64) -> Double {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(ticks) * Double(info.numer) / Double(info.denom) / 1_000_000_000
    }
}

/// One answer slot shared by a waiting caller and the queue block that owes
/// it. Exactly one of them wins: the queue by `claim()`ing it (the answer then
/// always arrives), or the caller by withdrawing it (the block then never runs).
final class QueueReply<T>: @unchecked Sendable {
    private enum State { case pending, claimed, answered(T), withdrawn }
    private let lock = NSLock()
    private var state = State.pending
    private let signal = DispatchSemaphore(value: 0)

    /// Queue side. False when the caller has already given up: do nothing.
    func claim() -> Bool {
        lock.withLock {
            guard case .pending = state else { return false }
            state = .claimed
            return true
        }
    }

    /// Queue side, after a successful `claim()`.
    func answer(_ value: T) {
        lock.withLock { state = .answered(value) }
        signal.signal()
    }

    /// Caller side. Nil when the work was withdrawn unanswered.
    func wait(budget: DispatchTimeInterval) -> T? {
        if signal.wait(timeout: .now() + budget) == .timedOut {
            let withdrew = lock.withLock { () -> Bool in
                guard case .pending = state else { return false }
                state = .withdrawn
                return true
            }
            if withdrew { return nil }
            // Claimed in the meantime: the answer is a state read away.
            signal.wait()
        }
        return lock.withLock {
            guard case .answered(let value) = state else { return nil }
            return value
        }
    }
}
