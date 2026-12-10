#if os(macOS)
import AppKit
import Combine

/// The search page. With a query: the 综合/单曲/歌手/专辑/歌单 picker over
/// the results (综合: six songs and shelves of artists, albums and
/// playlists; the other tabs: the full list or a grid). Without one (the
/// sidebar's 搜索): search history, the 热搜 list unless hidden in Settings
/// (#101), and the prompt. The toolbar's search field submits queries here.
@MainActor
final class SearchViewController: NSViewController, NSCollectionViewDelegate, StackPageRevealing {
    private enum Section: Hashable {
        case tabs, songs, artists, albums, playlists, radios, state, history, hot, prompt
    }

    private enum Item: Hashable {
        case tabs
        case song(Int)
        case artist(Int)
        case album(Int)
        case playlist(Int)
        case radio(Int)
        case loading, empty, prompt, history
        case hot(Int)
    }

    private enum Layout {
        static let inset = Theme.Layout.contentInset
        static let rowInset = Theme.Layout.contentInset - 10
        static let headerHeight: CGFloat = 26
        static let artistCardHeight: CGFloat = ArtistCardView.Metrics.search.height
    }

    private let model: SearchViewModel
    private let settings = SettingsManager.shared
    private let history = SearchHistoryStore.shared
    private let hotSearches = HotSearchStore.shared
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?

    private let scrollView = NSScrollView()
    private let collectionView = NSCollectionView()
    private var dataSource: NSCollectionViewDiffableDataSource<Section, Item>!
    private var sections: [Section] = []
    private var songsByID: [Int: Track] = [:]
    private var artistsByID: [Int: ArtistSummary] = [:]
    private var albumsByID: [Int: AlbumSummary] = [:]
    private var playlistsByID: [Int: PlaylistSummary] = [:]
    private var radiosByID: [Int: PodcastRadio] = [:]
    private var lastLayoutWidth: CGFloat = 0
    /// The 单曲 tab: the shared track list, with the picker as its header.
    private var songList: TrackListController?
    private let songListTabs = SearchTabsBar()
    private let songListSpinner = NSProgressIndicator()

