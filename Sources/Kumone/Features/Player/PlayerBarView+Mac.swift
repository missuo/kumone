#if os(macOS)
import AppKit
import Combine
import SwiftUI // TRANSITIONAL: the add-to-playlist sheet is still SwiftUI.

/// The floating player bar (`PlayerBar`): a 56pt glass capsule inset 20pt
/// from the page column's sides and 16pt from its bottom, over a faint
/// window-colour fade. Left: artwork (opens Now Playing), the title marquee,
/// artist, like / add-to-playlist. Centre: queue order (or FM trash),
/// previous, play/pause, next, repeat (or the FM mark) above the scrubber.
/// Right: quality tag, lyrics, desktop lyrics, queue, output device, volume.
///
/// Every control observes only the `@Published` value it shows, and the
/// scrubber moves layers on a progress tick — nothing here relayouts the
/// window while music plays.
@MainActor
final class PlayerBarView: FlippedView {
    private let fade = CAGradientLayer()
    private let capsule = GlassBackgroundView(shape: .capsule, strokeOpacity: 0.06, interactive: true)

    // Left
    private let artworkButton = ArtworkButton()
    private let titleView = MarqueeTextView(text: String(localized: "未在播放"), fontSize: 13, weight: .medium)
    private let vipBadge = BadgeLabel(.vip)
    private let artistLabel = NSTextField.label("Kumone", font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    private let likeButton = IconButton(symbol: "heart", size: 13, help: String(localized: "喜欢"))
    private let addButton = IconButton(symbol: "rectangle.stack.badge.plus", size: 13,
                                       help: String(localized: "收藏到歌单…"))

    // Centre
    private let center = FlippedView()
    private let orderButton = IconButton(symbol: "shuffle", size: 12)
    private let trashButton = IconButton(symbol: "trash", size: 12, help: String(localized: "不喜欢，换一首"))
    private let previousButton = IconButton(symbol: "backward.fill", size: 14, help: String(localized: "上一首"))
    private let playButton = PlayPauseButton()
    private let nextButton = IconButton(symbol: "forward.fill", size: 14, help: String(localized: "下一首"))
    private let repeatButton = IconButton(symbol: "repeat", size: 12, help: String(localized: "循环模式"))
    private let fmMark = NSImageView()
    private let scrubber = ScrubberView()

    // Right
    private let qualityTag = BadgeLabel(.quality(""))
    private let lyricsButton = IconButton(symbol: "quote.bubble", size: 13, help: String(localized: "歌词"))
    private let desktopLyricsButton = IconButton(symbol: "inset.filled.bottomthird.square", size: 13,
                                                 help: String(localized: "桌面歌词"))
    private let queueButton = IconButton(symbol: "list.bullet", size: 13, help: String(localized: "播放队列"))
    private let routeButton = IconButton(symbol: "airplayaudio", size: 13)
    private let volumeButton = IconButton(symbol: "speaker.wave.3", size: 13, help: String(localized: "音量"))

    private var track: Track?
    private var isFM = false
    private var servedQuality: String?
    private var unblockSource: String?
    private var popover: NSPopover?
    private var bag = CancellableBag()

    private var player: PlayerService { .shared }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(fade)
        addSubview(capsule)
        let content = capsule.contentView
        for view in [artworkButton, titleView, vipBadge, artistLabel, likeButton, addButton, center,
                     qualityTag, lyricsButton, desktopLyricsButton, queueButton, routeButton, volumeButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            content.addSubview(view)
        }
        for view in [orderButton, trashButton, previousButton, playButton, nextButton, repeatButton, fmMark, scrubber] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            center.addSubview(view)
        }
        artistLabel.cell?.lineBreakMode = .byTruncatingTail
        fmMark.image = NSImage.symbol("wave.3.right.circle.fill", pointSize: 12)
        fmMark.contentTintColor = NativeTheme.accent
        fmMark.imageScaling = .scaleNone
        fmMark.toolTip = String(localized: "私人漫游中")
        routeButton.tint = .secondaryLabelColor
        routeButton.setAccessibilityLabel(String(localized: "输出设备"))
        configureActions()
        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Only the capsule takes clicks; the fade lets them through to the page.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    // MARK: Actions

