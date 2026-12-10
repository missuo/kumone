#if os(macOS)
// 播客 on macOS (#133): 我的播客 — a grid of the podcasts the listener
// subscribes to (a sign-in prompt signed out) — then shelves of 精选播客 and
// 热门播客. One `NSCollectionView` (`CardGridLayout`): the 我的播客 title is
// its header, the grid its items, and the states and shelves its footer.
// Signing in or out and subscribing elsewhere reload 我的播客. Data:
// `PodcastsPageModel`.
import AppKit
import Combine

@MainActor
final class PodcastsViewController: NSViewController {
    private let model = PodcastsPageModel()
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?
    private var lastLoggedIn: Bool?

    private var scrollView: NSScrollView!
    private var collectionView: NSCollectionView!
    private var dataSource: NSCollectionViewDiffableDataSource<Int, CoverCardModel>!
    private let layout = CardGridLayout(itemHeight: CoverCardView.height(titleLines: 2, hasSubtitle: true))
    private let header = FlippedView()
    private let mineHeader = SectionHeaderView(title: String(localized: "我的播客"))
    private let footer = FlippedView()
    private let footerStack = NSStackView()
    private let stateSlot = FlippedView()
    private var stateKey: String?
    private var stateHeight: CGFloat = 0
    private let recommendedShelf = ShelfView(title: String(localized: "精选播客"),
                                             rowHeight: Theme.Layout.coverShelfHeight)
    private let hotShelf = ShelfView(title: String(localized: "热门播客"), rowHeight: Theme.Layout.coverShelfHeight)
    private let shelvesState = FlippedView()
    private var shelvesStateKey: String?
    private var footerTop: NSLayoutConstraint!

    private static var headerHeight: CGFloat {
        Theme.Layout.pageTopPadding + SectionHeaderView.height + Theme.Layout.sectionHeaderSpacing + 6
    }

    private static var shelfHeight: CGFloat {
        SectionHeaderView.height + Theme.Layout.sectionHeaderSpacing + Theme.Layout.coverShelfHeight
            + 2 * ShelfView.verticalPadding
    }

