#if os(macOS)
import AppKit
import Combine

/// The immersive now-playing page (`NowPlayingView`'s regular layout — the
/// macOS window never gets narrower than its 720pt compact breakpoint):
/// an artwork-tinted backdrop; on the left the cover (or the vinyl stage),
/// title and artist / album links, the scrubber and the transport; on the
/// right the synced lyrics or the song's comments (歌词 | 评论), with the
/// queue and lyrics-size buttons (#187). The collapse chevron sits level with
/// the window buttons (#128); Esc closes.
///
/// Everything that moves per frame (lyrics wipe, scrubber, vinyl) lives on
/// layers; observers touch only the view their value drives.
@MainActor
final class NowPlayingViewController: NSViewController {
    var onOpenDestination: ((Destination) -> Void)?

    private let root = NowPlayingRootView()
    private let backdrop = NowPlayingBackdropView()

    // Left column
    private let artwork = NowPlayingArtworkView()
    private var turntable: TurntableView?
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 21, weight: .bold), color: .white)
    private let vipBadge = BadgeLabel(.vip)
    private let links = TrackLinksView(font: .systemFont(ofSize: 13.5), color: NSColor.white.withAlphaComponent(0.65))
    private let scrubber = NowPlayingScrubberView()
    private let transport = TransportRowView()

    // Right column
    private let rightColumn = FlippedView()
    private let lyrics = LyricsListView(metrics: .nowPlaying)
    private let columnSwitch = RegularColumnSwitchView()
    private let queueButton = NowPlayingCircleButton(symbol: "list.bullet", size: 13, diameter: 32)
    private let sizeButton = NowPlayingCircleButton(symbol: "textformat.size", size: 13, diameter: 32)
    private let loadingIndicator = NSProgressIndicator()
    private let instrumentalView = InstrumentalView()
    private let noLyricsLabel = NSTextField.label(String(localized: "暂无歌词"), font: .systemFont(ofSize: 15),
                                                  color: NSColor.white.withAlphaComponent(0.5))
    private var commentsHost: SongCommentsViewController?
    private var commentsTrackID: Int?

    private let collapseButton = NowPlayingCircleButton(symbol: "chevron.down", size: 14, diameter: 36,
                                                        weight: .semibold)

    private var columnPage: RegularColumnPage = .lyrics
    private var track: Track?
    private var feedLyrics: ParsedLyrics?
    private var queuePopover: NSPopover?
    private var bag = CancellableBag()

    private var player: PlayerService { .shared }
    private var settings: SettingsManager { .shared }

    override func loadView() {
        root.appearance = NSAppearance(named: .darkAqua)
        root.onCancel = { [weak self] in self?.close() }
        root.onLayout = { [weak self] in self?.layoutPage() }
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        root.addSubview(backdrop)
        for subview in [artwork, titleLabel, vipBadge, links, scrubber, transport, rightColumn, collapseButton] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = true
            root.addSubview(subview)
        }
        titleLabel.alignment = .center
        for subview in [lyrics, instrumentalView, noLyricsLabel, loadingIndicator, columnSwitch, queueButton, sizeButton]
            as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = true
            rightColumn.addSubview(subview)
        }
        noLyricsLabel.alignment = .center
        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .small
        loadingIndicator.isDisplayedWhenStopped = false
        rightColumn.wantsLayer = true

        collapseButton.fill = NSColor.white.withAlphaComponent(0.12)
        collapseButton.tint = NSColor.white.withAlphaComponent(0.85)
        collapseButton.setAccessibilityLabel(String(localized: "关闭"))
        collapseButton.setAccessibilityIdentifier("chevron.down")
        collapseButton.onPress = { [weak self] in self?.close() }

        artwork.onPress = { [weak self] in self?.artworkPressed() }
        links.onOpenDestination = { [weak self] destination in self?.onOpenDestination?(destination) }
        columnSwitch.onChange = { [weak self] page in self?.setColumnPage(page) }

        queueButton.toolTip = String(localized: "播放队列")
        queueButton.setAccessibilityLabel(String(localized: "播放队列"))
        queueButton.hoverHighlight = 1
        queueButton.onPress = { [weak self] in self?.toggleQueue() }
        sizeButton.toolTip = String(localized: "歌词字号")
        sizeButton.setAccessibilityLabel(String(localized: "歌词字号"))
        sizeButton.hoverHighlight = 1
        sizeButton.onPress = { [weak self] in self?.showSizeMenu() }

        transport.configure()
        observe()
        #if DEBUG
        NowPlayingDebugHooks.page = self
        #endif
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        queuePopover?.performClose(nil)
    }

    private func close() {
        player.showNowPlaying = false
    }

    // MARK: Observation

    private func observe() {
        player.$currentTrack
            .sinkOnMain { [weak self] track in
                DispatchQueue.main.async { self?.apply(track: self?.player.currentTrack ?? track) }
            }
            .store(in: &bag)
        LyricsFeed.shared.$lyrics
            .sinkOnMain { [weak self] lyrics in
                self?.feedLyrics = lyrics
                self?.updateRightColumn(animated: true)
            }
            .store(in: &bag)
        player.$isPlaying
            .sinkDistinctOnMain { [weak self] playing in self?.apply(playing: playing) }
            .store(in: &bag)
        MainWindowVisibility.shared.$isVisible
            .sinkDistinctOnMain { [weak self] visible in self?.turntable?.isWindowVisible = visible }
            .store(in: &bag)
        player.clock.$progress
            .sinkOnMain { [weak self] progress in self?.scrubber.progress = progress }
            .store(in: &bag)
        player.$duration
            .sinkDistinctOnMain { [weak self] duration in self?.scrubber.duration = duration }
            .store(in: &bag)
        AccountStore.shared.$likedTrackIDs
            .sinkOnMain { [weak self] ids in self?.transport.applyLiked(ids) }
            .store(in: &bag)
        player.$isFMMode
            .sinkDistinctOnMain { [weak self] fm in
                self?.transport.isFM = fm
                self?.queueButton.isEnabled = !fm
            }
            .store(in: &bag)
        player.$queueOrder
            .sinkDistinctOnMain { [weak self] order in self?.transport.apply(order: order) }
            .store(in: &bag)
        player.$repeatMode
            .sinkDistinctOnMain { [weak self] mode in self?.transport.apply(repeat: mode) }
            .store(in: &bag)
        settings.$nowPlayingMode
            .sinkDistinctOnMain { [weak self] mode in self?.apply(vinyl: mode == .vinyl) }
            .store(in: &bag)
        settings.$openAlbumOnArtworkClick
            .sinkDistinctOnMain { [weak self] _ in
                DispatchQueue.main.async { self?.updateArtworkAction() }
            }
            .store(in: &bag)
        let artworkStore = NowPlayingArtworkStore.shared
        artworkStore.$artwork
            .sinkOnMain { [weak self] image in
                self?.artwork.setImage(image, animated: true)
                self?.turntable?.artwork = image
            }
            .store(in: &bag)
        artworkStore.$colors
            .sinkDistinctOnMain { [weak self] colors in self?.backdrop.apply(colors, animated: true) }
            .store(in: &bag)
    }

    private func apply(track: Track?) {
        let changed = track?.id != self.track?.id
        self.track = track
        transport.track = track
        transport.applyLiked(AccountStore.shared.likedTrackIDs)
        titleLabel.stringValue = track?.name ?? ""
        titleLabel.setAccessibilityLabel(track?.name)
        vipBadge.isHidden = track?.fee != 1
        links.update(track: track)
        turntable?.trackID = track?.id
        updateArtworkAction()
        if changed { updateRightColumn(animated: true) }
        root.needsLayout = true
    }

    private func apply(playing: Bool) {
        transport.isPlaying = playing
        artwork.setPlaying(playing, animated: view.window != nil)
        turntable?.isPlaying = playing
    }

    private func apply(vinyl: Bool) {
        if vinyl, turntable == nil {
            let stage = TurntableView()
            stage.onTap = { PlayerService.shared.togglePlayPause() }
            stage.onNextTrack = { PlayerService.shared.next() }
            stage.onPreviousTrack = { PlayerService.shared.previous() }
            stage.artwork = NowPlayingArtworkStore.shared.artwork
            stage.isPlaying = player.isPlaying
            stage.isWindowVisible = MainWindowVisibility.shared.isVisible
            stage.trackID = player.currentTrack?.id
            root.addSubview(stage, positioned: .above, relativeTo: artwork)
            turntable = stage
        } else if !vinyl, let stage = turntable {
            stage.removeFromSuperview()
            turntable = nil
        }
        artwork.isHidden = vinyl
        root.needsLayout = true
    }

    // MARK: Artwork

    private var artworkAlbum: AlbumRef? {
        guard settings.openAlbumOnArtworkClick, let album = track?.album, album.id > 0, !album.name.isEmpty
        else { return nil }
        return album
    }

    /// An episode's cover opens its podcast (#133), as an album cover opens the album.
    private var artworkRadioID: Int? {
        guard settings.openAlbumOnArtworkClick else { return nil }
        return track?.podcastRadioID
    }

    private func updateArtworkAction() {
        let album = artworkAlbum
        let radioID = artworkRadioID
        artwork.isClickable = album != nil || radioID != nil
        if radioID != nil, let name = track?.album.name {
            artwork.setAccessibilityLabel(String(localized: "打开播客：\(name)"))
        } else {
            artwork.setAccessibilityLabel(album.map { String(localized: "打开专辑：\($0.name)") })
        }
    }

    private func artworkPressed() {
        if let radioID = artworkRadioID {
            onOpenDestination?(.radio(radioID))
            return
        }
        guard let album = artworkAlbum else { return }
        onOpenDestination?(.album(album.id))
    }

    // MARK: Right column

    /// Lyrics are loading (keep the column) or there are some.
    private var hasLyricsColumn: Bool {
        guard let feedLyrics else { return true }
        return !feedLyrics.isEmpty
    }

    private var commentsTrack: Track? {
        // `SongCommentsMenuButton.isAvailable(for:)`: a catalogue song, not
        // a cloud upload.
        guard let track, track.id > 0, !track.isCloud else { return nil }
        return track
    }

    private var hasRightColumn: Bool { hasLyricsColumn || commentsTrack != nil }

    private enum RightContent: Equatable {
        case lyrics, instrumental, loading, comments, none
    }

    private var rightContent: RightContent {
        if columnPage == .comments, commentsTrack != nil { return .comments }
        if hasLyricsColumn {
            if let feedLyrics, !feedLyrics.isEmpty { return .lyrics }
            if feedLyrics?.isInstrumental == true { return .instrumental }
            return .loading
        }
        return .none
    }

    private func setColumnPage(_ page: RegularColumnPage) {
        columnPage = page
        updateRightColumn(animated: true)
    }

    private func updateRightColumn(animated: Bool) {
        guard isViewLoaded else { return }
        let content = rightContent
        let showsSwitch = commentsTrack != nil
        columnSwitch.isHidden = !showsSwitch
        columnSwitch.selection = columnPage
        sizeButton.isHidden = content != .lyrics

        if content == .comments, let track = commentsTrack {
            if commentsHost == nil || commentsTrackID != track.id {
                removeComments()
                let host = SongCommentsViewController(track: track, style: .embedded)
                host.view.setAccessibilityIdentifier("regularNowPlayingComments")
                addChild(host)
                rightColumn.addSubview(host.view, positioned: .below, relativeTo: columnSwitch)
                commentsHost = host
                commentsTrackID = track.id
                fadeIn(host.view, animated: animated)
            }
            commentsHost?.isActive = true
        } else {
            removeComments()
        }
        let views: [(NSView, Bool)] = [
            (lyrics, content == .lyrics),
            (instrumentalView, content == .instrumental),
            (noLyricsLabel, content == .none && hasRightColumn),
        ]
        for (view, visible) in views where view.isHidden == visible {
            view.isHidden = !visible
            if visible { fadeIn(view, animated: animated) }
        }
        if content == .loading {
            loadingIndicator.startAnimation(nil)
        } else {
            loadingIndicator.stopAnimation(nil)
        }
        root.needsLayout = true
    }

    private func removeComments() {
        guard let host = commentsHost else { return }
        host.view.removeFromSuperview()
        host.removeFromParent()
        commentsHost = nil
        commentsTrackID = nil
    }

    private func fadeIn(_ view: NSView, animated: Bool) {
        guard animated, !MacMotion.reduceMotion, view.window != nil else { return }
        view.wantsLayer = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        view.layer?.add(fade, forKey: "fadeIn")
    }

    // MARK: Queue and lyrics size (#187)

    private func toggleQueue() {
        if let queuePopover, queuePopover.isShown {
            queuePopover.performClose(nil)
            return
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentViewController = QueuePanelViewController(style: .popover)
        popover.show(relativeTo: queueButton.bounds, of: queueButton, preferredEdge: .maxY)
        queuePopover = popover
    }

    private func showSizeMenu() {
        let menu = NSMenu()
        let scale = settings.lyricsFontScale
        let range = SettingsManager.lyricsFontScaleRange
        let larger = ClosureMenuItem(title: String(localized: "放大歌词")) { [weak self] in self?.stepFontScale(1) }
        larger.isEnabled = scale < range.upperBound - 0.001
        let smaller = ClosureMenuItem(title: String(localized: "缩小歌词")) { [weak self] in self?.stepFontScale(-1) }
        smaller.isEnabled = scale > range.lowerBound + 0.001
        let reset = ClosureMenuItem(title: String(localized: "恢复默认字号")) {
            SettingsManager.shared.lyricsFontScale = 1
        }
        reset.isEnabled = abs(scale - 1) > 0.001
        menu.autoenablesItems = false
        [larger, smaller, .separator(), reset].forEach(menu.addItem)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sizeButton.bounds.height + 4), in: sizeButton)
    }

    private func stepFontScale(_ direction: Double) {
        let next = (settings.lyricsFontScale + 0.1 * direction) * 10
        settings.lyricsFontScale = SettingsManager.normalizedLyricsFontScale(next.rounded() / 10)
    }

    // MARK: Layout

    private func layoutPage() {
        let bounds = root.bounds
        backdrop.frame = bounds
        collapseButton.frame = NSRect(x: bounds.width - 24 - 36, y: 8, width: 36, height: 36)

        let hasRight = hasRightColumn
        // Everything below the cover needs ~300pt; shrink the cover on
        // short windows instead of clipping it. The band is capped and
        // centred so a very wide window does not strand the columns (#62).
        let artworkSize = max(120, min(340, bounds.width * 0.32, bounds.height - 300))
        let maxBand: CGFloat = hasRight ? 1040 : 560
        let verticalPadding: CGFloat = bounds.height < 500 ? 24 : 40
        let bandWidth = max(0, min(maxBand, bounds.width - 96))
        let band = NSRect(x: ((bounds.width - bandWidth) / 2).rounded(), y: verticalPadding,
                          width: bandWidth, height: max(0, bounds.height - verticalPadding * 2))
        let columnWidth = hasRight ? (band.width / 2).rounded(.down) : band.width
        let left = NSRect(x: band.minX, y: band.minY, width: columnWidth, height: band.height)
        rightColumn.isHidden = !hasRight
        rightColumn.frame = NSRect(x: band.minX + columnWidth, y: band.minY,
                                   width: band.width - columnWidth, height: band.height)
        layoutLeft(in: left, artworkSize: artworkSize)
        layoutRight()
    }

    private func layoutLeft(in column: NSRect, artworkSize: CGFloat) {
        let contentWidth = max(0, column.width - (hasLyricsColumn ? 30 : 0))
        let centerX = column.minX + contentWidth / 2
        let visual: NSSize = turntable != nil ? TurntableView.stageSize(for: artworkSize)
                                              : NSSize(width: artworkSize, height: artworkSize)
        let titleHeight: CGFloat = 26
        let linksHeight = links.lineHeight
        let metaHeight = titleHeight + 5 + linksHeight
        let controlsHeight = NowPlayingScrubberView.height + 14 + 58
        let total = visual.height + 26 + metaHeight + 26 + controlsHeight
        var y = (column.minY + (column.height - total) / 2).rounded()

        let visualFrame = NSRect(x: (centerX - visual.width / 2).rounded(), y: y, width: visual.width, height: visual.height)
        if let turntable {
            turntable.discSize = artworkSize
            turntable.frame = visualFrame
        } else {
            artwork.frame = visualFrame
        }
        y += visual.height + 26

        // Title (and VIP tag) centred within 400pt.
        let metaWidth = min(400, contentWidth)
        let badgeWidth = vipBadge.isHidden ? 0 : vipBadge.intrinsicContentSize.width + 8
        let titleWidth = min(titleLabel.textSize.width, max(0, metaWidth - badgeWidth))
        let rowWidth = titleWidth + badgeWidth
        let titleX = (centerX - rowWidth / 2).rounded()
        titleLabel.frame = NSRect(x: titleX, y: y, width: titleWidth, height: titleHeight)
        if !vipBadge.isHidden {
            let size = vipBadge.intrinsicContentSize
            vipBadge.frame = NSRect(x: titleX + titleWidth + 8, y: y + ((titleHeight - size.height) / 2).rounded(),
                                    width: size.width, height: size.height)
        }
        y += titleHeight + 5
        links.frame = NSRect(x: (centerX - metaWidth / 2).rounded(), y: y, width: metaWidth, height: linksHeight)
        y += linksHeight + 26

        let scrubberWidth = min(380, contentWidth)
        scrubber.frame = NSRect(x: (centerX - scrubberWidth / 2).rounded(), y: y, width: scrubberWidth,
                                height: NowPlayingScrubberView.height)
        y += NowPlayingScrubberView.height + 14
        transport.frame = NSRect(x: column.minX, y: y, width: contentWidth, height: 58)
    }

    private func layoutRight() {
        let bounds = rightColumn.bounds
        // The lyrics start under the 歌词 | 评论 bar, so no line ever runs
        // beneath the switch or the buttons beside it.
        let barBottom = columnSwitch.isHidden && sizeButton.isHidden && queueButton.isHidden
            ? 0 : columnSwitch.intrinsicContentSize.height + 12
        lyrics.frame = NSRect(x: 0, y: barBottom, width: bounds.width, height: max(0, bounds.height - barBottom))
        instrumentalView.frame = bounds
        let labelHeight = noLyricsLabel.textSize.height
        noLyricsLabel.frame = NSRect(x: 0, y: ((bounds.height - labelHeight) / 2).rounded(), width: bounds.width,
                                     height: labelHeight)
        loadingIndicator.frame = NSRect(x: (bounds.width - 16) / 2, y: (bounds.height - 16) / 2, width: 16, height: 16)
        commentsHost?.view.frame = NSRect(x: 8, y: 52, width: max(0, bounds.width - 16), height: max(0, bounds.height - 52))
        let switchSize = columnSwitch.intrinsicContentSize
        columnSwitch.frame = NSRect(x: 24, y: 0, width: switchSize.width, height: switchSize.height)
        let barHeight = switchSize.height
        var x = bounds.width - 24 - 32
        for button in [queueButton, sizeButton] where !button.isHidden {
            button.frame = NSRect(x: x, y: ((barHeight - 32) / 2).rounded(), width: 32, height: 32)
            x -= 32 + 8
        }
    }

    // MARK: Debug

    #if DEBUG
    var debugState: String {
        "content=\(rightContent) lyrics[\(lyrics.debugState)] vinyl=\(turntable != nil) title='\(titleLabel.stringValue)' \(titleLabel.frame) text=\(titleLabel.textSize)"
    }

    func debugShowQueue() { toggleQueue() }
    func debugSelectColumn(_ page: RegularColumnPage) {
        columnSwitch.selection = page
        setColumnPage(page)
    }
    #endif
}

