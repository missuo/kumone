#if os(macOS)
import AppKit

/// The Settings window (⌘,) with native toolbar panes and in-place detail pages.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let contentSize = NSSize(width: 580, height: 520)
    let navigation = SettingsNavigationController()

    init() {
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: Self.contentSize),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.contentViewController = navigation
        window.title = String(localized: "设置")
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.toolbarStyle = .preference
        window.center()
        super.init(window: window)
        window.delegate = self
        window.setFrameAutosaveName("KumoneSettingsWindow")
        navigation.attach(to: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Reopen the previous pane at its root.
    func windowWillClose(_ notification: Notification) {
        navigation.popToRoot()
    }
}

/// Its own class so debug snapshots can find it (`snapshot-class:SettingsWindow`).
final class SettingsWindow: NSWindow {}

enum SettingsPane: String, CaseIterable {
    case general, playback, appearance, lyrics, sources, account

    var title: String {
        switch self {
        case .general: String(localized: "通用")
        case .playback: String(localized: "播放设置")
        case .appearance: String(localized: "外观")
        case .lyrics: String(localized: "歌词")
        case .sources: String(localized: "音源")
        case .account: String(localized: "账号")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .playback: "play.circle"
        case .appearance: "circle.lefthalf.filled"
        case .lyrics: "quote.bubble"
        case .sources: "waveform"
        case .account: "person.crop.circle"
        }
    }

    var toolbarIdentifier: NSToolbarItem.Identifier { .init(rawValue) }
}

/// One stack for the current settings pane. The toolbar stays in place
/// while a detail page provides its own back button.
@MainActor
final class SettingsNavigationController: NSViewController, NSToolbarDelegate {
    private var pages: [NSViewController]
    private var roots: [SettingsPane: SettingsViewController]
    private var pane: SettingsPane
    private let container = NSView()
    private let backRow = NSView()
    private let toasts = ToastOverlayView()
    private weak var window: NSWindow?
    private static let panePreference = "macOSSettingsPane"
    private var titleObservation: NSKeyValueObservation?

    init() {
        let savedPane = UserDefaults.standard.string(forKey: Self.panePreference)
        let pane = savedPane.flatMap(SettingsPane.init(rawValue:)) ?? .general
        let root = SettingsViewController(pane: pane)
        self.pane = pane
        roots = [pane: root]
        pages = [root]
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let view = NSView(frame: NSRect(origin: .zero, size: SettingsWindowController.contentSize))
        let back = NSButton(title: String(localized: "返回"), target: self, action: #selector(goBack))
        back.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: nil)
        back.imagePosition = .imageLeading
        back.bezelStyle = .inline
        back.translatesAutoresizingMaskIntoConstraints = false
        backRow.addSubview(back)
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: backRow.leadingAnchor, constant: FormMetrics.pageInsets.left),
            back.topAnchor.constraint(equalTo: backRow.topAnchor, constant: 8),
            back.bottomAnchor.constraint(equalTo: backRow.bottomAnchor),
        ])
        let stack = NSStackView(views: [backRow, container])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        view.addPinned(stack)
        for row in [backRow, container] {
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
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
        let toolbar = NSToolbar(identifier: "KumoneSettingsPanesToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        toolbar.allowsDisplayModeCustomization = false
        toolbar.centeredItemIdentifiers = Set(SettingsPane.allCases.map(\.toolbarIdentifier))
        window.toolbar = toolbar
        updateChrome()
        fitWindow()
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

    func select(_ pane: SettingsPane) {
        guard pane != self.pane else {
            popToRoot()
            return
        }
        for page in pages.reversed() { hide(page) }
        let root = roots[pane] ?? SettingsViewController(pane: pane)
        roots[pane] = root
        pages = [root]
        self.pane = pane
        UserDefaults.standard.set(pane.rawValue, forKey: Self.panePreference)
        show(root)
    }

    private func show(_ page: NSViewController) {
        for child in children where child !== page {
            child.view.removeFromSuperview()
        }
        if page.parent !== self { addChild(page) }
        backRow.isHidden = pages.count < 2
        view.layoutSubtreeIfNeeded()
        page.view.frame = container.bounds
        page.view.autoresizingMask = [.width, .height]
        container.addSubview(page.view)
        titleObservation = page.observe(\.title, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateChrome() }
        }
        updateChrome()
        fitWindow()
    }

    private func hide(_ page: NSViewController) {
        page.view.removeFromSuperview()
        page.removeFromParent()
    }

    private func updateChrome() {
        window?.title = topPage.title ?? String(localized: "设置")
        window?.toolbar?.selectedItemIdentifier = pane.toolbarIdentifier
    }

    func refitWindow(for page: NSViewController) {
        guard topPage === page else { return }
        fitWindow()
    }

    private func fitWindow() {
        guard let window else { return }
        let size = SettingsWindowController.contentSize
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        let current = window.contentRect(forFrameRect: window.frame).size
        if current.width != size.width {
            var sized = window.frameRect(forContentRect: NSRect(origin: .zero,
                                                                size: NSSize(width: size.width, height: current.height)))
            sized.origin = NSPoint(x: topLeft.x, y: topLeft.y - sized.height)
            window.setFrame(sized, display: false)
        }
        let height = (topPage as? SettingsViewController)?.fittingHeight ?? size.height
        let fitted = NSSize(width: size.width, height: min(size.height, max(240, height)))
        let now = window.contentRect(forFrameRect: window.frame).size
        guard now != fitted else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: fitted))
        frame.origin = NSPoint(x: topLeft.x, y: topLeft.y - frame.height)
        window.setFrame(frame, display: true)
    }

    @objc private func goBack() { pop() }

    @objc private func selectPane(_ sender: NSToolbarItem) {
        if let pane = SettingsPane(rawValue: sender.itemIdentifier.rawValue) { select(pane) }
    }

    // MARK: NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarSelectableItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPane.allCases.map(\.toolbarIdentifier)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let pane = SettingsPane(rawValue: itemIdentifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = pane.title
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
        item.target = self
        item.action = #selector(selectPane(_:))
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
