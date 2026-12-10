#if os(iOS)
import Combine
import UIKit

/// The iPad's floating player bar (`PlayerBar`), matching the macOS
/// `PlayerBarView`: a 56pt glass capsule inset 20pt from the detail column's
/// sides and 16pt from its bottom, over a faint background fade. Left: cover
/// (opens Now Playing), title marquee, artist, like / add-to-playlist.
/// Centre: shuffle (FM: dislike), previous, play / pause, next, repeat (FM:
/// the roaming mark) above the scrubber. Right: quality tag, lyrics, queue,
/// volume.
///
/// Only the capsule takes touches: the fade and the margins around it pass
/// them through to the page (the hosted SwiftUI bar's transparent margins
/// swallowed taps on the content under them).
final class IPadPlayerBarView: UIView {
    private let player = PlayerService.shared
    private var bag = CancellableBag()

    private let fade = CAGradientLayer()
    private let capsule = GlassSurfaceView(shape: .capsule, material: .glass(interactive: true, fallback: .systemThinMaterial))

    // Left
    private let artwork = BarArtworkButton()
    private let titleView = MarqueeTextView(text: String(localized: "未在播放"), fontSize: 13, weight: .medium)
    private let vip = NowPlayingVIPBadge()
    private let artistLabel = UILabel()
    private let likeButton = BarIconButton(symbol: "heart", size: 13)
    private let addButton = BarIconButton(symbol: "rectangle.stack.badge.plus", size: 13)

    // Centre
    private let centerSection = UIView()
    private let orderButton = BarIconButton(symbol: "shuffle", size: 12)
    private let trashButton = BarIconButton(symbol: "trash", size: 12)
    private let previousButton = BarIconButton(symbol: "backward.fill", size: 14)
    private let playButton = BarPlayButton()
    private let nextButton = BarIconButton(symbol: "forward.fill", size: 14)
    private let repeatButton = BarIconButton(symbol: "repeat", size: 12)
    private let fmMark = UIImageView()
    private let scrubber = BarScrubberView()

    // Right
    private let qualityTag = UILabel()
    private let lyricsButton = BarIconButton(symbol: "quote.bubble", size: 13)
    private let queueButton = BarIconButton(symbol: "list.bullet", size: 13)
    private let volumeButton = BarIconButton(symbol: "speaker.wave.3", size: 13)

