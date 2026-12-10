#if os(iOS)
import Combine
import UIKit

/// The native iOS now-playing page (formerly the SwiftUI `NowPlayingView`'s
/// iOS paths), hosted by `NowPlayingCardController`.
///
/// Picks one of the layouts by width (< 720 is compact) and setting:
/// compact vinyl / classic / immersive / minimal, or regular classic /
/// landscape karaoke. Owns what sits above a layout: the artwork-tinted
/// backdrop, the collapse chevron and the classic page's corner buttons, the
/// volume popover with its tap-catcher, the queue sheet and the sound-effects
/// sheet. The lyrics / queue / cover state lives here, so a layout rebuilt
/// for a rotation keeps it.
final class NowPlayingViewController: UIViewController, NowPlayingLayoutHost {
    /// Collapses the card (the chevron, VoiceOver escape).
    var onClose: (() -> Void)?

    /// The safe area to lay out in: the presenting card's, which does not
    /// move while the card is dragged.
    var layoutInsets: UIEdgeInsets = .zero {
        didSet {
            guard layoutInsets != oldValue else { return }
            applyLayoutInsets()
        }
    }

    private let player = PlayerService.shared
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()

    private let backdrop = NowPlayingBackdropView()
    private let karaokeBackdrop = NowPlayingKaraokeBackdropView()
    private let guide = UILayoutGuide()
    private var guideConstraints: [NSLayoutConstraint] = []
    private var layoutView: NowPlayingLayoutView?
    private var layoutKey: LayoutKey?

    private let collapseButton = NowPlayingCircleButton(
        symbol: "chevron.down", pointSize: 14, weight: .semibold, diameter: 36, hitSize: 44,
        tint: UIColor.white.withAlphaComponent(0.85), circle: UIColor.white.withAlphaComponent(0.12))
    private let cornerButtons = UIStackView()
    private let cornerEffects = NowPlayingSoundEffectsButton(diameter: 36, glyphSize: 14)
    private let cornerQueue = NowPlayingCircleButton(
        symbol: "list.bullet", pointSize: 14, weight: .semibold, diameter: 36, hitSize: 36,
        tint: UIColor.white.withAlphaComponent(0.85), circle: UIColor.white.withAlphaComponent(0.12))
    private let cornerLyrics = NowPlayingCircleButton(
        symbol: "quote.bubble", pointSize: 14, weight: .semibold, diameter: 36, hitSize: 36,
        tint: UIColor.white.withAlphaComponent(0.85), circle: UIColor.white.withAlphaComponent(0.12))

    private var volumePopover: NowPlayingVolumePopover?
    private var volumeCatcher: UIControl?
    private weak var queueSheet: UIViewController?
    private var queueCatcher: UIControl?

    // Page state
    private(set) var showsLyrics = false
    private(set) var showsQueue = false
    var showsVolume: Bool { volumePopover != nil }

    // Artwork
    private(set) var artworkImage: UIImage?
    private var colors: ArtworkColors = .fallback
    private var artworkURL: URL?
    private var artworkTask: Task<Void, Never>?

    private enum LayoutKey: Equatable {
        case compact(NowPlayingMode)
        case regular(LandscapeNowPlayingStyle, vinyl: Bool)
    }

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { artworkTask?.cancel() }

    // MARK: View

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "nowPlayingPage"
        view.addPinnedSubview(backdrop)
        view.addPinnedSubview(karaokeBackdrop)
        karaokeBackdrop.isHidden = true
        view.addLayoutGuide(guide)
        guideConstraints = [
            guide.topAnchor.constraint(equalTo: view.topAnchor),
            guide.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            view.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            view.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
        ]
        NSLayoutConstraint.activate(guideConstraints)

        collapseButton.accessibilityLabel = String(localized: "关闭播放页")
        collapseButton.accessibilityIdentifier = "nowPlayingCollapseButton"
        collapseButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        view.addSubview(collapseButton)