// MARK: - Root

/// The page's root: lays out on every pass, owns Esc.
private final class NowPlayingRootView: FlippedView {
    var onLayout: (() -> Void)?
    var onCancel: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityIdentifier("nowPlayingPage")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

// MARK: - Backdrop

/// The artwork-tinted page background: a diagonal wash of the cover's two
/// colours, a white glow from the top-leading corner and a darkening toward
/// the bottom. Colours crossfade over 0.8s.
private final class NowPlayingBackdropView: NSView {
    private let wash = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let shade = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(wash)
        layer?.addSublayer(glow)
        layer?.addSublayer(shade)
        // Non-flipped: (0, 1) is the top-leading corner.
        wash.startPoint = CGPoint(x: 0, y: 1)
        wash.endPoint = CGPoint(x: 1, y: 0)
        glow.type = .radial
        glow.colors = [NSColor.white.withAlphaComponent(0.12).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        shade.colors = [NSColor.black.withAlphaComponent(0).cgColor, NSColor.black.withAlphaComponent(0.35).cgColor]
        shade.startPoint = CGPoint(x: 0.5, y: 1)
        shade.endPoint = CGPoint(x: 0.5, y: 0)
        apply(.fallback, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in [wash, glow, shade] { sublayer.frame = bounds }
        glow.startPoint = CGPoint(x: 0, y: 1)
        let width = max(bounds.width, 1), height = max(bounds.height, 1)
        glow.endPoint = CGPoint(x: 700 / width, y: 1 - 700 / height)
        CATransaction.commit()
    }

    func apply(_ colors: ArtworkColors, animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && !MacMotion.reduceMotion ? 0.8 : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setDisableActions(!animated || MacMotion.reduceMotion)
        wash.colors = [colors.primaryColor.cgColor, colors.secondaryColor.cgColor]
        CATransaction.commit()
    }
}

// MARK: - Artwork

/// The 18pt-radius cover with its deep shadow, a placeholder note until the
/// image lands, and the playing "breath": 0.95 while paused, sprung back to
/// full size when playback starts. Clicking opens the album when the
/// setting allows it.
private final class NowPlayingArtworkView: PressableControl {
    var isClickable = false { didSet { setAccessibilityElement(isClickable) } }

