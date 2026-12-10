#if os(iOS)
// 推荐 — the native iOS home page: feature cards (signed in), then shelves of
// recommended and radar playlists, toplists, new albums and artists, as one
// compositional collection view with orthogonal shelves. Content comes from
// the shared `HomeViewModel`; a login or logout reloads it in place, and a
// pull refreshes it.
import Combine
import UIKit

@MainActor
final class HomeViewController: UIViewController, UICollectionViewDelegate {
    private enum Section: Hashable { case features, playlists, radar, toplists, albums, artists }

    private enum Item: Hashable {
        case feature(FeatureCardModel)
        case cover(CoverCardModel)
        case artist(ArtistCardModel)
    }

    private let model = HomeViewModel.shared
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?
    private var lastLoggedIn: Bool?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var overlay: UIView?

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "推荐")
        navigationItem.largeTitleDisplayMode = .always
        view.backgroundColor = .systemBackground

        collectionView = ShelfCollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.contentInset.bottom = Theme.Layout.sectionSpacing + Theme.Layout.contentInset - 8
            + IOSPageMetrics.playerClearance
        collectionView.register(FeatureCardCell.self, forCellWithReuseIdentifier: FeatureCardCell.reuseIdentifier)
        collectionView.register(CoverCardCell.self, forCellWithReuseIdentifier: CoverCardCell.reuseIdentifier)
        collectionView.register(ArtistCardCell.self, forCellWithReuseIdentifier: ArtistCardCell.reuseIdentifier)
        collectionView.register(SectionHeaderView.self, forSupplementaryViewOfKind: BrowseLayout.headerKind,
                                withReuseIdentifier: SectionHeaderView.reuseIdentifier)
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .valueChanged)
        collectionView.refreshControl = refresh
        IOSPageMetrics.pinHorizontallyToSafeArea(collectionView, in: view)
        adoptContentScrollView(collectionView)
        configureDataSource()

        coalescedChanges(of: model) { [weak self] in self?.render() }.store(in: &bag)
        coalescedChanges(of: account) { [weak self] in self?.accountChanged() }.store(in: &bag)
        render()
        accountChanged()
    }

    deinit { loadTask?.cancel() }

    private func accountChanged() {
        let loggedIn = account.isLoggedIn
        if case .loaded = model.state { applySnapshot() }
        guard loggedIn != lastLoggedIn else { return }
        lastLoggedIn = loggedIn
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.model.load(loggedIn: loggedIn) }
    }

    private func refresh() {
        let loggedIn = account.isLoggedIn
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await self?.model.reload(loggedIn: loggedIn)
            self?.collectionView.refreshControl?.endRefreshing()
        }
    }

    // MARK: Layout

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        // A shelf is as tall as its cards' text, and the gap to the next
        // header is the section spacing to the eye (`textShelfSectionSpacing`).
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = BrowseLayout.textShelfSectionSpacing
        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, environment in
            guard let self, let snapshot = self.dataSource?.snapshot(),
                  let section = snapshot.sectionIdentifiers[safe: index] else { return nil }
            let shelf: NSCollectionLayoutSection
            let lines = Theme.Layout.shelfTitleLineLimit
            let covers = snapshot.itemIdentifiers(inSection: section).compactMap { item -> CoverCardModel? in
                if case .cover(let model) = item { return model }
                return nil
            }
            switch section {
            case .features:
                shelf = BrowseLayout.shelf(itemWidth: FeatureCardModel.size.width, height: FeatureCardModel.size.height,
                                           hasHeader: false)
                shelf.contentInsets.top += 8
            case .playlists, .radar, .toplists:
                shelf = BrowseLayout.shelf(itemWidth: Theme.Layout.cardSize,
                                           height: CoverCardView.rowHeight(for: covers)
                                               ?? CoverCardView.height(titleLines: lines, hasSubtitle: true))
            case .albums:
                let width = environment.container.effectiveContentSize.width
                let cardWidth = Theme.Layout.fittedShelfCardSize(availableWidth: width,
                                                                 leadingInset: Theme.Layout.contentInset)
                shelf = BrowseLayout.shelf(
                    itemWidth: cardWidth,
                    height: CoverCardView.rowHeight(for: covers, width: cardWidth) ?? Theme.Layout.coverShelfHeight,
                    verticalPadding: 0)
            case .artists:
                shelf = BrowseLayout.shelf(itemWidth: 140, height: ArtistCardView.Metrics.standard.height)
            }
            if section == .features {
                shelf.contentInsets.bottom += BrowseLayout.opticalTextTrim
            } else {
                shelf.contentInsets.bottom = 0
            }
            if index == 0 { shelf.contentInsets.top += Theme.Layout.pageTopPadding }
            return shelf
        }, configuration: configuration)
    }

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) {
            collectionView, indexPath, item in
            switch item {
            case .feature(let feature):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: FeatureCardCell.reuseIdentifier,
                                                              for: indexPath) as! FeatureCardCell
                cell.card.configure(with: feature)
                return cell
            case .cover(let card):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CoverCardCell.reuseIdentifier,
                                                              for: indexPath) as! CoverCardCell
                cell.configure(with: card)
                return cell
            case .artist(let artist):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ArtistCardCell.reuseIdentifier,
                                                              for: indexPath) as! ArtistCardCell
                cell.configure(with: artist, metrics: .standard)
                return cell
            }
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind, withReuseIdentifier: SectionHeaderView.reuseIdentifier, for: indexPath) as! SectionHeaderView
            switch self?.dataSource.sectionIdentifier(for: indexPath.section) {
            case .playlists: header.configure(title: String(localized: "推荐歌单"))
            case .radar: header.configure(title: String(localized: "雷达歌单"))
            case .toplists: header.configure(title: String(localized: "排行榜"))
            case .albums: header.configure(title: String(localized: "新碟上架"))
            case .artists: header.configure(title: String(localized: "推荐歌手"))
            default: header.configure(title: "")
            }
            return header
        }
    }

    // MARK: Rendering

    private func render() {
        switch model.state {
        case .idle, .loading:
            showOverlay(HomeSkeletonView())
        case .error(let message):
            showOverlay(StateMessageView(.error(message: message) { [weak self] in self?.refresh() }))
        case .loaded:
            showOverlay(nil)
            applySnapshot()
        }
    }

    private func showOverlay(_ overlay: UIView?) {
        if overlay == nil, self.overlay == nil { return }
        if overlay is HomeSkeletonView, self.overlay is HomeSkeletonView { return }
        self.overlay?.removeFromSuperview()
        self.overlay = overlay
        collectionView.isHidden = overlay != nil
        guard let overlay else { return }
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
    }

    private func applySnapshot() {
        guard case .loaded = model.state else { return }
        let lines = Theme.Layout.shelfTitleLineLimit
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        func add(_ section: Section, _ items: [Item]) {
            guard !items.isEmpty else { return }
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        if account.isLoggedIn {
            add(.features, [
                .feature(FeatureCardModel(kind: .daily, coverURL: model.dailyFirstCover?.resizedImageURL(512))),
                .feature(FeatureCardModel(kind: .fm)),
                .feature(FeatureCardModel(kind: .heartbeat)),
            ])
        }
        add(.playlists, model.recommendPlaylists.prefix(12).map {
            .cover(.playlist($0, subtitle: $0.copywriter, titleLines: lines, idPrefix: "home-rec"))
        })
        add(.radar, model.radarPlaylists.map { radar in
            .cover(CoverCardModel(id: "radar-\(radar.id)", coverURL: radar.coverURL?.resizedImageURL(384),
                                  title: radar.title, subtitle: radar.subtitle, titleLines: lines,
                                  destination: .radarPlaylist(radar.id), play: .playlist(radar.id)))
        })
        add(.toplists, model.toplists.map { .cover(.toplist($0)) })
        add(.albums, model.newAlbums.map {
            .cover(.album($0, subtitle: $0.artistName, playable: true, titleLines: lines, idPrefix: "home-album"))
        })
        add(.artists, model.topArtists.map { .artist(ArtistCardModel($0)) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .feature(let feature): CardActions.open(feature.kind)
        case .cover(let card): card.destination.map { AppRouter.shared.open($0) }
        case .artist(let artist): AppRouter.shared.open(artist.destination)
        case nil: break
        }
    }
}

/// Three feature placeholders and two placeholder shelves.
private final class HomeSkeletonView: UIView {
    private let features = (0..<3).map { _ in ShimmerView(cornerRadius: Theme.Radius.large) }
    private let titles = (0..<2).map { _ in ShimmerView(cornerRadius: 4) }
    private let cards = (0..<2).map { _ in (0..<6).map { _ in (ShimmerView(), ShimmerView(cornerRadius: 4), ShimmerView(cornerRadius: 4)) } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        features.forEach(addSubview)
        titles.forEach(addSubview)
        for shelf in cards {
            for card in shelf { [card.0, card.1, card.2].forEach(addSubview) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = Theme.Layout.contentInset
        var y = inset
        for (index, feature) in features.enumerated() {
            feature.frame = CGRect(x: inset + CGFloat(index) * (FeatureCardModel.size.width + 16), y: y,
                                   width: FeatureCardModel.size.width, height: FeatureCardModel.size.height)
        }
        y += FeatureCardModel.size.height + Theme.Layout.sectionSpacing
        let width = bounds.width - 2 * inset
        let size = Theme.Layout.fittedShelfCardSize(availableWidth: width, leadingInset: 0)
        for (shelfIndex, shelf) in cards.enumerated() {
            titles[shelfIndex].frame = CGRect(x: inset, y: y, width: 120, height: 20)
            let top = y + 20 + Theme.Layout.sectionHeaderSpacing
            for (index, card) in shelf.enumerated() {
                let x = inset + CGFloat(index) * (size + 16)
                card.0.frame = CGRect(x: x, y: top, width: size, height: size)
                card.1.frame = CGRect(x: x, y: top + size + 8, width: size * 0.8, height: 12)
                card.2.frame = CGRect(x: x, y: top + size + 28, width: size * 0.5, height: 10)
            }
            y = top + Theme.Layout.coverShelfHeight + Theme.Layout.sectionSpacing
        }
    }
}

#endif