    init(query: String) {
        model = SearchViewModel(query: query)
        super.init(nibName: nil, bundle: nil)
        title = query.isEmpty ? String(localized: "搜索") : String(localized: "搜索：\(query)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    private var hasQuery: Bool { !model.trimmedQuery.isEmpty }

    override func loadView() {
        let root = NSView()
        collectionView.collectionViewLayout = makeLayout()
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = false
        collectionView.delegate = self
        collectionView.register(SearchTrackRowItem.self, forItemWithIdentifier: SearchTrackRowItem.identifier)
        collectionView.register(CoverCardItem.self, forItemWithIdentifier: CoverCardItem.identifier)
        collectionView.register(CenteredCoverCardItem.self, forItemWithIdentifier: CenteredCoverCardItem.identifier)
        collectionView.register(ArtistCardItem.self, forItemWithIdentifier: ArtistCardItem.identifier)
        collectionView.register(SearchTabsItem.self, forItemWithIdentifier: SearchTabsItem.identifier)
        collectionView.register(SearchStateItem.self, forItemWithIdentifier: SearchStateItem.identifier)
        collectionView.register(SearchHistoryItem.self, forItemWithIdentifier: SearchHistoryItem.identifier)
        collectionView.register(HotSearchItemView.self, forItemWithIdentifier: HotSearchItemView.identifier)
        collectionView.register(SearchSectionHeaderView.self,
                                forSupplementaryViewOfKind: SearchSectionHeaderView.kind,
                                withIdentifier: SearchSectionHeaderView.identifier)

        scrollView.documentView = collectionView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        let clearance = Theme.Layout.playerChromeClearance + Theme.Layout.scrollBreathingMargin
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: clearance, right: 0)
        scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: -clearance, right: 0)
        root.addPinned(scrollView)
        view = root
        configureDataSource()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: model, history, hotSearches) { [weak self] in PageTransition.whenIdle(self) { self?.applySnapshot() } }
            .store(in: &bag)
        model.$tab.dropFirst().removeDuplicates()
            .sinkOnMain { [weak self] tab in
                DispatchQueue.main.async {
                    guard let self else { return }
                    // Another tab starts at its top, under the picker.
                    self.scrollView.contentView.scroll(to: .zero)
                    self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
                    self.load(tab)
                }
            }
            .store(in: &bag)
        settings.$showHotSearch.dropFirst().removeDuplicates()
            .sinkOnMain { [weak self] show in
                DispatchQueue.main.async {
                    self?.applySnapshot()
                    if show { Task { await HotSearchStore.shared.loadIfNeeded() } }
                }
            }
            .store(in: &bag)
        AccountStore.shared.$profile.map { $0 != nil }.removeDuplicates().dropFirst()
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.reconfigureSongs() } }
            .store(in: &bag)
        applySnapshot()
        if hasQuery {
            load(model.tab)
        } else if settings.showHotSearch {
            Task { await hotSearches.loadIfNeeded() }
        }
    }

    #if DEBUG
    static weak var debugCurrent: SearchViewController?
    func debugSelect(tab: Int) { SearchViewModel.Tab(rawValue: tab).map { model.tab = $0 } }
    func debugScroll(to y: CGFloat) {
        let maxY = max(0, collectionView.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(y, maxY)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
    #endif

    override func viewDidAppear() {
        super.viewDidAppear()
        #if DEBUG
        Self.debugCurrent = self
        #endif
    }

    func pageWillReveal() {
        #if DEBUG
        Self.debugCurrent = self
        #endif
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let width = scrollView.contentSize.width
        if abs(width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = width
            collectionView.collectionViewLayout?.invalidateLayout()
        }
    }

    private func load(_ tab: SearchViewModel.Tab) {
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.model.load(tab: tab) }
    }

    // MARK: Data source

    private func configureDataSource() {
        dataSource = NSCollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) {
            [weak self] collectionView, indexPath, item in
            self?.makeItem(collectionView, indexPath: indexPath, item: item)
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard let self, kind == SearchSectionHeaderView.kind else { return nil }
            let header = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: SearchSectionHeaderView.identifier,
                                                              for: indexPath) as? SearchSectionHeaderView
            self.configureHeader(header, section: self.sections[safe: indexPath.section])
            return header
        }
    }

    private func makeItem(_ collectionView: NSCollectionView, indexPath: IndexPath, item: Item) -> NSCollectionViewItem? {
        switch item {
        case .tabs:
            let cell = collectionView.makeItem(withIdentifier: SearchTabsItem.identifier, for: indexPath) as? SearchTabsItem
            cell?.configure(selected: model.tab) { [weak self] tab in self?.model.tab = tab }
            return cell
        case .song(let id):
            let cell = collectionView.makeItem(withIdentifier: SearchTrackRowItem.identifier,
                                               for: indexPath) as? SearchTrackRowItem
            if let track = songsByID[id], let cell {
                let index = (model.songs.firstIndex(where: { $0.id == id }) ?? indexPath.item) + 1
                let playability = model.playability(of: track)
                cell.configure(track: track, index: index, playable: playability == .playable)
                (cell.view as? SearchTrackRowView)?.setReason(playability.reason)
                cell.onPlay = { [weak self] track in self?.model.play(track) }
            }
            return cell
        case .artist(let id):
            let cell = collectionView.makeItem(withIdentifier: ArtistCardItem.identifier, for: indexPath) as? ArtistCardItem
            if let artist = artistsByID[id] {
                cell?.configure(with: ArtistCardModel(artist), metrics: .search)
            }
            return cell
        case .album(let id):
            guard let album = albumsByID[id] else { return coverItem(collectionView, indexPath: indexPath, card: nil) }
            // `CoverCardBody` as the SwiftUI search showed it: no play button.
            return coverItem(collectionView, indexPath: indexPath,
                             card: .album(album, subtitle: album.artistName, idPrefix: "search-album"))
        case .playlist(let id):
            guard let playlist = playlistsByID[id] else { return coverItem(collectionView, indexPath: indexPath, card: nil) }
            var model = CoverCardModel.playlist(playlist, idPrefix: "search-playlist")
            model.play = nil
            return coverItem(collectionView, indexPath: indexPath, card: model)
        case .radio(let id):
            guard let radio = radiosByID[id] else { return coverItem(collectionView, indexPath: indexPath, card: nil) }
            var model = CoverCardModel.radio(radio, idPrefix: "search-radio")
            model.play = nil
            return coverItem(collectionView, indexPath: indexPath, card: model)
        case .loading, .empty, .prompt:
            let cell = collectionView.makeItem(withIdentifier: SearchStateItem.identifier, for: indexPath) as? SearchStateItem
            cell?.configure(item == .loading ? .loading : item == .empty ? .empty : .prompt)
            return cell
        case .history:
            let cell = collectionView.makeItem(withIdentifier: SearchHistoryItem.identifier,
                                               for: indexPath) as? SearchHistoryItem
            cell?.configure(queries: history.queries, onSelect: { query in
                SearchSubmission.submit(query) { AppRouter.shared.open(.search($0)) }
            }, onRemove: { [weak self] query in self?.history.remove(query) })
            return cell
        case .hot(let rank):
            let cell = collectionView.makeItem(withIdentifier: HotSearchItemView.identifier,
                                               for: indexPath) as? HotSearchItemView
            if let entry = hotSearches.items[safe: rank] {
                cell?.configure(rank: rank + 1, entry: entry) {
                    SearchSubmission.submit(entry.word) { AppRouter.shared.open(.search($0)) }
                }
            }
            return cell
        }
    }

    /// A browse cover card: a shelf item on 综合, centred in its grid column
    /// (`CardGrid`) on the albums / playlists / podcasts tabs.
    private func coverItem(_ collectionView: NSCollectionView, indexPath: IndexPath,
                           card: CoverCardModel?) -> NSCollectionViewItem? {
        if model.tab == .all {
            let cell = collectionView.makeItem(withIdentifier: CoverCardItem.identifier, for: indexPath) as? CoverCardItem
            if let card { cell?.configure(with: card, size: Theme.Layout.cardSize) }
            return cell
        }
        let cell = collectionView.makeItem(withIdentifier: CenteredCoverCardItem.identifier,
                                           for: indexPath) as? CenteredCoverCardItem
        if let card { cell?.configure(with: card, size: Theme.Layout.cardSize) }
        return cell
    }

    private func configureHeader(_ header: SearchSectionHeaderView?, section: Section?) {
        guard let header, let section else { return }
        switch section {
        case .songs:
            header.configure(title: String(localized: "单曲")) { [weak self] in self?.model.tab = .songs }
        case .artists:
            header.configure(title: String(localized: "歌手")) { [weak self] in self?.model.tab = .artists }
        case .albums:
            header.configure(title: String(localized: "专辑")) { [weak self] in self?.model.tab = .albums }
        case .playlists:
            header.configure(title: String(localized: "歌单")) { [weak self] in self?.model.tab = .playlists }
        case .radios:
            header.configure(title: String(localized: "播客")) { [weak self] in self?.model.tab = .radios }
        case .history:
            let clear = NSButton(title: String(localized: "清空"), target: nil, action: nil)
            clear.bezelStyle = .inline
            clear.isBordered = false
            clear.contentTintColor = .secondaryLabelColor
            clear.font = .systemFont(ofSize: 12)
            clear.onAction { [weak self] in self?.history.clear() }
            header.configure(title: String(localized: "搜索历史"), accessories: [clear], onPress: nil)
        case .hot:
            header.configure(title: String(localized: "热搜榜"), onPress: nil)
        default:
            header.configure(title: "", onPress: nil)
        }
    }

    private func updateSongList() {
        let showsList = hasQuery && model.tab == .songs
        if showsList {
            let list = songList ?? makeSongList()
            list.view.isHidden = false
            scrollView.isHidden = true
            songListTabs.configure(selected: .songs) { [weak self] tab in self?.model.tab = tab }
            let loading = model.isLoading && model.songs.isEmpty
            if loading { songListSpinner.startAnimation(nil) } else { songListSpinner.stopAnimation(nil) }
            list.setFooter(loading ? songListSpinner : nil, insets: NSEdgeInsets(top: 120, left: 0, bottom: 0, right: 0))
            list.setTracks(model.songs)
        } else {
            songList?.view.isHidden = true
            scrollView.isHidden = false
        }
    }

    private func makeSongList() -> TrackListController {
        let list = TrackListController(style: .full)
        list.source = .none
        list.setHeader(songListTabs, insets: NSEdgeInsets(top: 12, left: Layout.inset, bottom: 20, right: Layout.inset))
        songListSpinner.style = .spinning
        songListSpinner.isDisplayedWhenStopped = false
        addChild(list)
        list.view.frame = view.bounds
        list.view.autoresizingMask = [.width, .height]
        view.addSubview(list.view)
        songList = list
        return list
    }

    private func applySnapshot() {
        updateSongList()
        // While the 单曲 list stands in, the collection keeps its last state:
        // re-solving it hidden (one 36pt section) hung the compositional solver.
        if hasQuery && model.tab == .songs { return }
        // A clip scrolled past the end of the content it is about to get
        // (the results replaced while scrolled down) sent the compositional
        // solver into an endless loop; start such a reload from the top.
        let clip = scrollView.contentView
        if clip.bounds.minY > max(0, collectionView.frame.height - clip.bounds.height) + 1 {
            clip.scroll(to: .zero)
            scrollView.reflectScrolledClipView(clip)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        let tab = model.tab
        songsByID = Dictionary(model.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        artistsByID = Dictionary(model.artists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        albumsByID = Dictionary(model.albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        playlistsByID = Dictionary(model.playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        radiosByID = Dictionary(model.radios.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        func unique<T>(_ items: [T], id: (T) -> Int) -> [Int] {
            var seen: Set<Int> = []
            return items.map(id).filter { seen.insert($0).inserted }
        }

        if hasQuery {
            snapshot.appendSections([.tabs])
            snapshot.appendItems([.tabs], toSection: .tabs)
            if model.isLoading && model.isEmpty(tab) {
                snapshot.appendSections([.state])
                snapshot.appendItems([.loading], toSection: .state)
            } else {
                switch tab {
                case .all:
                    let songs = unique(Array(model.songs.prefix(6)), id: \.id).map(Item.song)
                    if !songs.isEmpty {
                        snapshot.appendSections([.songs])
                        snapshot.appendItems(songs, toSection: .songs)
                    }
                    let artists = unique(Array(model.artists.prefix(8)), id: \.id).map(Item.artist)
                    if !artists.isEmpty {
                        snapshot.appendSections([.artists])
                        snapshot.appendItems(artists, toSection: .artists)
                    }
                    let albums = unique(Array(model.albums.prefix(8)), id: \.id).map(Item.album)
                    if !albums.isEmpty {
                        snapshot.appendSections([.albums])
                        snapshot.appendItems(albums, toSection: .albums)
                    }
                    let playlists = unique(Array(model.playlists.prefix(8)), id: \.id).map(Item.playlist)
                    if !playlists.isEmpty {
                        snapshot.appendSections([.playlists])
                        snapshot.appendItems(playlists, toSection: .playlists)
                    }
                    let radios = unique(Array(model.radios.prefix(8)), id: \.id).map(Item.radio)
                    if !radios.isEmpty {
                        snapshot.appendSections([.radios])
                        snapshot.appendItems(radios, toSection: .radios)
                    }
                    // The SwiftUI page called 综合 empty without songs or artists.
                    if model.songs.isEmpty && model.artists.isEmpty && !model.isLoading {
                        snapshot.appendSections([.state])
                        snapshot.appendItems([.empty], toSection: .state)
                    }
                case .songs:
                    // Shown by `songList`.
                    break
                case .artists:
                    snapshot.appendSections([.artists])
                    snapshot.appendItems(unique(model.artists, id: \.id).map(Item.artist), toSection: .artists)
                case .albums:
                    snapshot.appendSections([.albums])
                    snapshot.appendItems(unique(model.albums, id: \.id).map(Item.album), toSection: .albums)
                case .playlists:
                    snapshot.appendSections([.playlists])
                    snapshot.appendItems(unique(model.playlists, id: \.id).map(Item.playlist), toSection: .playlists)
                case .radios:
                    snapshot.appendSections([.radios])
                    snapshot.appendItems(unique(model.radios, id: \.id).map(Item.radio), toSection: .radios)
                    if model.radios.isEmpty && !model.isLoading {
                        snapshot.appendSections([.state])
                        snapshot.appendItems([.empty], toSection: .state)
                    }
                }
            }
        } else {
            if !history.queries.isEmpty {
                snapshot.appendSections([.history])
                snapshot.appendItems([.history], toSection: .history)
            }
            if settings.showHotSearch, !hotSearches.items.isEmpty {
                snapshot.appendSections([.hot])
                snapshot.appendItems(hotSearches.items.indices.map(Item.hot), toSection: .hot)
            }
            snapshot.appendSections([.prompt])
            snapshot.appendItems([.prompt], toSection: .prompt)
        }

        let sectionsChanged = snapshot.sectionIdentifiers != sections
        sections = snapshot.sectionIdentifiers
        // Rows are rebuilt from the dictionaries; reconfigure the ones kept.
        snapshot.reloadItems(snapshot.itemIdentifiers.filter {
            if case .history = $0 { return true }
            if case .tabs = $0 { return true }
            if case .hot = $0 { return true }
            return false
        })
        dataSource.apply(snapshot, animatingDifferences: false)
        if sectionsChanged { collectionView.collectionViewLayout?.invalidateLayout() }
    }

    private func reconfigureSongs() {
        var snapshot = dataSource.snapshot()
        let songs = snapshot.itemIdentifiers.filter { if case .song = $0 { return true } else { return false } }
        guard !songs.isEmpty else { return }
        snapshot.reloadItems(songs)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: Layout

    private func makeLayout() -> NSCollectionViewCompositionalLayout {
        let configuration = NSCollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 20
        return NSCollectionViewCompositionalLayout(sectionProvider: { [weak self] index, environment in
            guard let self, let section = self.sections[safe: index] else { return nil }
            let width = environment.container.effectiveContentSize.width
            // Before the page has a real width, insets wider than it make the
            // compositional solver loop forever; lay out a placeholder.
            guard width > 160 else {
                return self.fullWidth(height: 1, insets: NSDirectionalEdgeInsets())
            }
            return self.layoutSection(section, width: width)
        }, configuration: configuration)
    }

    /// A section title. It follows the section's content insets, so `extraInset`
    /// only makes up for sections whose rows sit closer to the edge.
    private func header(extraInset: CGFloat = 0) -> NSCollectionLayoutBoundarySupplementaryItem {
        let item = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(Layout.headerHeight)),
            elementKind: SearchSectionHeaderView.kind, alignment: .top)
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: extraInset, bottom: 0, trailing: extraInset)
        return item
    }

    private func layoutSection(_ section: Section, width: CGFloat) -> NSCollectionLayoutSection {
        let tab = model.tab
        switch section {
        case .tabs:
            return fullWidth(height: 24, insets: .init(top: 12, leading: Layout.inset, bottom: 0, trailing: Layout.inset))
        case .songs:
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                heightDimension: .absolute(SearchTrackRowItem.height)))
            let group = NSCollectionLayoutGroup.vertical(layoutSize: .init(
                widthDimension: .fractionalWidth(1), heightDimension: .absolute(SearchTrackRowItem.height)),
                subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 1
            section.contentInsets = .init(top: tab == .all ? 10 : 0, leading: Layout.rowInset, bottom: 0,
                                          trailing: Layout.rowInset)
            if tab == .all { section.boundarySupplementaryItems = [header(extraInset: 10)] }
            return section
        case .artists:
            return tab == .all
                ? shelf(itemWidth: 140, height: Layout.artistCardHeight)
                : grid(minWidth: 140, width: width, height: { _ in Layout.artistCardHeight })
        case .albums, .playlists, .radios:
            // Playlists carry no subtitle (`CoverCardBody` with a play count).
            let height = CoverCardView.height(titleLines: 2, hasSubtitle: section != .playlists)
            return tab == .all
                ? shelf(itemWidth: Theme.Layout.cardSize, height: CoverCardView.rowHeight(for: shelfCovers(section)) ?? height)
                : grid(minWidth: Theme.Layout.cardSize, width: width, height: { _ in height })
        case .state:
            return fullWidth(height: 300, insets: .init(top: 0, leading: Layout.inset, bottom: 0, trailing: Layout.inset))
        case .prompt:
            return fullWidth(height: 60 + 48 + 16 + 20 + 16 + 18,
                             insets: .init(top: 0, leading: 32, bottom: 0, trailing: 32))
        case .history:
            let height = SearchHistoryItem.height(for: history.queries, width: width - Layout.inset * 2)
            let section = fullWidth(height: height, insets: .init(top: 14, leading: Layout.inset, bottom: 0,
                                                                  trailing: Layout.inset))
            section.boundarySupplementaryItems = [header()]
            return section
        case .hot:
            let columns = width > 560 ? 2 : 1
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / CGFloat(columns)),
                                                                heightDimension: .absolute(HotSearchItemView.height)))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(
                widthDimension: .fractionalWidth(1), heightDimension: .absolute(HotSearchItemView.height)),
                subitem: item, count: columns)
            group.interItemSpacing = .fixed(20)
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = .init(top: 10, leading: Layout.inset - 10, bottom: 0, trailing: Layout.inset - 10)
            section.boundarySupplementaryItems = [header(extraInset: 10)]
            return section
        }
    }

    /// The 综合 shelf's cards as models, to size the shelf to their text.
    private func shelfCovers(_ section: Section) -> [CoverCardModel] {
        switch section {
        case .albums: return model.albums.prefix(8).map { .album($0, subtitle: $0.artistName) }
        case .playlists: return model.playlists.prefix(8).map { .playlist($0) }
        case .radios: return model.radios.prefix(8).map { .radio($0) }
        default: return []
        }
    }

    private func fullWidth(height: CGFloat, insets: NSDirectionalEdgeInsets) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = insets
        return section
    }

    /// A horizontal shelf reaching the column edges, resting at the content inset.
    private func shelf(itemWidth: CGFloat, height: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .absolute(itemWidth), heightDimension: .absolute(height))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = 16
        section.contentInsets = .init(top: Theme.Layout.sectionHeaderSpacing + 6, leading: Layout.inset, bottom: 6,
                                      trailing: Layout.inset)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    /// `CardGrid`: adaptive columns from `minWidth` up to 40pt wider, 20pt apart.
    private func grid(minWidth: CGFloat, width: CGFloat, height: (CGFloat) -> CGFloat) -> NSCollectionLayoutSection {
        let available = max(minWidth, width - Layout.inset * 2)
        let spacing: CGFloat = 20
        let columns = max(1, Int((available + spacing) / (minWidth + spacing)))
        let itemWidth = min(minWidth + 40, floor((available - CGFloat(columns - 1) * spacing) / CGFloat(columns)))
        let itemHeight = height(itemWidth)
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(itemWidth),
                                                            heightDimension: .absolute(itemHeight)))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(
            widthDimension: .fractionalWidth(1), heightDimension: .absolute(itemHeight)),
            subitem: item, count: columns)
        group.interItemSpacing = .fixed(spacing)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 24
        section.contentInsets = .init(top: 0, leading: Layout.inset, bottom: 0,
                                      trailing: max(Layout.inset, width - Layout.inset - CGFloat(columns) * itemWidth
                                                        - CGFloat(columns - 1) * spacing))
        return section
    }
}