    private let stage = NSView()
    private let clip = CALayer()
    private let imageLayer = CALayer()
    private let glyph = NSImageView()
    private var isPlaying = true
    private var image: NSImage?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 1
        pressedOpacity = 0.85
        stage.wantsLayer = true
        addSubview(stage)
        stage.setDropShadow(opacity: 0.45, radius: 36, y: 18)
        guard let stageLayer = stage.layer else { return }
        clip.masksToBounds = true
        clip.cornerRadius = 18
        clip.cornerCurve = .continuous
        clip.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        stageLayer.addSublayer(clip)
        clip.addSublayer(imageLayer)
        glyph.image = NSImage.symbol("music.note", pointSize: 48, weight: .light)
        glyph.contentTintColor = NSColor.white.withAlphaComponent(0.3)
        glyph.imageScaling = .scaleNone
        stage.addSubview(glyph)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isClickable ? super.hitTest(point) : nil
    }

    override func layout() {
        super.layout()
        stage.frame = bounds
        glyph.frame = stage.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = stage.bounds
        imageLayer.frame = clip.bounds
        stage.layer?.shadowPath = CGPath(roundedRect: stage.bounds, cornerWidth: 18, cornerHeight: 18, transform: nil)
        imageLayer.contentsScale = window?.backingScaleFactor ?? 2
        if stage.layer?.animation(forKey: "breath") == nil {
            stage.layer?.transform = transform(isPlaying ? 1 : 0.95)
        }
        CATransaction.commit()
    }