    private func configureActions() {
        artworkButton.onPress = { [weak self] in
            guard self?.player.hasCurrentTrack == true else { return }
            self?.player.showNowPlaying = true
        }
        likeButton.onPress = { [weak self] in
            guard let id = self?.track?.id else { return }
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }
        addButton.onPress = { [weak self] in self?.presentAddToPlaylist() }
        // An episode's line names its podcast, which a click opens (#133).
        let radioClick = NSClickGestureRecognizer(target: self, action: #selector(openRadio))
        artistLabel.addGestureRecognizer(radioClick)
        orderButton.onPress = { [weak self] in self?.player.cycleQueueOrder() }
        trashButton.onPress = { [weak self] in self?.player.fmTrash() }
        previousButton.onPress = { [weak self] in self?.player.previous() }
        playButton.onPress = { [weak self] in self?.player.togglePlayPause() }
        nextButton.onPress = { [weak self] in self?.player.next() }
        repeatButton.onPress = { [weak self] in self?.player.cycleRepeatMode() }
        lyricsButton.onPress = { [weak self] in
            guard let player = self?.player else { return }
            player.activePanel = player.activePanel == .lyrics ? nil : .lyrics
        }
        desktopLyricsButton.onPress = { SettingsManager.shared.showDesktopLyrics.toggle() }
        queueButton.onPress = { [weak self] in
            guard let player = self?.player else { return }
            player.activePanel = player.activePanel == .queue ? nil : .queue
        }
        routeButton.onPress = { [weak self] in self?.showOutputDevices() }
        volumeButton.onPress = { [weak self] in self?.showVolume() }
    }

    private func presentAddToPlaylist() {
        // Keeps the song it was tapped for, so the sheet can't retarget when
        // playback moves on under it.
        guard let track, let presenter = window?.contentViewController else { return }
        AddToPlaylistController.present(tracks: [track], from: presenter)
    }

    private func showOutputDevices() {
        popover = OutputDevicePanelController.present(relativeTo: routeButton, preferredEdge: .maxY)
    }

    #if DEBUG
    func debugShowOutputDevices() { showOutputDevices() }
    #endif

    private func showVolume() {
        if let popover, popover.isShown, popover.contentViewController is VolumePopoverController {
            popover.performClose(nil)
            return
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = VolumePopoverController()
        popover.show(relativeTo: volumeButton.bounds, of: volumeButton, preferredEdge: .maxY)
        self.popover = popover
    }

    // MARK: Observation

    private func observe() {
        player.$currentTrack
            .sinkOnMain { [weak self] track in self?.apply(track: track) }
            .store(in: &bag)
        AccountStore.shared.$likedTrackIDs
            .sinkOnMain { [weak self] ids in self?.applyLiked(ids) }
            .store(in: &bag)
        player.$isPlaying
            .sinkDistinctOnMain { [weak self] playing in self?.playButton.isPlaying = playing }
            .store(in: &bag)
        player.$isBuffering
            .sinkDistinctOnMain { [weak self] buffering in self?.playButton.isBuffering = buffering }
            .store(in: &bag)
        player.$isFMMode
            .sinkDistinctOnMain { [weak self] fm in
                self?.isFM = fm
                self?.applyFM()
            }
            .store(in: &bag)
        player.$queueOrder
            .sinkDistinctOnMain { [weak self] order in
                self?.orderButton.symbolName = order.symbolName
                self?.orderButton.isActive = order != .listed
                self?.orderButton.toolTip = order.helpText
                self?.orderButton.setAccessibilityLabel(order.helpText)
            }
            .store(in: &bag)
        player.$repeatMode
            .sinkDistinctOnMain { [weak self] mode in
                self?.repeatButton.symbolName = mode == .one ? "repeat.1" : "repeat"
                self?.repeatButton.isActive = mode != .off
            }
            .store(in: &bag)
        player.$servedQuality
            .sinkDistinctOnMain { [weak self] quality in
                self?.servedQuality = quality
                self?.applyQuality()
            }
            .store(in: &bag)
        player.$unblockSource
            .sinkDistinctOnMain { [weak self] source in
                self?.unblockSource = source
                self?.applyQuality()
            }
            .store(in: &bag)
        player.$activePanel
            .sinkDistinctOnMain { [weak self] panel in
                self?.lyricsButton.isActive = panel == .lyrics
                self?.queueButton.isActive = panel == .queue
            }
            .store(in: &bag)
        SettingsManager.shared.$showDesktopLyrics
            .sinkDistinctOnMain { [weak self] on in self?.desktopLyricsButton.isActive = on }
            .store(in: &bag)
        player.$volume
            .sinkDistinctOnMain { [weak self] volume in
                self?.volumeButton.symbolName = Self.volumeSymbol(volume)
            }
            .store(in: &bag)
        player.clock.$progress
            .sinkOnMain { [weak self] progress in self?.scrubber.progress = progress }
            .store(in: &bag)
        player.$duration
            .sinkDistinctOnMain { [weak self] duration in self?.scrubber.duration = duration }
            .store(in: &bag)
        coalescedChanges(of: AudioOutputController.shared) { [weak self] in self?.applyRoute() }
            .store(in: &bag)
        applyRoute()
    }

    private func apply(track: Track?) {
        self.track = track
        titleView.update(text: track?.name ?? String(localized: "未在播放"), fontSize: 13, weight: .medium)
        artistLabel.stringValue = track?.playerSubtitle ?? "Kumone"
        let radioName = track?.podcastRadioID != nil ? track?.album.name : nil
        artistLabel.toolTip = radioName.map { String(localized: "打开播客：\($0)") }
        vipBadge.isHidden = track?.fee != 1
        likeButton.isHidden = track == nil
        addButton.isHidden = track == nil
        artworkButton.url = track?.album.picUrl?.resizedImageURL(128)
        center.alphaValue = track == nil ? 0.5 : 1
        applyLiked(AccountStore.shared.likedTrackIDs)
        needsLayout = true
    }

    @objc private func openRadio() {
        guard let radioID = track?.podcastRadioID else { return }
        AppRouter.shared.open(.radio(radioID))
    }

    private func applyLiked(_ ids: Set<Int>) {
        let liked = track.map { ids.contains($0.id) } ?? false
        likeButton.symbolName = liked ? "heart.fill" : "heart"
        likeButton.isActive = liked
        let help = liked ? String(localized: "取消喜欢") : String(localized: "喜欢")
        likeButton.toolTip = help
        likeButton.setAccessibilityLabel(help)
    }

    private func applyFM() {
        orderButton.isHidden = isFM
        trashButton.isHidden = !isFM
        repeatButton.isHidden = isFM
        fmMark.isHidden = !isFM
        previousButton.isEnabled = !isFM
        queueButton.isEnabled = !isFM
    }

    private func applyQuality() {
        if let level = servedQuality, let quality = AudioQuality(rawValue: level) {
            qualityTag.text = quality.badge
            qualityTag.toolTip = nil
        } else if let source = unblockSource {
            qualityTag.text = String(localized: "音源")
            qualityTag.toolTip = String(localized: "来自 \(source)")
        } else {
            qualityTag.text = ""
        }
        needsLayout = true
    }

    private func applyRoute() {
        let controller = AudioOutputController.shared
        routeButton.tint = controller.isRoutedAway ? NativeTheme.accent : .secondaryLabelColor
        routeButton.toolTip = String(localized: "输出设备：\(controller.currentDisplayName)")
        routeButton.setAccessibilityValue(controller.currentDisplayName)
    }

    private static func volumeSymbol(_ volume: Float) -> String {
        switch volume {
        case 0: return "speaker.slash"
        case ..<0.4: return "speaker.wave.1"
        case ..<0.75: return "speaker.wave.2"
        default: return "speaker.wave.3"
        }
    }

    // MARK: Layout

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFade()
    }

    private func updateFade() {
        let color = NSColor.windowBackgroundColor
        fade.colors = [resolvedCGColor(color.withAlphaComponent(0)), resolvedCGColor(color.withAlphaComponent(0.25))]
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = NSRect(x: 0, y: bounds.height - 50, width: bounds.width, height: 50)
        updateFade()
        CATransaction.commit()

        let capsuleFrame = NSRect(x: 20, y: 0, width: max(0, bounds.width - 40),
                                  height: Theme.Layout.playerBarHeight)
        capsule.frame = capsuleFrame
        let width = capsuleFrame.width
        let height = capsuleFrame.height
        let compact = width < 860
        let inner = NSRect(x: 14, y: 0, width: max(0, width - 28), height: height)

        // Right section, laid out from the trailing edge.
        var x = inner.maxX
        for button in [volumeButton, routeButton, queueButton, desktopLyricsButton, lyricsButton] {
            x -= 26
            button.frame = NSRect(x: x, y: (height - 26) / 2, width: 26, height: 26)
            x -= 4
        }
        let showsTag = !compact && !qualityTag.text.isEmpty
        qualityTag.isHidden = !showsTag
        if showsTag {
            let size = qualityTag.intrinsicContentSize
            x -= 2 + size.width
            qualityTag.frame = NSRect(x: x, y: ((height - size.height) / 2).rounded(), width: size.width, height: size.height)
            x -= 4
        }
        let rightStart = x + 4

        // Left section.
        let leftWidth: CGFloat = compact ? 180 : 252
        artworkButton.frame = NSRect(x: inner.minX, y: (height - 38) / 2, width: 38, height: 38)
        let textX = inner.minX + 38 + 10
        let clusterWidth: CGFloat = track == nil ? 0 : 10 + 26 + 2 + 26
        let available = max(0, leftWidth - 48 - clusterWidth)
        let vipWidth: CGFloat = vipBadge.isHidden ? 0 : 6 + vipBadge.intrinsicContentSize.width
        let titleNeeded = MarqueeTextView.textWidth(titleView.currentText, fontSize: 13, weight: .medium)
        let titleWidth = min(titleNeeded, max(0, available - vipWidth))
        let artistNeeded = ceil(artistLabel.intrinsicContentSize.width)
        let artistWidth = min(artistNeeded, available)
        let textsWidth = max(titleWidth + vipWidth, artistWidth)
        let artistHeight = ceil(artistLabel.intrinsicContentSize.height)
        let textsHeight = 17 + 1 + artistHeight
        let textsY = ((height - textsHeight) / 2).rounded()
        titleView.frame = NSRect(x: textX, y: textsY, width: titleWidth, height: 17)
        if !vipBadge.isHidden {
            let size = vipBadge.intrinsicContentSize
            vipBadge.frame = NSRect(x: textX + titleWidth + 6, y: textsY + (17 - size.height) / 2,
                                    width: size.width, height: size.height)
        }
        artistLabel.frame = NSRect(x: textX - 2, y: textsY + 18, width: artistWidth + 4, height: artistHeight)
        let clusterX = textX + textsWidth + 10
        likeButton.frame = NSRect(x: clusterX, y: (height - 26) / 2, width: 26, height: 26)
        addButton.frame = NSRect(x: clusterX + 28, y: (height - 26) / 2, width: 26, height: 26)

        // Centre section between the two.
        let centerX = inner.minX + leftWidth + 12
        let centerWidth = max(0, rightStart - 12 - centerX)
        center.frame = NSRect(x: centerX, y: 0, width: centerWidth, height: height)
        layoutCenter(width: centerWidth, height: height)
    }

    private func layoutCenter(width: CGFloat, height: CGFloat) {
        // Buttons row (30pt for play/pause) and the 14pt scrubber, 3pt apart.
        let contentHeight: CGFloat = 30 + 3 + 14
        let top = ((height - contentHeight) / 2).rounded(.down)
        let rowWidth: CGFloat = 26 * 4 + 34 + 6 * 4
        var x = ((width - rowWidth) / 2).rounded()
        let iconY = top + 2
        let leading: NSView = isFM ? trashButton : orderButton
        for view in [leading, previousButton] {
            view.frame = NSRect(x: x, y: iconY, width: 26, height: 26)
            x += 26 + 6
        }
        playButton.frame = NSRect(x: x + 2, y: top, width: 30, height: 30)
        x += 34 + 6
        nextButton.frame = NSRect(x: x, y: iconY, width: 26, height: 26)
        x += 26 + 6
        repeatButton.frame = NSRect(x: x, y: iconY, width: 26, height: 26)
        fmMark.frame = repeatButton.frame
        let scrubberWidth = min(460, width)
        scrubber.frame = NSRect(x: ((width - scrubberWidth) / 2).rounded(), y: top + 33,
                                width: scrubberWidth, height: 14)
    }
}

private extension QueueOrder {
    var helpText: String {
        switch self {
        case .listed, .shuffled: return String(localized: "随机播放")
        case .autoMix: return String(localized: "AutoMix 顺序")
        }
    }
}

// MARK: - Artwork button

/// 38pt cover with a hairline border and soft shadow; opens Now Playing.
private final class ArtworkButton: PressableControl {
    private let artwork = ArtworkImageView(cornerRadius: Theme.Radius.small)

