#if os(iOS)
// 播客 on iOS (#133): 我的播客 — a grid of the podcasts the listener
// subscribes to (a sign-in prompt signed out) — then shelves of 精选播客 and
// 热门播客, as one compositional collection view. Pull to refresh; signing
// in or out and subscribing elsewhere reload 我的播客. Data:
// `PodcastsPageModel`.
import Combine
import UIKit

@MainActor
final class PodcastsViewController: UIViewController, UICollectionViewDelegate {
    private enum Section: Hashable { case mine, mineState, recommended, hot, shelvesState }

    private enum Item: Hashable {
        case cover(CoverCardModel)
        case mineState
        case shelvesState
    }

    private let model = PodcastsPageModel()
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?
    private var lastLoggedIn: Bool?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var mineStateKind: StateMessageView.Kind?
    private var mineStateKey: String?
    private var shelvesStateKind: StateMessageView.Kind?
    private var shelvesStateKey: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "播客")
        navigationItem.largeTitleDisplayMode = .always
        view.backgroundColor = .systemBackground

        collectionView = ShelfCollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.contentInset.bottom = Theme.Layout.contentInset - 8 + IOSPageMetrics.playerClearance
        collectionView.accessibilityIdentifier = "podcasts"
        collectionView.register(CoverCardCell.self, forCellWithReuseIdentifier: CoverCardCell.reuseIdentifier)
        collectionView.register(StateMessageCell.self, forCellWithReuseIdentifier: StateMessageCell.reuseIdentifier)
        collectionView.register(SectionHeaderView.self, forSupplementaryViewOfKind: BrowseLayout.headerKind,
                                withReuseIdentifier: SectionHeaderView.reuseIdentifier)
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .valueChanged)
        collectionView.refreshControl = refresh
        IOSPageMetrics.pinHorizontallyToSafeArea(collectionView, in: view)
        adoptContentScrollView(collectionView)
        configureDataSource()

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

    private func refresh() {
        let loggedIn = account.isLoggedIn
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await self?.model.load(loggedIn: loggedIn)
            self?.collectionView.refreshControl?.endRefreshing()
        }
    }

    // MARK: Layout

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = BrowseLayout.textShelfSectionSpacing
        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, environment in
            guard let self, let snapshot = self.dataSource?.snapshot(),
                  let section = snapshot.sectionIdentifiers[safe: index] else { return nil }
            let covers = snapshot.itemIdentifiers(inSection: section).compactMap { item -> CoverCardModel? in
                if case .cover(let model) = item { return model }
                return nil
            }
            let layout: NSCollectionLayoutSection
            switch section {
            case .mine:
                layout = BrowseLayout.grid(environment: environment) { column, compact in
                    CoverCardView.height(width: compact ? column : Theme.Layout.cardSize, titleLines: 2,
                                         hasSubtitle: true)
                }
                layout.contentInsets.top = Theme.Layout.sectionHeaderSpacing
                layout.boundarySupplementaryItems = [BrowseLayout.header()]
            case .mineState:
                layout = BrowseLayout.single(height: .absolute(self.account.isLoggedIn ? 180 : 220),
                                             insets: NSDirectionalEdgeInsets(top: Theme.Layout.sectionHeaderSpacing,
                                                                             leading: Theme.Layout.contentInset, bottom: 0,
                                                                             trailing: Theme.Layout.contentInset))
                layout.boundarySupplementaryItems = [BrowseLayout.header()]
            case .recommended, .hot:
                let lines = Theme.Layout.shelfTitleLineLimit
                layout = BrowseLayout.shelf(itemWidth: Theme.Layout.cardSize,
                                            height: CoverCardView.rowHeight(for: covers)
                                                ?? CoverCardView.height(titleLines: lines, hasSubtitle: true))
                layout.contentInsets.bottom = 0
            case .shelvesState:
                layout = BrowseLayout.single(height: .absolute(220))
            }
            if section == .mineState || section == .shelvesState {
                layout.contentInsets.bottom += BrowseLayout.opticalTextTrim
            }
            if index == 0 { layout.contentInsets.top += Theme.Layout.pageTopPadding }
            return layout
        }, configuration: configuration)
    }

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) {
            [weak self] collectionView, indexPath, item in
            switch item {
            case .cover(let card):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CoverCardCell.reuseIdentifier,
                                                              for: indexPath) as! CoverCardCell
                let inGrid = self?.dataSource.sectionIdentifier(for: indexPath.section) == .mine
                let compact = BrowseLayout.isCompact(collectionView.traitCollection)
                cell.configure(with: card, cardWidth: inGrid && !compact ? Theme.Layout.cardSize : nil)
                return cell
            case .mineState, .shelvesState:
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: StateMessageCell.reuseIdentifier,
                                                              for: indexPath) as! StateMessageCell
                cell.show((item == .mineState ? self?.mineStateKind : self?.shelvesStateKind) ?? .loading)
                return cell
            }
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind, withReuseIdentifier: SectionHeaderView.reuseIdentifier, for: indexPath) as! SectionHeaderView
            switch self?.dataSource.sectionIdentifier(for: indexPath.section) {
            case .mine, .mineState: header.configure(title: String(localized: "我的播客"))
            case .recommended: header.configure(title: String(localized: "精选播客"))
            case .hot: header.configure(title: String(localized: "热门播客"))
            default: header.configure(title: "")
            }
            return header
        }
    }

    // MARK: Rendering

    private func render() {
        updateStates()
        let lines = Theme.Layout.shelfTitleLineLimit
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        func add(_ section: Section, _ items: [Item]) {
            guard !items.isEmpty else { return }
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        if mineStateKind != nil {
            add(.mineState, [.mineState])
        } else {
            add(.mine, model.subscribedRadios.map { .cover(.radio($0, idPrefix: "mine-radio")) })
        }
        add(.recommended, model.recommended.map {
            .cover(.radio($0, subtitle: $0.recommendText ?? $0.dj?.nickname, titleLines: lines, idPrefix: "rec-radio"))
        })
        add(.hot, model.hot.map {
            .cover(.radio($0, subtitle: $0.recommendText ?? $0.dj?.nickname, titleLines: lines, idPrefix: "hot-radio"))
        })
        if shelvesStateKind != nil { add(.shelvesState, [.shelvesState]) }
        let previous = dataSource.snapshot()
        snapshot.reconfigureItems([Item.mineState, .shelvesState].filter {
            previous.indexOfItem($0) != nil && snapshot.indexOfItem($0) != nil
        })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func updateStates() {
        let subscribed = model.subscribed
        let mine: (StateMessageView.Kind, String)?
        if !account.isLoggedIn {
            mine = (.prompt(symbol: "mic.circle", symbolSize: 44, title: String(localized: "登录后查看订阅的播客"),
                            subtitle: nil, button: String(localized: "登录")) { AppRouter.shared.openLogin() }, "login")
        } else if subscribed.radios.isEmpty, subscribed.isLoading || !subscribed.hasLoaded && subscribed.errorMessage == nil {
            mine = (.loading, "loading")
        } else if subscribed.radios.isEmpty, let message = subscribed.errorMessage {
            mine = (.error(message: message) { [weak self] in
                guard let self else { return }
                self.model.reloadSubscribed(loggedIn: self.account.isLoggedIn)
            }, "error-" + message)
        } else if subscribed.radios.isEmpty {
            mine = (.empty(symbol: "mic", title: String(localized: "还没有订阅播客"),
                           subtitle: String(localized: "订阅的播客会出现在这里")), "empty")
        } else {
            mine = nil
        }
        if mine?.1 != mineStateKey {
            mineStateKey = mine?.1
            mineStateKind = mine?.0
        }

        let shelvesEmpty = model.recommended.isEmpty && model.hot.isEmpty
        let shelves: (StateMessageView.Kind, String)?
        if shelvesEmpty, model.isLoadingShelves {
            shelves = (.loading, "loading")
        } else if shelvesEmpty, let message = model.shelvesError {
            shelves = (.error(message: message) { [weak self] in
                self?.loadTask = Task { [weak self] in await self?.model.loadShelves() }
            }, "error-" + message)
        } else {
            shelves = nil
        }
        if shelves?.1 != shelvesStateKey {
            shelvesStateKey = shelves?.1
            shelvesStateKind = shelves?.0
        }
    }

    // MARK: UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if case .cover = dataSource.itemIdentifier(for: indexPath) { return true }
        return false
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if case .cover(let card) = dataSource.itemIdentifier(for: indexPath) {
            card.destination.map { AppRouter.shared.open($0) }
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, case .cover(let card) = dataSource.itemIdentifier(for: indexPath),
              case .radio(let id)? = card.destination else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in
            UIMenu(children: [
                UIAction(title: String(localized: "播放最新节目"), image: UIImage(systemName: "play")) { _ in
                    CardActions.playRadio(id)
                },
                UIAction(title: String(localized: "复制链接"), image: UIImage(systemName: "link")) { _ in
                    ShareLinks.copy(ShareLinks.url(.radio(id)))
                },
            ])
        })
    }
}
#endif
