// TRANSITIONAL — delete with `SwiftUIBridge.swift`. Hosts a not-yet-ported
// SwiftUI *page* inside a native navigation stack.
import SwiftUI
#if os(macOS)
import AppKit
#endif

extension SwiftUIBridge {
    /// A page hosted in the native shell's navigation stack.
    ///
    /// Pages still navigate with `NavigationLink(value: Destination)`, which
    /// only works inside a `NavigationStack`. The host wraps the page in one
    /// whose path never grows: every value a link appends is handed to
    /// `AppRouter`, so the *native* stack pushes it. On macOS the page's
    /// `navigationTitle` reaches the window title (see `PageHostingController`),
    /// which the shell draws in its own title band.
    static func page<V: View>(_ view: V) -> PlatformViewController {
        #if os(macOS)
        let host = PageHostingController(rootView: AnyView(environment(PageNavigationForwarder(content: view))))
        host.sizingOptions = []
        return host
        #else
        return controller(view)
        #endif
    }
}

#if os(macOS)
extension SwiftUIBridge {
    /// A bridged view that sizes its controller (sheet, popover, window) to
    /// the SwiftUI content.
    static func sizedController<V: View>(_ view: V) -> NSViewController {
        let host = NSHostingController(rootView: environment(view))
        host.sizingOptions = [.preferredContentSize]
        return host
    }
}

/// Forwards `NavigationLink(value: Destination)` pushes to `AppRouter`.
private struct PageNavigationForwarder<Content: View>: View {
    let content: Content

    var body: some View {
        NavigationStack(path: Binding(
            get: { [Destination]() },
            set: { path in
                guard let destination = path.last else { return }
                // Out of the update pass that set the path.
                DispatchQueue.main.async { AppRouter.shared.open(destination) }
            }
        )) {
            content
                // Registers the type so value links are live; never shown.
                .navigationDestination(for: Destination.self) { _ in EmptyView() }
        }
    }
}

/// A page whose SwiftUI `navigationTitle` can be bridged to the window title.
/// The shell lets only the top page do so, so a page loading underneath a
/// pushed one never retitles the window.
protocol WindowTitleBridging: AnyObject {
    var bridgesWindowTitle: Bool { get set }
}

final class PageHostingController: NSHostingController<AnyView>, WindowTitleBridging {
    var bridgesWindowTitle: Bool {
        get { sceneBridgingOptions.contains(.title) }
        set { sceneBridgingOptions = newValue ? [.title] : [] }
    }

    override init(rootView: AnyView) {
        super.init(rootView: rootView)
        sceneBridgingOptions = []
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
}
#endif
