#if os(iOS)
// 漫游 — the native iOS personal FM page: the current FM song's cover over a
// blurred wash of itself (under a transparent navigation bar), its title and
// artists, and the FM controls; 开始漫游 while another queue plays, a login
// prompt while signed out.
import Combine
import UIKit

@MainActor
final class FMViewController: UIViewController {
    private let player = PlayerService.shared
    private let account = AccountStore.shared
    private var bag = CancellableBag()

    private let backdrop = UIImageView()
    private let fade = CAGradientLayer()
    private let content = UIView()
    private let coverShadow = UIView()
    private let cover = ArtworkImageView()
    private let placeholder = UIImageView()
    private let titleLabel = UILabel()
    private let vip = UILabel()
    private let artistLabel = UILabel()
    private let startButton = GradientCapsuleButton(title: String(localized: "开始漫游"), symbol: "wave.3.right",
                                                   fontSize: 15, horizontalPadding: 28, verticalPadding: 12,
                                                   shadowRadius: 10, shadowY: 3, shadowOpacity: 0.35)
    private let trash = SoftCapsuleButton(symbol: "trash", side: 48, symbolSize: 17, label: String(localized: "不喜欢，换一首"))
    private let playPause = FMPlayButton()
    private let nextButton = SoftCapsuleButton(symbol: "forward.fill", side: 48, symbolSize: 17, label: String(localized: "下一首"))
    private let like = SoftCapsuleButton(symbol: "heart", side: 48, symbolSize: 16)
    private var loginPrompt: StateMessageView?
    private var backdropURL: URL?
    private var backdropTask: Task<Void, Never>?
    private var shownTrackID: Int?
    private var coverScale: CGFloat = 1

