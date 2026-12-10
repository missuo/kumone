#if os(iOS)
import Combine
import SwiftUI
import UIKit

/// The iPad shell: a sidebar + detail split view, the desktop-style floating
/// player bar over the detail column and the lyrics/queue panel beside it.
final class IOSSplitShellController: UIViewController, UISplitViewControllerDelegate {
    let split = UISplitViewController(style: .doubleColumn)
    private let sidebar: SidebarViewController
    private let detail: UINavigationController
    private let player = PlayerService.shared
    private let account = AccountStore.shared
    private var bag = CancellableBag()

    private let ambientView = AmbientTintView()
    private var playerBarHost: UIViewController?
    private var panelHost: UIViewController?
    private var detailLeadingConstraints: [NSLayoutConstraint] = []

    init() {
        let initial: SidebarItem = KumonePaths.isOfflineUITest ? .downloaded : .home
        sidebar = SidebarViewController(selection: initial)
        detail = UINavigationController.shellStack(root: Self.rootController(for: initial))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var detailNavigationController: UINavigationController { detail }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let sidebarStack = UINavigationController(rootViewController: sidebar)
        sidebarStack.navigationBar.prefersLargeTitles = false
        split.setViewController(sidebarStack, for: .primary)
        split.setViewController(detail, for: .secondary)
        split.preferredDisplayMode = .oneBesideSecondary
        split.preferredSplitBehavior = .tile
        split.minimumPrimaryColumnWidth = 200
        split.preferredPrimaryColumnWidth = Theme.Layout.sidebarWidth
        split.maximumPrimaryColumnWidth = 280
        split.delegate = self
        embed(split)

        sidebar.onSelect = { [weak self] item in self?.show(item) }

        installDetailOverlays()

        account.$userPlaylists.map { _ in () }
            .merge(with: account.$profile.map { _ in () })
            .sinkOnMain { [weak self] in DispatchQueue.main.async { self?.refreshLikedRoot() } }
            .store(in: &bag)
    }

    // MARK: Detail pages

    private static func rootController(for item: SidebarItem) -> UIViewController {
        let controller: UIViewController
        switch item {
        case .downloaded: controller = SwiftUIBridge.controller(DownloadedMusicView())
        case .home: controller = SwiftUIBridge.controller(HomeView())
        case .explore: controller = SwiftUIBridge.controller(ExploreView())
        case .fm: controller = SwiftUIBridge.controller(FMView())
        // iPad search entry: SearchView's search bar lives in the detail's
        // navigation bar (#59).
        case .search: controller = SwiftUIBridge.controller(SearchView(query: ""))
        case .likedSongs:
            if let playlist = AccountStore.shared.likedSongsPlaylist {
                controller = SwiftUIBridge.controller(PlaylistDetailView(playlistID: playlist.id, isLikedList: true))
            } else {
                controller = LikedSongsLoginPromptController()
            }
        case .daily: controller = SwiftUIBridge.controller(DailySongsView())
        case .recents: controller = SwiftUIBridge.controller(RecentsView())
        case .collections: controller = SwiftUIBridge.controller(CollectionsView())
        case .cloud: controller = SwiftUIBridge.controller(CloudView())
        case .playlist(let id): controller = SwiftUIBridge.controller(PlaylistDetailView(playlistID: id))
        }
        controller.sidebarItem = item
        return controller
    }

    private func show(_ item: SidebarItem) {
        // Picking a sidebar entry starts its stack from the root.
        detail.setViewControllers([Self.rootController(for: item)], animated: false)
        if split.isCollapsed { split.show(.secondary) }
    }

    /// The liked-songs page depends on the account; rebuild its root when
    /// the playlist appears (login) or goes away (logout).
    private func refreshLikedRoot() {
        guard sidebar.selection == .likedSongs, let root = detail.viewControllers.first else { return }
        let showsPrompt = root is LikedSongsLoginPromptController
        if showsPrompt == (account.likedSongsPlaylist == nil) { return }
        detail.setViewControllers([Self.rootController(for: .likedSongs)], animated: false)
    }

    func open(_ destination: Destination) {
        detail.pushDestination(destination)
        if split.isCollapsed { split.show(.secondary) }
    }

    // MARK: Player chrome

    private func installDetailOverlays() {
        // Ambient tint over the detail column only.
        ambientView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(ambientView)

        let bar = SwiftUIBridge.controller(PlayerBar())
        addChild(bar)
        bar.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar.view)
        bar.didMove(toParent: self)
        playerBarHost = bar