        cornerButtons.axis = .horizontal
        cornerButtons.spacing = 8
        cornerButtons.alignment = .center
        cornerQueue.accessibilityLabel = String(localized: "显示播放队列")
        cornerQueue.accessibilityIdentifier = "nowPlayingQueueButton"
        cornerQueue.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.presentQueueSheet(from: self.cornerQueue)
        }, for: .touchUpInside)
        cornerLyrics.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.setPage(lyrics: !self.showsLyrics, queue: false)
        }, for: .touchUpInside)
        cornerLyrics.accessibilityIdentifier = "nowPlayingLyricsToggle"
        cornerEffects.onOpenEqualizer = { [weak self] in self?.openSoundEffects() }
        for button in [cornerEffects, cornerQueue, cornerLyrics] as [UIView] { cornerButtons.addArrangedSubview(button) }
        cornerButtons.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cornerButtons)

        collapseButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            // `padding(20)` from the safe area to the 36pt circle; the hit
            // area is 44.
            collapseButton.centerXAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20 + 18),
            collapseButton.centerYAnchor.constraint(equalTo: guide.topAnchor, constant: 20 + 18),
            cornerButtons.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -20),
            cornerButtons.topAnchor.constraint(equalTo: guide.topAnchor, constant: 20),
        ])

        observe()
        showsLyrics = settings.nowPlayingMode == .immersive
        #if DEBUG
        if let page = NowPlayingDebugHooks.requestedPage {
            showsLyrics = page.lyrics
            showsQueue = page.queue
        }
        #endif
        rebuildLayoutIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        rebuildLayoutIfNeeded()
    }

    #if DEBUG
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Screenshot hooks (see `NowPlayingDebugHooks`).
        switch ProcessInfo.processInfo.environment["KUMONE_DEBUG_NP_SHEET"] {
        case "effects": DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.openSoundEffects() }
        case "queue": DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.presentQueueSheet(from: self.cornerQueue) }
        case "volume":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let button = self.layoutView?.volumeButton { self.toggleVolume(from: button) }
            }
        default: break
        }
    }
    #endif

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        closeVolume(animated: false)
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    private func applyLayoutInsets() {
        guard guideConstraints.count == 4 else { return }
        guideConstraints[0].constant = layoutInsets.top
        guideConstraints[1].constant = layoutInsets.left
        guideConstraints[2].constant = layoutInsets.bottom
        guideConstraints[3].constant = layoutInsets.right
        view.setNeedsLayout()
    }

    // MARK: Observation

    private func observe() {
        settings.$nowPlayingMode.dropFirst()
            .sinkDistinctOnMain { [weak self] mode in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.showsLyrics = mode == .immersive
                    self.showsQueue = false
                    self.rebuildLayoutIfNeeded()
                    self.applyPage(animated: false)
                }
            }
            .store(in: &bag)
        settings.$landscapeNowPlayingStyle.dropFirst()
            .sinkDistinctOnMain { [weak self] _ in DispatchQueue.main.async { self?.rebuildLayoutIfNeeded() } }
            .store(in: &bag)
        player.$currentTrack.map { $0?.id }.removeDuplicates().dropFirst()
            .sinkOnMain { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    let mode = self.settings.nowPlayingMode
                    if mode == .minimal || mode == .vinyl, self.showsLyrics {
                        self.showsLyrics = false
                        self.applyPage(animated: true)
                    }
                }
            }
            .store(in: &bag)
        player.$currentTrack
            .sinkOnMain { [weak self] track in self?.loadArtwork(for: track) }
            .store(in: &bag)
        player.$isPlaying
            .sinkDistinctOnMain { [weak self] playing in self?.updateKaraokePause(playing: playing) }
            .store(in: &bag)
    }

    // MARK: Layout choice

    private var isCompact: Bool {
        view.bounds.width - layoutInsets.left - layoutInsets.right < 720
    }

    private var currentKey: LayoutKey {
        if isCompact { return .compact(settings.nowPlayingMode) }
        return .regular(settings.landscapeNowPlayingStyle, vinyl: settings.nowPlayingMode == .vinyl)
    }

    private func rebuildLayoutIfNeeded() {
        guard view.bounds.width > 0 else { return }
        let key = currentKey
        guard key != layoutKey else { return }
        let wasCompact: Bool = { if case .compact = layoutKey { return true }; return false }()
        layoutKey = key
        closeVolume(animated: false)
        layoutView?.removeFromSuperview()

        let layout: NowPlayingLayoutView
        switch key {
        case .compact(let mode):
            switch mode {
            case .vinyl: layout = NowPlayingImmersiveLayout(vinyl: true)
            case .classic: layout = NowPlayingClassicCompactLayout()
            case .immersive: layout = NowPlayingImmersiveLayout(vinyl: false)
            case .minimal: layout = NowPlayingMinimalLayout()
            }
        case .regular(let style, _):
            switch style {
            case .classic: layout = NowPlayingRegularLayout()
            case .immersive: layout = NowPlayingKaraokeLayout()
            }
            // The regular page has no cover / lyrics switch.
            if wasCompact { showsQueue = false }
        }
        layout.host = self
        layout.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(layout, belowSubview: collapseButton)
        NSLayoutConstraint.activate([
            layout.topAnchor.constraint(equalTo: guide.topAnchor),
            layout.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            layout.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            layout.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
        ])
        layoutView = layout
        layout.applyArtwork(artworkImage, colors: colors, animated: false)
        layout.layoutIfNeeded()
        applyChrome()
        applyPage(animated: false)
    }

    /// The chevron where the page has no drag indicator (classic and every
    /// regular layout), the classic page's corner buttons, the backdrop.
    private func applyChrome() {
        let compact = isCompact
        let mode = settings.nowPlayingMode
        let classicChrome = !compact || mode == .classic
        collapseButton.isHidden = !classicChrome
        let karaoke: Bool = { if case .regular(.immersive, _) = layoutKey { return true }; return false }()
        cornerButtons.isHidden = karaoke || !(classicChrome)
        cornerEffects.isHidden = !(compact && mode == .classic)
        cornerLyrics.isHidden = !(compact && mode == .classic)
        // The queue on the lyrics pages (#187): the classic page had none.
        cornerQueue.isHidden = false
        karaokeBackdrop.isHidden = !karaoke
        backdrop.isHidden = karaoke
        updateKaraokePause(playing: player.isPlaying)
    }

    // MARK: NowPlayingLayoutHost

    func setPage(lyrics: Bool, queue: Bool) {
        guard lyrics != showsLyrics || queue != showsQueue else { return }
        showsLyrics = lyrics
        showsQueue = queue
        applyPage(animated: true)
    }

    private func applyPage(animated: Bool) {
        layoutView?.applyPage(animated: animated)
        cornerLyrics.setSymbol(showsLyrics ? "music.note" : "quote.bubble")
        cornerLyrics.isActive = showsLyrics
        cornerLyrics.accessibilityLabel = showsLyrics ? String(localized: "显示封面") : String(localized: "显示歌词")
        updateKaraokePause(playing: player.isPlaying)
    }

    private func updateKaraokePause(playing: Bool) {
        // A full-screen drift is not worth it while nothing moves or the
        // queue covers the lyrics.
        karaokeBackdrop.isPaused = !playing || showsQueue || karaokeBackdrop.isHidden
    }

    func close() {
        closeVolume(animated: false)
        onClose?()
    }

    func openSoundEffects() {
        closeVolume(animated: false)
        let sheet = SoundEffectsViewController.sheet()
        sheet.overrideUserInterfaceStyle = .dark
        view.presentationAnchor?.present(sheet, animated: true)
    }

    // MARK: Volume popover

    func toggleVolume(from button: UIView) {
        if volumePopover != nil {
            closeVolume(animated: true)
        } else {
            openVolume(from: button)
        }
    }

    private func openVolume(from button: UIView) {
        let catcher = UIControl()
        catcher.frame = view.bounds
        catcher.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        catcher.isAccessibilityElement = false
        catcher.addAction(UIAction { [weak self] _ in self?.closeVolume(animated: true) }, for: .touchUpInside)
        view.addSubview(catcher)
        volumeCatcher = catcher

        let popover = NowPlayingVolumePopover()
        let size = NowPlayingVolumePopover.size
        let anchor = button.convert(button.bounds, to: view)
        popover.frame = CGRect(x: anchor.midX - size.width / 2, y: anchor.minY - size.height - 8,
                               width: size.width, height: size.height)
        view.addSubview(popover)
        volumePopover = popover
        layoutView?.applyPage(animated: false)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        popover.alpha = 0
        popover.transform = CGAffineTransform(translationX: 0, y: size.height * 0.05).scaledBy(x: 0.9, y: 0.9)
        let animator = UIViewPropertyAnimator(duration: 0, timingParameters: SpringTiming.parameters(response: 0.28, damping: 0.82))
        animator.addAnimations {
            popover.alpha = 1
            popover.transform = .identity
        }
        animator.startAnimation()
    }

    private func closeVolume(animated: Bool) {
        guard let popover = volumePopover else { return }
        volumePopover = nil
        volumeCatcher?.removeFromSuperview()
        volumeCatcher = nil
        layoutView?.applyPage(animated: false)
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            popover.removeFromSuperview()
            return
        }
        let animator = UIViewPropertyAnimator(duration: 0, timingParameters: SpringTiming.parameters(response: 0.28, damping: 0.82))
        animator.addAnimations {
            popover.alpha = 0
            popover.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        }
        animator.addCompletion { _ in popover.removeFromSuperview() }
        animator.startAnimation()
    }

    // MARK: Queue sheet

    /// The queue as a half-height sheet the page stays usable behind; a tap
    /// on the page closes it (#187: switch songs from the lyrics).
    func presentQueueSheet(from source: UIView) {
        if let queueSheet, !queueSheet.isBeingDismissed {
            queueSheet.dismiss(animated: true)
            return
        }
        let sheet = NowPlayingQueueSheetController(colors: colors)
        sheet.onDismiss = { [weak self] in
            self?.queueCatcher?.removeFromSuperview()
            self?.queueCatcher = nil
        }
        if UIDevice.current.userInterfaceIdiom == .pad, !isCompact {
            sheet.modalPresentationStyle = .popover
            sheet.preferredContentSize = CGSize(width: 360, height: 520)
            sheet.popoverPresentationController?.sourceView = source
            sheet.popoverPresentationController?.sourceRect = source.bounds
        } else if let presentation = sheet.sheetPresentationController {
            presentation.detents = [.medium()]
            presentation.largestUndimmedDetentIdentifier = .medium
            presentation.prefersGrabberVisible = true
            let catcher = UIControl()
            catcher.frame = view.bounds
            catcher.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            catcher.accessibilityLabel = String(localized: "关闭播放列表")
            catcher.accessibilityTraits = .button
            catcher.addAction(UIAction { [weak sheet] _ in sheet?.dismiss(animated: true) }, for: .touchUpInside)
            view.addSubview(catcher)
            queueCatcher = catcher
        }
        queueSheet = sheet
        present(sheet, animated: true)
    }

    // MARK: Artwork

    private func loadArtwork(for track: Track?) {
        let url = track?.album.picUrl?.resizedImageURL(768)
        guard url != artworkURL else { return }
        artworkURL = url
        artworkTask?.cancel()
        guard let url, let cacheKey = track?.album.picUrl else {
            apply(image: nil, colors: .fallback)
            return
        }
        if let cached = ImageCache.shared.cachedImage(for: url) {
            apply(image: cached, colors: ArtworkPalette.extract(from: cached, cacheKey: cacheKey))
            return
        }
        apply(image: nil, colors: .fallback)
        artworkTask = Task { [weak self] in
            let image = await ImageCache.shared.image(for: url) { preview in
                guard let self, self.artworkURL == url else { return }
                self.apply(image: preview, colors: ArtworkPalette.extract(from: preview, cacheKey: cacheKey))
            }
            guard !Task.isCancelled, let self, self.artworkURL == url, let image else { return }
            self.apply(image: image, colors: ArtworkPalette.extract(from: image, cacheKey: cacheKey))
        }
    }

    private func apply(image: UIImage?, colors: ArtworkColors) {
        let animated = view.window != nil
        artworkImage = image
        if colors != self.colors {
            self.colors = colors
            backdrop.setColors(colors, animated: animated)
            karaokeBackdrop.setColors(colors)
        }
        karaokeBackdrop.setArtwork(image)
        layoutView?.applyArtwork(image, colors: colors, animated: animated)
    }
}

