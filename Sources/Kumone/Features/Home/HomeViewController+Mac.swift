#if os(macOS)
// 推荐 — the native macOS home page: feature cards (signed in), then shelves
// of recommended and radar playlists, toplists, new albums and artists.
// Content comes from the shared `HomeViewModel`; a login or logout reloads
// it in place.
import AppKit
import Combine

@MainActor
final class HomeViewController: NSViewController {
    private let model = HomeViewModel.shared
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?
    private var lastLoggedIn: Bool?

    private let page = PageScrollView(
        bottomInset: Theme.Layout.sectionSpacing + PageMetrics.playerClearance + Theme.Layout.contentInset - 8)
    private var loadingView: NSView?
    private var errorView: NSView?

    private let featureRow = FeatureCardRow()
    private let playlistsShelf = ShelfView(title: String(localized: "推荐歌单"), rowHeight: Theme.Layout.coverShelfHeight)
    private let radarShelf = ShelfView(title: String(localized: "雷达歌单"), rowHeight: Theme.Layout.coverShelfHeight)
    private let toplistsShelf = ShelfView(title: String(localized: "排行榜"), rowHeight: Theme.Layout.coverShelfHeight)
    private let albumsShelf = ShelfView(title: String(localized: "新碟上架"), rowHeight: Theme.Layout.coverShelfHeight,
                                        verticalPadding: 0)
    private let artistsShelf = ShelfView(title: String(localized: "推荐歌手"), rowHeight: Theme.Layout.artistShelfHeight)

    override func loadView() {
        view = FlippedView()
        title = String(localized: "推荐")
        page.translatesAutoresizingMaskIntoConstraints = false
        view.addPinned(page)
        albumsShelf.fitsCardsToWidth = true
        for section in [featureRow, playlistsShelf, radarShelf, toplistsShelf, albumsShelf, artistsShelf] as [NSView] {
            page.addSection(section)
            section.isHidden = true
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: model) { [weak self] in PageTransition.whenIdle(self) { self?.render() } }.store(in: &bag)
        // Login, logout and account switches rebuild the page (#hot reload).
        coalescedChanges(of: account) { [weak self] in self?.accountChanged() }.store(in: &bag)
        render()
        accountChanged()
    }

    deinit { loadTask?.cancel() }

    private func accountChanged() {
        let loggedIn = account.isLoggedIn
        featureRow.update(loggedIn: loggedIn, dailyCover: model.dailyFirstCover)
        guard loggedIn != lastLoggedIn else { return }
        lastLoggedIn = loggedIn
        load()
    }

    private func load() {
        loadTask?.cancel()
        let loggedIn = account.isLoggedIn
        loadTask = Task { [weak self] in await self?.model.load(loggedIn: loggedIn) }
    }

    private func reload() {
        loadTask?.cancel()
        let loggedIn = account.isLoggedIn
        loadTask = Task { [weak self] in await self?.model.reload(loggedIn: loggedIn) }
    }

    // MARK: Rendering

    private func render() {
        switch model.state {
        case .idle, .loading:
            showLoading()
        case .error(let message):
            showError(message)
        case .loaded:
            showLoaded()
        }
    }

    private func showLoading() {
        errorView?.removeFromSuperview()
        errorView = nil
        page.isHidden = true
        guard loadingView == nil else { return }
        let loading = HomeSkeletonView()
        loading.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loading)
        NSLayoutConstraint.activate([
            loading.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            loading.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            loading.topAnchor.constraint(equalTo: view.topAnchor),
        ])
        loadingView = loading
    }

    private func showError(_ message: String) {
        loadingView?.removeFromSuperview()
        loadingView = nil
        page.isHidden = true
        errorView?.removeFromSuperview()
        let error = StateMessageView(.error(message: message) { [weak self] in self?.reload() })
        error.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(error)
        NSLayoutConstraint.activate([
            error.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            error.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            error.topAnchor.constraint(equalTo: view.topAnchor),
            error.heightAnchor.constraint(greaterThanOrEqualToConstant: 400),
            error.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor),
        ])
        errorView = error
    }

    private func showLoaded() {
        loadingView?.removeFromSuperview()
        loadingView = nil
        errorView?.removeFromSuperview()
        errorView = nil
        page.isHidden = false

        let lines = Theme.Layout.shelfTitleLineLimit
        featureRow.update(loggedIn: account.isLoggedIn, dailyCover: model.dailyFirstCover)

        let playlists = model.recommendPlaylists.prefix(12).map {
            CoverCardModel.playlist($0, subtitle: $0.copywriter, titleLines: lines, idPrefix: "home-rec")
        }
        playlistsShelf.setCovers(Array(playlists))
        playlistsShelf.isHidden = playlists.isEmpty

        let radars = model.radarPlaylists.map { radar in
            CoverCardModel(id: "radar-\(radar.id)", coverURL: radar.coverURL?.resizedImageURL(384),
                           title: radar.title, subtitle: radar.subtitle, titleLines: lines,
                           destination: .radarPlaylist(radar.id), play: .playlist(radar.id))
        }
        radarShelf.setCovers(radars)
        radarShelf.isHidden = radars.isEmpty

        toplistsShelf.setCovers(model.toplists.map(CoverCardModel.toplist))
        toplistsShelf.isHidden = model.toplists.isEmpty

        albumsShelf.setCovers(model.newAlbums.map {
            CoverCardModel.album($0, subtitle: $0.artistName, playable: true, titleLines: lines, idPrefix: "home-album")
        })
        albumsShelf.isHidden = model.newAlbums.isEmpty

        artistsShelf.setArtists(model.topArtists.map(ArtistCardModel.init))
        artistsShelf.isHidden = model.topArtists.isEmpty
    }
}