    private var track: Track?
    private var isFM = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.addSublayer(fade)
        capsule.strokeColor = UIColor.label.withAlphaComponent(0.06)
        addSubview(capsule)
        let content = capsule.contentView
        artistLabel.font = .systemFont(ofSize: 11)
        artistLabel.textColor = .secondaryLabel
        artistLabel.lineBreakMode = .byTruncatingTail
        // An episode's podcast name opens the podcast (#133).
        artistLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openRadio)))
        qualityTag.font = .systemFont(ofSize: 9, weight: .semibold)
        qualityTag.textColor = NativeTheme.accent
        qualityTag.textAlignment = .center
        qualityTag.layer.borderColor = NativeTheme.accent.withAlphaComponent(0.7).cgColor
        qualityTag.layer.borderWidth = 1
        qualityTag.layer.cornerRadius = 3.5
        qualityTag.layer.cornerCurve = .continuous
        for view in [artwork, titleView, vip, artistLabel, likeButton, addButton, centerSection,
                     qualityTag, lyricsButton, queueButton, volumeButton] as [UIView] {
            content.addSubview(view)
        }
        for view in [orderButton, trashButton, previousButton, playButton, nextButton, repeatButton, fmMark, scrubber] as [UIView] {
            centerSection.addSubview(view)
        }
        fmMark.image = UIImage(systemName: "wave.3.right.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12))
        fmMark.tintColor = NativeTheme.accent
        fmMark.contentMode = .center
        fmMark.accessibilityLabel = String(localized: "私人漫游中")
        fmMark.isAccessibilityElement = true

        likeButton.accessibilityLabel = String(localized: "喜欢")
        addButton.accessibilityLabel = String(localized: "收藏到歌单…")
        trashButton.accessibilityLabel = String(localized: "不喜欢，换一首")
        orderButton.accessibilityLabel = String(localized: "随机播放")
        previousButton.accessibilityLabel = String(localized: "上一首")
        nextButton.accessibilityLabel = String(localized: "下一首")
        repeatButton.accessibilityLabel = String(localized: "循环模式")
        lyricsButton.accessibilityLabel = String(localized: "歌词")
        queueButton.accessibilityLabel = String(localized: "播放队列")
        volumeButton.accessibilityLabel = String(localized: "音量")
        accessibilityIdentifier = "ipadPlayerBar"
        configureActions()
        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Only the capsule takes touches.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        capsule.frame.contains(point)
    }

    // MARK: Actions

    private func configureActions() {
        artwork.addAction(UIAction { [weak self] _ in
            guard self?.player.hasCurrentTrack == true else { return }
            self?.player.showNowPlaying = true
        }, for: .touchUpInside)
        likeButton.addAction(UIAction { [weak self] _ in
            guard let id = self?.track?.id else { return }
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }, for: .touchUpInside)
        addButton.addAction(UIAction { [weak self] _ in
            // Keeps the song it was tapped for, so the sheet can't retarget.
            guard let self, let track = self.track else { return }
            NowPlayingTrackMenu.presentAddToPlaylist(track, from: self)
        }, for: .touchUpInside)
        orderButton.addAction(UIAction { [weak self] _ in self?.player.toggleShuffle() }, for: .touchUpInside)
        trashButton.addAction(UIAction { [weak self] _ in self?.player.fmTrash() }, for: .touchUpInside)
        previousButton.addAction(UIAction { [weak self] _ in self?.player.previous() }, for: .touchUpInside)
        playButton.addAction(UIAction { [weak self] _ in self?.player.togglePlayPause() }, for: .touchUpInside)
        nextButton.addAction(UIAction { [weak self] _ in self?.player.next() }, for: .touchUpInside)
        repeatButton.addAction(UIAction { [weak self] _ in self?.player.cycleRepeatMode() }, for: .touchUpInside)
        lyricsButton.addAction(UIAction { [weak self] _ in
            guard let player = self?.player else { return }
            player.activePanel = player.activePanel == .lyrics ? nil : .lyrics
        }, for: .touchUpInside)
        queueButton.addAction(UIAction { [weak self] _ in
            guard let player = self?.player else { return }
            player.activePanel = player.activePanel == .queue ? nil : .queue
        }, for: .touchUpInside)
        volumeButton.addAction(UIAction { [weak self] _ in self?.showVolume() }, for: .touchUpInside)
    }

    private func showVolume() {
        guard let presenter = presentationAnchor else { return }
        let controller = BarVolumeController()
        controller.modalPresentationStyle = .popover
        controller.preferredContentSize = CGSize(width: 22 + 20, height: 110 + 24)
        controller.popoverPresentationController?.sourceView = volumeButton
        controller.popoverPresentationController?.sourceRect = volumeButton.bounds
        controller.popoverPresentationController?.permittedArrowDirections = .down
        controller.popoverPresentationController?.delegate = BarPopoverDelegate.shared
        presenter.present(controller, animated: true)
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
        player.shuffleEnabledPublisher
            .sinkDistinctOnMain { [weak self] on in self?.orderButton.isActive = on }
            .store(in: &bag)
        player.$repeatMode
            .sinkDistinctOnMain { [weak self] mode in
                self?.repeatButton.setSymbol(mode == .one ? "repeat.1" : "repeat")
                self?.repeatButton.isActive = mode != .off
                self?.repeatButton.accessibilityValue = NowPlayingControlsText.repeatValue(mode)
            }
            .store(in: &bag)
        Publishers.CombineLatest(player.$servedQuality, player.$unblockSource)
            .sinkOnMain { [weak self] quality, source in self?.applyQuality(quality, source) }
            .store(in: &bag)
        player.$activePanel
            .sinkDistinctOnMain { [weak self] panel in
                self?.lyricsButton.isActive = panel == .lyrics
                self?.queueButton.isActive = panel == .queue
            }
            .store(in: &bag)
        player.$volume
            .sinkDistinctOnMain { [weak self] volume in self?.volumeButton.setSymbol(Self.volumeSymbol(volume)) }
            .store(in: &bag)
    }

    private func apply(track: Track?) {
        self.track = track
        titleView.update(text: track?.name ?? String(localized: "未在播放"), fontSize: 13, weight: .medium)
        artistLabel.text = track?.playerSubtitle ?? "Kumone"
        let radioName = track?.podcastRadioID != nil ? track?.album.name : nil
        artistLabel.isUserInteractionEnabled = radioName != nil
        artistLabel.accessibilityTraits = radioName != nil ? .link : .staticText
        artistLabel.accessibilityHint = radioName.map { String(localized: "打开播客：\($0)") }
        vip.isHidden = track?.fee != 1
        likeButton.isHidden = track == nil
        addButton.isHidden = track == nil
        artwork.setURL(track?.album.picUrl?.resizedImageURL(128))
        centerSection.alpha = track == nil ? 0.5 : 1
        applyLiked(AccountStore.shared.likedTrackIDs)
        setNeedsLayout()
    }

    @objc private func openRadio() {
        guard let radioID = track?.podcastRadioID else { return }
        AppRouter.shared.open(.radio(radioID))
    }

    private func applyLiked(_ ids: Set<Int>) {
        let liked = track.map { ids.contains($0.id) } ?? false
        likeButton.setSymbol(liked ? "heart.fill" : "heart")
        likeButton.isActive = liked
        likeButton.accessibilityLabel = liked ? String(localized: "取消喜欢") : String(localized: "喜欢")
    }

    private func applyFM() {
        orderButton.isHidden = isFM
        trashButton.isHidden = !isFM
        repeatButton.isHidden = isFM
        fmMark.isHidden = !isFM
        previousButton.isEnabled = !isFM
        queueButton.isEnabled = !isFM
    }

    private func applyQuality(_ served: String?, _ source: String?) {
        if let served, let quality = AudioQuality(rawValue: served) {
            qualityTag.text = quality.badge
            qualityTag.accessibilityLabel = quality.badge
        } else if let source {
            qualityTag.text = String(localized: "音源")
            qualityTag.accessibilityLabel = String(localized: "来自 \(source)")
        } else {
            qualityTag.text = ""
        }
        setNeedsLayout()
    }

    static func volumeSymbol(_ volume: Float) -> String {
        switch volume {
        case 0: return "speaker.slash"
        case ..<0.4: return "speaker.wave.1"
        case ..<0.75: return "speaker.wave.2"
        default: return "speaker.wave.3"
        }
    }

    // MARK: Layout

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateFade()
    }

    private func updateFade() {
        let color = UIColor.systemBackground.resolvedColor(with: traitCollection)
        fade.colors = [color.withAlphaComponent(0).cgColor, color.withAlphaComponent(0.25).cgColor]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = CGRect(x: 0, y: bounds.height - 50, width: bounds.width, height: 50)
        updateFade()
        CATransaction.commit()

        let capsuleFrame = CGRect(x: 20, y: 0, width: max(0, bounds.width - 40), height: Theme.Layout.playerBarHeight)
        capsule.frame = capsuleFrame
        let width = capsuleFrame.width
        let height = capsuleFrame.height
        let compact = width < 860
        let inner = CGRect(x: 14, y: 0, width: max(0, width - 28), height: height)

        // Right section, from the trailing edge.
        var x = inner.maxX
        for button in [volumeButton, queueButton, lyricsButton] {
            x -= 26
            button.frame = CGRect(x: x, y: (height - 26) / 2, width: 26, height: 26)
            x -= 4
        }
        let showsTag = !compact && !(qualityTag.text ?? "").isEmpty
        qualityTag.isHidden = !showsTag
        if showsTag {
            let text = qualityTag.intrinsicContentSize
            let size = CGSize(width: ceil(text.width) + 10, height: ceil(text.height) + 4)
            x -= 2 + size.width
            qualityTag.frame = CGRect(x: x, y: ((height - size.height) / 2).rounded(), width: size.width, height: size.height)
            x -= 4
        }
        let rightStart = x + 4

        // Left section.
        let leftWidth: CGFloat = compact ? 180 : 252
        artwork.frame = CGRect(x: inner.minX, y: (height - 38) / 2, width: 38, height: 38)
        let textX = inner.minX + 38 + 10
        let clusterWidth: CGFloat = track == nil ? 0 : 10 + 26 + 2 + 26
        let available = max(0, leftWidth - 48 - clusterWidth)
        let vipWidth: CGFloat = vip.isHidden ? 0 : 6 + vip.intrinsicContentSize.width
        let titleNeeded = MarqueeTextView.textWidth(titleView.currentText, fontSize: 13, weight: .medium)
        let titleWidth = min(titleNeeded, max(0, available - vipWidth))
        let artistNeeded = ceil(artistLabel.intrinsicContentSize.width)
        let artistWidth = min(artistNeeded, available)
        let textsWidth = max(titleWidth + vipWidth, artistWidth)
        let artistHeight = ceil(artistLabel.font.lineHeight)
        let textsHeight = 17 + 1 + artistHeight
        let textsY = ((height - textsHeight) / 2).rounded()
        titleView.frame = CGRect(x: textX, y: textsY, width: titleWidth, height: 17)
        if !vip.isHidden {
            let size = vip.intrinsicContentSize
            vip.frame = CGRect(x: textX + titleWidth + 6, y: textsY + (17 - size.height) / 2, width: size.width, height: size.height)
        }
        artistLabel.frame = CGRect(x: textX, y: textsY + 18, width: artistWidth, height: artistHeight)
        let clusterX = textX + textsWidth + 10
        likeButton.frame = CGRect(x: clusterX, y: (height - 26) / 2, width: 26, height: 26)
        addButton.frame = CGRect(x: clusterX + 28, y: (height - 26) / 2, width: 26, height: 26)

        // Centre section between the two.
        let centerX = inner.minX + leftWidth + 12
        let centerWidth = max(0, rightStart - 12 - centerX)
        centerSection.frame = CGRect(x: centerX, y: 0, width: centerWidth, height: height)
        layoutCenter(width: centerWidth, height: height)
    }

    private func layoutCenter(width: CGFloat, height: CGFloat) {
        // Buttons row (30pt for play / pause) and the 14pt scrubber, 3pt apart.
        let contentHeight: CGFloat = 30 + 3 + 14
        let top = ((height - contentHeight) / 2).rounded(.down)
        let rowWidth: CGFloat = 26 * 4 + 34 + 6 * 4
        var x = ((width - rowWidth) / 2).rounded()
        let iconY = top + 2
        let leading: UIView = isFM ? trashButton : orderButton
        for view in [leading, previousButton] {
            view.frame = CGRect(x: x, y: iconY, width: 26, height: 26)
            x += 26 + 6
        }
        playButton.frame = CGRect(x: x + 2, y: top, width: 30, height: 30)
        x += 34 + 6
        nextButton.frame = CGRect(x: x, y: iconY, width: 26, height: 26)
        x += 26 + 6
        repeatButton.frame = CGRect(x: x, y: iconY, width: 26, height: 26)
        fmMark.frame = repeatButton.frame
        let scrubberWidth = min(460, width)
        scrubber.frame = CGRect(x: ((width - scrubberWidth) / 2).rounded(), y: top + 33, width: scrubberWidth, height: 14)
    }
}

