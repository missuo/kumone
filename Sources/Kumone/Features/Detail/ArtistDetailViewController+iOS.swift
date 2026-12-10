#if os(iOS)
// The native iOS artist page: portrait header with 播放热门 / 关注 / ⋯,
// 热门单曲 (with 全部歌曲 › to the paged full list, #208), then shelves of
// albums, EPs and singles, and similar artists, around the shared native
// song list (`TrackListController`). Compact widths use the phone header (100pt portrait,
// full-width play button); regular widths the desktop one. Data:
// `ArtistDetailModel`.
import Combine
import UIKit

@MainActor
final class ArtistDetailViewController: UIViewController {
    private let model: ArtistDetailModel
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?

    /// The song list owns the scrolling: the artist header and the 热门单曲
    /// title are its header, the shelves its footer.
    private let list = TrackListController(style: .compact)
    private let headerStack = UIStackView()
    private let footerStack = UIStackView()
    private let headerSlot = ArtistHeaderSlot()
    private let songsHeader = SectionHeaderView()
    private var shelves: (albums: ShelfView, eps: ShelfView, similar: ShelfView)?
    private var shelvesCompact: Bool?

    init(artistID: Int) {
        model = ArtistDetailModel(artistID: artistID)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    private var isCompact: Bool { BrowseLayout.isCompact(traitCollection) }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemBackground
        addChild(list)
        list.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(list.view)
        NSLayoutConstraint.activate([
            list.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            list.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            list.view.topAnchor.constraint(equalTo: view.topAnchor),
            list.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        list.didMove(toParent: self)
        list.source = .artist(model.artistID)

        for stack in [headerStack, footerStack] {
            stack.axis = .vertical
            stack.alignment = .fill
        }
        songsHeader.heightAnchor.constraint(equalToConstant: ceil(SectionHeaderView.titleFont.lineHeight) + 2).isActive = true
        headerStack.addArrangedSubview(headerSlot)
        headerStack.addArrangedSubview(songsHeader)
        headerSlot.onPlay = { [weak self] in self?.model.playHotSongs() }
        headerSlot.onFollow = { [weak self] in self?.model.toggleFollow() }
        headerSlot.onReduce = { [weak self] in self?.model.reduceRecommendations() }
        let artistID = model.artistID
        songsHeader.configure(title: String(localized: "热门单曲"), accessory: (
            String(localized: "全部歌曲"), "artistAllSongs", { [weak self] in
                AppRouter.shared.open(.artistSongs(id: artistID, name: self?.model.artist?.name ?? ""))
            }))
        applyMetrics()

        coalescedChanges(of: model) { [weak self] in self?.render() }.store(in: &bag)
        coalescedChanges(of: account) { [weak self] in self?.renderHeader() }.store(in: &bag)
        render()
        loadTask = Task { [weak self] in await self?.model.load() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass else { return }
        applyMetrics()
        render()
    }

    /// Phone vs desktop spacing: 16 vs 26 between sections, 16 vs 24 insets.
    private func applyMetrics() {
        let compact = isCompact
        let gap: CGFloat = compact ? 16 : 26
        let inset: CGFloat = compact ? 16 : Theme.Layout.contentInset
        headerStack.spacing = gap
        footerStack.spacing = gap
        songsHeader.horizontalInset = inset
        list.setHeader(headerStack, insets: UIEdgeInsets(top: compact ? 12 : 16, left: 0, bottom: gap, right: 0))
        guard shelvesCompact != compact else { return }
        shelvesCompact = compact
        footerStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let albumSize = CGSize(width: Theme.Layout.cardSize,
                               height: CoverCardView.height(titleLines: 2, hasSubtitle: true))
        let similar: ArtistCardView.Metrics = compact ? .similarCompact : .similarRegular
        let made = (
            albums: ShelfView(title: String(localized: "专辑"), itemSize: albumSize, inset: inset, headerSpacing: gap),
            eps: ShelfView(title: String(localized: "EP 与单曲"), itemSize: albumSize, inset: inset, headerSpacing: gap),
            similar: ShelfView(title: String(localized: "相似歌手"),
                               itemSize: CGSize(width: similar.imageSize, height: similar.height),
                               inset: inset, headerSpacing: gap)
        )
        for shelf in [made.albums, made.eps, made.similar] { footerStack.addArrangedSubview(shelf) }
        shelves = made
        list.setFooter(footerStack, insets: UIEdgeInsets(top: gap, left: 0, bottom: gap, right: 0))
    }

    private func render() {
        renderHeader()
        songsHeader.isHidden = model.artist == nil || model.hotSongs.isEmpty
        list.context = model.playContext
        list.setTracks(model.artist == nil ? [] : model.hotSongs)
        if let shelves {
            shelves.albums.setCovers(model.albums.map { .album($0, subtitle: $0.publishYear) })
            shelves.albums.isHidden = model.albums.isEmpty
            shelves.eps.setCovers(model.epsAndSingles.map { .album($0, subtitle: $0.publishYear, idPrefix: "ep") })
            shelves.eps.isHidden = model.epsAndSingles.isEmpty
            shelves.similar.setArtists(model.similar.map(ArtistCardModel.init),
                                       metrics: isCompact ? .similarCompact : .similarRegular)
            shelves.similar.isHidden = model.similar.isEmpty
        }
        list.headerDidChange()
        list.footerDidChange()
    }

    private func renderHeader() {
        let inset: CGFloat = isCompact ? 16 : Theme.Layout.contentInset
        if let artist = model.artist {
            headerSlot.showArtist(artist, isFollowed: model.isFollowed, loggedIn: account.isLoggedIn,
                                  canReduce: model.canReduceRecommendations, compact: isCompact, inset: inset)
        } else if let message = model.errorMessage, !model.isLoading {
            headerSlot.showError(message) { [weak self] in
                self?.loadTask = Task { [weak self] in await self?.model.load() }
            }
        } else {
            headerSlot.showLoading(compact: isCompact, inset: inset)
        }
        list.headerDidChange()
    }
}

// MARK: - Header

/// Shows the artist header, its loading skeleton or the error state.
private final class ArtistHeaderSlot: UIView {
    var onPlay: (() -> Void)?
    var onFollow: (() -> Void)?
    var onReduce: (() -> Void)?
    private var current: UIView?

    private var shownKey: String?
    private var shownHeader: ArtistHeaderContent?

    func showArtist(_ artist: ArtistSummary, isFollowed: Bool, loggedIn: Bool, canReduce: Bool, compact: Bool,
                    inset: CGFloat) {
        let key = "artist-\(compact)"
        if key == shownKey, let shownHeader {
            shownHeader.configure(artist: artist, isFollowed: isFollowed, loggedIn: loggedIn, canReduce: canReduce)
            return
        }
        shownKey = key
        let header = ArtistHeaderContent(compact: compact)
        shownHeader = header
        header.configure(artist: artist, isFollowed: isFollowed, loggedIn: loggedIn, canReduce: canReduce)
        header.onPlay = { [weak self] in self?.onPlay?() }
        header.onFollow = { [weak self] in self?.onFollow?() }
        header.onReduce = { [weak self] in self?.onReduce?() }
        install(header, inset: inset)
    }

    func showLoading(compact: Bool, inset: CGFloat) {
        let key = "loading-\(compact)"
        guard key != shownKey else { return }
        shownKey = key
        shownHeader = nil
        let side: CGFloat = compact ? 100 : 180
        let circle = ShimmerView(cornerRadius: side / 2)
        let line1 = ShimmerView(cornerRadius: 4)
        let line2 = ShimmerView(cornerRadius: 4)
        let lines = UIStackView(arrangedSubviews: [line1, line2])
        lines.axis = .vertical
        lines.alignment = .leading
        lines.spacing = 10
        let row = UIStackView(arrangedSubviews: [circle, lines])
        row.alignment = .center
        row.spacing = compact ? 14 : 24
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: side),
            circle.heightAnchor.constraint(equalToConstant: side),
            line1.widthAnchor.constraint(equalToConstant: compact ? 150 : 180),
            line1.heightAnchor.constraint(equalToConstant: 14),
            line2.widthAnchor.constraint(equalToConstant: 100),
            line2.heightAnchor.constraint(equalToConstant: 14),
        ])
        install(row, inset: inset, trailingFlexible: true)
    }