// MARK: - Page items

/// The picker as a collection item.
private final class SearchTabsItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("SearchTabsItem")
    private let bar = SearchTabsBar()

    override func loadView() { view = bar }

    func configure(selected: SearchViewModel.Tab, onSelect: @escaping (SearchViewModel.Tab) -> Void) {
        bar.configure(selected: selected, onSelect: onSelect)
    }
}

/// The 综合/单曲/歌手/专辑/歌单 segmented picker.
private final class SearchTabsBar: NSView {
    private let control = NSSegmentedControl()
    private var onSelect: ((SearchViewModel.Tab) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let container = self
        control.segmentCount = SearchViewModel.Tab.allCases.count
        for tab in SearchViewModel.Tab.allCases {
            control.setLabel(tab.title, forSegment: tab.rawValue)
        }
        control.trackingMode = .selectOne
        control.segmentDistribution = .fillEqually
        control.target = self
        control.action = #selector(changed)
        control.setAccessibilityIdentifier("searchTabs")
        container.addPinned(control)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 24) }

    func configure(selected: SearchViewModel.Tab, onSelect: @escaping (SearchViewModel.Tab) -> Void) {
        control.selectedSegment = selected.rawValue
        self.onSelect = onSelect
    }

    @objc private func changed() {
        guard let tab = SearchViewModel.Tab(rawValue: control.selectedSegment) else { return }
        onSelect?(tab)
    }
}