/// Popovers stay popovers in compact widths (slide over / split view).
private final class BarPopoverDelegate: NSObject, UIPopoverPresentationControllerDelegate {
    static let shared = BarPopoverDelegate()
    func adaptivePresentationStyle(for controller: UIPresentationController,
                                   traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
}

// MARK: - Icon button (`PlayerIconButton`)

/// A 26pt glyph with the 7pt rounded wash while active (label 5%), accent
/// tint when on, the app's press feedback.
private final class BarIconButton: UIControl {
    private let glyph = UIImageView()
    private let size: CGFloat
    var isActive = false { didSet { apply() } }

    init(symbol: String, size: CGFloat) {
        self.size = size
        super.init(frame: .zero)
        glyph.contentMode = .center
        glyph.isUserInteractionEnabled = false
        addSubview(glyph)
        layer.cornerRadius = 7
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .button
        setSymbol(symbol)
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setSymbol(_ name: String) {
        glyph.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .medium))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = bounds
    }

    private func apply() {
        glyph.tintColor = isActive ? NativeTheme.accent : .label
        backgroundColor = isActive ? UIColor.label.withAlphaComponent(0.05) : .clear
        accessibilityTraits = isActive ? [.button, .selected] : .button
    }

    override var isEnabled: Bool {
        didSet {
            alpha = isEnabled ? 1 : 0.35
            accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            NowPlayingPress.animate(glyph, pressed: isHighlighted)
        }
    }

