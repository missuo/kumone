#if os(macOS)
import AppKit
import Combine

/// Sidebar geometry (`MacSidebarShell`): a fixed panel at the window's
/// leading edge with the page lying over it.
enum SidebarMetrics {
    /// The floating Liquid Glass sidebar is a macOS 26 look specifically.
    /// macOS 27 returned to the full-height sidebar that meets the window
    /// edges, like every release before 26 — so `#available(macOS 26, *)`
    /// alone would wrongly keep the floating panel on 27.
    static var usesFloatingGlass: Bool {
        if #available(macOS 27.0, *) { return false }
        if #available(macOS 26.0, *) { return true }
        return false
    }
    /// Liquid Glass floats inside the window only on macOS 26; every other
    /// release has the sidebar meet its edges.
    static var inset: CGFloat { usesFloatingGlass ? 8 : 0 }
    /// From the window's leading edge to the page's while the sidebar is
    /// open. The extra `inset` is the gutter between the floating glass panel
    /// and the page, so the page does not cover it (#229).
    static var span: CGFloat { Theme.Layout.sidebarWidth + 2 * inset }
    static var panelRadius: CGFloat { usesFloatingGlass ? 16 : 0 }
    /// From the page's leading edge to its title.
    static let titleInset: CGFloat = 20
    /// Align the back chevron with the system detail-column navigation.
    static let navigationInset: CGFloat = 14
    /// From the toggle to the title, when the page runs under the toggle.
    static let titleGapAfterToggle: CGFloat = 14
    /// Quick, settling without overshoot.
    static let slideTiming = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
    static let slideDuration: TimeInterval = 0.28
}

/// The main window's content: the fixed sidebar panel, and the page column
/// over it whose leading edge slides when the sidebar is shown or hidden.
/// The page column carries the navigation stack, the title band, the
/// ambient tint, the floating player bar and the right-hand panels; the
/// now-playing page and toasts lie over everything.
@MainActor
final class MainShellViewController: NSViewController {
    weak var windowChrome: MainWindowController? {
        didSet { applyNowPlayingChrome(initial: true) }
    }

    private let sidebar = SidebarViewController()
    private let sidebarPanel: SidebarPanelView
    private let pageColumn = PageColumnView()
    private let stack = PageStackController()
    private let band = PageTitleBand()
    private let ambient = AmbientTintView()
    private let playerBar = PlayerBarView()
    private let panels = PlayerPanelHost()
    private let nowPlaying = NowPlayingOverlay()
    private let toasts = ToastOverlayView()
    private let alerts = MainWindowAlerts()

    private(set) var isSidebarOpen = true
    private var isSliding = false
    /// While the sidebar slides, the page's content keeps the wider of its
    /// start and end widths (the column clips it), so it is laid out once
    /// instead of reflowing every frame — that reflow cost 9–18 ms a frame.
    private var slideContentWidth: CGFloat?
    private var slideEnd: DispatchWorkItem?
    private var toggleTrailingEdge: CGFloat = 0
    private var selection: SidebarItem = .home
    private var likedSongsRootID: Int?
    private var nowPlayingChromeTask: Task<Void, Never>?
    private var bag = CancellableBag()

    private var player: PlayerService { .shared }
    private var settings: SettingsManager { .shared }
    private var account: AccountStore { .shared }
    private var artworkStore: NowPlayingArtworkStore { .shared }

    override init(nibName: NSNib.Name?, bundle: Bundle?) {
        sidebarPanel = SidebarPanelView(content: sidebar.view)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let view = ShellView()
        view.onLayout = { [weak self] in self?.layoutShell() }
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(sidebar)
        addChild(stack)
        view.addSubview(sidebarPanel)
        view.addSubview(pageColumn)
        pageColumn.addSubview(stack.view)
        pageColumn.addSubview(ambient)
        pageColumn.addSubview(band)
        pageColumn.addSubview(playerBar)
        pageColumn.addSubview(panels)
        pageColumn.onLayout = { [weak self] in self?.layoutPageColumn() }
        nowPlaying.install(in: view)
        view.addSubview(toasts)

        sidebar.onSelect = { [weak self] item in self?.select(item) }
        stack.onTopChange = { [weak self] in self?.stackDidChange() }
        band.onBack = { [weak self] in self?.goBack() }
        nowPlaying.onOpenDestination = { [weak self] destination in self?.openDestination(destination) }
        nowPlaying.chromeWindow = { [weak self] in self?.view.window }

        stack.setRoot(rootController(for: selection))
        sidebar.setSelection(selection)
        observe()
        start()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        alerts.window = view.window
        band.windowDidChange()
        stackDidChange()
    }

