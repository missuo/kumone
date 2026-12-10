#if os(macOS)
import AppKit
import Combine

/// The Settings window (⌘,): a fixed 520×620 grouped form, as the SwiftUI
/// `Settings` scene drew it, with sub-pages (存储空间, 快捷键, a custom
/// source) pushed in place. The compact titlebar carries the back button and
/// the page title. Closing the window returns it to the root page.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let contentSize = NSSize(width: 520, height: 620)
    let navigation = SettingsNavigationController(root: SettingsViewController())

    init() {
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: Self.contentSize),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.contentViewController = navigation
        window.title = String(localized: "设置")
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.toolbarStyle = .unifiedCompact
        window.center()
        super.init(window: window)
        window.delegate = self
        navigation.attach(to: window)
        // The saved frame places the window; its size is always the form's,
        // whatever an older build (or the toolbar) left behind.
        window.setFrameAutosaveName("KumoneSettingsWindow")
        let top = window.frame.maxY
        window.setContentSize(Self.contentSize)
        window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Settings scenes retained their view state when closed; the path was
    /// reset on close, so reopening shows the root page.
    func windowWillClose(_ notification: Notification) {
        navigation.popToRoot()
    }
}

/// Its own class so debug snapshots can find it (`snapshot-class:SettingsWindow`).
final class SettingsWindow: NSWindow {}

/// A page stack inside the Settings window: one page shown at a time, the
/// window title following the top page, and a back button in the toolbar
/// while a sub-page is up. Toasts show over the page.
@MainActor
final class SettingsNavigationController: NSViewController, NSToolbarDelegate {
    private(set) var pages: [NSViewController]
    private let container = NSView()
    private let toasts = ToastOverlayView()
    private weak var window: NSWindow?
    private var backItem: NSToolbarItem?
    private static let backIdentifier = NSToolbarItem.Identifier("settings.back")
    private var titleObservation: NSKeyValueObservation?

    init(root: NSViewController) {
        pages = [root]
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let view = NSView(frame: NSRect(origin: .zero, size: SettingsWindowController.contentSize))
        container.frame = view.bounds
        container.autoresizingMask = [.width, .height]
        view.addSubview(container)
        toasts.autoresizingMask = [.width, .height]
        view.addSubview(toasts)
        self.view = view
        show(pages[0])
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        toasts.layout(in: view.bounds, top: 12)
    }

    var topPage: NSViewController { pages[pages.count - 1] }

    func attach(to window: NSWindow) {
        self.window = window
        let toolbar = NSToolbar(identifier: "KumoneSettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        updateChrome()
    }

    func push(_ page: NSViewController) {
        pages.append(page)
        show(page)
    }

    func pop() {
        guard pages.count > 1 else { return }
        let page = pages.removeLast()
        hide(page)
        show(topPage)
    }

    func popToRoot() {
        guard pages.count > 1 else { return }
        for page in pages.dropFirst().reversed() { hide(page) }
        pages = [pages[0]]
        show(topPage)
    }

    private func show(_ page: NSViewController) {
        for child in children where child !== page {
            child.view.removeFromSuperview()
        }
        if page.parent !== self { addChild(page) }
        page.view.frame = container.bounds
        page.view.autoresizingMask = [.width, .height]
        container.addSubview(page.view)
        titleObservation = page.observe(\.title, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateChrome() }
        }
        updateChrome()
    }

    private func hide(_ page: NSViewController) {
        page.view.removeFromSuperview()
        page.removeFromParent()
    }

    private func updateChrome() {
        window?.title = topPage.title ?? String(localized: "设置")
        backItem?.isHidden = pages.count < 2
    }

    @objc private func goBack() { pop() }

    // MARK: NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.backIdentifier]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.backIdentifier]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard itemIdentifier == Self.backIdentifier else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = String(localized: "返回")
        item.toolTip = String(localized: "返回")
        item.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: String(localized: "返回"))
        item.isNavigational = true
        item.isBordered = true
        item.target = self
        item.action = #selector(goBack)
        item.isHidden = pages.count < 2
        backItem = item
        return item
    }

    // ⌘[ goes back, as in the main window.
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "[" {
            pop()
            return
        }
        super.keyDown(with: event)
    }
}

extension NSViewController {
    /// The Settings window's page stack this page is shown in.
    var settingsNavigation: SettingsNavigationController? {
        var current: NSViewController? = parent
        while let controller = current {
            if let navigation = controller as? SettingsNavigationController { return navigation }
            current = controller.parent
        }
        return nil
    }
}
#endif