    /// 44pt touch target around the 26pt glyph.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -6, dy: -9).contains(point)
    }
}

// MARK: - Artwork

/// The 38pt cover with a hairline and soft shadow; opens Now Playing.
private final class BarArtworkButton: UIControl {
    private let artwork = ArtworkImageView()
    private let border = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        artwork.shape = .rounded(Theme.Radius.small)
        artwork.placeholderSymbolPointSize = 14
        artwork.isUserInteractionEnabled = false
        addSubview(artwork)
        border.fillColor = nil
        border.lineWidth = 0.5
        layer.addSublayer(border)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.2
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 2)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = String(localized: "打开播放页")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setURL(_ url: URL?) { artwork.setURL(url) }

    override func layoutSubviews() {
        super.layoutSubviews()
        artwork.frame = bounds
        let path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), cornerRadius: Theme.Radius.small).cgPath
        border.path = path
        border.strokeColor = UIColor.label.withAlphaComponent(0.1).resolvedColor(with: traitCollection).cgColor
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: Theme.Radius.small).cgPath
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            NowPlayingPress.animate(self, pressed: isHighlighted)
        }
    }
}

// MARK: - Play / pause

/// The 30pt accent-gradient disc; a small spinner while buffering.
private final class BarPlayButton: UIControl {
    var isPlaying = false { didSet { if isPlaying != oldValue { update(animated: true) } } }
    var isBuffering = false { didSet { if isBuffering != oldValue { update(animated: true) } } }
    private let disc = UIView()
    private let gradient = CAGradientLayer()
    private let icon = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        disc.isUserInteractionEnabled = false
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        gradient.startPoint = .zero
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.cornerRadius = 15
        gradient.masksToBounds = true
        disc.layer.addSublayer(gradient)
        disc.layer.shadowColor = NativeTheme.accent.cgColor
        disc.layer.shadowOpacity = 0.35
        disc.layer.shadowRadius = 2.5
        disc.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(disc)
        icon.tintColor = .white
        icon.contentMode = .center
        disc.addSubview(icon)
        spinner.color = .white
        spinner.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
        spinner.hidesWhenStopped = true
        disc.addSubview(spinner)
        isAccessibilityElement = true
        accessibilityTraits = .button
        update(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        disc.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        disc.layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
        CATransaction.commit()
        icon.frame = bounds
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    private func update(animated: Bool) {
        let spinning = isBuffering && isPlaying
        if spinning { spinner.startAnimating() } else { spinner.stopAnimating() }
        icon.isHidden = spinning
        if animated, window != nil, !UIAccessibility.isReduceMotionEnabled {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            icon.layer.add(fade, forKey: "symbol")
        }
        icon.image = UIImage(systemName: isPlaying ? "pause.fill" : "play.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .bold))
        accessibilityLabel = isPlaying ? String(localized: "暂停") : String(localized: "播放")
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            NowPlayingPress.animate(disc, pressed: isHighlighted)
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -7, dy: -7).contains(point)
    }
}

// MARK: - Scrubber (`ScrubberLane`)

/// Elapsed · the 3.5pt accent track (thumb while dragging) · duration.
private final class BarScrubberView: UIView {
    private let player = PlayerService.shared
    private var bag = CancellableBag()
    private let elapsed = UILabel()
    private let total = UILabel()
    private let trackArea = UIView()
    private let rail = CALayer()
    private let fill = CALayer()
    private let thumb = CALayer()
    private var progress: TimeInterval = 0
    private var duration: TimeInterval = 0
    private var isDragging = false
    private var dragProgress: TimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        for label in [elapsed, total] {
            label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            label.textColor = .secondaryLabel
            label.textAlignment = .center
            label.text = Formatters.duration(0)
            addSubview(label)
        }
        addSubview(trackArea)
        trackArea.layer.addSublayer(rail)
        trackArea.layer.addSublayer(fill)
        trackArea.layer.addSublayer(thumb)
        fill.backgroundColor = NativeTheme.accent.cgColor
        thumb.backgroundColor = UIColor.white.cgColor
        thumb.shadowColor = UIColor.black.cgColor
        thumb.shadowOpacity = 0.25
        thumb.shadowRadius = 1.5
        thumb.shadowOffset = CGSize(width: 0, height: 0.5)
        thumb.opacity = 0
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = String(localized: "播放进度")
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
        press.minimumPressDuration = 0
        trackArea.addGestureRecognizer(press)
        player.clock.$progress
            .sinkOnMain { [weak self] value in
                guard let self else { return }
                self.progress = value
                if !self.isDragging { self.update() }
            }
            .store(in: &bag)
        player.$duration
            .sinkDistinctOnMain { [weak self] value in
                self?.duration = value
                self?.total.text = Formatters.duration(value)
                self?.update()
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        elapsed.frame = CGRect(x: 0, y: 0, width: 34, height: bounds.height)
        total.frame = CGRect(x: bounds.width - 34, y: 0, width: 34, height: bounds.height)
        trackArea.frame = CGRect(x: 42, y: 0, width: max(0, bounds.width - 84), height: bounds.height)
        update()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        update()
    }