/// A view whose own layer is the gradient (sized with the view).
final class NowPlayingGradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    var gradient: CAGradientLayer { layer as! CAGradientLayer }
}

// MARK: - Queue sheet (`IOSPlaybackQueueView`)

/// 播放队列 over the artwork's colours, with the song count top-right.
final class NowPlayingQueueSheetController: UINavigationController {
    var onDismiss: (() -> Void)?
    private var bag = CancellableBag()

    init(colors: ArtworkColors) {
        let content = UIViewController()
        super.init(rootViewController: content)
        overrideUserInterfaceStyle = .dark
        content.title = String(localized: "播放队列")
        content.navigationItem.largeTitleDisplayMode = .never
        let background = NowPlayingGradientView()
        background.gradient.colors = [colors.primaryColor.cgColor, colors.secondaryColor.cgColor]
        background.gradient.startPoint = .zero
        background.gradient.endPoint = CGPoint(x: 1, y: 1)
        let dim = UIView()
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        background.addPinnedSubview(dim)
        content.view.addPinnedSubview(background)
        let list = NowPlayingQueueListView(kind: .sheet)
        content.view.addPinnedSubview(list, to: content.view.safeAreaLayoutGuide)
        let count = UILabel()
        count.font = .preferredFont(forTextStyle: .caption1)
        count.textColor = .secondaryLabel
        content.navigationItem.rightBarButtonItem = UIBarButtonItem(customView: count)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        navigationBar.standardAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
        coalescedChanges(of: PlayerService.shared) {
            let player = PlayerService.shared
            count.text = String(localized: "\(player.upcomingTracks.count + (player.hasCurrentTrack ? 1 : 0)) 首")
            count.sizeToFit()
        }.store(in: &bag)
        let player = PlayerService.shared
        count.text = String(localized: "\(player.upcomingTracks.count + (player.hasCurrentTrack ? 1 : 0)) 首")
        count.sizeToFit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            onDismiss?()
            onDismiss = nil
        }
    }
}
#endif