/// The spinner, "没有找到相关结果", or the empty page's prompt.
private final class SearchStateItem: NSCollectionViewItem {
    enum State { case loading, empty, prompt }
    static let identifier = NSUserInterfaceItemIdentifier("SearchStateItem")

    private let spinner = NSProgressIndicator()
    private let icon = NSImageView()
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 13, weight: .bold))
    private let subtitleLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .tertiaryLabelColor, lines: 0)
    private let stack = NSStackView()
    private var stackCenter: NSLayoutConstraint!
    private var stackTop: NSLayoutConstraint!

    override func loadView() {
        let container = NSView()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(spinner)
        icon.contentTintColor = .tertiaryLabelColor
        titleLabel.alignment = .center
        subtitleLabel.alignment = .center
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setViews([icon, titleLabel, subtitleLabel], in: .top)
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        stackCenter = stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        stackTop = stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 60)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor),
            stackCenter,
        ])
        view = container
    }

    func configure(_ state: State) {
        switch state {
        case .loading:
            stack.isHidden = true
            spinner.startAnimation(nil)
        case .empty:
            spinner.stopAnimation(nil)
            stack.isHidden = false
            stack.spacing = 12
            icon.image = NSImage.symbol("magnifyingglass", pointSize: 40)
            titleLabel.stringValue = String(localized: "没有找到相关结果")
            titleLabel.font = .systemFont(ofSize: 13, weight: .bold)
            titleLabel.textColor = .labelColor
            subtitleLabel.isHidden = true
            stackTop.isActive = false
            stackCenter.isActive = true
        case .prompt:
            spinner.stopAnimation(nil)
            stack.isHidden = false
            stack.spacing = 16
            icon.image = NSImage.symbol("magnifyingglass", pointSize: 48, weight: .light)
            titleLabel.stringValue = String(localized: "探索海量华语流行与经典音乐")
            titleLabel.font = .systemFont(ofSize: 13, weight: .bold)
            titleLabel.textColor = .secondaryLabelColor
            subtitleLabel.stringValue = String(localized: "输入歌曲名称、歌手名或歌单关键字开始搜索")
            subtitleLabel.isHidden = false
            stackCenter.isActive = false
            stackTop.isActive = true
        }
    }
}

