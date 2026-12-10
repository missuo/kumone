#if os(macOS)
// Minimal native result rows and cards for the search page (and anything
// else that needs them before the shared track list / browse cards land):
//
// - `SearchTrackRowItem`: the `TrackRow` (.full) look — index / playing
//   bars, 42pt artwork, title (+ alias, VIP), artists, album, playability
//   tag, like heart (hover or liked), duration; hover fill, double-click plays,
//   the track context menu.
// - `SearchCoverCardItem`: `CoverCardBody` — 160pt cover (r8, hairline),
//   play-count badge, two-line title, one-line subtitle.
// - `SearchArtistCardItem`: the search page's artist card — 128pt circle and
//   the name, 140pt wide.
// - `SearchSectionHeaderView`: `SectionHeader` — title2 semibold title with
//   an optional chevron that nudges on hover.
//
// TODO(unify): replace with the shared track list / cards when they exist.
import AppKit
import Combine

// MARK: - Section header

final class SearchSectionHeaderView: NSView, NSCollectionViewElement {
    static let kind = "search.sectionHeader"
    static let identifier = NSUserInterfaceItemIdentifier("SearchSectionHeaderView")

    var onPress: (() -> Void)? { didSet { updateChevron() } }

    private let control = PressableControl()
    private let label = NSTextField.label(font: .systemFont(ofSize: 17, weight: .semibold))
    private let chevron = NSImageView()
    private let trailingStack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        control.pressScale = 1
        control.pressedOpacity = 0.8
        control.translatesAutoresizingMaskIntoConstraints = false
        addSubview(control)
        chevron.image = NSImage.symbol("chevron.right", pointSize: 13, weight: .semibold)
        chevron.contentTintColor = .tertiaryLabelColor
        chevron.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(label)
        control.addSubview(chevron)
        trailingStack.orientation = .horizontal
        trailingStack.spacing = 8
        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trailingStack)
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: leadingAnchor),
            control.topAnchor.constraint(equalTo: topAnchor),
            control.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.leadingAnchor.constraint(equalTo: control.leadingAnchor),
            label.centerYAnchor.constraint(equalTo: control.centerYAnchor),
            chevron.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4),
            chevron.centerYAnchor.constraint(equalTo: label.centerYAnchor, constant: 1),
            control.trailingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 4),
            trailingStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailingStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingStack.leadingAnchor.constraint(greaterThanOrEqualTo: control.trailingAnchor, constant: 8),
        ])
        control.onPress = { [weak self] in self?.onPress?() }
        control.onHoverChange = { [weak self] hovering in
            guard let self, self.onPress != nil else { return }
            MacMotion.animate(duration: MacMotion.quick.duration, timing: MacMotion.quick.timing) {
                self.chevron.layer?.transform = CATransform3DMakeTranslation(hovering ? 2 : 0, 0, 0)
            }
        }
        chevron.wantsLayer = true
        updateChevron()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, accessories: [NSView] = [], onPress: (() -> Void)?) {
        label.stringValue = title
        control.setAccessibilityLabel(title)
        trailingStack.setViews(accessories, in: .trailing)
        self.onPress = onPress
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onPress = nil
        trailingStack.setViews([], in: .trailing)
    }

    private func updateChevron() {
        chevron.isHidden = onPress == nil
        control.isEnabled = onPress != nil
        control.alphaValue = 1
        control.setAccessibilityRole(onPress == nil ? .staticText : .button)
    }
}

// MARK: - Track row

final class SearchTrackRowItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("SearchTrackRowItem")
    static let height: CGFloat = 52

    var onPlay: ((Track) -> Void)?
    private(set) var track: Track?

    private var row: SearchTrackRowView { view as! SearchTrackRowView }

    override func loadView() {
        view = SearchTrackRowView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        row.onPlay = { [weak self] in
            guard let self, let track = self.track else { return }
            self.onPlay?(track)
        }
    }

    func configure(track: Track, index: Int, playable: Bool) {
        self.track = track
        row.configure(track: track, index: index, playable: playable)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        track = nil
        row.resetForReuse()
    }
}