    func setImage(_ image: NSImage?, animated: Bool) {
        guard image !== self.image else { return }
        let appearing = self.image == nil && image != nil
        self.image = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animated, appearing, !MacMotion.reduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.25
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            imageLayer.add(fade, forKey: "reveal")
        }
        imageLayer.contents = image
        CATransaction.commit()
        glyph.isHidden = image != nil
    }

    /// Scale about the centre: AppKit anchors the layer at its origin.
    private func transform(_ scale: CGFloat) -> CATransform3D {
        let width = stage.bounds.width, height = stage.bounds.height
        var transform = CATransform3DMakeTranslation(width / 2, height / 2, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return CATransform3DTranslate(transform, -width / 2, -height / 2, 0)
    }

    func setPlaying(_ playing: Bool, animated: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        guard let layer = stage.layer else { return }
        let target = transform(playing ? 1 : 0.95)
        let from = layer.presentation()?.transform ?? layer.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        CATransaction.commit()
        guard animated, !MacMotion.reduceMotion else { return }
        // `AppAnimation.bouncy`: spring(response 0.4, damping 0.6).
        let spring = CASpringAnimation(keyPath: "transform")
        spring.stiffness = 246.7
        spring.damping = 18.85
        spring.fromValue = NSValue(caTransform3D: from)
        spring.toValue = NSValue(caTransform3D: target)
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "breath")
    }
}