    override func loadView() {
        view = FlippedView()
        title = String(localized: "播客")
        (scrollView, collectionView) = CardGridPage.makeCollectionView(layout: layout)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addPinned(scrollView)

        mineHeader.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(mineHeader)
        NSLayoutConstraint.activate([
            mineHeader.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: Theme.Layout.contentInset),
            mineHeader.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -Theme.Layout.contentInset),
            mineHeader.topAnchor.constraint(equalTo: header.topAnchor, constant: Theme.Layout.pageTopPadding),
        ])
        layout.headerReferenceSize = NSSize(width: 1, height: Self.headerHeight)

        footerStack.orientation = .vertical
        footerStack.alignment = .leading
        footerStack.spacing = Theme.Layout.sectionSpacing
        footerStack.detachesHiddenViews = true
        for section in [stateSlot, recommendedShelf, hotShelf, shelvesState] as [NSView] {
            section.translatesAutoresizingMaskIntoConstraints = false
            footerStack.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: footerStack.widthAnchor).isActive = true
            section.isHidden = true
        }
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(footerStack)
        footerTop = footerStack.topAnchor.constraint(equalTo: footer.topAnchor, constant: Theme.Layout.sectionSpacing)
        NSLayoutConstraint.activate([
            footerStack.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            footerStack.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            footerTop,
        ])

        collectionView.register(CenteredCoverCardItem.self, forItemWithIdentifier: CenteredCoverCardItem.identifier)
        for (kind, identifier) in [(NSCollectionView.elementKindSectionHeader, ContainerSupplementaryView.headerIdentifier),
                                   (NSCollectionView.elementKindSectionFooter, ContainerSupplementaryView.footerIdentifier)] {
            collectionView.register(ContainerSupplementaryView.self, forSupplementaryViewOfKind: kind, withIdentifier: identifier)
        }
        dataSource = NSCollectionViewDiffableDataSource<Int, CoverCardModel>(collectionView: collectionView) {
            collectionView, indexPath, card in
            let cell = collectionView.makeItem(withIdentifier: CenteredCoverCardItem.identifier, for: indexPath)
            (cell as? CenteredCoverCardItem)?.configure(with: card, size: Theme.Layout.cardSize)
            return cell
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard let self else { return nil }
            let isHeader = kind == NSCollectionView.elementKindSectionHeader
            let view = collectionView.makeSupplementaryView(
                ofKind: kind,
                withIdentifier: isHeader ? ContainerSupplementaryView.headerIdentifier : ContainerSupplementaryView.footerIdentifier,
                for: indexPath) as? ContainerSupplementaryView
            view?.host(isHeader ? self.header : self.footer)
            return view
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: model, model.subscribed) { [weak self] in self?.render() }.store(in: &bag)
        coalescedChanges(of: account) { [weak self] in self?.accountChanged() }.store(in: &bag)
        NotificationCenter.default.publisher(for: .podcastSubscriptionsChanged)
            .sinkOnMain { [weak self] _ in
                guard let self else { return }
                self.model.reloadSubscribed(loggedIn: self.account.isLoggedIn)
            }
            .store(in: &bag)
        render()
        accountChanged()
    }

    deinit { loadTask?.cancel() }

    private func accountChanged() {
        let loggedIn = account.isLoggedIn
        guard loggedIn != lastLoggedIn else { return }
        let first = lastLoggedIn == nil
        lastLoggedIn = loggedIn
        if first {
            loadTask = Task { [weak self] in await self?.model.load(loggedIn: loggedIn) }
        } else {
            model.reloadSubscribed(loggedIn: loggedIn)
        }
        render()
    }

    // MARK: Rendering

    private func render() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, CoverCardModel>()
        snapshot.appendSections([0])
        snapshot.appendItems(model.subscribedRadios.map { .radio($0, idPrefix: "mine-radio") })
        dataSource.apply(snapshot, animatingDifferences: false)

        let lines = Theme.Layout.shelfTitleLineLimit
        recommendedShelf.setCovers(model.recommended.map {
            .radio($0, subtitle: $0.recommendText ?? $0.dj?.nickname, titleLines: lines, idPrefix: "rec-radio")
        })
        recommendedShelf.isHidden = model.recommended.isEmpty
        hotShelf.setCovers(model.hot.map {
            .radio($0, subtitle: $0.recommendText ?? $0.dj?.nickname, titleLines: lines, idPrefix: "hot-radio")
        })
        hotShelf.isHidden = model.hot.isEmpty
        setMineState()
        setShelvesState()
        updateFooterHeight()
    }

    /// 我的播客's own state: the sign-in prompt, loading, empty or failed.
    private func setMineState() {
        let subscribed = model.subscribed
        let kind: StateMessageView.Kind?
        let key: String?
        var height: CGFloat = 0
        if !account.isLoggedIn {
            kind = .prompt(symbol: "mic.circle", symbolSize: 44, title: String(localized: "登录后查看订阅的播客"),
                           subtitle: nil, button: String(localized: "登录")) { AppRouter.shared.openLogin() }
            (key, height) = ("login", 170)
        } else if subscribed.radios.isEmpty, subscribed.isLoading || !subscribed.hasLoaded && subscribed.errorMessage == nil {
            (kind, key, height) = (.loading, "loading", 120)
        } else if subscribed.radios.isEmpty, let message = subscribed.errorMessage {
            kind = .error(message: message) { [weak self] in
                guard let self else { return }
                self.model.reloadSubscribed(loggedIn: self.account.isLoggedIn)
            }
            (key, height) = ("error-" + message, 220)
        } else if subscribed.radios.isEmpty {
            kind = .empty(symbol: "mic", title: String(localized: "还没有订阅播客"),
                          subtitle: String(localized: "订阅的播客会出现在这里"))
            (key, height) = ("empty", 150)
        } else {
            (kind, key) = (nil, nil)
        }
        guard key != stateKey else { return }
        stateKey = key
        stateHeight = height
        install(kind, height: height, in: stateSlot)
    }

    /// The shelves' spinner while both load, or their error when both failed.
    private func setShelvesState() {
        let empty = model.recommended.isEmpty && model.hot.isEmpty
        let kind: StateMessageView.Kind?
        let key: String?
        if empty, model.isLoadingShelves {
            (kind, key) = (.loading, "loading")
        } else if empty, let message = model.shelvesError {
            kind = .error(message: message) { [weak self] in
                self?.loadTask = Task { [weak self] in await self?.model.loadShelves() }
            }
            key = "error-" + message
        } else {
            (kind, key) = (nil, nil)
        }
        guard key != shelvesStateKey else { return }
        shelvesStateKey = key
        install(kind, height: 220, in: shelvesState)
    }

    private func install(_ kind: StateMessageView.Kind?, height: CGFloat, in slot: NSView) {
        slot.subviews.forEach { $0.removeFromSuperview() }
        slot.constraints.forEach { slot.removeConstraint($0) }
        slot.isHidden = kind == nil
        guard let kind else { return }
        let state = StateMessageView(kind)
        slot.addPinned(state)
        slot.heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    private func updateFooterHeight() {
        // A state stands in for the empty grid, right under the title.
        let top = stateSlot.isHidden ? Theme.Layout.sectionSpacing : 0
        footerTop.constant = top
        var height = top
        var sections: [CGFloat] = []
        if !stateSlot.isHidden { sections.append(stateHeight) }
        if !recommendedShelf.isHidden { sections.append(Self.shelfHeight) }
        if !hotShelf.isHidden { sections.append(Self.shelfHeight) }
        if !shelvesState.isHidden { sections.append(220) }
        height += sections.reduce(0, +) + CGFloat(max(0, sections.count - 1)) * Theme.Layout.sectionSpacing
        height += Theme.Layout.contentInset - 8 + PageMetrics.playerClearance
        if abs(layout.footerReferenceSize.height - height) > 0.5 {
            layout.footerReferenceSize = NSSize(width: 1, height: height)
        }
    }
}
#endif
