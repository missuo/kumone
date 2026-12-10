#if os(macOS)
import AppKit
import Combine

/// The single main window: full-size content under a transparent unified
/// titlebar with the title hidden (the page draws its own, see
/// `PageTitleBand`). The toolbar carries only the sidebar toggle (fixed
/// beside the window buttons) and the capsule search field at the trailing
/// end; the sidebar panel and the page paint the band themselves.
///
/// Close / ⌘W order the window out instead of closing it, so the Dock icon
/// can always bring it back (#60/#63/#66/#70). While the immersive
/// now-playing page is up the toolbar *items* step aside but the toolbar
/// stays — it gives the titlebar the height that parks the window buttons at
/// their home position (#128) — except in full screen, where the toolbar
/// itself goes, or the system would pin it over the page.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private let root = MainRootViewController()
    var shell: MainShellViewController? { root.shell }
    #if DEBUG
    var debugRoot: MainRootViewController { root }
    var debugSuggestions: SearchSuggestionsController { suggestions }
    #endif

    private let toggleButton = IconButton(symbol: "sidebar.leading", size: 15, side: 32, height: 28,
                                          help: String(localized: "显示或隐藏边栏 (⌃⌘S)"))
    private let searchField = CapsuleSearchField()
    private lazy var suggestions = SearchSuggestionsController(field: searchField)
    private var toolbarItemsFaded = false
    private var toolbarItemsHidden = false
    private var bag = CancellableBag()

    private enum ItemID {
        static let sidebar = NSToolbarItem.Identifier("kumone.sidebarToggle")
        static let search = NSToolbarItem.Identifier("kumone.search")
    }

    init() {
        let window = MainAppWindow(
            contentRect: NSRect(x: 0, y: 0, width: Theme.Layout.defaultWindowWidth,
                                height: Theme.Layout.defaultWindowHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Kumone"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        // Listed by the Window menu's own "Kumone" entry instead.
        window.isExcludedFromWindowsMenu = true
        window.contentMinSize = NSSize(width: Theme.Layout.minWindowWidth,
                                       height: Theme.Layout.minWindowHeight)
        super.init(window: window)
        window.delegate = self

        let toolbar = NSToolbar(identifier: "kumone.main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        toggleButton.onPress = { [weak self] in self?.shell?.toggleSidebar() }
        toggleButton.tint = .secondaryLabelColor
        toggleButton.symbolWeight = .regular
        toggleButton.hoverFill = .primary(0.06)
        toggleButton.pressScale = 1
        toggleButton.postsFrameChangedNotifications = true
        // A pasted share link opens its page (#160); other text is searched
        // and remembered. The dropdown suggests as you type (#238).
        let search: (String) -> Void = { [weak self] text in
            SearchSubmission.submit(text) { self?.shell?.openDestination(.search($0)) }
        }
        searchField.onSubmit = search
        suggestions.onSearch = search

        window.contentViewController = root
        window.setContentSize(NSSize(width: Theme.Layout.defaultWindowWidth,
                                     height: Theme.Layout.defaultWindowHeight))
        if !window.setFrameUsingName("KumoneMainWindow") {
            window.center()
        }
        window.setFrameAutosaveName("KumoneMainWindow")

        observeWindow(window)
        toggleButton.isHidden = true
        searchField.isHidden = true
        root.onShellReady = { [weak self] shell in self?.shellDidLoad(shell) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func shellDidLoad(_ shell: MainShellViewController) {
        // The setup gate shows no toolbar items; the shell brings them.
        toggleButton.isHidden = false
        searchField.isHidden = false
        shell.windowChrome = self
        reportToggleEdge()
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ItemID.sidebar, .flexibleSpace, ItemID.search]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        // Plain views over the page, as the split view drew them: no Liquid
        // Glass platter behind either item.
        item.isBordered = false
        switch identifier {
        case ItemID.sidebar:
            item.view = toggleButton
            item.label = String(localized: "显示或隐藏边栏")
            item.isNavigational = true
        case ItemID.search:
            item.view = searchField
            item.label = String(localized: "搜索")
        default:
            return nil
        }
        return item
    }

    // MARK: Immersive chrome (#128)

    /// Fades the toolbar's items out as the immersive page starts to rise
    /// over them, and back in as it leaves.
    func setToolbarItemsFaded(_ faded: Bool) {
        guard faded != toolbarItemsFaded else { return }
        toolbarItemsFaded = faded
        let views: [NSView] = [toggleButton, searchField]
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MacMotion.reduceMotion ? 0 : (faded ? 0.15 : 0.3)
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for view in views { view.animator().alphaValue = faded ? 0 : 1 }
        }
    }

    /// Takes the toolbar's items out of the layout while the immersive page
    /// is up: a merely invisible item keeps its slot, and the sidebar
    /// toggle's slot sits right where the page parks its collapse chevron —
    /// it swallowed every click. The toolbar itself stays (window buttons at
    /// their home position) except in full screen.
    func setToolbarItemsHidden(_ hidden: Bool) {
        toolbarItemsHidden = hidden
        applyToolbarVisibility()
    }

    private func applyToolbarVisibility() {
        guard let window, let toolbar = window.toolbar else { return }
        for item in toolbar.items where item.isHidden != toolbarItemsHidden {
            item.isHidden = toolbarItemsHidden
        }
        let shouldBeVisible = !(toolbarItemsHidden && window.styleMask.contains(.fullScreen))
        if toolbar.isVisible != shouldBeVisible { toolbar.isVisible = shouldBeVisible }
        if !toolbarItemsHidden, !toolbarItemsFaded {
            for view in [toggleButton, searchField] as [NSView] where view.alphaValue < 1 {
                view.animator().alphaValue = 1
            }
        }
    }

    // MARK: Window state

    private func observeWindow(_ window: NSWindow) {
        let center = NotificationCenter.default
        for name in [NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                     NSWindow.didChangeOcclusionStateNotification] {
            center.publisher(for: name, object: window)
                .sinkOnMain { [weak self] _ in self?.refreshWindowVisibility() }
                .store(in: &bag)
        }
        // Full screen hands the titlebar and toolbar to a system window of
        // their own; re-assert the immersive state once that settles.
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            center.publisher(for: name, object: window)
                .sinkOnMain { [weak self] _ in
                    self?.applyToolbarVisibility()
                    self?.refreshWindowVisibility()
                    self?.reportToggleEdge()
                    self?.shell?.view.needsLayout = true
                }
                .store(in: &bag)
        }
        center.publisher(for: NSView.frameDidChangeNotification, object: toggleButton)
            .sinkOnMain { [weak self] _ in self?.reportToggleEdge() }
            .store(in: &bag)
    }

    /// Miniaturised, ordered out and fully occluded all mean nothing can see
    /// the page: its animations stand their clocks down, and a window in the
    /// Dock (or hidden) also has the now-playing page itself put away.
    func refreshWindowVisibility() {
        guard let window else { return }
        let onScreen = window.isVisible && !window.isMiniaturized
        MainWindowVisibility.shared.update(
            isVisible: onScreen && window.occlusionState.contains(.visible),
            isOnScreen: onScreen)
    }

    /// The toggle's trailing edge in window coordinates, so the page's title
    /// can stay clear of it (it moves in full screen, with no window buttons).
    private func reportToggleEdge() {
        guard toggleButton.window != nil else { return }
        let frame = toggleButton.convert(toggleButton.bounds, to: nil)
        shell?.setToggleTrailingEdge(frame.maxX)
    }

    func windowDidResize(_ notification: Notification) {
        reportToggleEdge()
        refreshWindowVisibility()
    }

    func windowDidBecomeKey(_ notification: Notification) { shell?.windowKeyStateChanged() }
    func windowDidResignKey(_ notification: Notification) { shell?.windowKeyStateChanged() }

    // Hide instead of close; the window lives for the whole session.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        refreshWindowVisibility()
        return false
    }
}