// MARK: - Feature cards

/// 每日推荐 · 私人漫游 · 心动模式, in a sideways scroll (signed in only).
private final class FeatureCardRow: NSView {
    private let scrollView = HorizontalScrollView()
    private let row = NSStackView()
    private let daily = FeatureCardView()
    private let fm = FeatureCardView()
    private let heartbeat = FeatureCardView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let inset = Theme.Layout.contentInset
        row.orientation = .horizontal
        row.spacing = 16
        row.edgeInsets = NSEdgeInsets(top: 6, left: inset, bottom: 6, right: inset)
        row.translatesAutoresizingMaskIntoConstraints = false
        fm.scalesOnHover = true
        heartbeat.scalesOnHover = true
        fm.configure(with: FeatureCardModel(kind: .fm))
        heartbeat.configure(with: FeatureCardModel(kind: .heartbeat))
        daily.configure(with: FeatureCardModel(kind: .daily))
        for card in [daily, fm, heartbeat] {
            card.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                card.widthAnchor.constraint(equalToConstant: FeatureCardModel.size.width),
                card.heightAnchor.constraint(equalToConstant: FeatureCardModel.size.height),
            ])
            card.onPress = { [weak card] in
                guard let kind = card?.model?.kind else { return }
                CardActions.open(kind)
            }
            row.addArrangedSubview(card)
        }
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(row)
        scrollView.documentView = document
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            row.topAnchor.constraint(equalTo: document.topAnchor),
            row.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
            document.widthAnchor.constraint(greaterThanOrEqualTo: scrollView.contentView.widthAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            // `.padding(.top, 8)` above the row.
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            scrollView.heightAnchor.constraint(equalToConstant: FeatureCardModel.size.height + 12),
            bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(loggedIn: Bool, dailyCover: String?) {
        // Anonymous users go straight to the recommended playlists; the login
        // entry lives in the sidebar only.
        isHidden = !loggedIn
        let model = FeatureCardModel(kind: .daily, coverURL: dailyCover?.resizedImageURL(512))
        if daily.model != model { daily.configure(with: model) }
    }
}

// MARK: - Loading skeleton

/// Three feature placeholders and two placeholder shelves.
private final class HomeSkeletonView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Layout.sectionSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        let features = NSStackView(views: (0..<3).map { _ in
            ShimmerView(width: FeatureCardModel.size.width, height: FeatureCardModel.size.height,
                        cornerRadius: Theme.Radius.large)
        })
        features.spacing = 16
        stack.addArrangedSubview(features)
        for _ in 0..<2 {
            let shelf = SkeletonShelfView()
            stack.addArrangedSubview(shelf)
            shelf.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        let inset = Theme.Layout.contentInset
        addPinned(stack, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A 120×20 title bar over six skeleton cards sized to fit the width.
private final class SkeletonShelfView: FlippedView {
    private let titleBar = ShimmerView(cornerRadius: 4)
    private var cards: [(cover: ShimmerView, line1: ShimmerView, line2: ShimmerView)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(titleBar)
        for _ in 0..<6 {
            let card = (ShimmerView(), ShimmerView(cornerRadius: 4), ShimmerView(cornerRadius: 4))
            addSubview(card.0)
            addSubview(card.1)
            addSubview(card.2)
            cards.append(card)
        }
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 20 + Theme.Layout.sectionHeaderSpacing
            + Theme.Layout.coverShelfHeight).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        titleBar.frame = NSRect(x: 0, y: 0, width: 120, height: 20)
        let size = Theme.Layout.fittedShelfCardSize(availableWidth: bounds.width, leadingInset: 0)
        var x: CGFloat = 0
        let top = 20 + Theme.Layout.sectionHeaderSpacing
        for card in cards {
            card.cover.frame = NSRect(x: x, y: top, width: size, height: size)
            card.line1.frame = NSRect(x: x, y: top + size + 8, width: size * 0.8, height: 12)
            card.line2.frame = NSRect(x: x, y: top + size + 8 + 12 + 8, width: size * 0.5, height: 10)
            x += size + 16
        }
    }
}
#endif
