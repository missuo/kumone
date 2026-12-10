#if os(iOS)
import Combine
import ObjectiveC
import UIKit

/// iPhone tabs.
enum IOSTab: String, Hashable, CaseIterable {
    case home, explore, fm, search, library

    var title: String {
        switch self {
        case .home: return String(localized: "推荐")
        case .explore: return String(localized: "精选")
        case .fm: return String(localized: "漫游")
        case .search: return String(localized: "搜索")
        case .library: return String(localized: "我的")
        }
    }

    /// Symbol on the iOS 26 system tab bar.
    var systemImage: String {
        switch self {
        case .home: return "house"
        case .explore: return "square.grid.2x2"
        case .fm: return "wave.3.right.circle"
        case .search: return "magnifyingglass"
        case .library: return "person.crop.circle"
        }
    }

    /// Symbol on the pre-26 floating glass bar (drawn filled when possible).
    var legacyIcon: String {
        self == .fm ? "dot.radiowaves.left.and.right" : systemImage
    }
}

extension UIViewController {
    private static var destinationKey: UInt8 = 0

    private final class DestinationBox {
        let destination: Destination
        init(_ destination: Destination) { self.destination = destination }
    }

    /// The navigation destination this controller shows, when pushed by the shell.
    var shownDestination: Destination? {
        get { (objc_getAssociatedObject(self, &Self.destinationKey) as? DestinationBox)?.destination }
        set { objc_setAssociatedObject(self, &Self.destinationKey, newValue.map(DestinationBox.init),
                                       .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

extension UINavigationController {
    /// Pushes the destination's page unless it is already on top.
    func pushDestination(_ destination: Destination, animated: Bool = true) {
        guard topViewController?.shownDestination != destination else { return }
        let controller = DestinationControllers.make(destination)
        controller.shownDestination = destination
        pushViewController(controller, animated: animated)
    }

    /// A navigation controller for a shell column, large titles on like
    /// SwiftUI's `NavigationStack` root.
    static func shellStack(root: UIViewController) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: root)
        navigation.navigationBar.prefersLargeTitles = true
        navigation.view.backgroundColor = .systemBackground
        return navigation
    }
}

/// The iPhone shell: a `UITabBarController` with one navigation stack per tab.
/// iOS 26+ shows the system Liquid Glass tab bar (minimizing on scroll) with
/// the mini player as its bottom accessory; earlier systems hide the system
/// bar and float the custom glass tab bar and mini player over the content,
/// insetting the pages' safe area to clear them.
final class IOSPhoneShellController: UIViewController, UITabBarControllerDelegate {
    let tabController = UITabBarController()
    private var stacks: [IOSTab: UINavigationController] = [:]
    private let player = PlayerService.shared
    private var bag = CancellableBag()
    private let ambientView = AmbientTintView()

    private let settings = SettingsManager.shared
    /// The tabs on screen (#110: 精选, 漫游 and 搜索 can be turned off).
    private var visibleTabs: [IOSTab] = []
    /// One `UITab` per tab, kept so a rebuilt tab list reuses them (iOS 26).
    private var systemTabs: [IOSTab: AnyObject] = [:]
    private lazy var searchBarButton: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [weak self] _ in
            self?.stacks[.home]?.pushDestination(.search(""))
        })
        item.accessibilityLabel = IOSTab.search.title
        item.accessibilityIdentifier = "home-search-button"
        return item
    }()

    // iOS < 26 chrome
    private var glassBar: GlassTabBarView?
    private var chromeStack: UIStackView?
    private var legacyMiniPlayer: IOSMiniPlayerView?
    private var legacyMiniContainer: UIView?

    // iOS 26 accessory
    private var accessoryMiniPlayer: IOSMiniPlayerView?

    var selectedNavigationController: UINavigationController? {
        tabController.selectedViewController as? UINavigationController
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        for tab in IOSTab.allCases {
            let root = Self.rootController(for: tab)
            root.navigationItem.title = tab.title
            let stack = UINavigationController.shellStack(root: root)
            stack.tabBarItem = UITabBarItem(title: tab.title, image: UIImage(systemName: tab.systemImage), tag: 0)
            stacks[tab] = stack
        }

        tabController.delegate = self
        visibleTabs = Self.tabs(explore: settings.showExploreTab, fm: settings.showFMTab, search: settings.showSearchTab)
        if #available(iOS 26.0, *) {
            configureSystemTabs()
        } else {
            configureLegacyTabs()
        }
        embed(tabController)

        if #available(iOS 26.0, *) {} else { installLegacyChrome() }
        updateSearchButton()
        Publishers.CombineLatest3(settings.$showExploreTab, settings.$showFMTab, settings.$showSearchTab)
            .dropFirst()
            .map { Self.tabs(explore: $0, fm: $1, search: $2) }
            .sinkDistinctOnMain { [weak self] tabs in self?.applyTabs(tabs) }
            .store(in: &bag)
        // Laid over everything, chrome included, like the SwiftUI overlay.
        view.addPinnedSubview(ambientView)

        player.$currentTrack
            .map { $0 != nil }
            .sinkDistinctOnMain { [weak self] hasTrack in
                // `@Published` fires in willSet: build the player once the
                // track is stored, so it reads the new one.
                DispatchQueue.main.async { self?.updateMiniPlayer(hasTrack: hasTrack) }
            }
            .store(in: &bag)
        #if DEBUG
        DispatchQueue.main.async { [weak self] in self?.debugStart() }
        #endif
    }

    #if DEBUG
    /// `KUMONE_DEBUG_START=<tab>` or `<tab>/<destination>` (e.g.
    /// `home/artist:6452`, `explore`, `library/collections`) opens a page at
    /// launch, for screenshots without UI automation.
    private func debugStart() {
        guard let start = ProcessInfo.processInfo.environment["KUMONE_DEBUG_START"] else { return }
        let parts = start.split(separator: "/").map(String.init)
        guard let tab = IOSTab(rawValue: parts[0]) else { return }
        select(tab)
        guard parts.count > 1 else { return }
        let target = parts[1].split(separator: ":").map(String.init)
        let id = target.count > 1 ? Int(target[1]) : nil
        let destination: Destination?
        switch target[0] {
        case "artist": destination = id.map { .artist($0) }
        case "artistsongs": destination = id.map { .artistSongs(id: $0, name: "") }
        case "playlist": destination = id.map { .playlist($0) }
        case "album": destination = id.map { .album($0) }
        case "toplists": destination = .toplists
        case "collections": destination = .collections
        case "podcasts": destination = .podcasts
        case "radio": destination = id.map { .radio($0) }
        case "search": destination = target.count > 1 ? .search(target[1]) : nil
        default: destination = nil
        }
        if let destination { stacks[tab]?.pushDestination(destination, animated: false) }
    }
    #endif

    private static func rootController(for tab: IOSTab) -> UIViewController {
        switch tab {
        case .home: return HomeViewController()
        case .explore: return ExploreViewController()
        case .fm: return FMViewController()
        case .search: return SearchViewController(query: "")
        case .library: return IOSLibraryViewController()
        }
    }

    // MARK: Navigation

    func open(_ destination: Destination) {
        selectedNavigationController?.pushDestination(destination)
    }

    // MARK: Tab customization (#110)

    /// 推荐 and 我的 always show; search keeps its place before 我的 (after it
    /// on iOS 26, where it is the system search tab).
    private static func tabs(explore: Bool, fm: Bool, search: Bool) -> [IOSTab] {
        IOSTab.allCases.filter { tab in
            switch tab {
            case .explore: return explore
            case .fm: return fm
            case .search: return search
            case .home, .library: return true
            }
        }
    }

    /// The tab whose stack is selected now.
    private var selectedTab: IOSTab? {
        guard let selected = tabController.selectedViewController else { return nil }
        return stacks.first { $0.value === selected }?.key
    }

    /// Rebuilds the tab list live. The per-tab navigation stacks are kept,
    /// so a tab that stays keeps its pushed pages; a tab that goes away
    /// hands the selection to 推荐.
    private func applyTabs(_ tabs: [IOSTab]) {
        guard tabs != visibleTabs else { return }
        let previous = selectedTab ?? .home
        visibleTabs = tabs
        let selection = tabs.contains(previous) ? previous : .home
        if #available(iOS 26.0, *) {
            tabController.setTabs(systemTabList(), animated: view.window != nil)
            if let tab = systemTabs[selection] as? UITab { tabController.selectedTab = tab }
        } else {
            tabController.setViewControllers(tabs.map { stacks[$0]! }, animated: false)
            tabController.selectedViewController = stacks[selection]
            rebuildGlassBar(selection: selection)
        }
        updateSearchButton()
    }

    /// Without a search tab, search lives behind a magnifying glass in
    /// 推荐's navigation bar.
    private func updateSearchButton() {
        guard let home = stacks[.home]?.viewControllers.first else { return }
        var items = home.navigationItem.rightBarButtonItems ?? []
        items.removeAll { $0 === searchBarButton }
        if !visibleTabs.contains(.search) { items.insert(searchBarButton, at: 0) }
        home.navigationItem.rightBarButtonItems = items.isEmpty ? nil : items
    }

    // MARK: iOS 26 system tab bar

    @available(iOS 26.0, *)
    private func systemTabList() -> [UITab] {
        // The system search tab sits apart at the trailing end.
        let ordered = visibleTabs.filter { $0 != .search } + (visibleTabs.contains(.search) ? [.search] : [])
        return ordered.map { tab in
            if let existing = systemTabs[tab] as? UITab { return existing }
            let stack = stacks[tab]!
            let made: UITab
            if tab == .search {
                let search = UISearchTab { _ in stack }
                search.title = IOSTab.search.title
                made = search
            } else {
                made = UITab(title: tab.title, image: UIImage(systemName: tab.systemImage),
                             identifier: tab.rawValue) { _ in stack }
            }
            systemTabs[tab] = made
            return made
        }
    }

    @available(iOS 26.0, *)
    private func configureSystemTabs() {
        tabController.tabs = systemTabList()
        tabController.tabBarMinimizeBehavior = .onScrollDown
    }

    private var hasMiniPlayer = false

    private func updateMiniPlayer(hasTrack: Bool) {
        guard hasTrack != hasMiniPlayer else { return }
        hasMiniPlayer = hasTrack
        if #available(iOS 26.0, *) {
            // Attach the accessory only while something is loaded: an empty
            // accessory still renders a translucent platter (#35).
            if hasTrack {
                let mini = accessoryMiniPlayer ?? IOSMiniPlayerView(presentation: .bottomAccessory)
                accessoryMiniPlayer = mini
                tabController.setBottomAccessory(UITabAccessory(contentView: mini), animated: view.window != nil)
            } else {
                tabController.setBottomAccessory(nil, animated: view.window != nil)
            }
        } else {
            setLegacyMiniPlayerVisible(hasTrack, animated: view.window != nil)
        }
    }

    // MARK: Pre-26 floating chrome

    private func configureLegacyTabs() {
        // Same order as the glass bar.
        tabController.viewControllers = visibleTabs.map { stacks[$0]! }
        if #available(iOS 18.0, *) {
            tabController.isTabBarHidden = true
        } else {
            tabController.tabBar.isHidden = true
        }
    }

    private func makeGlassBar(selection: IOSTab) -> GlassTabBarView {
        let items: [GlassTabBarView.Item] = visibleTabs.map {
            .init(tab: $0, title: $0.title, icon: $0.legacyIcon)
        }
        let bar = GlassTabBarView(items: items, selection: selection)
        bar.onSelect = { [weak self] tab in self?.select(tab) }
        bar.onReselect = { [weak self] tab in self?.stacks[tab]?.popToRootViewController(animated: true) }
        return bar
    }

    /// The glass bar's items are fixed at creation: swap in a new bar.
    private func rebuildGlassBar(selection: IOSTab) {
        guard let chromeStack, let old = glassBar else { return }
        let bar = makeGlassBar(selection: selection)
        let index = chromeStack.arrangedSubviews.firstIndex(of: old) ?? chromeStack.arrangedSubviews.count
        old.removeFromSuperview()
        chromeStack.insertArrangedSubview(bar, at: index)
        glassBar = bar
    }

    private func installLegacyChrome() {
        let bar = makeGlassBar(selection: .home)
        glassBar = bar

        let mini = IOSMiniPlayerView(presentation: .legacyOverlay)
        legacyMiniPlayer = mini
        let miniContainer = UIView()
        miniContainer.addPinnedSubview(mini, insets: UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12))
        mini.heightAnchor.constraint(equalToConstant: Theme.Layout.FloatingChrome.miniPlayerHeight).isActive = true
        miniContainer.isHidden = true
        miniContainer.alpha = 0
        legacyMiniContainer = miniContainer

        let stack = UIStackView(arrangedSubviews: [miniContainer, bar])
        chromeStack = stack
        stack.axis = .vertical
        stack.spacing = Theme.Layout.FloatingChrome.barSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                                          constant: -Theme.Layout.FloatingChrome.bottomMargin),
        ])
        updateLegacySafeArea()
    }

    private func select(_ tab: IOSTab) {
        guard let stack = stacks[tab] else { return }
        tabController.selectedViewController = stack
    }

    private func setLegacyMiniPlayerVisible(_ visible: Bool, animated: Bool) {
        guard let container = legacyMiniContainer else { return }
        let offset = Theme.Layout.FloatingChrome.miniPlayerHeight + Theme.Layout.FloatingChrome.barSpacing
        let changes = {
            container.isHidden = !visible
            container.alpha = visible ? 1 : 0
            container.transform = visible ? .identity : CGAffineTransform(translationX: 0, y: offset)
            self.updateLegacySafeArea()
            self.view.layoutIfNeeded()
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            changes()
            return
        }
        if visible { container.transform = CGAffineTransform(translationX: 0, y: offset) }
        // AppAnimation.standard: 0.25s ease-in-out.
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState],
                       animations: changes)
    }

    /// Pages clear the floating bars through their safe area.
    private func updateLegacySafeArea() {
        let chrome = Theme.Layout.FloatingChrome.self
        var bottom = chrome.tabBarHeight + chrome.bottomMargin
        if hasMiniPlayer { bottom += chrome.miniPlayerHeight + chrome.barSpacing }
        tabController.additionalSafeAreaInsets.bottom = bottom
    }

    // MARK: UITabBarControllerDelegate

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        if let tab = stacks.first(where: { $0.value === viewController })?.key {
            glassBar?.setSelection(tab, animated: true)
        }
    }
}
#endif