    private var fraction: CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max((isDragging ? dragProgress : progress) / duration, 0), 1))
    }

    private func update(animated: Bool = false) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let width = trackArea.bounds.width
        let midY = trackArea.bounds.height / 2
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.2)
        rail.backgroundColor = (dark ? UIColor.white.withAlphaComponent(0.18) : UIColor.black.withAlphaComponent(0.15)).cgColor
        rail.frame = CGRect(x: 0, y: midY - 1.75, width: width, height: 3.5)
        rail.cornerRadius = 1.75
        fill.frame = CGRect(x: 0, y: midY - 1.75, width: max(3.5, width * fraction), height: 3.5)
        fill.cornerRadius = 1.75
        let diameter: CGFloat = isDragging ? 12 : 8
        thumb.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        thumb.cornerRadius = diameter / 2
        thumb.position = CGPoint(x: width * fraction, y: midY)
        thumb.opacity = isDragging ? 1 : 0
        CATransaction.commit()
        let text = Formatters.duration(isDragging ? dragProgress : progress)
        if elapsed.text != text { elapsed.text = text }
        accessibilityValue = "\(text) / \(Formatters.duration(duration))"
    }

    @objc private func handle(_ press: UILongPressGestureRecognizer) {
        let x = press.location(in: trackArea).x
        let width = max(trackArea.bounds.width, 1)
        switch press.state {
        case .began:
            guard duration > 0 else { return }
            isDragging = true
            player.isScrubbing = true
            dragProgress = Double(min(max(x / width, 0), 1)) * duration
            update(animated: true)
        case .changed:
            guard isDragging else { return }
            dragProgress = Double(min(max(x / width, 0), 1)) * duration
            update()
        case .ended, .cancelled, .failed:
            guard isDragging else { return }
            player.seek(to: dragProgress)
            isDragging = false
            player.isScrubbing = false
            progress = dragProgress
            update(animated: true)
        default:
            break
        }
    }

    override func accessibilityIncrement() {
        guard duration > 0 else { return }
        player.seek(to: min(progress + 10, duration))
    }

    override func accessibilityDecrement() {
        player.seek(to: max(progress - 10, 0))
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -8).contains(point)
    }
}