        let panel = SwiftUIBridge.controller(IPadPlayerPanel())
        addChild(panel)
        panel.view.translatesAutoresizingMaskIntoConstraints = false
        panel.view.isHidden = true
        view.addSubview(panel.view)
        panel.didMove(toParent: self)
        panelHost = panel

        // The detail column's leading edge (the split view lays its columns
        // out by frame, so follow it with constants rather than constraints
        // into its private hierarchy).
        let ambientLeading = ambientView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let barLeading = bar.view.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        detailLeadingConstraints = [ambientLeading, barLeading]
        NSLayoutConstraint.activate([
            ambientLeading,
            ambientView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ambientView.topAnchor.constraint(equalTo: view.topAnchor),
            ambientView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            barLeading,
            bar.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            bar.view.heightAnchor.constraint(equalToConstant: Theme.Layout.playerChromeClearance),

            panel.view.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            panel.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            panel.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                                               constant: -(Theme.Layout.playerChromeClearance + 10)),
            panel.view.widthAnchor.constraint(equalToConstant: 340),
        ])
        // Pages clear the floating bar through their safe area.
        detail.additionalSafeAreaInsets.bottom = Theme.Layout.playerChromeClearance

        player.$activePanel
            .map { $0 != nil }
            .sinkDistinctOnMain { [weak self] visible in self?.setPanelVisible(visible) }
            .store(in: &bag)
    }

    private func setPanelVisible(_ visible: Bool) {
        guard let panel = panelHost?.view else { return }
        let offscreen = CGAffineTransform(translationX: 356, y: 0)
        if visible {
            panel.isHidden = false
            panel.transform = offscreen
            panel.alpha = 0
        }
        let animations = {
            panel.transform = visible ? .identity : offscreen
            panel.alpha = visible ? 1 : 0
        }
        guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else {
            animations()
            panel.isHidden = !visible
            return
        }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState],
                       animations: animations) { _ in
            if !visible, self.player.activePanel == nil { panel.isHidden = true }
        }
    }

    /// Where the detail column starts for a display mode.
    private func detailLeading(for mode: UISplitViewController.DisplayMode) -> CGFloat {
        guard !split.isCollapsed else { return 0 }
        switch mode {
        case .oneBesideSecondary, .twoBesideSecondary: return split.primaryColumnWidth
        default: return 0
        }
    }

    private func updateDetailLeading(_ leading: CGFloat) {
        for constraint in detailLeadingConstraints where constraint.constant != leading {
            constraint.constant = leading
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateDetailLeading(detailLeading(for: split.displayMode))
    }

    // MARK: UISplitViewControllerDelegate

    func splitViewController(_ svc: UISplitViewController, willChangeTo displayMode: UISplitViewController.DisplayMode) {
        let leading = detailLeading(for: displayMode)
        if let coordinator = svc.transitionCoordinator {
            coordinator.animate(alongsideTransition: { _ in
                self.updateDetailLeading(leading)
                self.view.layoutIfNeeded()
            })
        } else {
            updateDetailLeading(leading)
        }
    }

    func splitViewController(_ svc: UISplitViewController,
                             topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column)
        -> UISplitViewController.Column {
        .secondary
    }
}

/// The lyrics / queue side panel (`PlayerChromeModifier.rightPanel`).
private struct IPadPlayerPanel: View {
    @EnvironmentObject private var player: PlayerService

    var body: some View {
        Group {
            switch player.activePanel {
            case .lyrics: LyricsPanel()
            case .queue: QueuePanel()
            case nil: Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
}

/// `MainWindow.loginPrompt`: shown for 我喜欢的音乐 while signed out.
private final class LikedSongsLoginPromptController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let icon = UIImageView(image: UIImage(systemName: "heart.circle",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 48)))
        icon.tintColor = .tertiaryLabel
        let label = UILabel()
        label.text = String(localized: "登录后查看你喜欢的音乐")
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        var config = UIButton.Configuration.borderedProminent()
        config.title = String(localized: "登录")
        config.baseBackgroundColor = NativeTheme.accent
        let button = UIButton(configuration: config)
        button.addAction(UIAction { _ in AppRouter.shared.openLogin() }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [icon, label, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
        ])
    }
}

extension UIViewController {
    private static var sidebarItemKey: UInt8 = 0

    private final class SidebarItemBox {
        let item: SidebarItem
        init(_ item: SidebarItem) { self.item = item }
    }

    /// The sidebar entry a detail root shows.
    var sidebarItem: SidebarItem? {
        get { (objc_getAssociatedObject(self, &Self.sidebarItemKey) as? SidebarItemBox)?.item }
        set { objc_setAssociatedObject(self, &Self.sidebarItemKey, newValue.map(SidebarItemBox.init),
                                       .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}
#endif