// MARK: - Transport

/// Like, queue order (or FM trash), previous, play / pause, next, output
/// device, repeat (or the FM mark) — equal-width slots across the column,
/// so the row fits any width and keeps its places through a track change.
@MainActor
private final class TransportRowView: FlippedView {
    var track: Track? { didSet { likeButton.isHidden = track == nil } }
    var isPlaying = false { didSet { playButton.isPlaying = isPlaying } }
    var isFM = false { didSet { if isFM != oldValue { needsLayout = true; applyFM() } } }

    private let likeButton = NowPlayingCircleButton(symbol: "heart", size: 15)
    private let orderButton = NowPlayingCircleButton(symbol: "shuffle", size: 14)
    private let trashButton = NowPlayingCircleButton(symbol: "trash", size: 14)
    private let previousButton = NowPlayingCircleButton(symbol: "backward.fill", size: 16)
    private let playButton = NowPlayingPlayButton()
    private let nextButton = NowPlayingCircleButton(symbol: "forward.fill", size: 16)
    private let routeButton = NowPlayingRouteButton()
    private let repeatButton = NowPlayingCircleButton(symbol: "repeat", size: 14)
    private let fmMark = NSImageView()

    func configure() {
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("nowPlayingTransport")
        for view in [likeButton, orderButton, trashButton, previousButton, playButton, nextButton, routeButton,
                     repeatButton, fmMark] as [NSView] {
            addSubview(view)
        }
        fmMark.image = NSImage.symbol("wave.3.right.circle.fill", pointSize: 15)
        fmMark.contentTintColor = NSColor.white.withAlphaComponent(0.5)
        fmMark.imageScaling = .scaleNone
        let player = PlayerService.shared
        likeButton.onPress = { [weak self] in
            guard let id = self?.track?.id else { return }
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }
        orderButton.onPress = { player.cycleQueueOrder() }
        trashButton.onPress = { player.fmTrash() }
        trashButton.setAccessibilityLabel(String(localized: "不喜欢"))
        previousButton.onPress = { player.previous() }
        previousButton.setAccessibilityLabel(String(localized: "上一首"))
        playButton.onPress = { player.togglePlayPause() }
        nextButton.onPress = { player.next() }
        nextButton.setAccessibilityLabel(String(localized: "下一首"))
        repeatButton.onPress = { player.cycleRepeatMode() }
        repeatButton.setAccessibilityLabel(String(localized: "循环播放"))
        applyFM()
    }

