import Combine
import Foundation

// Native (AppKit/UIKit) views observe the app's `ObservableObject` services
// through Combine. Two rules keep updates cheap and glitch-free:
//
// 1. Prefer one `@Published` projection per piece of UI (`player.$isPlaying`)
//    and use the value the publisher hands you: `@Published` emits in
//    `willSet`, so reading the property back inside the sink still sees the
//    old value.
// 2. When a view depends on many properties, observe `objectWillChange`
//    through `coalescedChanges(of:)`; it runs the handler once on the next
//    main-queue turn, after every property has been stored.

/// Subscriptions owned by a native view or view controller.
typealias CancellableBag = Set<AnyCancellable>

extension Publisher where Failure == Never {
    /// Delivers synchronously when already on the main thread (the common
    /// case for `@Published` on `@MainActor` services), otherwise hops to it.
    func sinkOnMain(_ handler: @escaping @MainActor (Output) -> Void) -> AnyCancellable {
        sink { value in
            if Thread.isMainThread {
                MainActor.assumeIsolated { handler(value) }
            } else {
                DispatchQueue.main.async { handler(value) }
            }
        }
    }

    /// Like `sinkOnMain`, but skips values equal to the previous one.
    func sinkDistinctOnMain(_ handler: @escaping @MainActor (Output) -> Void) -> AnyCancellable
        where Output: Equatable {
        removeDuplicates().sinkOnMain(handler)
    }
}

/// Runs `handler` once per main-queue turn after any of `objects` changed.
/// The handler reads the objects' current (already stored) state.
@MainActor
func coalescedChanges<each O: ObservableObject>(
    of objects: repeat each O,
    handler: @escaping @MainActor () -> Void
) -> AnyCancellable {
    var publishers: [AnyPublisher<Void, Never>] = []
    for object in repeat each objects {
        publishers.append(object.objectWillChange.map { _ in () }.eraseToAnyPublisher())
    }
    var scheduled = false
    return Publishers.MergeMany(publishers).sink { _ in
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async {
            scheduled = false
            MainActor.assumeIsolated { handler() }
        }
    }
}