final class SearchTrackRowView: FlippedView {
    var onPlay: (() -> Void)?

    private let background = NSView()
    private let indexLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                                               color: .tertiaryLabelColor)
    private let playGlyph = NSImageView()
    private let bars = SpectrumBarsView()
    private let artwork = ArtworkImageView(cornerRadius: Theme.Radius.small)
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 13, weight: .medium))
    private let aliasLabel = NSTextField.label(font: .systemFont(ofSize: 12), color: .tertiaryLabelColor)
    private let vipBadge = BadgeLabel(.vip)
    private let artistLabel = NSTextField.label(font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor)
    private let albumButton = PressableControl()
    private let albumLabel = NSTextField.label(font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let reasonLabel = NSTextField.label(font: .systemFont(ofSize: 10, weight: .medium), color: .tertiaryLabelColor)
    private let heart = IconButton(symbol: "heart", size: 12, side: 22)
    private let durationLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular),
                                                  color: .tertiaryLabelColor)
    private var track: Track?
    private var index = 0
    private var playable = true
    private var isHovering = false
    private var isCurrent = false
    private var trackingArea: NSTrackingArea?
    private var bag = CancellableBag()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        background.wantsLayer = true
        background.layer?.cornerRadius = Theme.Radius.standard
        background.layer?.cornerCurve = .continuous
        addSubview(background)

        playGlyph.image = NSImage.symbol("play.fill", pointSize: 11, weight: .semibold)
        playGlyph.contentTintColor = .labelColor
        indexLabel.alignment = .center
        for view in [indexLabel, playGlyph, bars, artwork, titleLabel, aliasLabel, vipBadge, artistLabel,
                     albumButton, reasonLabel, heart, durationLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        albumButton.pressScale = 1
        albumButton.addSubview(albumLabel)
        albumLabel.translatesAutoresizingMaskIntoConstraints = true
        reasonLabel.wantsLayer = true
        reasonLabel.layer?.cornerRadius = 4
        reasonLabel.alignment = .center
        durationLabel.alignment = .right
        heart.tint = .secondaryLabelColor
        heart.showsActiveBackground = false
        heart.hoverFill = .clear
        heart.onPress = { [weak self] in self?.toggleLike() }
        albumButton.onPress = { [weak self] in
            guard let album = self?.track?.album, album.id > 0 else { return }
            AppRouter.shared.open(.album(album.id))
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.row)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(track: Track, index: Int, playable: Bool) {
        self.track = track
        self.index = index
        self.playable = playable
        indexLabel.stringValue = String(index)
        artwork.url = track.album.picUrl?.resizedImageURL(96)
        titleLabel.stringValue = track.name
        if let subtitle = track.subtitle {
            aliasLabel.stringValue = "(\(subtitle))"
            aliasLabel.isHidden = false
        } else {
            aliasLabel.isHidden = true
        }
        vipBadge.isHidden = track.fee != 1
        artistLabel.stringValue = track.artistNames
        albumLabel.stringValue = track.album.name
        albumButton.isEnabled = track.album.id > 0 && !track.album.name.isEmpty
        albumButton.alphaValue = 1
        albumButton.setAccessibilityLabel(String(localized: "打开专辑：\(track.album.name)"))
        let reason = playable ? nil : AccountStore.shared.isLoggedIn ? TrackPlayability.vipOnly.reason : nil
        reasonLabel.stringValue = reason ?? ""
        reasonLabel.isHidden = true
        durationLabel.stringValue = Formatters.duration(track.duration)
        alphaValue = playable ? 1 : 0.45
        setAccessibilityLabel("\(track.name), \(track.artistNames)")
        observe(track)
        needsLayout = true
    }

    func setReason(_ reason: String?) {
        reasonLabel.stringValue = reason ?? ""
        reasonLabel.isHidden = reason == nil
        needsLayout = true
    }

    func resetForReuse() {
        bag.removeAll()
        track = nil
        artwork.url = nil
        bars.animating = false
        setHovering(false)
    }

    private func observe(_ track: Track) {
        bag.removeAll()
        let player = PlayerService.shared
        player.$currentTrack.map { $0?.id == track.id }
            .combineLatest(player.$isPlaying, player.$showNowPlaying)
            .sinkOnMain { [weak self] current, playing, nowPlaying in
                self?.applyCurrent(current, animating: playing && !nowPlaying)
            }
            .store(in: &bag)
        AccountStore.shared.$likedTrackIDs.map { $0.contains(track.id) }
            .sinkDistinctOnMain { [weak self] liked in self?.applyLiked(liked) }
            .store(in: &bag)
    }

    private func applyCurrent(_ current: Bool, animating: Bool) {
        isCurrent = current
        titleLabel.textColor = current ? NativeTheme.accent : .labelColor
        bars.animating = current && animating
        updateLeading()
    }

    private var liked = false

    private func applyLiked(_ liked: Bool) {
        self.liked = liked
        heart.symbolName = liked ? "heart.fill" : "heart"
        heart.tint = liked ? NativeTheme.accent : .secondaryLabelColor
        heart.setAccessibilityLabel(liked ? String(localized: "从「我喜欢」中移除") : String(localized: "添加到「我喜欢」"))
        updateHeart()
    }

    private func updateHeart() {
        heart.alphaValue = liked || isHovering ? 1 : 0
    }

    private func updateLeading() {
        bars.isHidden = !isCurrent
        playGlyph.isHidden = isCurrent || !(isHovering && playable)
        indexLabel.isHidden = isCurrent || (isHovering && playable)
    }

    private func toggleLike() {
        guard let track else { return }
        Task { await AccountStore.shared.toggleLike(trackID: track.id) }
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let height = bounds.height
        let horizontal: CGFloat = 10
        background.frame = bounds
        var x = horizontal
        // Leading indicator, 28pt.
        let lead = NSRect(x: x, y: 0, width: 28, height: height)
        indexLabel.sizeToFit()
        indexLabel.frame = NSRect(x: lead.minX, y: (height - indexLabel.frame.height) / 2,
                                  width: lead.width, height: indexLabel.frame.height)
        playGlyph.frame = lead
        bars.frame = NSRect(x: lead.midX - SpectrumBarsView.width / 2, y: (height - SpectrumBarsView.maxHeight) / 2,
                            width: SpectrumBarsView.width, height: SpectrumBarsView.maxHeight)
        x = lead.maxX + 12
        artwork.frame = NSRect(x: x, y: (height - 42) / 2, width: 42, height: 42)
        x = artwork.frame.maxX + 12

        // Trailing: duration (36), heart, then optional reason and album.
        var trailing = bounds.width - horizontal
        durationLabel.sizeToFit()
        durationLabel.frame = NSRect(x: trailing - 36, y: (height - durationLabel.frame.height) / 2,
                                     width: 36, height: durationLabel.frame.height)
        trailing -= 36 + 8
        heart.frame = NSRect(x: trailing - 22, y: (height - 22) / 2, width: 22, height: 22)
        trailing -= 22 + 12
        if !reasonLabel.isHidden {
            reasonLabel.sizeToFit()
            let size = NSSize(width: reasonLabel.frame.width + 10, height: reasonLabel.frame.height + 4)
            reasonLabel.frame = NSRect(x: trailing - size.width, y: (height - size.height) / 2,
                                       width: size.width, height: size.height)
            trailing -= size.width + 12
        }
        let albumWidth = min(220, max(0, (trailing - x) * 0.4))
        albumLabel.sizeToFit()
        let albumFit = min(albumWidth, albumLabel.frame.width)
        albumButton.frame = NSRect(x: trailing - albumWidth, y: (height - albumLabel.frame.height) / 2,
                                   width: albumFit, height: albumLabel.frame.height)
        albumLabel.frame = NSRect(x: 0, y: 0, width: albumFit, height: albumLabel.frame.height)
        albumButton.isHidden = albumWidth < 40
        let textRight = albumButton.isHidden ? trailing : trailing - albumWidth - 12

        // Title line: title, (alias), VIP.
        titleLabel.sizeToFit()
        aliasLabel.sizeToFit()
        let titleHeight = titleLabel.frame.height
        let artistHeight = ceil(artistLabel.font!.ascender - artistLabel.font!.descender) + 2
        let blockHeight = titleHeight + 2 + artistHeight
        let top = (height - blockHeight) / 2
        let vipWidth: CGFloat = vipBadge.isHidden ? 0 : vipBadge.intrinsicContentSize.width + 6
        let available = max(0, textRight - x)
        let titleWidth = min(titleLabel.frame.width, max(0, available - vipWidth))
        titleLabel.frame = NSRect(x: x, y: top, width: titleWidth, height: titleHeight)
        var cursor = titleLabel.frame.maxX
        if !aliasLabel.isHidden {
            let aliasWidth = min(aliasLabel.frame.width, max(0, textRight - vipWidth - cursor - 6))
            aliasLabel.frame = NSRect(x: cursor + 6, y: top + (titleHeight - aliasLabel.frame.height) / 2,
                                      width: aliasWidth, height: aliasLabel.frame.height)
            cursor = aliasLabel.frame.maxX
        }
        if !vipBadge.isHidden {
            let size = vipBadge.intrinsicContentSize
            vipBadge.frame = NSRect(x: cursor + 6, y: top + (titleHeight - size.height) / 2,
                                    width: size.width, height: size.height)
        }
        artistLabel.frame = NSRect(x: x, y: top + titleHeight + 2, width: available, height: artistHeight)
        updateLeading()
    }

    // MARK: Hover, clicks, menu

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { setHovering(true) }
    override func mouseExited(with event: NSEvent) { setHovering(false) }

    private func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        updateColors()
        updateHeart()
        updateLeading()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        background.layer?.backgroundColor = isHovering ? resolvedCGColor(.primary(0.06)) : NSColor.clear.cgColor
        reasonLabel.layer?.backgroundColor = resolvedCGColor(NSColor.quaternaryLabelColor.withAlphaComponent(
            NSColor.quaternaryLabelColor.alphaComponent * 0.5))
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            play()
        } else {
            super.mouseDown(with: event)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // Labels and artwork never take the click: the row does.
        if hit === heart || hit === albumButton || hit?.isDescendant(of: albumButton) == true { return hit }
        return hit == nil ? nil : self
    }

    private func play() {
        guard let track else { return }
        if DownloadManager.shared.trackState(for: track.id).value.needsNetwork {
            ToastCenter.shared.show(String(localized: "此歌曲需要联网播放"))
        } else if playable {
            onPlay?()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let track else { return nil }
        return TrackContextMenu.make(for: track, from: self, onPlay: { [weak self] in self?.onPlay?() })
    }

    override func accessibilityPerformPress() -> Bool {
        play()
        return true
    }
}

