#if os(macOS)
// The native macOS artist page: portrait header with 播放热门 / 关注 / ⋯,
// 热门单曲 (with 全部歌曲 › to the paged full list, #208) as the shared native
// song list (`TrackListController`), then shelves of albums, EPs and
// singles, and similar artists. Data: `ArtistDetailModel`.
import AppKit
import Combine

@MainActor
final class ArtistDetailViewController: NSViewController {
    private let model: ArtistDetailModel
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?

    /// The song list owns the page's scrolling: the artist header and the
    /// 热门单曲 title scroll as its first row, the shelves as its last.
    private let list = TrackListController(style: .compact)
    private let headerStack = NSStackView()
    private let footerStack = NSStackView()
    private let headerSlot = FlippedView()
    private var headerContent: NSView?
    private let header = ArtistHeaderView()
    private let songsHeader = SectionHeaderView(title: String(localized: "热门单曲"))
    private let songsHeaderRow: InsetContainerView
    private let albumsShelf: ShelfView
    private let epsShelf: ShelfView
    private let similarShelf: ShelfView
    private var errorView: StateMessageView?

    init(artistID: Int) {
        model = ArtistDetailModel(artistID: artistID)
        let albumRow = CoverCardView.height(titleLines: 2, hasSubtitle: true)
        albumsShelf = ShelfView(title: String(localized: "专辑"), rowHeight: albumRow,
                                headerSpacing: 26, verticalPadding: 0)
        epsShelf = ShelfView(title: String(localized: "EP 与单曲"), rowHeight: albumRow,
                             headerSpacing: 26, verticalPadding: 0)
        similarShelf = ShelfView(title: String(localized: "相似歌手"),
                                 rowHeight: ArtistCardView.Metrics.similar.height,
                                 headerSpacing: 26, verticalPadding: 0)
        songsHeaderRow = InsetContainerView(songsHeader, horizontal: Theme.Layout.contentInset)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    override func loadView() {
        view = FlippedView()
        title = String(localized: "歌手")
        addChild(list)
        list.view.translatesAutoresizingMaskIntoConstraints = false
        view.addPinned(list.view)
        list.source = .artist(model.artistID)

        for stack in [headerStack, footerStack] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 26
            stack.detachesHiddenViews = true
        }
        for section in [headerSlot, songsHeaderRow] as [NSView] { addSection(section, to: headerStack) }
        for section in [albumsShelf, epsShelf, similarShelf] as [NSView] { addSection(section, to: footerStack) }
        list.setHeader(headerStack, insets: NSEdgeInsets(top: 16, left: 0, bottom: 26, right: 0))
        list.setFooter(footerStack, insets: NSEdgeInsets(top: 26, left: 0, bottom: 26, right: 0))

        let artistID = model.artistID
        songsHeader.setAccessory(title: String(localized: "全部歌曲"), identifier: "artistAllSongs") { [weak self] in
            AppRouter.shared.open(.artistSongs(id: artistID, name: self?.model.artist?.name ?? ""))
        }
        header.onPlay = { [weak self] in self?.model.playHotSongs() }
        header.onFollow = { [weak self] in self?.model.toggleFollow() }
        header.onReduce = { [weak self] in self?.model.reduceRecommendations() }
    }

    private func addSection(_ view: NSView, to stack: NSStackView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: model) { [weak self] in self?.render() }.store(in: &bag)
        coalescedChanges(of: account) { [weak self] in
            self?.renderHeader()
            self?.list.headerDidChange()
        }.store(in: &bag)
        render()
        loadTask = Task { [weak self] in await self?.model.load() }
    }

    private func render() {
        title = model.artist?.name ?? String(localized: "歌手")
        renderHeader()
        songsHeaderRow.isHidden = model.artist == nil || model.hotSongs.isEmpty
        list.context = model.playContext
        list.setTracks(model.artist == nil ? [] : model.hotSongs)

        albumsShelf.setCovers(model.albums.map { CoverCardModel.album($0, subtitle: $0.publishYear) })
        albumsShelf.isHidden = model.albums.isEmpty
        epsShelf.setCovers(model.epsAndSingles.map { CoverCardModel.album($0, subtitle: $0.publishYear) })
        epsShelf.isHidden = model.epsAndSingles.isEmpty
        similarShelf.setArtists(model.similar.map(ArtistCardModel.init), metrics: .similar)
        similarShelf.isHidden = model.similar.isEmpty
        list.headerDidChange()
        list.footerDidChange()
    }

    private func renderHeader() {
        let content: NSView
        if let artist = model.artist {
            header.configure(artist: artist, isFollowed: model.isFollowed, loggedIn: account.isLoggedIn,
                             canReduce: model.canReduceRecommendations)
            content = header
        } else if model.isLoading {
            content = headerContent is ArtistHeaderSkeleton ? headerContent! : ArtistHeaderSkeleton()
        } else if let message = model.errorMessage {
            if errorView == nil {
                errorView = StateMessageView(.error(message: message) { [weak self] in
                    guard let self else { return }
                    self.loadTask = Task { [weak self] in await self?.model.load() }
                })
            }
            content = errorView!
        } else {
            content = FlippedView()
        }
        if model.errorMessage == nil { errorView = nil }
        guard content !== headerContent else { return }
        headerContent?.removeFromSuperview()
        headerContent = content
        let insets: NSEdgeInsets = content is StateMessageView
            ? NSEdgeInsets()
            : NSEdgeInsets(top: 0, left: Theme.Layout.contentInset, bottom: 0, right: Theme.Layout.contentInset)
        headerSlot.addPinned(content, insets: insets)
        if content is StateMessageView {
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 400).isActive = true
        }
    }
}

