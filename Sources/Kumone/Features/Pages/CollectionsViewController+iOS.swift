#if os(iOS)
// 我的收藏 — the native iOS collections page: a 专辑 / 歌手 segmented
// control over a grid of liked albums or followed artists (`AccountStore`).
import Combine
import UIKit

@MainActor
final class CollectionsViewController: UIViewController, UICollectionViewDelegate {
    private enum Tab: Int { case albums, artists }
    private enum Section: Hashable { case picker, grid, state }

    private enum Item: Hashable {
        case picker
        case album(CoverCardModel)
        case artist(ArtistCardModel)
        case state
    }

    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var selectedTab = Tab.albums
    private var isLoading = true
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var refreshTask: Task<Void, Never>?
    private lazy var picker: UISegmentedControl = {
        let picker = UISegmentedControl(items: [String(localized: "专辑"), String(localized: "歌手")])
        picker.selectedSegmentIndex = 0
        picker.accessibilityIdentifier = "collectionsTabs"
        picker.addAction(UIAction { [weak self] _ in self?.tabChanged() }, for: .valueChanged)
        return picker
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "我的收藏")
        view.backgroundColor = .systemBackground
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 20
        let layout = UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, environment in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else { return nil }
            switch section {
            case .picker:
                return BrowseLayout.single(height: .absolute(32),
                                           insets: NSDirectionalEdgeInsets(top: 12, leading: Theme.Layout.contentInset,
                                                                           bottom: 0, trailing: Theme.Layout.contentInset))
            case .state:
                return BrowseLayout.single(height: .absolute(300))
            case .grid:
                if self.selectedTab == .artists {
                    return BrowseLayout.grid(environment: environment, minColumn: 140, maxColumn: 180) { _, _ in
                        ArtistCardView.Metrics.collection.height
                    }
                }
                return BrowseLayout.grid(environment: environment) { column, compact in
                    CoverCardView.height(width: compact ? column : Theme.Layout.cardSize, titleLines: 2, hasSubtitle: true)
                }
            }
        }, configuration: configuration)
        collectionView = ShelfCollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.contentInset.bottom = 20 + IOSPageMetrics.playerClearance
        collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "picker")
        collectionView.register(StateMessageCell.self, forCellWithReuseIdentifier: StateMessageCell.reuseIdentifier)
        collectionView.register(CoverCardCell.self, forCellWithReuseIdentifier: CoverCardCell.reuseIdentifier)
        collectionView.register(ArtistCardCell.self, forCellWithReuseIdentifier: ArtistCardCell.reuseIdentifier)
        IOSPageMetrics.pinHorizontallyToSafeArea(collectionView, in: view)
        adoptContentScrollView(collectionView)

        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) {
            [weak self] collectionView, indexPath, item in
            guard let self else { return nil }
            switch item {
            case .picker:
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "picker", for: indexPath)
                if self.picker.superview !== cell.contentView {
                    self.picker.removeFromSuperview()
                    self.picker.translatesAutoresizingMaskIntoConstraints = false
                    cell.contentView.addSubview(self.picker)
                    NSLayoutConstraint.activate([
                        self.picker.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
                        self.picker.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
                        self.picker.widthAnchor.constraint(equalToConstant: 180),
                    ])
                }
                return cell
            case .state:
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: StateMessageCell.reuseIdentifier,
                                                              for: indexPath) as! StateMessageCell
                cell.show(self.stateKind ?? .loading)
                return cell
            case .album(let card):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CoverCardCell.reuseIdentifier,
                                                              for: indexPath) as! CoverCardCell
                let compact = BrowseLayout.isCompact(collectionView.traitCollection)
                cell.configure(with: card, cardWidth: compact ? nil : Theme.Layout.cardSize)
                return cell
            case .artist(let artist):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ArtistCardCell.reuseIdentifier,
                                                              for: indexPath) as! ArtistCardCell
                cell.configure(with: artist, metrics: .collection)
                return cell
            }
        }

        account.$likedAlbums.map { _ in () }
            .merge(with: account.$likedArtists.map { _ in () })
            .sinkOnMain { [weak self] in DispatchQueue.main.async { self?.render() } }
            .store(in: &bag)
        render()
        refreshTask = Task { [weak self] in
            await AccountStore.shared.refreshSublists()
            guard let self, !Task.isCancelled else { return }
            self.isLoading = false
            self.render()
        }
    }

    deinit { refreshTask?.cancel() }

    private func tabChanged() {
        selectedTab = Tab(rawValue: picker.selectedSegmentIndex) ?? .albums
        render()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private var stateKind: StateMessageView.Kind? {
        if isLoading, account.likedAlbums.isEmpty, account.likedArtists.isEmpty { return .loading }
        switch selectedTab {
        case .albums:
            return account.likedAlbums.isEmpty
                ? .empty(symbol: "square.stack", title: String(localized: "还没有收藏专辑"), subtitle: nil) : nil
        case .artists:
            return account.likedArtists.isEmpty
                ? .empty(symbol: "music.microphone", title: String(localized: "还没有关注歌手"), subtitle: nil) : nil
        }
    }

    private func render() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.picker])
        snapshot.appendItems([.picker], toSection: .picker)
        if stateKind != nil {
            snapshot.appendSections([.state])
            snapshot.appendItems([.state], toSection: .state)
            if dataSource.snapshot().indexOfItem(.state) != nil { snapshot.reconfigureItems([.state]) }
        } else {
            snapshot.appendSections([.grid])
            switch selectedTab {
            case .albums:
                snapshot.appendItems(account.likedAlbums.map {
                    .album(.album($0, subtitle: $0.artistName, idPrefix: "liked-album"))
                }, toSection: .grid)
            case .artists:
                snapshot.appendItems(account.likedArtists.map { .artist(ArtistCardModel($0)) }, toSection: .grid)
            }
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .album, .artist: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .album(let card): card.destination.map { AppRouter.shared.open($0) }
        case .artist(let artist): AppRouter.shared.open(artist.destination)
        default: break
        }
    }
}
#endif