/// The song menu of a search row: the track lists' own (`TrackMenuBuilder`).
@MainActor
enum TrackContextMenu {
    static func make(for track: Track, from view: NSView, onPlay: @escaping () -> Void) -> NSMenu {
        let context = TrackMenuContext(
            play: { _ in onPlay() },
            presentAddToPlaylist: { [weak view] tracks in
                guard let controller = view?.window?.contentViewController else { return }
                AddToPlaylistController.present(tracks: tracks, from: controller)
            },
            presentComments: { [weak view] track in
                SongCommentsPresenter.present(track: track, from: view?.window?.contentViewController)
            },
            share: { [weak view] track in view?.presentShare(ShareLinks.url(for: track)) })
        return NSMenu(trackEntries: TrackMenuBuilder.entries(for: [track], context: context))
    }
}

// MARK: - Cover card

final class SearchCoverCardItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("SearchCoverCardItem")

    var onOpen: (() -> Void)?
    private let card = SearchCardView(circular: false)

    override func loadView() { view = card }

    override func viewDidLoad() {
        super.viewDidLoad()
        card.onPress = { [weak self] in self?.onOpen?() }
    }

    func configure(coverURL: URL?, title: String, subtitle: String?, playCount: Int) {
        card.configure(imageURL: coverURL, title: title, subtitle: subtitle, playCount: playCount)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onOpen = nil
        card.configure(imageURL: nil, title: "", subtitle: nil, playCount: 0)
    }
}