// MARK: - Volume popover

/// The 22×110 vertical slider (`VolumeSlider`).
private final class BarVolumeController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let slider = BarVolumeSlider(frame: CGRect(x: 10, y: 12, width: 22, height: 110))
        slider.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin]
        view.addSubview(slider)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        for slider in view.subviews {
            slider.frame = CGRect(x: (view.bounds.width - 22) / 2, y: view.safeAreaInsets.top + 12, width: 22, height: 110)
        }
    }
}

private final class BarVolumeSlider: UIView {
    private let rail = CALayer()
    private let fill = CALayer()
    private var bag = CancellableBag()

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.addSublayer(rail)
        layer.addSublayer(fill)
        fill.backgroundColor = NativeTheme.accent.cgColor
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = String(localized: "音量")
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
        press.minimumPressDuration = 0
        addGestureRecognizer(press)
        PlayerService.shared.$volume.sinkOnMain { [weak self] volume in self?.apply(volume) }.store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        apply(PlayerService.shared.volume)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        apply(PlayerService.shared.volume)
    }

    private func apply(_ volume: Float) {
        let dark = traitCollection.userInterfaceStyle == .dark
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rail.backgroundColor = (dark ? UIColor.white.withAlphaComponent(0.18) : UIColor.black.withAlphaComponent(0.15)).cgColor
        let x = (bounds.width - 4) / 2
        rail.frame = CGRect(x: x, y: 0, width: 4, height: bounds.height)
        rail.cornerRadius = 2
        let height = max(4, bounds.height * CGFloat(volume))
        fill.frame = CGRect(x: x, y: bounds.height - height, width: 4, height: height)
        fill.cornerRadius = 2
        CATransaction.commit()
        accessibilityValue = "\(Int((volume * 100).rounded()))%"
    }

    @objc private func handle(_ press: UILongPressGestureRecognizer) {
        guard bounds.height > 0 else { return }
        let y = press.location(in: self).y
        PlayerService.shared.volume = Float(min(max(1 - y / bounds.height, 0), 1))
    }

    override func accessibilityIncrement() {
        PlayerService.shared.volume = min(PlayerService.shared.volume + 0.05, 1)
    }

    override func accessibilityDecrement() {
        PlayerService.shared.volume = max(PlayerService.shared.volume - 0.05, 0)
    }
}