// MARK: - Header

private final class ArtistHeaderView: FlippedView {
    var onPlay: (() -> Void)?
    var onFollow: (() -> Void)?
    var onReduce: (() -> Void)?

    private let portraitShadow = NSView()
    private let portrait = ArtworkImageView(frame: .zero)
    private let kindLabel = NSTextField.label(String(localized: "歌手").uppercased(),
                                              font: .preferredFont(forTextStyle: .subheadline),
                                              color: .secondaryLabelColor)
    private let nameLabel = NSTextField.label(font: {
        let base = NSFont.preferredFont(forTextStyle: .largeTitle)
        return NSFont.systemFont(ofSize: base.pointSize, weight: .bold)
    }(), lines: 2)
    private let aliasLabel = NSTextField.label(font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
    private let statsLabel = NSTextField.label(font: .systemFont(ofSize: 11.5), color: .tertiaryLabelColor)
    private let playButton = GradientCapsuleButton(title: String(localized: "播放热门"), symbol: "play.fill")
    private let followButton = SoftCapsuleButton(title: String(localized: "关注"), symbol: "plus")
    private let moreButton = SoftCapsuleButton(symbol: "ellipsis", side: 38, symbolSize: 14,
                                               help: String(localized: "更多操作"))
    private let textColumn = NSStackView()
    private let buttons = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        portrait.isCircular = true
        portraitShadow.wantsLayer = true
        portraitShadow.layer?.shadowColor = NSColor.black.cgColor
        portraitShadow.layer?.shadowOpacity = 0.25
        portraitShadow.layer?.shadowRadius = 16
        portraitShadow.layer?.shadowOffset = CGSize(width: 0, height: -8)
        portraitShadow.addSubview(portrait)
        portraitShadow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(portraitShadow)

        nameLabel.cell?.wraps = true
        nameLabel.lineBreakMode = .byWordWrapping
        nameLabel.cell?.truncatesLastVisibleLine = true
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        aliasLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        playButton.onPress = { [weak self] in self?.onPlay?() }
        followButton.onPress = { [weak self] in self?.onFollow?() }
        moreButton.onPress = { [weak self] in self?.showMoreMenu() }
        moreButton.setAccessibilityIdentifier("artistMore")
        buttons.orientation = .horizontal
        buttons.spacing = 10
        for button in [playButton, followButton, moreButton] { buttons.addArrangedSubview(button) }

        textColumn.orientation = .vertical
        textColumn.alignment = .leading
        textColumn.spacing = 8
        for view in [kindLabel, nameLabel, aliasLabel, statsLabel] as [NSView] {
            textColumn.addArrangedSubview(view)
        }
        textColumn.setCustomSpacing(8 + 6 + 8, after: statsLabel)
        textColumn.addArrangedSubview(buttons)
        textColumn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textColumn)

        NSLayoutConstraint.activate([
            portraitShadow.leadingAnchor.constraint(equalTo: leadingAnchor),
            portraitShadow.widthAnchor.constraint(equalToConstant: 180),
            portraitShadow.heightAnchor.constraint(equalToConstant: 180),
            portraitShadow.centerYAnchor.constraint(equalTo: centerYAnchor),
            portraitShadow.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            textColumn.leadingAnchor.constraint(equalTo: portraitShadow.trailingAnchor, constant: 28),
            textColumn.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            textColumn.centerYAnchor.constraint(equalTo: centerYAnchor),
            textColumn.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
            heightAnchor.constraint(greaterThanOrEqualTo: textColumn.heightAnchor),
        ])
        let fit = heightAnchor.constraint(equalToConstant: 180)
        fit.priority = .defaultLow
        fit.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        portrait.frame = portraitShadow.bounds
        portraitShadow.layer?.shadowPath = CGPath(ellipseIn: portraitShadow.bounds, transform: nil)
    }

    func configure(artist: ArtistSummary, isFollowed: Bool, loggedIn: Bool, canReduce: Bool) {
        portrait.url = artist.picUrl?.resizedImageURL(512)
        nameLabel.stringValue = artist.name
        aliasLabel.stringValue = artist.alias.joined(separator: " / ")
        aliasLabel.isHidden = artist.alias.isEmpty
        statsLabel.stringValue = ArtistDetailModel.statsLine(artist)
        followButton.isHidden = !loggedIn
        followButton.set(title: isFollowed ? String(localized: "已关注") : String(localized: "关注"),
                         symbol: isFollowed ? "checkmark" : "plus")
        moreButton.isHidden = !(loggedIn && canReduce)
    }

    private func showMoreMenu() {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: String(localized: "减少推荐")) { [weak self] in self?.onReduce?() })
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
    }
}

/// A 180pt circle and two bars while the artist loads.
private final class ArtistHeaderSkeleton: FlippedView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let circle = ShimmerView(width: 180, height: 180, cornerRadius: 90)
        let line1 = ShimmerView(width: 180, height: 14, cornerRadius: 4)
        let line2 = ShimmerView(width: 100, height: 14, cornerRadius: 4)
        let lines = NSStackView(views: [line1, line2])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = 10
        let row = NSStackView(views: [circle, lines])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 24
        addPinned(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
#endif
