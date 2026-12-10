#if os(macOS)
// 精选 — the native macOS explore page: category chips over an adaptive
// grid of playlists (paged as it scrolls), or of toplist cards for 排行榜.
// State lives in the shared `ExploreViewModel`, so the category and loaded
// pages survive sidebar switches.
import AppKit
import Combine

@MainActor
final class ExploreViewController: NSViewController, NSCollectionViewDelegate {
    private enum Item: Hashable {
        case playlist(CoverCardModel)
        case toplist(ToplistItem)
    }

    private let model = ExploreViewModel.shared
    private var bag = CancellableBag()
    private var scrollView: NSScrollView!
    private var collectionView: NSCollectionView!
    private var dataSource: NSCollectionViewDiffableDataSource<Int, Item>!
    private let layout = CardGridLayout(itemHeight: CoverCardView.height(titleLines: 2, hasSubtitle: false))
    private let chips = ChipBar(items: ExploreViewModel.categories.map { ($0, NSLocalizedString($0, comment: "Explore category")) })
    private let header = FlippedView()
    private let footer = ExploreFooterView()
    private var showsToplists = false

    /// Chips' top padding + chips + the gap to the grid.
    private var headerHeight: CGFloat { 8 + chips.fittingSize.height + 20 }

    override func loadView() {
        view = FlippedView()
        title = String(localized: "精选")
        (scrollView, collectionView) = CardGridPage.makeCollectionView(layout: layout)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addPinned(scrollView)
        collectionView.delegate = self
        collectionView.register(CenteredCoverCardItem.self, forItemWithIdentifier: CenteredCoverCardItem.identifier)
        collectionView.register(ToplistCardItem.self, forItemWithIdentifier: ToplistCardItem.identifier)
        collectionView.register(ContainerSupplementaryView.self,
                                forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
                                withIdentifier: ContainerSupplementaryView.headerIdentifier)
        collectionView.register(ContainerSupplementaryView.self,
                                forSupplementaryViewOfKind: NSCollectionView.elementKindSectionFooter,
                                withIdentifier: ContainerSupplementaryView.footerIdentifier)

        chips.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(chips)
        NSLayoutConstraint.activate([
            chips.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            chips.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            chips.topAnchor.constraint(equalTo: header.topAnchor, constant: 8),
        ])
        chips.onSelect = { [weak self] category in self?.model.select(category) }
        footer.onAppear = { [weak self] in self?.loadMoreIfNeeded() }

        layout.headerReferenceSize = NSSize(width: 1, height: headerHeight)
        layout.footerReferenceSize = NSSize(width: 1, height: footer.height(isLoading: false))

        dataSource = NSCollectionViewDiffableDataSource<Int, Item>(collectionView: collectionView) {
            collectionView, indexPath, item in
            switch item {
            case .playlist(let card):
                let cell = collectionView.makeItem(withIdentifier: CenteredCoverCardItem.identifier, for: indexPath)
                (cell as? CenteredCoverCardItem)?.configure(with: card, size: Theme.Layout.cardSize)
                return cell
            case .toplist(let toplist):
                let cell = collectionView.makeItem(withIdentifier: ToplistCardItem.identifier, for: indexPath)
                (cell as? ToplistCardItem)?.card.configure(with: toplist)
                return cell
            }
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
        coalescedChanges(of: model) { [weak self] in PageTransition.whenIdle(self) { self?.render() } }.store(in: &bag)
        render()
        if model.playlists.isEmpty, model.toplists.isEmpty {
            Task { [weak self] in await self?.model.loadMore() }
        }
    }

    private func render() {
        chips.setSelection(model.selectedCategory)
        let toplists = model.selectedCategory == "排行榜"
        if toplists != showsToplists {
            showsToplists = toplists
            if toplists {
                layout.minColumnWidth = 300
                layout.maxColumnWidth = 420
                layout.itemHeight = ToplistCardView.height
                layout.minimumLineSpacing = 20
            } else {
                layout.minColumnWidth = Theme.Layout.cardSize
                layout.maxColumnWidth = Theme.Layout.cardSize + 40
                layout.itemHeight = CoverCardView.height(titleLines: 2, hasSubtitle: false)
                layout.minimumLineSpacing = 24
            }
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        if toplists {
            snapshot.appendItems(model.toplists.map(Item.toplist))
        } else {
            snapshot.appendItems(model.playlists.map {
                .playlist(CoverCardModel.playlist($0, idPrefix: "explore"))
            })
        }
        let isLoading = model.isLoading && !toplists
        footer.setLoading(isLoading)
        let footerHeight = footer.height(isLoading: isLoading)
        if layout.footerReferenceSize.height != footerHeight {
            layout.footerReferenceSize = NSSize(width: 1, height: footerHeight)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
        // A short page (or a fresh category) may already show its end.
        DispatchQueue.main.async { [weak self] in self?.loadMoreIfNeeded() }
    }

    private func loadMoreIfNeeded() {
        guard !showsToplists, model.hasMore, !model.isLoading, !model.playlists.isEmpty else { return }
        let visible = scrollView.documentVisibleRect
        guard visible.maxY >= collectionView.bounds.height - 400 else { return }
        Task { [weak self] in await self?.model.loadMore() }
    }

    func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem,
                        forRepresentedObjectAt indexPath: IndexPath) {
        if indexPath.item >= dataSource.snapshot().numberOfItems - 8 { loadMoreIfNeeded() }
    }
}

/// The spinner while a page loads, and the player-bar clearance.
private final class ExploreFooterView: FlippedView {
    var onAppear: (() -> Void)?
    private let spinner = NSProgressIndicator()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        addSubview(spinner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func height(isLoading: Bool) -> CGFloat {
        (isLoading ? 20 + 16 + 20 : 1) + 20 + PageMetrics.playerClearance
    }

    func setLoading(_ loading: Bool) {
        if loading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAppear?() }
    }

    override func layout() {
        super.layout()
        spinner.frame = NSRect(x: (bounds.width - 16) / 2, y: 20, width: 16, height: 16)
    }
}
#endif
