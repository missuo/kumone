#if os(iOS)
import Combine
import UIKit

/// What the search field suggests while typing (#238), shown as the search
/// controller's results: a link to open when the text holds one, whole
/// search terms, then matching songs, artists, albums and playlists in the
/// order the service suggests.
final class SearchSuggestionsViewController: UIViewController, UICollectionViewDelegate {
    enum Selection {
        case link(String)
        case keyword(String)
        case song(Track)
        case artist(Int)
        case album(Int)
        case playlist(Int)
    }

    var onSelect: ((Selection) -> Void)?

    private enum Section: Hashable {
        case link, keywords
        case category(SearchSuggestions.Category)
    }

    private enum Item: Hashable {
        case link
        case keyword(String)
        case song(Int)
        case artist(Int)
        case album(Int)
        case playlist(Int)
    }

    private let model = SearchSuggestionsModel()
    private var bag = CancellableBag()
    private var text = ""
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var songs: [Int: Track] = [:]
    private var artists: [Int: ArtistSummary] = [:]
    private var albums: [Int: AlbumSummary] = [:]
    private var playlists: [Int: PlaylistSummary] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.headerMode = .supplementary
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = configuration
            if let section = self?.dataSource.sectionIdentifier(for: index), case .category = section {
                config.headerMode = .supplementary
            } else {
                config.headerMode = .none
            }
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .onDrag
        collectionView.accessibilityIdentifier = "searchSuggestions"
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        adoptContentScrollView(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        configureDataSource()
        model.$suggestions
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.applySnapshot() } }
            .store(in: &bag)
    }

    /// The field's text changed.
    func update(text: String) {
        self.text = text
        model.query = text
        if isViewLoaded { applySnapshot() }
    }

    // MARK: Data

    private func configureDataSource() {
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            guard let self else { return }
            var content = UIListContentConfiguration.subtitleCell()
            content.imageProperties.tintColor = .secondaryLabel
            content.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body)
            content.secondaryTextProperties.color = .secondaryLabel
            content.textProperties.numberOfLines = 1
            content.secondaryTextProperties.numberOfLines = 1
            switch item {
            case .link:
                content.image = UIImage(systemName: "link")
                content.imageProperties.tintColor = NativeTheme.accent
                content.text = String(localized: "打开链接")
                content.secondaryText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                cell.accessibilityIdentifier = "searchSuggestionLink"
            case .keyword(let keyword):
                content = UIListContentConfiguration.cell()
                content.image = UIImage(systemName: "magnifyingglass")
                content.imageProperties.tintColor = .secondaryLabel
                let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                content.text = keyword == typed ? String(localized: "搜索“\(keyword)”") : keyword
                cell.accessibilityIdentifier = "searchSuggestionKeyword"
            case .song(let id):
                let track = songs[id]
                content.image = UIImage(systemName: "music.note")
                content.text = track?.name
                content.secondaryText = track?.artistNames
            case .artist(let id):
                content = UIListContentConfiguration.cell()
                content.image = UIImage(systemName: "person")
                content.imageProperties.tintColor = .secondaryLabel
                content.text = artists[id]?.name
            case .album(let id):
                content.image = UIImage(systemName: "opticaldisc")
                content.text = albums[id]?.name
                content.secondaryText = albums[id]?.artistName
            case .playlist(let id):
                content = UIListContentConfiguration.cell()
                content.image = UIImage(systemName: "music.note.list")
                content.imageProperties.tintColor = .secondaryLabel
                content.text = playlists[id]?.name
            }
            cell.contentConfiguration = content
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, indexPath in
            var content = UIListContentConfiguration.plainHeader()
            if case .category(let category) = self?.dataSource.sectionIdentifier(for: indexPath.section) {
                content.text = Self.title(of: category)
            }
            header.contentConfiguration = content
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
        dataSource.supplementaryViewProvider = { view, _, indexPath in
            view.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private static func title(of category: SearchSuggestions.Category) -> String {
        switch category {
        case .songs: return String(localized: "单曲")
        case .artists: return String(localized: "歌手")
        case .albums: return String(localized: "专辑")
        case .playlists: return String(localized: "歌单")
        }
    }

    private func applySnapshot() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        guard !typed.isEmpty else {
            dataSource.apply(snapshot, animatingDifferences: false)
            return
        }
        if MusicLinkOpener.containsLink(text) {
            snapshot.appendSections([.link])
            snapshot.appendItems([.link])
        }
        // Suggestions answer the text they were asked for; older ones would
        // flash words the user no longer types.
        let suggestions = model.suggestionsQuery == typed ? model.suggestions : SearchSuggestions()
        var seen: Set<String> = []
        let keywords = ([typed] + suggestions.keywords).filter { seen.insert($0).inserted }.prefix(8)
        snapshot.appendSections([.keywords])
        snapshot.appendItems(keywords.map { Item.keyword($0) })

        songs = [:]; artists = [:]; albums = [:]; playlists = [:]
        for category in suggestions.order {
            var items: [Item] = []
            switch category {
            case .songs:
                for track in suggestions.songs where songs[track.id] == nil {
                    songs[track.id] = track
                    items.append(.song(track.id))
                }
            case .artists:
                for artist in suggestions.artists where artists[artist.id] == nil {
                    artists[artist.id] = artist
                    items.append(.artist(artist.id))
                }
            case .albums:
                for album in suggestions.albums where albums[album.id] == nil {
                    albums[album.id] = album
                    items.append(.album(album.id))
                }
            case .playlists:
                for playlist in suggestions.playlists where playlists[playlist.id] == nil {
                    playlists[playlist.id] = playlist
                    items.append(.playlist(playlist.id))
                }
            }
            guard !items.isEmpty else { continue }
            snapshot.appendSections([.category(category)])
            snapshot.appendItems(items)
        }
        // Labels depend on the typed text, not only on the item.
        var relabeled = snapshot.itemIdentifiers(inSection: .keywords)
        if snapshot.sectionIdentifiers.contains(.link) { relabeled.append(.link) }
        snapshot.reconfigureItems(relabeled)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: Selection

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        let selection: Selection?
        switch item {
        case .link: selection = .link(text)
        case .keyword(let keyword): selection = .keyword(keyword)
        case .song(let id): selection = songs[id].map(Selection.song)
        case .artist(let id): selection = .artist(id)
        case .album(let id): selection = .album(id)
        case .playlist(let id): selection = .playlist(id)
        }
        if let selection { onSelect?(selection) }
    }
}
#endif
