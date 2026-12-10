#if os(macOS)
// 我的收藏 — the native macOS collections page: a 专辑 / 歌手 segmented
// control over a grid of liked albums or followed artists (`AccountStore`).
import AppKit
import Combine

@MainActor
final class CollectionsViewController: NSViewController {
    private enum Tab: Int { case albums, artists }

    private enum Item: Hashable {
        case album(CoverCardModel)
        case artist(ArtistCardModel)
    }

    /// Followed artists: no hairline, 140pt columns.
    static let artistMetrics = ArtistCardView.Metrics(imageSize: 128, width: 140, spacing: 10, fontSize: 13,
                                                      showsBorder: false)

    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var tab = Tab.albums
    private var isLoading = true
    private var scrollView: NSScrollView!
    private var collectionView: NSCollectionView!
    private var dataSource: NSCollectionViewDiffableDataSource<Int, Item>!
    private let layout = CardGridLayout(itemHeight: CoverCardView.height(titleLines: 2, hasSubtitle: true))
    private let header = FlippedView()
    private let footer = FlippedView()
    private let picker = NSSegmentedControl(labels: [String(localized: "专辑"), String(localized: "歌手")],
                                            trackingMode: .selectOne, target: nil, action: nil)
    private var stateView: NSView?
    private var refreshTask: Task<Void, Never>?

    override func loadView() {
        view = FlippedView()
        title = String(localized: "我的收藏")
        (scrollView, collectionView) = CardGridPage.makeCollectionView(layout: layout)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addPinned(scrollView)

        picker.selectedSegment = 0
        picker.target = self
        picker.action = #selector(tabChanged)
        picker.segmentDistribution = .fillEqually
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.setAccessibilityIdentifier("collectionsTabs")
        header.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: Theme.Layout.contentInset),
            picker.topAnchor.constraint(equalTo: header.topAnchor, constant: 12),
            picker.widthAnchor.constraint(equalToConstant: 180),
        ])
        layout.headerReferenceSize = NSSize(width: 1, height: 12 + 24 + 20)
        layout.footerReferenceSize = NSSize(width: 1, height: 20 + PageMetrics.playerClearance)

        collectionView.register(CenteredCoverCardItem.self, forItemWithIdentifier: CenteredCoverCardItem.identifier)
        collectionView.register(ArtistCardItem.self, forItemWithIdentifier: ArtistCardItem.identifier)
        for (kind, identifier) in [(NSCollectionView.elementKindSectionHeader, ContainerSupplementaryView.headerIdentifier),
                                   (NSCollectionView.elementKindSectionFooter, ContainerSupplementaryView.footerIdentifier)] {
            collectionView.register(ContainerSupplementaryView.self, forSupplementaryViewOfKind: kind, withIdentifier: identifier)
        }
        dataSource = NSCollectionViewDiffableDataSource<Int, Item>(collectionView: collectionView) {
            collectionView, indexPath, item in
            switch item {
            case .album(let card):
                let cell = collectionView.makeItem(withIdentifier: CenteredCoverCardItem.identifier, for: indexPath)
                (cell as? CenteredCoverCardItem)?.configure(with: card, size: Theme.Layout.cardSize)
                return cell
            case .artist(let artist):
                let cell = collectionView.makeItem(withIdentifier: ArtistCardItem.identifier, for: indexPath)
                (cell as? ArtistCardItem)?.configure(with: artist, metrics: Self.artistMetrics)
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

    @objc private func tabChanged() {
        tab = Tab(rawValue: picker.selectedSegment) ?? .albums
        render()
        scrollView.contentView.scroll(to: .zero)
    }

    private func render() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        let state: StateMessageView.Kind?
        if isLoading, account.likedAlbums.isEmpty, account.likedArtists.isEmpty {
            state = .loading
        } else {
            switch tab {
            case .albums:
                snapshot.appendItems(account.likedAlbums.map {
                    .album(CoverCardModel.album($0, subtitle: $0.artistName, idPrefix: "liked-album"))
                })
                state = account.likedAlbums.isEmpty
                    ? .empty(symbol: "square.stack", title: String(localized: "还没有收藏专辑"), subtitle: nil) : nil
            case .artists:
                snapshot.appendItems(account.likedArtists.map { .artist(ArtistCardModel($0)) })
                state = account.likedArtists.isEmpty
                    ? .empty(symbol: "music.microphone", title: String(localized: "还没有关注歌手"), subtitle: nil) : nil
            }
        }
        if tab == .artists {
            layout.minColumnWidth = 140
            layout.maxColumnWidth = 180
            layout.itemHeight = Self.artistMetrics.height
        } else {
            layout.minColumnWidth = Theme.Layout.cardSize
            layout.maxColumnWidth = Theme.Layout.cardSize + 40
            layout.itemHeight = CoverCardView.height(titleLines: 2, hasSubtitle: true)
        }
        setState(state)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Loading / empty states sit in the footer, 300pt tall like the original.
    private func setState(_ kind: StateMessageView.Kind?) {
        stateView?.removeFromSuperview()
        stateView = nil
        var height = 20 + PageMetrics.playerClearance
        if let kind {
            let state = StateMessageView(kind)
            state.frame = NSRect(x: 0, y: 0, width: footer.bounds.width, height: 300)
            state.autoresizingMask = [.width]
            footer.addSubview(state)
            stateView = state
            height += 300
        }
        if layout.footerReferenceSize.height != height {
            layout.footerReferenceSize = NSSize(width: 1, height: height)
        }
    }
}
#endif