    // MARK: Layout

    private var bandHeight: CGFloat {
        guard let window = view.window else { return 52 }
        return max(0, window.frame.height - window.contentLayoutRect.height)
    }

    private var pageLeading: CGFloat { isSidebarOpen ? SidebarMetrics.span : 0 }

    private func layoutShell() {
        let bounds = view.bounds
        let inset = SidebarMetrics.inset
        sidebarPanel.frame = NSRect(x: inset, y: inset, width: Theme.Layout.sidebarWidth,
                                    height: max(0, bounds.height - 2 * inset))
        sidebarPanel.contentTop = bandHeight - inset
        if !isSliding {
            pageColumn.frame = NSRect(x: pageLeading, y: 0,
                                      width: max(0, bounds.width - pageLeading), height: bounds.height)
        } else {
            var frame = pageColumn.frame
            frame.size.height = bounds.height
            pageColumn.frame = frame
        }
        nowPlaying.layout(in: bounds)
        toasts.layout(in: bounds, top: bandHeight + 12)
    }

    private func layoutPageColumn() {
        let bounds = pageColumn.bounds
        let band = bandHeight
        let contentWidth = slideContentWidth.map { max($0, bounds.width) } ?? bounds.width
        stack.view.frame = NSRect(x: 0, y: band, width: contentWidth, height: max(0, bounds.height - band))
        ambient.frame = bounds
        self.band.frame = NSRect(x: 0, y: 0, width: bounds.width, height: band)
        updateBandTitleInset()
        let barHeight = Theme.Layout.playerBarHeight + Theme.Layout.playerBarBottomMargin
        playerBar.frame = NSRect(x: 0, y: bounds.height - barHeight - 0, width: bounds.width, height: barHeight)
        panels.frame = NSRect(x: 0, y: band + 12, width: bounds.width,
                              height: max(0, bounds.height - band - 12 - (Theme.Layout.playerChromeClearance + 10)))
    }

    /// Where the split view put the navigation: at the page's leading edge,
    /// or after the toggle when the page runs under it.
    private func updateBandTitleInset() {
        let columnX = pageColumn.frame.minX
        let wanted = max(columnX + (stack.canGoBack ? SidebarMetrics.navigationInset : SidebarMetrics.titleInset),
                         toggleTrailingEdge + SidebarMetrics.titleGapAfterToggle)
        band.leadingInset = wanted - columnX
    }

    func setToggleTrailingEdge(_ x: CGFloat) {
        guard abs(toggleTrailingEdge - x) > 0.5 else { return }
        toggleTrailingEdge = x
        updateBandTitleInset()
    }

    func windowKeyStateChanged() {
        band.windowDidChange()
    }

    // MARK: Sidebar

    func toggleSidebar() {
        isSidebarOpen.toggle()
        beginSlide()
        let target = NSRect(x: pageLeading, y: 0, width: max(0, view.bounds.width - pageLeading),
                            height: view.bounds.height)
        if isSidebarOpen { sidebarPanel.isHidden = false }
        sidebarPanel.alphaValue = 1
        slideContentWidth = max(pageColumn.frame.width, target.width)
        layoutPageColumn()
        stack.view.layoutSubtreeIfNeeded()
        #if DEBUG
        FramePacingProbe.shared.measure("sidebar", in: view, duration: SidebarMetrics.slideDuration - 0.02)
        #endif
        MacMotion.animate(duration: SidebarMetrics.slideDuration, timing: SidebarMetrics.slideTiming, {
            pageColumn.animator().frame = target
        })
    }