    private var track: Track? { player.isFMMode ? player.currentTrack : nil }
    private var isPhone: Bool { traitCollection.userInterfaceIdiom == .phone }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "漫游")
        navigationItem.largeTitleDisplayMode = .always
        // `compatHiddenToolbarBackground`: the wash runs under the bar.
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        view.backgroundColor = .systemBackground

        backdrop.contentMode = .scaleAspectFill
        backdrop.clipsToBounds = true
        view.addSubview(backdrop)
        view.layer.addSublayer(fade)
        view.addSubview(content)

        coverShadow.layer.shadowColor = UIColor.black.cgColor
        coverShadow.layer.shadowOpacity = 0.35
        coverShadow.layer.shadowRadius = 28
        coverShadow.layer.shadowOffset = CGSize(width: 0, height: 14)
        cover.shape = .rounded(16)
        coverShadow.addSubview(cover)
        placeholder.tintColor = .tertiaryLabel
        placeholder.contentMode = .center
        placeholder.layer.cornerRadius = 16
        placeholder.layer.cornerCurve = .continuous
        placeholder.backgroundColor = UIColor { traits in
            let fill = UIColor.quaternaryLabel.resolvedColor(with: traits)
            return fill.withAlphaComponent(fill.cgColor.alpha * 0.4)
        }
        titleLabel.textAlignment = .center
        artistLabel.font = .systemFont(ofSize: 14)
        artistLabel.textColor = .secondaryLabel
        artistLabel.textAlignment = .center
        vip.text = "VIP"
        vip.font = .systemFont(ofSize: 8.5, weight: .bold)
        vip.textColor = NativeTheme.accent
        vip.textAlignment = .center
        vip.layer.borderColor = NativeTheme.accent.withAlphaComponent(0.8).cgColor
        vip.layer.borderWidth = 1
        vip.layer.cornerRadius = 3
        trash.tint = .secondaryLabel
        nextButton.tint = .secondaryLabel
        startButton.accessibilityIdentifier = "fmStart"
        startButton.addAction(UIAction { [weak self] _ in self?.player.startFM() }, for: .primaryActionTriggered)
        trash.addAction(UIAction { [weak self] _ in self?.player.fmTrash() }, for: .primaryActionTriggered)
        nextButton.addAction(UIAction { [weak self] _ in self?.player.fmNext() }, for: .primaryActionTriggered)
        playPause.addAction(UIAction { [weak self] _ in self?.player.togglePlayPause() }, for: .primaryActionTriggered)
        like.addAction(UIAction { [weak self] _ in
            guard let id = self?.track?.id else { return }
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }, for: .primaryActionTriggered)
        for subview in [coverShadow, placeholder, titleLabel, vip, artistLabel, startButton, trash, playPause, nextButton, like] {
            content.addSubview(subview)
        }

        coalescedChanges(of: player) { [weak self] in self?.update(animated: true) }.store(in: &bag)
        coalescedChanges(of: account) { [weak self] in self?.update(animated: false) }.store(in: &bag)
        update(animated: false)
    }

    deinit { backdropTask?.cancel() }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBackdropColors()
    }

    private func updateBackdropColors() {
        backdrop.alpha = traitCollection.userInterfaceStyle == .dark ? 0.45 : 0.3
        let background = UIColor.systemBackground.resolvedColor(with: traitCollection)
        fade.colors = [background.withAlphaComponent(0).cgColor, background.withAlphaComponent(0.6).cgColor]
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
                prompt.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                prompt.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            ])
            loginPrompt = prompt
        }
        let track = self.track
        setBackdrop(track?.album.picUrl?.resizedImageURL(384), animated: animated)
        if track?.id != shownTrackID {
            shownTrackID = track?.id
            cover.setURL(track?.album.picUrl?.resizedImageURL(768))
        }
        coverShadow.isHidden = track == nil
        placeholder.isHidden = track != nil
        titleLabel.text = track?.name ?? String(localized: "私人漫游")
        vip.isHidden = track?.fee != 1
        artistLabel.text = track?.artistNames ?? String(localized: "根据你的口味漫游好音乐")
        let fm = player.isFMMode
        startButton.isHidden = fm
        for button in [trash, playPause, nextButton] as [UIView] { button.isHidden = !fm }
        like.isHidden = !fm || track == nil
        playPause.isPlaying = player.isPlaying
        let liked = track.map { account.isLiked($0.id) } ?? false
        like.set(symbol: liked ? "heart.fill" : "heart")
        like.tint = liked ? NativeTheme.accent : .label
        like.accessibilityLabel = liked ? String(localized: "取消喜欢") : String(localized: "喜欢")

        let scale: CGFloat = player.isPlaying && fm ? 1 : 0.94
        if scale != coverScale {
            coverScale = scale
            let apply = {
                self.coverShadow.transform = CGAffineTransform(scaleX: scale, y: scale)
                self.placeholder.transform = CGAffineTransform(scaleX: scale, y: scale)
            }
            if animated, !UIAccessibility.isReduceMotionEnabled {
                // `AppAnimation.bouncy`
                UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0,
                               options: [.allowUserInteraction, .beginFromCurrentState], animations: apply)
            } else {
                apply()
            }
        }
        view.setNeedsLayout()
    }

    private func setBackdrop(_ url: URL?, animated: Bool) {
        guard url != backdropURL else { return }
        backdropURL = url
        backdropTask?.cancel()
        guard let url else {
            show(nil, animated: animated)
            return
        }
        if let cached = ArtworkBlur.cached(for: url) {
            show(cached, animated: animated)
            return
        }
        backdropTask = Task { [weak self] in
            let image = await ArtworkBlur.image(for: url)
            guard !Task.isCancelled, let self, self.backdropURL == url else { return }
            self.show(image, animated: true)
        }
    }

    private func show(_ image: CGImage?, animated: Bool) {
        let apply = { self.backdrop.image = image.map { UIImage(cgImage: $0) } }
        if animated, !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: backdrop, duration: 0.35, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: apply)
        } else {
            apply()
        }
    }

    // MARK: Layout

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdrop.frame = view.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = view.bounds
        CATransaction.commit()
        updateBackdropColors()
        let area = view.bounds.inset(by: view.safeAreaInsets)
        content.frame = area
        let size = area.size
        guard size.width > 0, size.height > 0 else { return }

        let maxDimension: CGFloat = isPhone ? 240 : 300
        let dimension = max(110, min(maxDimension, min(size.width - 48, size.height * 0.38)))
        let spacing: CGFloat = isPhone ? (size.height < 520 ? 12 : 20) : 28
        titleLabel.font = .systemFont(ofSize: isPhone && size.height < 520 ? 18 : 22, weight: .bold)
        let titleHeight = ceil(titleLabel.font.lineHeight)
        let artistHeight = ceil(artistLabel.font.lineHeight)
        let actionHeight: CGFloat = player.isFMMode ? 64 : startButton.intrinsicContentSize.height
        let block = dimension + spacing + titleHeight + 6 + artistHeight + spacing + actionHeight
        let free = max(0, size.height - block - 2 * spacing)
        var y = (free / 3).rounded() + spacing
        let textWidth = min(420, size.width - 80)

        let coverFrame = CGRect(x: ((size.width - dimension) / 2).rounded(), y: y, width: dimension, height: dimension)
        for view in [coverShadow, placeholder] {
            view.bounds = CGRect(origin: .zero, size: coverFrame.size)
            view.center = CGPoint(x: coverFrame.midX, y: coverFrame.midY)
        }
        cover.frame = coverShadow.bounds
        coverShadow.layer.shadowPath = UIBezierPath(roundedRect: coverShadow.bounds, cornerRadius: 16).cgPath
        placeholder.image = UIImage(systemName: "wave.3.right.circle", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: max(32, dimension * 0.25), weight: .light))
        y += dimension + spacing

        let vipSpace: CGFloat = vip.isHidden ? 0 : 24 + 8
        let titleWidth = min(ceil(titleLabel.intrinsicContentSize.width), textWidth - vipSpace)
        let lineX = ((size.width - titleWidth - vipSpace) / 2).rounded()
        titleLabel.frame = CGRect(x: lineX, y: y, width: titleWidth, height: titleHeight)
        vip.frame = CGRect(x: lineX + titleWidth + 8, y: y + (titleHeight - 13) / 2, width: 24, height: 13)
        y += titleHeight + 6
        artistLabel.frame = CGRect(x: ((size.width - textWidth) / 2).rounded(), y: y, width: textWidth, height: artistHeight)
        y += artistHeight + spacing

        let start = startButton.intrinsicContentSize
        startButton.frame = CGRect(x: ((size.width - start.width) / 2).rounded(), y: y, width: start.width, height: start.height)
        let buttons: [UIView] = like.isHidden ? [trash, playPause, nextButton] : [trash, playPause, nextButton, like]
        let total = 64 + CGFloat(buttons.count - 1) * (48 + 26)
        var x = ((size.width - total) / 2).rounded()
        for button in buttons {
            let side: CGFloat = button === playPause ? 64 : 48
            button.frame = CGRect(x: x, y: y + (64 - side) / 2, width: side, height: side)
            x += side + 26
        }
    }
}

/// The 64pt accent-gradient play / pause circle.
private final class FMPlayButton: UIControl {
    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            UIView.transition(with: icon, duration: 0.2, options: .transitionCrossDissolve) { self.updateIcon() }
        }
    }
    private let gradient = CAGradientLayer()
    private let icon = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        gradient.startPoint = .zero
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(gradient)
        layer.shadowColor = NativeTheme.accent.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 4)
        icon.tintColor = .white
        icon.contentMode = .center
        addSubview(icon)
        isAccessibilityElement = true
        accessibilityTraits = .button
        updateIcon()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateIcon() {
        icon.image = UIImage(systemName: isPlaying ? "pause.fill" : "play.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .bold))
        accessibilityLabel = isPlaying ? String(localized: "暂停") : String(localized: "播放")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.cornerRadius = bounds.width / 2
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
        CATransaction.commit()
        icon.frame = bounds
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
                self.alpha = self.isHighlighted ? 0.7 : 1
            }
        }
    }
}
#endif