final class SearchArtistCardItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("SearchArtistCardItem")

    var onOpen: (() -> Void)?
    private let card = SearchCardView(circular: true)

    override func loadView() { view = card }

    override func viewDidLoad() {
        super.viewDidLoad()
        card.onPress = { [weak self] in self?.onOpen?() }
    }

    func configure(artist: ArtistSummary) {
        card.configure(imageURL: artist.picUrl?.resizedImageURL(256), title: artist.name, subtitle: nil, playCount: 0)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onOpen = nil
        card.configure(imageURL: nil, title: "", subtitle: nil, playCount: 0)
    }
}

/// Artwork over a title (and subtitle). Square covers fill the card's width;
/// artist circles are 128pt in a 140pt card with the name centred.
final class SearchCardView: PressableControl {
    private let circular: Bool
    private let artwork: ArtworkImageView
    private let badge = SearchPlayCountBadgeView()
    private let titleLabel: NSTextField
    private let subtitleLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)

    init(circular: Bool) {
        self.circular = circular
        artwork = ArtworkImageView(cornerRadius: circular ? 0 : Theme.Radius.standard)
        artwork.isCircular = circular
        artwork.borderOpacity = circular ? nil : 0.08
        titleLabel = NSTextField.label(font: .systemFont(ofSize: 13, weight: .medium), lines: circular ? 1 : 2)
        super.init(frame: .zero)
        pressScale = 1
        pressedOpacity = 0.85
        titleLabel.alignment = circular ? .center : .left
        titleLabel.lineBreakMode = circular ? .byTruncatingTail : .byWordWrapping
        titleLabel.cell?.truncatesLastVisibleLine = true
        for view in [artwork, badge, titleLabel, subtitleLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(imageURL: URL?, title: String, subtitle: String?, playCount: Int) {
        artwork.url = imageURL
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = subtitle?.isEmpty ?? true
        badge.count = playCount
        badge.isHidden = playCount <= 0
        setAccessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        if circular {
            let side = min(128, width)
            artwork.frame = NSRect(x: (width - side) / 2, y: 0, width: side, height: side)
            titleLabel.frame = NSRect(x: 0, y: side + 10, width: width, height: 17)
        } else {
            artwork.frame = NSRect(x: 0, y: 0, width: width, height: width)
            let badgeSize = badge.intrinsicContentSize
            badge.frame = NSRect(x: width - 6 - badgeSize.width, y: 6, width: badgeSize.width, height: badgeSize.height)
            titleLabel.preferredMaxLayoutWidth = width
            let titleHeight = min(titleLabel.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width,
                                                                               height: 1000)).height ?? 17, 34)
            titleLabel.frame = NSRect(x: 0, y: width + 8, width: width, height: ceil(titleHeight))
            subtitleLabel.frame = NSRect(x: 0, y: titleLabel.frame.maxY + 8, width: width, height: 14)
        }
    }
}

/// `PlayCountBadge`: ▶ count on a dark capsule.
final class SearchPlayCountBadgeView: NSView {
    var count = 0 { didSet { label.stringValue = Formatters.playCount(count); invalidateIntrinsicContentSize() } }
    private let icon = NSImageView()
    private let label = NSTextField.label(font: .systemFont(ofSize: 10, weight: .semibold), color: .white)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0, alpha: 0.42).cgColor
        icon.image = NSImage.symbol("play.fill", pointSize: 8, weight: .bold)
        icon.contentTintColor = .white
        for view in [icon, label] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        label.sizeToFit()
        return NSSize(width: 7 + 9 + 3 + label.frame.width + 7, height: max(label.frame.height, 10) + 7)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        label.sizeToFit()
        icon.frame = NSRect(x: 7, y: (bounds.height - 9) / 2, width: 9, height: 9)
        label.frame = NSRect(x: icon.frame.maxX + 3, y: (bounds.height - label.frame.height) / 2,
                             width: label.frame.width, height: label.frame.height)
    }
}
#endif