    var url: URL? {
        get { artwork.url }
        set { artwork.url = newValue }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        artwork.borderOpacity = 0.1
        addSubview(artwork)
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.2
        layer?.shadowRadius = 4
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        toolTip = String(localized: "打开播放页")
        setAccessibilityLabel(String(localized: "打开播放页"))
        setAccessibilityHelp(String(localized: "打开播放页"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        artwork.frame = bounds
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Theme.Radius.small,
                                   cornerHeight: Theme.Radius.small, transform: nil)
    }
}

// MARK: - Play / pause

/// The 30pt accent-gradient circle; a small spinner while buffering.
private final class PlayPauseButton: PressableControl {
    var isPlaying = false { didSet { if isPlaying != oldValue { update(animated: true) } } }
    var isBuffering = false { didSet { if isBuffering != oldValue { update(animated: true) } } }

    private let gradient = CAGradientLayer()
    private let icon = NSImageView()
    private let spinner = NSProgressIndicator()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        // Top-leading → bottom-trailing in a flipped layer.
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.cornerRadius = 15
        gradient.masksToBounds = true
        layer?.addSublayer(gradient)
        layer?.shadowColor = NativeTheme.accent.cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 5
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        icon.imageScaling = .scaleNone
        icon.contentTintColor = .white
        addSubview(icon)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.appearance = NSAppearance(named: .darkAqua)
        addSubview(spinner)
        update(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        layer?.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        CATransaction.commit()
        icon.frame = bounds
        let side: CGFloat = 16 * 0.7 / 0.7
        spinner.frame = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
    }