    private func beginSlide() {
        isSliding = true
        pageColumn.isSliding = true
        sidebarPanel.allowsInteraction = false
        slideEnd?.cancel()
        let finish = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isSliding = false
            self.pageColumn.isSliding = false
            self.slideContentWidth = nil
            self.layoutPageColumn()
            // Covered by the page while hidden; out of the way once it is.
            self.sidebarPanel.alphaValue = self.isSidebarOpen ? 1 : 0
            self.sidebarPanel.allowsInteraction = self.isSidebarOpen
            self.sidebarPanel.setAccessibilityElement(self.isSidebarOpen)
            self.view.needsLayout = true
            self.updateBandTitleInset()
        }
        slideEnd = finish
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: finish)
    }

    // MARK: Navigation

    private func select(_ item: SidebarItem) {
        guard item != selection else {
            // Re-selecting the current item returns to its root.
            if stack.canGoBack { stack.setRoot(rootController(for: item)) }
            return
        }
        selection = item
        sidebar.setSelection(item)
        stack.setRoot(rootController(for: item))
    }

    var canGoBack: Bool { stack.canGoBack }

    #if DEBUG
    func debugSelect(_ item: SidebarItem) { select(item) }

    /// Scrolls the top page's largest vertical scroll view to `y`.
    func debugScrollTopPage(to y: CGFloat) {
        guard let page = stack.topController?.view else { return }
        var best: NSScrollView?
        func visit(_ view: NSView) {
            if let scroll = view as? NSScrollView, scroll.hasVerticalScroller,
               scroll.frame.height > (best?.frame.height ?? 0) { best = scroll }
            view.subviews.forEach(visit)
        }
        visit(page)
        guard let scroll = best else { return }
        let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(y, maxY)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    var debugTopPage: NSViewController? { stack.topController }
    #endif

    func goBack() {
        stack.pop()
    }

    /// Push a destination, closing the now-playing page first if it is up.
    func openDestination(_ destination: Destination) {
        guard player.showNowPlaying else {
            stack.push(destination)
            return
        }
        nowPlaying.whenDismissed { [weak self] in self?.stack.push(destination) }
        player.showNowPlaying = false
    }

    func presentLogin() {
        guard presentedViewControllers?.isEmpty ?? true else { return }
        presentAsSheet(LoginViewController())
    }

    private func stackDidChange() {
        band.canGoBack = stack.canGoBack
        updateBandTitleInset()
    }

    private func rootController(for item: SidebarItem) -> NSViewController {
        likedSongsRootID = nil
        switch item {
        case .downloaded: return DownloadedMusicViewController()
        case .home: return HomeViewController()
        case .explore: return ExploreViewController()
        case .fm: return FMViewController()
        case .search: return SearchViewController(query: "")
        case .likedSongs:
            if let playlist = account.likedSongsPlaylist {
                likedSongsRootID = playlist.id
                return PlaylistDetailViewController(playlistID: playlist.id, isLikedList: true)
            }
            let prompt = LoginPromptViewController()
            prompt.title = String(localized: "我喜欢的音乐")
            return prompt
        case .daily: return DailySongsViewController()
        case .recents: return RecentsViewController()
        case .collections: return CollectionsViewController()
        case .podcasts: return PodcastsViewController()
        case .cloud: return CloudViewController()
        case .playlist(let id): return PlaylistDetailViewController(playlistID: id)
        }
    }

    // MARK: Observation

    private func observe() {
        player.$showNowPlaying
            .sinkDistinctOnMain { [weak self] show in self?.nowPlayingChanged(show) }
            .store(in: &bag)
        player.$currentTrack
            .map { $0 != nil }
            .sinkDistinctOnMain { [weak self] hasTrack in self?.updateArtworkNeeded(hasTrack: hasTrack) }
            .store(in: &bag)
        settings.$showMainWindowAmbientBackground
            .sinkDistinctOnMain { [weak self] show in self?.updateArtworkNeeded(ambient: show) }
            .store(in: &bag)
        settings.$showDesktopLyrics
            .sinkDistinctOnMain { DesktopLyricsController.shared.sync(with: $0) }
            .store(in: &bag)
        // The liked-songs page follows the account's liked list (`.id`).
        account.$userPlaylists
            .sinkOnMain { [weak self] _ in
                DispatchQueue.main.async { self?.refreshLikedSongsRoot() }
            }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: .showDownloadedMusic)
            .sinkOnMain { [weak self] _ in self?.showDownloadedMusic() }
            .store(in: &bag)
    }

    private func refreshLikedSongsRoot() {
        guard selection == .likedSongs,
              account.likedSongsPlaylist?.id != likedSongsRootID else { return }
        stack.setRoot(rootController(for: .likedSongs))
    }

    private func showDownloadedMusic() {
        player.showNowPlaying = false
        selection = .downloaded
        sidebar.setSelection(.downloaded)
        stack.setRoot(rootController(for: .downloaded))
    }

    private func updateArtworkNeeded(hasTrack: Bool? = nil, ambient: Bool? = nil) {
        let hasTrack = hasTrack ?? player.hasCurrentTrack
        let ambient = ambient ?? settings.showMainWindowAmbientBackground
        // Warm the cover as soon as a track loads: the now-playing page only
        // slides in smoothly when the artwork is already in memory.
        artworkStore.setArtworkNeeded(ambient || hasTrack)
    }

    private func start() {
        // The page can be up from the start (restored with the player state);
        // its toolbar items must step aside all the same, or the sidebar
        // toggle sits over the page's collapse chevron and takes its clicks.
        updateArtworkNeeded()
        DesktopLyricsController.shared.sync(with: settings.showDesktopLyrics)
        Task { @MainActor [weak self] in
            await DownloadManager.shared.start()
            if KumonePaths.isOfflineUITest { self?.select(.downloaded) }
            await AccountStore.shared.bootstrap()
        }
    }

    // MARK: Now playing chrome (#128)

    private func nowPlayingChanged(_ show: Bool) {
        nowPlaying.setPresented(show, animated: true)
        applyNowPlayingChrome(initial: false, show: show)
    }

    private func applyNowPlayingChrome(initial: Bool, show: Bool? = nil) {
        let show = show ?? player.showNowPlaying
        guard let chrome = windowChrome else { return }
        nowPlayingChromeTask?.cancel()
        chrome.setToolbarItemsFaded(show)
        if show {
            if initial {
                chrome.setToolbarItemsHidden(true)
                return
            }
            // Swap the toolbar's items away once the rising page covers them —
            // snapping them away at once reads as a glitch above the page. The
            // window buttons stay: this page is the whole window, so they are
            // its only way to close, dock or zoom it (#128).
            nowPlayingChromeTask = Task { @MainActor [weak chrome] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                chrome?.setToolbarItemsHidden(true)
            }
        } else {
            chrome.setToolbarItemsHidden(false)
        }
    }
}

