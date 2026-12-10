#if os(macOS)
// `HoverSync` keeps hover looks in step with the pointer when content moves
// under a still pointer. Tracking areas only report the pointer crossing a
// view's edge as the pointer moves: a card scrolled away keeps its hover
// (no `mouseExited`), the card scrolled under the pointer never gets it, and
// views reused by `NSCollectionView` / `NSTableView` carry the flag along.
//
// Hoverable views adopt `HoverSyncing` and report their state with
// `HoverSync.track(_:hovering:)`. After a live scroll, on cell reuse
// (`HoverSync.schedule(_:)`), and when a window becomes or resigns key, the
// views under the pointer — the hit-tested view and its ancestors — and every
// view currently hovering in that window are asked to re-evaluate, so exactly
// the view under the pointer (or none) shows hover. A window that is not key,
// or that the pointer is not over, shows no hover.
import AppKit

@MainActor
protocol HoverSyncing: NSView {
    /// Re-evaluate hover. `chain` holds the view under the pointer and its
    /// ancestors (empty when nothing in this window is under the pointer);
    /// `point` is the pointer in window coordinates, nil in that case.
    func syncHover(chain: Set<ObjectIdentifier>, point: NSPoint?)
}

@MainActor
enum HoverSync {
    private static let hovering = NSHashTable<NSView>.weakObjects()
    private static let pending = NSHashTable<NSWindow>.weakObjects()
    private static var observers: [NSObjectProtocol] = []

    /// Called by a hoverable view whenever its hover state changes.
    static func track(_ view: NSView, hovering isHovering: Bool) {
        installIfNeeded()
        if isHovering { hovering.add(view) } else { hovering.remove(view) }
    }

    /// Re-evaluates `window`'s hover once the current event has been handled
    /// and its layout is done (coalesced per window).
    static func schedule(_ window: NSWindow?) {
        guard let window else { return }
        installIfNeeded()
        let first = pending.count == 0
        pending.add(window)
        guard first else { return }
        DispatchQueue.main.async {
            let windows = pending.allObjects
            pending.removeAllObjects()
            windows.forEach { sync($0) }
        }
    }

    /// Re-evaluates hover in `window` now.
    static func sync(_ window: NSWindow, clear: Bool = false) {
        var chain = Set<ObjectIdentifier>()
        var targets: [HoverSyncing] = []
        var point: NSPoint?
        if !clear, let hit = viewUnderPointer(in: window) {
            point = window.mouseLocationOutsideOfEventStream
            var view: NSView? = hit
            while let current = view {
                chain.insert(ObjectIdentifier(current))
                if let syncing = current as? HoverSyncing { targets.append(syncing) }
                view = current.superview
            }
        }
        for case let view as HoverSyncing in hovering.allObjects where view.window === window
            && !chain.contains(ObjectIdentifier(view)) {
            targets.append(view)
        }
        for target in targets { target.syncHover(chain: chain, point: point) }
    }

    /// The deepest view under the pointer, if the pointer is over this key
    /// window (and no other window covers that spot).
    private static func viewUnderPointer(in window: NSWindow) -> NSView? {
        guard NSApp.isActive, window.isKeyWindow, window.isVisible,
              let content = window.contentView, let frame = content.superview else { return nil }
        let point = window.mouseLocationOutsideOfEventStream
        guard content.bounds.contains(content.convert(point, from: nil)),
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
        else { return nil }
        window.contentView?.layoutSubtreeIfNeeded()
        return frame.hitTest(frame.convert(point, from: nil))
    }

    private static func installIfNeeded() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        for name in [NSScrollView.didLiveScrollNotification, NSScrollView.didEndLiveScrollNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                let window = (note.object as? NSView)?.window
                MainActor.assumeIsolated { schedule(window) }
            })
        }
        observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { if let window { sync(window, clear: true) } }
        })
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { schedule(window) }
        })
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                            queue: .main) { _ in
            MainActor.assumeIsolated { NSApp.windows.forEach { sync($0, clear: true) } }
        })
    }
}
#endif