// MARK: - Side panels (`LyricsPanel` / `QueuePanel`)

/// The iPad's lyrics or queue panel beside the detail column.
final class IPadPlayerPanelView: UIView {
    private let player = PlayerService.shared
    private var bag = CancellableBag()
    private var shown: RightPanel?
    private var content: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        player.$activePanel
            .sinkDistinctOnMain { [weak self] panel in
                // Keep the outgoing panel while it slides away.
                guard let panel else { return }
                self?.show(panel)
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ panel: RightPanel) {
        guard panel != shown else { return }
        shown = panel
        content?.removeFromSuperview()
        let view: UIView
        switch panel {
        case .lyrics: view = LyricsPanelView()
        case .queue: view = QueuePanelView()
        }
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.widthAnchor.constraint(equalToConstant: panel == .lyrics ? 320 : 340),
        ])
        content = view
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// Header shared by the two panels: title (+ subtitle), the close button.
private final class PanelHeader: UIView {
    let title = UILabel()
    let detail = UILabel()
    private let close = UIButton(type: .system)

    init(title text: String, inlineDetail: Bool) {
        super.init(frame: .zero)
        title.text = text
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        detail.textColor = .tertiaryLabel
        detail.font = .systemFont(ofSize: inlineDetail ? 11 : 10.5)
        close.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)), for: .normal)
        close.tintColor = .secondaryLabel
        close.backgroundColor = UIColor.label.withAlphaComponent(0.06)
        close.layer.cornerRadius = 11
        close.accessibilityLabel = String(localized: "关闭")
        close.addAction(UIAction { _ in PlayerService.shared.activePanel = nil }, for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            close.widthAnchor.constraint(equalToConstant: 22),
            close.heightAnchor.constraint(equalToConstant: 22),
        ])
        let titles: UIStackView
        if inlineDetail {
            titles = UIStackView(arrangedSubviews: [title, detail])
            titles.spacing = 8
            titles.alignment = .firstBaseline
        } else {
            titles = UIStackView(arrangedSubviews: [title, detail])
            titles.axis = .vertical
            titles.spacing = 2
        }
        let spacer = UIView()
        let row = UIStackView(arrangedSubviews: [titles, spacer, close])
        row.alignment = .center
        addPinnedSubview(row, insets: UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
        let divider = UIView()
        divider.backgroundColor = UIColor.separator.withAlphaComponent(0.3)
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)
        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// `LyricsPanel`: 歌词 (贡献者), then the lyrics following the song.