    func applyLiked(_ ids: Set<Int>) {
        let liked = track.map { ids.contains($0.id) } ?? false
        likeButton.symbolName = liked ? "heart.fill" : "heart"
        likeButton.isActive = liked
        likeButton.setAccessibilityLabel(liked ? String(localized: "取消喜欢") : String(localized: "喜欢"))
    }

    func apply(order: QueueOrder) {
        orderButton.symbolName = order == .autoMix ? "wand.and.stars" : "shuffle"
        orderButton.isActive = order != .listed
        orderButton.setAccessibilityLabel(order == .autoMix ? String(localized: "AutoMix 顺序")
                                                            : String(localized: "随机播放"))
    }

    func apply(repeat mode: RepeatMode) {
        repeatButton.symbolName = mode == .one ? "repeat.1" : "repeat"
        repeatButton.isActive = mode != .off
        switch mode {
        case .off: repeatButton.setAccessibilityValue(String(localized: "不循环"))
        case .all: repeatButton.setAccessibilityValue(String(localized: "列表循环"))
        case .one: repeatButton.setAccessibilityValue(String(localized: "单曲循环"))
        }
    }

    private func applyFM() {
        orderButton.isHidden = isFM
        previousButton.isHidden = isFM
        repeatButton.isHidden = isFM
        trashButton.isHidden = !isFM
        fmMark.isHidden = !isFM
    }

    private var slots: [NSView] {
        isFM ? [likeButton, trashButton, playButton, nextButton, routeButton, fmMark]
             : [likeButton, orderButton, previousButton, playButton, nextButton, routeButton, repeatButton]
    }