/// Search history as chips (`ChipButtonStyle`, unselected), wrapping onto
/// new lines; right-click removes one.
private final class SearchHistoryItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("SearchHistoryItem")
    static let chipHeight: CGFloat = 26
    static let spacing: CGFloat = 8

    private let container = FlippedView()
    private var chips: [ChipControl] = []
    private var onSelect: ((String) -> Void)?
    private var onRemove: ((String) -> Void)?

    override func loadView() { view = container }

    static func height(for queries: [String], width: CGFloat) -> CGFloat {
        let frames = layout(widths: queries.map(ChipControl.width(for:)), in: width)
        return max(chipHeight, frames.last.map { $0.maxY } ?? chipHeight)
    }

    private static func layout(widths: [CGFloat], in width: CGFloat) -> [NSRect] {
        var x: CGFloat = 0, y: CGFloat = 0
        return widths.map { chipWidth in
            let w = min(chipWidth, width)
            if x > 0, x + w > width {
                x = 0
                y += chipHeight + spacing
            }
            defer { x += w + spacing }
            return NSRect(x: x, y: y, width: w, height: chipHeight)
        }
    }

    func configure(queries: [String], onSelect: @escaping (String) -> Void, onRemove: @escaping (String) -> Void) {
        self.onSelect = onSelect
        self.onRemove = onRemove
        chips.forEach { $0.removeFromSuperview() }
        chips = queries.map { query in
            let chip = ChipControl(title: query)
            chip.onPress = { [weak self] in self?.onSelect?(query) }
            chip.menuProvider = { [weak self] in
                let menu = NSMenu()
                menu.addItem(ClosureMenuItem(title: String(localized: "删除")) { self?.onRemove?(query) })
                return menu
            }
            container.addSubview(chip)
            return chip
        }
        view.needsLayout = true
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let frames = Self.layout(widths: chips.map { ChipControl.width(for: $0.title) }, in: view.bounds.width)
        for (chip, frame) in zip(chips, frames) { chip.frame = frame }
    }
}

