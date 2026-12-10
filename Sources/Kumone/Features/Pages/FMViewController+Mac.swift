#if os(macOS)
// 漫游 — the native macOS personal FM page: the current FM song's cover over
// a blurred, saturated wash of itself, its title and artists, and the FM
// controls (不喜欢 · play/pause · next · like); 开始漫游 while another queue
// plays, a login prompt while signed out.
import AppKit
import Combine

@MainActor
final class FMViewController: NSViewController {
    private let player = PlayerService.shared
    private let account = AccountStore.shared
    private var bag = CancellableBag()

    private let backdrop = FMBackdropView()
    private let content = FlippedView()
    private let cover = ArtworkImageView(cornerRadius: 16, glyph: false)
    private let coverShadow = NSView()
    private let placeholder = NSImageView()
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 22, weight: .bold))
    private let vip = BadgeLabel(.vip)
    private let artistLabel = NSTextField.label(font: .systemFont(ofSize: 14), color: .secondaryLabelColor)
    private let startButton = GradientCapsuleButton(title: String(localized: "开始漫游"), symbol: "wave.3.right",
                                                   fontSize: 15, horizontalPadding: 28, verticalPadding: 12,
                                                   shadowRadius: 10, shadowY: 3, shadowOpacity: 0.35)
    private let controls = FMControlsView()
    private var loginPrompt: StateMessageView?
    private var coverScale: CGFloat = 1
    private var shownTrackID: Int?

    private var track: Track? { player.isFMMode ? player.currentTrack : nil }

    override func loadView() {
        view = FlippedView()
        title = String(localized: "漫游")
        view.addSubview(backdrop)
        view.addSubview(content)
        coverShadow.wantsLayer = true
        coverShadow.layer?.shadowColor = NSColor.black.cgColor
        coverShadow.layer?.shadowOpacity = 0.35
        coverShadow.layer?.shadowRadius = 28
        coverShadow.layer?.shadowOffset = CGSize(width: 0, height: -14)
        coverShadow.addSubview(cover)
        placeholder.image = NSImage.symbol("wave.3.right.circle", pointSize: 60, weight: .light)
        placeholder.contentTintColor = .tertiaryLabelColor
        placeholder.imageScaling = .scaleNone
        for subview in [coverShadow, placeholder, titleLabel, vip, artistLabel, startButton, controls] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = true
            content.addSubview(subview)
        }
        titleLabel.alignment = .center
        artistLabel.alignment = .center
        startButton.onPress = { [weak self] in self?.player.startFM() }
        startButton.setAccessibilityIdentifier("fmStart")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: player) { [weak self] in self?.update(animated: true) }.store(in: &bag)
        coalescedChanges(of: account) { [weak self] in self?.update(animated: false) }.store(in: &bag)
        update(animated: false)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutContent()
    }

    // MARK: State

    private func update(animated: Bool) {
        let signedIn = account.hasAuthCookie
        content.isHidden = !signedIn
        if signedIn {
            loginPrompt?.removeFromSuperview()
            loginPrompt = nil
        } else if loginPrompt == nil {
            let prompt = StateMessageView(.prompt(
                symbol: "wave.3.right.circle", symbolSize: 52,
                title: String(localized: "登录后开启私人漫游"),
                subtitle: String(localized: "根据你的听歌口味推荐音乐"),
                button: String(localized: "登录")) { AppRouter.shared.openLogin() })
            prompt.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(prompt)
            NSLayoutConstraint.activate([
                prompt.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                prompt.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                prompt.topAnchor.constraint(equalTo: view.topAnchor),
                prompt.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            loginPrompt = prompt
        }

        let track = self.track
        backdrop.setCover(track?.album.picUrl?.resizedImageURL(384), animated: animated)
        if track?.id != shownTrackID {
            shownTrackID = track?.id
            cover.url = track?.album.picUrl?.resizedImageURL(768)
        }
        coverShadow.isHidden = track == nil
        placeholder.isHidden = track != nil
        titleLabel.stringValue = track?.name ?? String(localized: "私人漫游")
        vip.isHidden = track?.fee != 1
        artistLabel.stringValue = track?.artistNames ?? String(localized: "根据你的口味漫游好音乐")
        startButton.isHidden = player.isFMMode
        controls.isHidden = !player.isFMMode
        controls.update(isPlaying: player.isPlaying, trackID: track?.id)

        let scale: CGFloat = player.isPlaying && player.isFMMode ? 1 : 0.94
        if scale != coverScale {
            coverScale = scale
            setCoverScale(scale, animated: animated)
        }
        layoutContent()
    }

    /// `AppAnimation.bouncy` (response 0.4, damping 0.6).
    private func setCoverScale(_ scale: CGFloat, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        coverShadow.applyScaleTransform(scale)
        placeholder.applyScaleTransform(scale)
        CATransaction.commit()
        guard animated, !MacMotion.reduceMotion else { return }
        for layer in [coverShadow.layer, placeholder.layer].compactMap({ $0 }) {
            let spring = CASpringAnimation(keyPath: "transform")
            spring.mass = 1
            spring.stiffness = pow(2 * .pi / 0.4, 2)
            spring.damping = 4 * .pi * 0.6 / 0.4
            let from = layer.presentation()?.transform ?? layer.transform
            spring.fromValue = NSValue(caTransform3D: from)
            spring.toValue = NSValue(caTransform3D: layer.transform)
            spring.duration = spring.settlingDuration
            layer.add(spring, forKey: "coverScale")
        }
    }

    // MARK: Layout

    private func layoutContent() {
        let bounds = view.bounds
        backdrop.frame = bounds
        content.frame = bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let dimension = max(110, min(300, min(bounds.width - 48, bounds.height * 0.38)))
        let spacing: CGFloat = 28
        let textWidth = min(420, bounds.width - 80)

        let titleHeight: CGFloat = 28
        let artistHeight: CGFloat = 18
        let textBlock = titleHeight + 6 + artistHeight
        let actionHeight: CGFloat = player.isFMMode ? 64 : startButton.intrinsicContentSize.height
        let block = dimension + spacing + textBlock + spacing + actionHeight
        // One flexible space above, two below.
        let free = max(0, bounds.height - block - 2 * spacing)
        var y = (free / 3).rounded() + spacing

        let coverFrame = NSRect(x: ((bounds.width - dimension) / 2).rounded(), y: y, width: dimension, height: dimension)
        coverShadow.frame = coverFrame
        cover.frame = coverShadow.bounds
        coverShadow.layer?.shadowPath = CGPath(roundedRect: coverShadow.bounds, cornerWidth: 16, cornerHeight: 16,
                                               transform: nil)
        placeholder.frame = coverFrame
        placeholder.wantsLayer = true
        placeholder.layer?.cornerRadius = 16
        placeholder.layer?.cornerCurve = .continuous
        placeholder.layer?.backgroundColor = {
            let fill = NSColor.quaternaryLabelColor
            return placeholder.resolvedCGColor(fill.withAlphaComponent(fill.alphaComponent * 0.4))
        }()
        placeholder.image = NSImage.symbol("wave.3.right.circle", pointSize: max(32, dimension * 0.25), weight: .light)
        // A new frame needs the scale re-centred.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        coverShadow.applyScaleTransform(coverScale)
        placeholder.applyScaleTransform(coverScale)
        CATransaction.commit()
        y += dimension + spacing

        // Title (+ VIP) centred as one line.
        let vipSize = vip.isHidden ? .zero : vip.intrinsicContentSize
        let vipSpace = vip.isHidden ? 0 : vipSize.width + 8
        let titleWidth = min(ceil(titleLabel.intrinsicContentSize.width), textWidth - vipSpace)
        let lineX = ((bounds.width - titleWidth - vipSpace) / 2).rounded()
        titleLabel.frame = NSRect(x: lineX - 2, y: y, width: titleWidth + 4, height: titleHeight)
        vip.frame = NSRect(x: lineX + titleWidth + 8, y: y + (titleHeight - vipSize.height) / 2,
                           width: vipSize.width, height: vipSize.height)
        y += titleHeight + 6
        artistLabel.frame = NSRect(x: ((bounds.width - textWidth) / 2).rounded(), y: y, width: textWidth, height: artistHeight)
        y += artistHeight + spacing

        let start = startButton.intrinsicContentSize
        startButton.frame = NSRect(x: ((bounds.width - start.width) / 2).rounded(), y: y,
                                   width: start.width, height: start.height)
        let controlsSize = controls.intrinsicContentSize
        controls.frame = NSRect(x: ((bounds.width - controlsSize.width) / 2).rounded(), y: y,
                                width: controlsSize.width, height: controlsSize.height)
    }
}

// MARK: - Controls

/// 不喜欢 · play/pause · 下一首 · like.
private final class FMControlsView: FlippedView {
    private let trash = SoftCapsuleButton(symbol: "trash", side: 48, symbolSize: 17,
                                          help: String(localized: "不喜欢，换一首"))
    private let playPause = FMPlayButton()
    private let next = SoftCapsuleButton(symbol: "forward.fill", side: 48, symbolSize: 17,
                                         help: String(localized: "下一首"))
    private let like = SoftCapsuleButton(symbol: "heart", side: 48, symbolSize: 16)
    private var trackID: Int?
    private var bag = CancellableBag()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        trash.tint = .secondaryLabelColor
        next.tint = .secondaryLabelColor
        trash.onPress = { PlayerService.shared.fmTrash() }
        next.onPress = { PlayerService.shared.fmNext() }
        playPause.onPress = { PlayerService.shared.togglePlayPause() }
        like.onPress = { [weak self] in
            guard let id = self?.trackID else { return }
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }
        for view in [trash, playPause, next, like] as [NSView] { addSubview(view) }
        AccountStore.shared.$likedTrackIDs
            .sinkOnMain { [weak self] ids in self?.updateLike(ids) }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let count = like.isHidden ? 3 : 4
        return NSSize(width: 64 + CGFloat(count - 1) * (48 + 26), height: 64)
    }

    func update(isPlaying: Bool, trackID: Int?) {
        playPause.isPlaying = isPlaying
        self.trackID = trackID
        like.isHidden = trackID == nil
        updateLike(AccountStore.shared.likedTrackIDs)
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    private func updateLike(_ ids: Set<Int>) {
        let liked = trackID.map { ids.contains($0) } ?? false
        like.set(symbol: liked ? "heart.fill" : "heart", symbolSize: 16)
        like.tint = liked ? NativeTheme.accent : .labelColor
        like.toolTip = liked ? String(localized: "取消喜欢") : String(localized: "喜欢")
        like.setAccessibilityLabel(like.toolTip)
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for view in [trash, playPause, next, like] as [NSView] where !view.isHidden {
            let side: CGFloat = view === playPause ? 64 : 48
            view.frame = NSRect(x: x, y: (bounds.height - side) / 2, width: side, height: side)
            x += side + 26
        }
    }
}

/// The 64pt accent-gradient play / pause circle.
private final class FMPlayButton: PressableControl {
    var isPlaying = false { didSet { if isPlaying != oldValue { updateIcon(animated: true) } } }
    private let gradient = CAGradientLayer()
    private let icon = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.masksToBounds = true
        layer?.addSublayer(gradient)
        layer?.shadowColor = NativeTheme.accent.cgColor
        layer?.shadowOpacity = 0.4
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: 4)
        icon.contentTintColor = .white
        icon.imageScaling = .scaleNone
        addSubview(icon)
        updateIcon(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.cornerRadius = bounds.width / 2
        layer?.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        CATransaction.commit()
        icon.frame = bounds
    }

    private func updateIcon(animated: Bool) {
        if animated, !MacMotion.reduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            icon.layer?.add(fade, forKey: "symbol")
        }
        icon.image = NSImage.symbol(isPlaying ? "pause.fill" : "play.fill", pointSize: 24, weight: .bold)
        setAccessibilityLabel(isPlaying ? String(localized: "暂停") : String(localized: "播放"))
    }
}