    override func layout() {
        super.layout()
        let slots = self.slots
        let slotWidth = bounds.width / CGFloat(slots.count)
        for (index, view) in slots.enumerated() {
            let side: CGFloat = view === playButton ? 58 : 40
            let x = slotWidth * CGFloat(index) + (slotWidth - side) / 2
            view.frame = NSRect(x: x.rounded(), y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        }
    }
}

// MARK: - Instrumental

/// 纯音乐，请欣赏 under a light three-note glyph.
private final class InstrumentalView: FlippedView {
    private let icon = NSImageView()
    private let label = NSTextField.label(String(localized: "纯音乐，请欣赏"), font: .systemFont(ofSize: 15),
                                          color: NSColor.white.withAlphaComponent(0.6))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.image = NSImage.symbol("music.quarternote.3", pointSize: 36, weight: .light)
        icon.contentTintColor = NSColor.white.withAlphaComponent(0.4)
        icon.imageScaling = .scaleNone
        label.translatesAutoresizingMaskIntoConstraints = true
        label.alignment = .center
        addSubview(icon)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let iconSize = icon.image?.size ?? NSSize(width: 40, height: 40)
        let labelHeight = label.textSize.height
        let total = iconSize.height + 10 + labelHeight
        let top = ((bounds.height - total) / 2).rounded()
        icon.frame = NSRect(x: 0, y: top, width: bounds.width, height: iconSize.height)
        label.frame = NSRect(x: 0, y: top + iconSize.height + 10, width: bounds.width, height: labelHeight)
    }
}
#endif

#if DEBUG && os(macOS)
// MARK: - Debug hooks

/// `np:<command>` for `MacShellDebugHooks` (KUMONE_DEBUG_HOOKS=1):
/// `np:demo:<lines>` shows generated lyrics (verbatim words, translations,
/// romaji, furigana, a wrapping line) following the clock, `np:demo-unsynced`,
/// `np:demo-off`; `np:active:<index>` moves the highlight; `np:mode:vinyl|classic`;
/// `np:column:lyrics|comments`; `np:queue` opens the queue popover;
/// `np:scale:<0.8…1.6>`; `np:play:<song ids>` (muted); `np:toggle`; `np:annotation:off|romaji|furigana`;
/// `np:translation:on|off`; `np:time:<seconds>` (paused playhead); `np:esc`; `np:verbatim:on|off`; `np:state` prints the page's state; frame pacing of
/// every open / close is printed as `PACING …`.
@MainActor
enum NowPlayingDebugHooks {
    static weak var page: NowPlayingViewController?

    static func run(_ arguments: [String]) {
        let settings = SettingsManager.shared
        switch arguments.first {
        case "demo":
            LyricsFeed.shared.debugOverride(demoLyrics(count: Int(arguments.dropFirst().first ?? "") ?? 80))
        case "demo-unsynced":
            var lyrics = demoLyrics(count: 30)
            lyrics.isSynced = false
            lyrics.lines = lyrics.lines.map {
                LyricLine(id: $0.id, time: 0, end: 0, text: $0.text, translation: $0.translation)
            }
            LyricsFeed.shared.debugOverride(lyrics)
        case "demo-off":
            LyricsFeed.shared.debugOverride(nil)
        case "active":
            LyricsFeed.shared.debugSetActive(arguments.dropFirst().first.flatMap { Int($0) })
        case "mode":
            settings.nowPlayingMode = arguments.last == "vinyl" ? .vinyl : .classic
        case "column":
            page?.debugSelectColumn(arguments.last == "comments" ? .comments : .lyrics)
        case "queue":
            page?.debugShowQueue()
        case "scale":
            if let value = arguments.dropFirst().first.flatMap(Double.init) { settings.lyricsFontScale = value }
        case "play":
            // np:play:<id,id,…> — muted, so a test instance stays silent.
            let ids = (arguments.dropFirst().first ?? "").split(separator: ",").compactMap { Int($0) }
            PlayerService.shared.volume = 0
            Task { @MainActor in
                guard let songs = try? await MusicAPI.songDetails(ids: ids).songs, !songs.isEmpty else {
                    print("NPPLAY failed")
                    return
                }
                PlayerService.shared.play(tracks: songs, source: .none)
            }
        case "toggle":
            PlayerService.shared.togglePlayPause()
        case "time":
            // Moves the (paused) playhead, so a demo's cursor and wipe follow.
            if let seconds = arguments.dropFirst().first.flatMap(Double.init) {
                PlayerService.shared.progress = seconds
            }
        case "esc":
            let window = AppDelegate.shared?.mainWindow
            print("NPESC firstResponder=\(window?.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
            window?.firstResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: nil)
        case "annotation":
            settings.lyricsAnnotation = LyricsAnnotation(rawValue: arguments.last ?? "") ?? .off
        case "translation":
            settings.showLyricsTranslation = arguments.last == "on"
        case "verbatim":
            settings.verbatimLyrics = arguments.last == "on"
        case "state":
            print("NPSTATE show=\(PlayerService.shared.showNowPlaying) onScreen=\(MainWindowVisibility.shared.isOnScreen) visible=\(MainWindowVisibility.shared.isVisible) \(page?.debugState ?? "no page")")
            fflush(stdout)
        default:
            break
        }
    }