    private func update(animated: Bool) {
        let spinning = isBuffering && isPlaying
        if spinning {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
        icon.isHidden = spinning
        if animated, !MacMotion.reduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            icon.layer?.add(fade, forKey: "symbol")
        }
        icon.image = NSImage.symbol(isPlaying ? "pause.fill" : "play.fill", pointSize: 12.5, weight: .bold)
        let label = isPlaying ? String(localized: "暂停") : String(localized: "播放")
        setAccessibilityLabel(label)
    }
}

// MARK: - Scrubber

/// Elapsed time, the 3.5pt track with its accent fill and a hover/drag
/// thumb, and the duration. Progress ticks only move layers.
final class ScrubberView: FlippedView {
    var progress: TimeInterval = 0 { didSet { if !isDragging { updateProgress() } } }
    var duration: TimeInterval = 0 { didSet { durationLabel.stringValue = Formatters.duration(duration); updateProgress() } }

    private let elapsedLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                                 color: .secondaryLabelColor)
    private let durationLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                                  color: .secondaryLabelColor)
    private let trackArea = FlippedView()
    private let rail = CALayer()
    private let fill = CALayer()
    private let thumb = CALayer()
    private var isHovering = false
    private var isDragging = false
    private var dragProgress: TimeInterval = 0
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for label in [elapsedLabel, durationLabel] {
            label.alignment = .center
            label.translatesAutoresizingMaskIntoConstraints = true
            addSubview(label)
        }
        elapsedLabel.stringValue = Formatters.duration(0)
        durationLabel.stringValue = Formatters.duration(0)
        trackArea.wantsLayer = true
        addSubview(trackArea)
        trackArea.layer?.addSublayer(rail)
        trackArea.layer?.addSublayer(fill)
        trackArea.layer?.addSublayer(thumb)
        fill.backgroundColor = NativeTheme.accent.cgColor
        thumb.backgroundColor = NSColor.white.cgColor
        thumb.shadowColor = NSColor.black.cgColor
        thumb.shadowOpacity = 0.25
        thumb.shadowRadius = 1.5
        thumb.shadowOffset = CGSize(width: 0, height: -0.5)
        thumb.opacity = 0
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(String(localized: "播放进度"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // 40pt fits an hour-long podcast episode's "62:47" (#133).
        elapsedLabel.frame = NSRect(x: 0, y: (bounds.height - 13) / 2, width: 40, height: 13)
        durationLabel.frame = NSRect(x: bounds.width - 40, y: (bounds.height - 13) / 2, width: 40, height: 13)
        trackArea.frame = NSRect(x: 40 + 6, y: 0, width: max(0, bounds.width - 2 * (40 + 6)), height: bounds.height)
        updateHoverArea()
        updateColors()
        updateProgress()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let dark = effectiveAppearance.isDark
        rail.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.15)).cgColor
    }

    private var fraction: CGFloat {
        guard duration > 0 else { return 0 }
        let value = isDragging ? dragProgress : progress
        return CGFloat(min(max(value / duration, 0), 1))
    }

    private var thumbDiameter: CGFloat { isDragging ? 12 : (isHovering ? 10 : 8) }

    private func updateProgress(animatedThumb: Bool = false) {
        let width = trackArea.bounds.width
        let midY = trackArea.bounds.height / 2
        CATransaction.begin()
        CATransaction.setDisableActions(!animatedThumb)
        CATransaction.setAnimationDuration(0.2)
        rail.frame = NSRect(x: 0, y: midY - 1.75, width: width, height: 3.5)
        rail.cornerRadius = 1.75
        fill.frame = NSRect(x: 0, y: midY - 1.75, width: max(3.5, width * fraction), height: 3.5)
        fill.cornerRadius = 1.75
        let diameter = thumbDiameter
        thumb.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        thumb.position = CGPoint(x: width * fraction, y: midY)
        thumb.cornerRadius = diameter / 2
        thumb.opacity = isHovering || isDragging ? 1 : 0
        CATransaction.commit()
        let text = Formatters.duration(isDragging ? dragProgress : progress)
        if elapsedLabel.stringValue != text { elapsedLabel.stringValue = text }
        setAccessibilityValue(text)
    }

    private func updateHoverArea() {
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: trackArea.frame, options: [.mouseEnteredAndExited, .activeInActiveApp],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        updateProgress(animatedThumb: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        updateProgress(animatedThumb: true)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return trackArea.frame.contains(local) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let player = PlayerService.shared
        guard player.duration > 0 else { return }
        isDragging = true
        player.isScrubbing = true
        drag(to: event)
        updateProgress(animatedThumb: true)
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            drag(to: next)
            updateProgress()
            if next.type == .leftMouseUp { break }
        }
        player.seek(to: dragProgress)
        isDragging = false
        player.isScrubbing = false
        progress = dragProgress
        updateProgress(animatedThumb: true)
    }

    private func drag(to event: NSEvent) {
        let x = trackArea.convert(event.locationInWindow, from: nil).x
        let width = max(1, trackArea.bounds.width)
        dragProgress = Double(min(max(x / width, 0), 1)) * PlayerService.shared.duration
    }
}