// MARK: - Views

/// Calls back on every layout pass.
private final class ShellView: FlippedView {
    var onLayout: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }

    override func layout() {
        super.layout()
        onLayout?()
    }
}

/// The page column: opaque, so it covers the sidebar as its edge slides over
/// it. Nothing in it can be pointed at while it moves; every frame would
/// otherwise hit-test each hover region again.
final class PageColumnView: FlippedView {
    var onLayout: (() -> Void)?
    var isSliding = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isSliding ? nil : super.hitTest(point)
    }
}

/// The fixed sidebar under the window buttons and toggle: Liquid Glass with
/// a 16pt radius inset 8pt from the window on macOS 26 only; every other
/// release uses the full-height `.sidebar` material with a trailing hairline
/// before it (macOS 27 included). The list starts below the toolbar band
/// (`contentTop`); the panel itself runs up under the band.
final class SidebarPanelView: FlippedView {
    var contentTop: CGFloat = 44 { didSet { if contentTop != oldValue { needsLayout = true } } }
    var allowsInteraction = true
    private let background: NSView
    private let content: NSView
    private let clip = FlippedView()
    private let separator = NSBox()

    init(content: NSView) {
        self.content = content
        if SidebarMetrics.usesFloatingGlass, #available(macOS 26.0, *),
           !GlassBackgroundView.forcesMaterialFallback {
            let glass = NSGlassEffectView()
            glass.cornerRadius = SidebarMetrics.panelRadius
            background = glass
        } else {
            // The sidebar material samples the desktop, including the
            // system's inactive appearance and contrast/transparency settings.
            let visual = NSVisualEffectView()
            visual.material = .sidebar
            visual.blendingMode = .behindWindow
            visual.state = .followsWindowActiveState
            background = visual
        }
        super.init(frame: .zero)
        addSubview(background)
        // The account footer paints its own material down to the panel's
        // bottom edge; round it with the panel.
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        clip.layer?.cornerCurve = .continuous
        clip.layer?.cornerRadius = SidebarMetrics.panelRadius
        clip.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        addSubview(clip)
        clip.addSubview(content)
        if !SidebarMetrics.usesFloatingGlass {
            separator.boxType = .separator
            addSubview(separator)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        background.frame = bounds
        // Flipped view: the layer's max-Y corners are the bottom ones.
        clip.frame = NSRect(x: 0, y: contentTop, width: bounds.width, height: max(0, bounds.height - contentTop))
        content.frame = clip.bounds
        separator.frame = NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        allowsInteraction ? super.hitTest(point) : nil
    }
}

/// `LoginPrompt` for 我喜欢的音乐 while signed out.
private final class LoginPromptViewController: NSViewController {
    override func loadView() {
        let view = NSView()
        let icon = NSImageView(image: NSImage.symbol("heart.circle", pointSize: 48) ?? NSImage())
        icon.contentTintColor = .tertiaryLabelColor
        let label = NSTextField.label(String(localized: "登录后查看你喜欢的音乐"),
                                      font: .systemFont(ofSize: 13, weight: .bold))
        let button = NSButton(title: String(localized: "登录"), target: self, action: #selector(login))
        button.bezelStyle = .push
        button.bezelColor = NativeTheme.accent
        button.keyEquivalent = ""
        let stack = NSStackView(views: [icon, label, button])
        stack.orientation = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        self.view = view
    }

    @objc private func login() { AppRouter.shared.openLogin() }
}
#endif
