#if os(iOS)
// 精选 — the native iOS explore page: a sideways row of category chips over
// a grid of playlists (paged as it scrolls), or toplist cards for 排行榜.
// State lives in the shared `ExploreViewModel`.
import Combine
import UIKit

@MainActor
final class ExploreViewController: UIViewController, UICollectionViewDelegate {
    private enum Section: Hashable { case chips, grid }

    private enum Item: Hashable {
        case chip(String)
        case playlist(CoverCardModel)
        case toplist(ToplistItem)
    }

    private let model = ExploreViewModel.shared
    private var bag = CancellableBag()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!

    private var showsToplists: Bool { model.selectedCategory == "排行榜" }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "精选")
        navigationItem.largeTitleDisplayMode = .always
        view.backgroundColor = .systemBackground

        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 20
        let layout = UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, environment in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else { return nil }
            switch section {
            case .chips:
                let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                    widthDimension: .estimated(60), heightDimension: .fractionalHeight(1)))
                let height = ChipCell.size(for: "A").height
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: NSCollectionLayoutSize(
                    widthDimension: .estimated(60), heightDimension: .absolute(height)), subitems: [item])
                let chips = NSCollectionLayoutSection(group: group)
                chips.orthogonalScrollingBehavior = .continuous
                chips.interGroupSpacing = 8
                chips.contentInsets = NSDirectionalEdgeInsets(top: 8 + 2, leading: Theme.Layout.contentInset,
                                                              bottom: 2, trailing: Theme.Layout.contentInset)
                return chips
            case .grid:
                let grid: NSCollectionLayoutSection
                if self.showsToplists {
                    grid = BrowseLayout.grid(environment: environment, minColumn: 300, maxColumn: 420,
                                             regularSpacing: (20, 20), forceAdaptive: true) { _, _ in ToplistCardView.height }
                } else {
                    grid = BrowseLayout.grid(environment: environment) { column, compact in
                        CoverCardView.height(width: compact ? column : Theme.Layout.cardSize, titleLines: 2,
                                             hasSubtitle: false)
                    }
                }
                grid.boundarySupplementaryItems = [BrowseLayout.footer(height: 56)]
                return grid
            }
        }, configuration: configuration)

        collectionView = ShelfCollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.contentInset.bottom = 20 + IOSPageMetrics.playerClearance
        collectionView.register(ChipCell.self, forCellWithReuseIdentifier: ChipCell.reuseIdentifier)
        collectionView.register(CoverCardCell.self, forCellWithReuseIdentifier: CoverCardCell.reuseIdentifier)
        collectionView.register(ToplistCardCell.self, forCellWithReuseIdentifier: ToplistCardCell.reuseIdentifier)
        collectionView.register(LoadingFooterView.self, forSupplementaryViewOfKind: BrowseLayout.footerKind,
                                withReuseIdentifier: LoadingFooterView.reuseIdentifier)
        IOSPageMetrics.pinHorizontallyToSafeArea(collectionView, in: view)
        adoptContentScrollView(collectionView)

        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) {
            [weak self] collectionView, indexPath, item in
            switch item {
            case .chip(let category):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ChipCell.reuseIdentifier,
                                                              for: indexPath) as! ChipCell
                cell.configure(title: NSLocalizedString(category, comment: "Explore category"),
                               selected: self?.model.selectedCategory == category)
                return cell
            case .playlist(let card):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CoverCardCell.reuseIdentifier,
                                                              for: indexPath) as! CoverCardCell
                let compact = BrowseLayout.isCompact(collectionView.traitCollection)
                cell.configure(with: card, cardWidth: compact ? nil : Theme.Layout.cardSize)
                return cell
            case .toplist(let toplist):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ToplistCardCell.reuseIdentifier,
                                                              for: indexPath) as! ToplistCardCell
                cell.card.configure(with: toplist)
                return cell
            }
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            let footer = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind, withReuseIdentifier: LoadingFooterView.reuseIdentifier, for: indexPath) as! LoadingFooterView
            footer.setLoading(self.map { $0.model.isLoading && !$0.showsToplists } ?? false)
            return footer
        }

        coalescedChanges(of: model) { [weak self] in self?.render() }.store(in: &bag)
        render()
        if model.playlists.isEmpty, model.toplists.isEmpty {
            Task { [weak self] in await self?.model.loadMore() }
        }
    }

    private var lastCategory: String?

    private func render() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.chips, .grid])
        snapshot.appendItems(ExploreViewModel.categories.map(Item.chip), toSection: .chips)
        if showsToplists {
            snapshot.appendItems(model.toplists.map(Item.toplist), toSection: .grid)
        } else {
            snapshot.appendItems(model.playlists.map { .playlist(.playlist($0, idPrefix: "explore")) }, toSection: .grid)
        }
        if lastCategory != model.selectedCategory {
            lastCategory = model.selectedCategory
            // Selection restyles every chip and the grid may change shape.
            snapshot.reconfigureItems(ExploreViewModel.categories.map(Item.chip))
            dataSource.apply(snapshot, animatingDifferences: false)
            collectionView.collectionViewLayout.invalidateLayout()
        } else {
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        for case let footer as LoadingFooterView in collectionView.visibleSupplementaryViews(ofKind: BrowseLayout.footerKind) {
            footer.setLoading(model.isLoading && !showsToplists)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .chip(let category): model.select(category)
        case .playlist(let card): card.destination.map { AppRouter.shared.open($0) }
        case .toplist(let toplist): AppRouter.shared.open(.playlist(toplist.id))
        case nil: break
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplaySupplementaryView view: UICollectionReusableView,
                        forElementKind elementKind: String, at indexPath: IndexPath) {
        guard elementKind == BrowseLayout.footerKind, !showsToplists, model.hasMore, !model.isLoading,
              !model.playlists.isEmpty else { return }
        Task { [weak self] in await self?.model.loadMore() }
    }
}

/// A grid's footer: a small spinner while the next page loads.
final class LoadingFooterView: UICollectionReusableView {
    static let reuseIdentifier = "LoadingFooterView"
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        spinner.hidesWhenStopped = true
        addSubview(spinner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setLoading(_ loading: Bool) {
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}
#endif