private final class LyricsPanelView: UIView {
    private let surface = GlassSurfaceView(shape: .rounded(Theme.Radius.panel),
                                           material: .glass(interactive: true, fallback: .systemThinMaterial))
    private let header = PanelHeader(title: String(localized: "歌词"), inlineDetail: false)
    private let lyrics = NowPlayingLyricsView(kind: .panel)
    private var bag = CancellableBag()

    override init(frame: CGRect) {
        super.init(frame: frame)
        surface.strokeColor = UIColor.label.withAlphaComponent(0.06)
        addPinnedSubview(surface)
        let stack = UIStackView(arrangedSubviews: [header, lyrics])
        stack.axis = .vertical
        surface.contentView.addPinnedSubview(stack)
        accessibilityIdentifier = "ipadLyricsPanel"
        PlayerService.shared.$lyrics
            .sinkOnMain { [weak self] lyrics in
                let contributor = lyrics?.contributor
                self?.header.detail.text = contributor.map { String(localized: "贡献者：\($0)") }
                self?.header.detail.isHidden = contributor == nil
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// `QueuePanel`: 播放队列 with its count, then the queue.
private final class QueuePanelView: UIView {
    private let surface = GlassSurfaceView(shape: .rounded(Theme.Radius.panel), material: .blur(.systemMaterial))
    private let header = PanelHeader(title: String(localized: "播放队列"), inlineDetail: true)
    private let list = NowPlayingQueueListView(kind: .panel)
    private var bag = CancellableBag()

    override init(frame: CGRect) {
        super.init(frame: frame)
        surface.strokeColor = UIColor.label.withAlphaComponent(0.06)
        addPinnedSubview(surface)
        let stack = UIStackView(arrangedSubviews: [header, list])
        stack.axis = .vertical
        surface.contentView.addPinnedSubview(stack)
        accessibilityIdentifier = "ipadQueuePanel"
        coalescedChanges(of: PlayerService.shared) { [weak self] in self?.updateCount() }.store(in: &bag)
        updateCount()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateCount() {
        let player = PlayerService.shared
        header.detail.text = String(localized: "\(player.upcomingTracks.count + (player.hasCurrentTrack ? 1 : 0)) 首")
    }
}
#endif