/// The main window. Ordering out (close) is the only way it leaves the
/// screen, so `MainWindowVisibility` follows it here too.
final class MainAppWindow: NSWindow {
    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        MainWindowVisibility.shared.update(isVisible: false, isOnScreen: false)
    }
}

/// Shows the first-launch upstream check until it is done, then the shell.
@MainActor
final class MainRootViewController: NSViewController {
    private(set) var shell: MainShellViewController?
    private var setup: UpstreamSetupViewController?
    var onShellReady: ((MainShellViewController) -> Void)? {
        didSet { if let shell { onShellReady?(shell) } }
    }
    private var bag = CancellableBag()

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: Theme.Layout.defaultWindowWidth,
                                    height: Theme.Layout.defaultWindowHeight))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if Self.isConfigured {
            showShell(animated: false)
        } else {
            let setup = UpstreamSetupViewController()
            self.setup = setup
            embed(setup)
            NotificationCenter.default.publisher(for: Upstream.didChange)
                .receive(on: RunLoop.main)
                .sinkOnMain { [weak self] _ in
                    guard Self.isConfigured else { return }
                    self?.showShell(animated: true)
                }
                .store(in: &bag)
        }
    }

    #if DEBUG
    func debugAnswerGate() { setup?.debugAnswer() }
    #endif

    private static var isConfigured: Bool { Upstream.isConfigured || KumonePaths.isOfflineUITest }

    private func embed(_ child: NSViewController) {
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.width, .height]
        view.addSubview(child.view)
    }

    private func showShell(animated: Bool) {
        guard shell == nil else { return }
        let shell = MainShellViewController()
        self.shell = shell
        embed(shell)
        if let setup {
            if animated, !MacMotion.reduceMotion {
                shell.view.alphaValue = 0
                MacMotion.animate(duration: 0.3, timing: CAMediaTimingFunction(name: .easeInEaseOut), {
                    shell.view.animator().alphaValue = 1
                    setup.view.animator().alphaValue = 0
                }, completion: {
                    setup.view.removeFromSuperview()
                    setup.removeFromParent()
                })
            } else {
                setup.view.removeFromSuperview()
                setup.removeFromParent()
            }
            self.setup = nil
        }
        onShellReady?(shell)
    }
}
#endif
