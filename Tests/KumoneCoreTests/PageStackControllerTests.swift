#if os(macOS)
import AppKit
import Testing
@testable import KumoneCore

@MainActor
@Suite("macOS page transitions")
struct PageStackControllerTests {
    @Test func outgoingPageDoesNotReappearWhenAnimationsEnd() throws {
        _ = NSApplication.shared
        let stack = PageStackController()
        stack.view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let root = NSViewController()
        root.view = NSView()
        stack.setRoot(root)
        defer { stack.setRoot(root) }

        // Recents only loads data when it appears in a window.
        stack.push(.recents)
        let detail = try #require(stack.topController?.view)
        try checkEndOfSlide(outgoing: root.view, incoming: detail)

        stack.pop()
        try checkEndOfSlide(outgoing: detail, incoming: root.view)
    }

    // Core Animation can discard the animations a frame before the main
    // thread hides or removes the outgoing page. Inspect that gap directly.
    private func checkEndOfSlide(outgoing: NSView, incoming: NSView) throws {
        let container = try #require(incoming.superview)
        let destination = try #require(incoming.layer)
        destination.removeAllAnimations()
        #expect(!incoming.isHidden)
        #expect(destination.frame == container.bounds)
        #expect(destination.opacity == 1)

        // With Reduce Motion the outgoing page is already hidden or detached.
        guard outgoing.superview != nil, !outgoing.isHidden else { return }
        let source = try #require(outgoing.layer)
        source.removeAllAnimations()
        #expect(!source.frame.intersects(container.bounds))
    }
}
#endif