    func showError(_ message: String, retry: @escaping () -> Void) {
        let key = "error-" + message
        guard key != shownKey else { return }
        shownKey = key
        shownHeader = nil
        let state = StateMessageView(.error(message: message, retry: retry))
        state.heightAnchor.constraint(greaterThanOrEqualToConstant: 400).isActive = true
        install(state, inset: 0)
    }

    private func install(_ view: UIView, inset: CGFloat, trailingFlexible: Bool = false) {
        current?.removeFromSuperview()
        current = view
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            trailingFlexible ? view.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -inset)
                             : view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
        ])
    }
}

private final class ArtistHeaderContent: UIView {
    var onPlay: (() -> Void)?
    var onFollow: (() -> Void)?
    var onReduce: (() -> Void)?

    private let compact: Bool
    private let portraitShadow = UIView()
    private let portrait = ArtworkImageView()
    private let kindLabel = UILabel()
    private let nameLabel = UILabel()
    private let aliasLabel = UILabel()
    private let statsLabel = UILabel()
    private let playButton: GradientCapsuleButton
    private let followCircle = SoftCapsuleButton(symbol: "plus", side: 38, symbolSize: 14)
    private let followCapsule = SoftCapsuleButton(title: String(localized: "关注"), symbol: "plus")
    private let moreButton: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "ellipsis",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        configuration.baseForegroundColor = .label
        configuration.background.backgroundColor = UIColor.label.withAlphaComponent(0.06)
        configuration.background.cornerRadius = 19
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = String(localized: "更多操作")
        return button
    }()

    init(compact: Bool) {
        self.compact = compact
        playButton = GradientCapsuleButton(title: String(localized: "播放热门"), symbol: "play.fill",
                                           verticalPadding: compact ? 9 : 8)
        super.init(frame: .zero)
        portrait.shape = .circle
        portraitShadow.layer.shadowColor = UIColor.black.cgColor
        portraitShadow.layer.shadowOpacity = compact ? 0.2 : 0.25
        portraitShadow.layer.shadowRadius = compact ? 10 : 16
        portraitShadow.layer.shadowOffset = CGSize(width: 0, height: compact ? 4 : 8)
        portraitShadow.addPinnedSubview(portrait)
        let side: CGFloat = compact ? 100 : 180
        portraitShadow.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            portraitShadow.widthAnchor.constraint(equalToConstant: side),
            portraitShadow.heightAnchor.constraint(equalToConstant: side),
        ])
        portraitShadow.layer.shadowPath = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).cgPath

        kindLabel.text = String(localized: "歌手").uppercased()
        kindLabel.font = .preferredFont(forTextStyle: .subheadline)
        kindLabel.textColor = .secondaryLabel
        nameLabel.numberOfLines = 2
        nameLabel.font = compact ? .systemFont(ofSize: 18, weight: .bold)
            : UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: .systemFont(
                ofSize: UIFont.preferredFont(forTextStyle: .largeTitle).pointSize, weight: .bold))
        aliasLabel.font = .systemFont(ofSize: compact ? 12 : 13)
        aliasLabel.textColor = .secondaryLabel
        statsLabel.font = .systemFont(ofSize: compact ? 11 : 11.5)
        statsLabel.textColor = compact ? .secondaryLabel : .tertiaryLabel

        playButton.addAction(UIAction { [weak self] _ in self?.onPlay?() }, for: .primaryActionTriggered)
        followCircle.addAction(UIAction { [weak self] _ in self?.onFollow?() }, for: .primaryActionTriggered)
        followCapsule.addAction(UIAction { [weak self] _ in self?.onFollow?() }, for: .primaryActionTriggered)
        moreButton.accessibilityIdentifier = "artistMore"
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.menu = UIMenu(children: [UIAction(title: String(localized: "减少推荐")) { [weak self] _ in
            self?.onReduce?()
        }])

        let text = UIStackView(arrangedSubviews: compact ? [nameLabel, aliasLabel, statsLabel]
                                                         : [kindLabel, nameLabel, aliasLabel, statsLabel])
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = compact ? 5 : 8
        if compact {
            let top = UIStackView(arrangedSubviews: [portraitShadow, text])
            top.alignment = .center
            top.spacing = 14
            let actions = UIStackView(arrangedSubviews: [playButton, followCircle, moreButton])
            actions.spacing = 10
            actions.alignment = .center
            NSLayoutConstraint.activate([
                followCircle.widthAnchor.constraint(equalToConstant: 38),
                moreButton.widthAnchor.constraint(equalToConstant: 38),
                followCircle.heightAnchor.constraint(equalToConstant: 38),
                moreButton.heightAnchor.constraint(equalToConstant: 38),
            ])
            let column = UIStackView(arrangedSubviews: [top, actions])
            column.axis = .vertical
            column.spacing = 14
            column.alignment = .fill
            addPinnedSubview(column)
        } else {
            let actions = UIStackView(arrangedSubviews: [playButton, followCapsule, moreButton])
            actions.spacing = 10
            actions.alignment = .center
            moreButton.widthAnchor.constraint(equalToConstant: 38).isActive = true
            moreButton.heightAnchor.constraint(equalToConstant: 38).isActive = true
            text.addArrangedSubview(actions)
            text.setCustomSpacing(8 + 6 + 8, after: statsLabel)
            let row = UIStackView(arrangedSubviews: [portraitShadow, text])
            row.alignment = .center
            row.spacing = 28
            addPinnedSubview(row)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(artist: ArtistSummary, isFollowed: Bool, loggedIn: Bool, canReduce: Bool) {
        portrait.setURL(artist.picUrl?.resizedImageURL(compact ? 384 : 512))
        nameLabel.text = artist.name
        aliasLabel.text = artist.alias.joined(separator: " / ")
        aliasLabel.isHidden = artist.alias.isEmpty
        statsLabel.text = ArtistDetailModel.statsLine(artist)
        followCircle.isHidden = !loggedIn || !compact
        followCapsule.isHidden = !loggedIn || compact
        followCircle.set(symbol: isFollowed ? "checkmark" : "plus")
        followCircle.tint = isFollowed ? NativeTheme.accent : .label
        followCircle.accessibilityLabel = isFollowed ? String(localized: "已关注") : String(localized: "关注")
        followCapsule.set(title: isFollowed ? String(localized: "已关注") : String(localized: "关注"),
                          symbol: isFollowed ? "checkmark" : "plus")
        moreButton.isHidden = !(loggedIn && canReduce)
    }
}
#endif