    private static func demoLyrics(count: Int) -> ParsedLyrics {
        let samples: [(String, String?, String?, [RubySegment]?)] = [
            ("夜空に光る星を数えて", "Counting the stars that shine in the night sky", "yozora ni hikaru hoshi wo kazoete",
             [RubySegment("夜空", ruby: "よぞら"), RubySegment("に"), RubySegment("光", ruby: "ひか"),
              RubySegment("る"), RubySegment("星", ruby: "ほし"), RubySegment("を"),
              RubySegment("数", ruby: "かぞ"), RubySegment("えて")]),
            ("我还记得那年夏天的风", "I still remember that summer wind", nil, nil),
            ("Hold me close and never let me go", nil, nil, nil),
            ("这是一句特别特别长的歌词，用来检查换行以后高度是否正确，以及逐字高亮是否跟着第二行走下去", "A very long line that wraps", nil, nil),
            ("", nil, nil, nil),
            ("城市的灯火一盏一盏亮起", nil, nil, nil),
        ]
        var lines: [LyricLine] = []
        for index in 0..<max(count, 1) {
            let sample = samples[index % samples.count]
            let start = Double(index) * 4
            let characters = Array(sample.0)
            let per = characters.isEmpty ? 0 : 3.2 / Double(characters.count)
            let words = characters.enumerated().map { offset, character in
                LyricWord(text: String(character), start: start + Double(offset) * per, duration: per)
            }
            lines.append(LyricLine(id: index, time: start, end: start + 3.6, text: sample.0,
                                   translation: sample.1, romaji: sample.2, furigana: sample.3,
                                   words: words.isEmpty ? nil : words))
        }
        var lyrics = ParsedLyrics()
        lyrics.lines = lines
        lyrics.contributor = "Kumone"
        return lyrics
    }
}

/// Logs the frame cadence of the now-playing page's open / close animation:
/// a display link on the page's container records every frame for the
/// animation's length; the report lists the frames seen, the longest gap
/// and how many intervals ran past 1.5 frames (dropped).
@MainActor
final class FramePacingProbe: NSObject {
    static let shared = FramePacingProbe()

    private var link: CADisplayLink?
    private var stamps: [CFTimeInterval] = []
    private var label = ""
    private var started: CFTimeInterval = 0
    private var interval: CFTimeInterval = 1.0 / 60
    /// Main-thread stalls during the measurement, sampled by a 2ms timer —
    /// usable when the display link does not tick (a locked screen).
    private var stallTimer: DispatchSourceTimer?
    private var lastBeat: CFTimeInterval = 0
    private var beats: [CFTimeInterval] = []

    private var isEnabled: Bool { ProcessInfo.processInfo.environment["KUMONE_DEBUG_HOOKS"] == "1" }

    /// Main-thread time to build (or reuse) and lay out the page before
    /// the slide starts.
    func report(build seconds: CFTimeInterval, reused: Bool) {
        guard isEnabled else { return }
        print(String(format: "PACING build %@ %.1fms", reused ? "reused" : "new", seconds * 1000))
        fflush(stdout)
    }

    func measure(_ label: String, in view: NSView, duration: TimeInterval = MacMotion.smooth.duration + 0.1) {
        guard isEnabled else { return }
        link?.invalidate()
        stamps = []
        self.label = label
        started = CACurrentMediaTime()
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        stallTimer?.cancel()
        beats = []
        lastBeat = started
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .microseconds(500))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = CACurrentMediaTime()
            self.beats.append(now - self.lastBeat)
            self.lastBeat = now
        }
        timer.resume()
        stallTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in self?.report() }
    }

    @objc private func tick(_ link: CADisplayLink) {
        stamps.append(link.timestamp)
        interval = link.duration > 0 ? link.duration : interval
    }

    private func report() {
        link?.invalidate()
        link = nil
        stallTimer?.cancel()
        stallTimer = nil
        // The first beat is the work before the transaction commits (the
        // animation's clock starts then); the rest is during the motion.
        let first = (beats.first ?? 0) * 1000
        let during = beats.dropFirst()
        let worst = (during.max() ?? 0) * 1000
        let stalls = during.filter { $0 > 1.0 / 60 }.count
        print(String(format: "PACING %@ main-thread start=%.1fms longest=%.1fms stalls>16.7ms=%d sum=%.0fms",
                     label, first, worst, stalls, during.filter { $0 > 1.0 / 60 }.reduce(0, +) * 1000))
        guard stamps.count > 1 else {
            print("PACING \(label) frames=\(stamps.count)")
            fflush(stdout)
            return
        }
        let gaps = zip(stamps.dropFirst(), stamps).map { $0 - $1 }
        let longest = gaps.max() ?? 0
        let dropped = gaps.filter { $0 > interval * 1.5 }.count
        let firstFrame = (stamps[0] - started) * 1000
        print(String(format: "PACING %@ frames=%d interval=%.1fms longest=%.1fms dropped=%d firstFrameAfter=%.1fms",
                     label, stamps.count, interval * 1000, longest * 1000, dropped, firstFrame))
        fflush(stdout)
    }
}
#endif