/// A capsule chip: 12pt medium text, primary 0.06 fill (0.1 hovered).
private final class ChipControl: PressableControl {
    let title: String
    var menuProvider: (() -> NSMenu)?
    private let label: NSTextField

    static func width(for title: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        // The label's cell needs a few points beyond the glyphs or it truncates.
        return ceil((title as NSString).size(withAttributes: [.font: font]).width) + 6 + 24
    }

    init(title: String) {
        self.title = title
        label = NSTextField.label(title, font: .systemFont(ofSize: 12, weight: .medium))
        super.init(frame: .zero)
        pressScale = 0.95
        pressedOpacity = 1
        layer?.cornerCurve = .continuous
        label.translatesAutoresizingMaskIntoConstraints = true
        label.alignment = .center
        addSubview(label)
        setAccessibilityLabel(title)
        updateFill()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        let height = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 8, y: ((bounds.height - height) / 2).rounded(), width: max(0, bounds.width - 16),
                             height: height)
    }

    override func hoverDidChange() { updateFill() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() {
        layer?.backgroundColor = resolvedCGColor(.primary(isHovering ? 0.1 : 0.06))
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

/// One 热搜 entry: rank (top three in the accent colour), the term, and the
/// service's line about it.
private final class HotSearchItemView: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("HotSearchItemView")
    static let height: CGFloat = 36

    private let control = PressableControl()
    private let rankLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 15, weight: .semibold))
    private let wordLabel = NSTextField.label(font: .systemFont(ofSize: 13, weight: .medium))
    private let tagLabel = NSTextField.label(font: .systemFont(ofSize: 9, weight: .bold), color: NativeTheme.accent)
    private let detailLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    private var onPress: (() -> Void)?

    override func loadView() {
        control.pressScale = 1
        control.pressedOpacity = 0.7
        control.wantsLayer = true
        control.layer?.cornerRadius = Theme.Radius.standard
        control.layer?.cornerCurve = .continuous
        rankLabel.alignment = .center
        for label in [rankLabel, wordLabel, tagLabel, detailLabel] {
            control.addSubview(label)
        }
        NSLayoutConstraint.activate([
            rankLabel.leadingAnchor.constraint(equalTo: control.leadingAnchor, constant: 10),
            rankLabel.widthAnchor.constraint(equalToConstant: 24),
            rankLabel.centerYAnchor.constraint(equalTo: control.centerYAnchor),
            wordLabel.leadingAnchor.constraint(equalTo: rankLabel.trailingAnchor, constant: 10),
            tagLabel.leadingAnchor.constraint(equalTo: wordLabel.trailingAnchor, constant: 6),
            tagLabel.centerYAnchor.constraint(equalTo: wordLabel.centerYAnchor),
            tagLabel.trailingAnchor.constraint(lessThanOrEqualTo: control.trailingAnchor, constant: -10),
            detailLabel.leadingAnchor.constraint(equalTo: wordLabel.leadingAnchor),
            detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: control.trailingAnchor, constant: -10),
            wordLabel.topAnchor.constraint(equalTo: control.topAnchor, constant: 5),
            detailLabel.topAnchor.constraint(equalTo: wordLabel.bottomAnchor, constant: 1),
        ])
        wordLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tagLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.onPress = { [weak self] in self?.onPress?() }
        control.onHoverChange = { [weak self] hovering in
            guard let self else { return }
            self.control.layer?.backgroundColor = hovering ? self.control.resolvedCGColor(.primary(0.06))
                                                           : NSColor.clear.cgColor
        }
        view = control
    }

    func configure(rank: Int, entry: MusicAPI.HotSearch, onPress: @escaping () -> Void) {
        self.onPress = onPress
        rankLabel.stringValue = String(rank)
        rankLabel.textColor = rank <= 3 ? NativeTheme.accent : .tertiaryLabelColor
        wordLabel.stringValue = entry.word
        wordLabel.font = .systemFont(ofSize: 13, weight: rank <= 3 ? .semibold : .medium)
        tagLabel.stringValue = Self.tag(for: entry.iconType) ?? ""
        tagLabel.isHidden = tagLabel.stringValue.isEmpty
        detailLabel.stringValue = entry.detail ?? ""
        detailLabel.isHidden = entry.detail == nil
        control.setAccessibilityLabel(String(rank) + " " + entry.word)
        view.needsLayout = true
    }

    /// The service's markers that carry a word: 热 and 新, as its own list shows.
    private static func tag(for iconType: Int) -> String? {
        switch iconType {
        case 1: return "HOT"
        case 2, 5: return "NEW"
        case 4: return "UP"
        default: return nil
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // Without a detail line the term sits in the middle.
        if let top = control.constraints.first(where: { $0.firstItem === wordLabel && $0.firstAttribute == .top }) {
            top.constant = detailLabel.isHidden ? (Self.height - wordLabel.intrinsicContentSize.height) / 2 : 5
        }
    }
}

private extension NSButton {
    /// Runs `handler` on click (the button keeps it until it goes away).
    func onAction(_ handler: @escaping () -> Void) {
        let box = ActionBox(handler)
        target = box
        action = #selector(ActionBox.run)
        objc_setAssociatedObject(self, &ActionBox.key, box, .OBJC_ASSOCIATION_RETAIN)
    }
}

private final class ActionBox: NSObject {
    nonisolated(unsafe) static var key: UInt8 = 0
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run() { handler() }
}

#endif