// MARK: - Backdrop

/// Window background, the blurred cover at 45% (dark) / 30% (light), and a
/// fade to the background at the bottom; crossfades when the song changes.
private final class FMBackdropView: FlippedView {
    private let blurLayer = CALayer()
    private let fade = CAGradientLayer()
    private var url: URL?
    private var task: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        blurLayer.contentsGravity = .resizeAspectFill
        blurLayer.masksToBounds = true
        layer?.addSublayer(blurLayer)
        layer?.addSublayer(fade)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { task?.cancel() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setCover(_ url: URL?, animated: Bool) {
        guard url != self.url else { return }
        self.url = url
        task?.cancel()
        guard let url else {
            show(nil, animated: animated)
            return
        }
        if let cached = ArtworkBlur.cached(for: url) {
            show(cached, animated: animated)
            return
        }
        task = Task { @MainActor [weak self] in
            let image = await ArtworkBlur.image(for: url)
            guard !Task.isCancelled, let self, self.url == url else { return }
            self.show(image, animated: true)
        }
    }

    private func show(_ image: CGImage?, animated: Bool) {
        CATransaction.begin()
        if animated, !MacMotion.reduceMotion {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.35
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            blurLayer.add(transition, forKey: "cover")
        } else {
            CATransaction.setDisableActions(true)
        }
        blurLayer.contents = image
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        layer?.backgroundColor = resolvedCGColor(.windowBackgroundColor)
        blurLayer.opacity = effectiveAppearance.isDark ? 0.45 : 0.3
        let background = NSColor.windowBackgroundColor
        fade.colors = [resolvedCGColor(background.withAlphaComponent(0)),
                       resolvedCGColor(background.withAlphaComponent(0.6))]
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blurLayer.frame = bounds
        fade.frame = bounds
        CATransaction.commit()
    }
}
#endif