// MARK: - Volume

/// The volume popover: a 22×110 vertical slider.
private final class VolumePopoverController: NSViewController {
    override func loadView() {
        let container = FlippedView(frame: NSRect(x: 0, y: 0, width: 22 + 20, height: 110 + 24))
        let slider = VolumeSliderView(frame: NSRect(x: 10, y: 12, width: 22, height: 110))
        container.addSubview(slider)
        view = container
        preferredContentSize = container.frame.size
    }
}

private final class VolumeSliderView: FlippedView {
    private let rail = CALayer()
    private let fill = CALayer()
    private var cancellable: AnyCancellable?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(rail)
        layer?.addSublayer(fill)
        fill.backgroundColor = NativeTheme.accent.cgColor
        cancellable = PlayerService.shared.$volume.sinkOnMain { [weak self] volume in self?.apply(volume) }
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(String(localized: "音量"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        apply(PlayerService.shared.volume)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        apply(PlayerService.shared.volume)
    }

    private func apply(_ volume: Float) {
        let dark = effectiveAppearance.isDark
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rail.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.15)).cgColor
        let x = (bounds.width - 4) / 2
        rail.frame = NSRect(x: x, y: 0, width: 4, height: bounds.height)
        rail.cornerRadius = 2
        let height = max(4, bounds.height * CGFloat(volume))
        fill.frame = NSRect(x: x, y: bounds.height - height, width: 4, height: height)
        fill.cornerRadius = 2
        CATransaction.commit()
        setAccessibilityValue(Int(volume * 100))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        set(from: event)
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            set(from: next)
            if next.type == .leftMouseUp { break }
        }
    }

    private func set(from event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        PlayerService.shared.volume = Float(min(max(1 - y / bounds.height, 0), 1))
    }
}
#endif
