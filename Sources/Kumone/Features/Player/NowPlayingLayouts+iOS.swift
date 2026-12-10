#if os(iOS)
import Combine
import SwiftUI // TRANSITIONAL: the vinyl turntable is still SwiftUI, hosted here.
import UIKit

/// What a layout asks of the now-playing controller.
@MainActor
protocol NowPlayingLayoutHost: AnyObject {
    var showsLyrics: Bool { get }
    var showsQueue: Bool { get }
    var showsVolume: Bool { get }
    var artworkImage: UIImage? { get }
    func setPage(lyrics: Bool, queue: Bool)
    func openSoundEffects()
    func toggleVolume(from button: UIView)
    func presentQueueSheet(from source: UIView)
    func close()
}

/// One of the page's layouts. The controller rebuilds it when the mode or
/// the size class changes and forwards page / artwork changes to it.
class NowPlayingLayoutView: UIView {
    weak var host: NowPlayingLayoutHost?
    var player: PlayerService { .shared }
    var settings: SettingsManager { .shared }
    var bag = CancellableBag()

    /// Lyrics / queue / artwork shown — read from `host`.
    func applyPage(animated: Bool) {}
    func applyArtwork(_ image: UIImage?, colors: ArtworkColors, animated: Bool) {}
    /// The volume button the popover hangs from, if the layout has one.
    var volumeButton: UIView? { nil }

    override init(frame: CGRect) {
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Runs `changes` with the page transition's curve.
    func animate(_ animated: Bool, duration: TimeInterval = 0.25,
                 timing: UITimingCurveProvider = UICubicTimingParameters(animationCurve: .easeInOut),
                 _ changes: @escaping () -> Void) {
        guard animated, window != nil, !UIAccessibility.isReduceMotionEnabled else {
            changes()
            return
        }
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
        animator.addAnimations(changes)
        animator.startAnimation()
    }

    static let immersiveCurve = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.16, y: 1), controlPoint2: CGPoint(x: 0.3, y: 1))
}

private func fixedSize(_ view: UIView, _ size: CGFloat) {
    view.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        view.widthAnchor.constraint(equalToConstant: size),
        view.heightAnchor.constraint(equalToConstant: size),
    ])
}

// MARK: - Compact header (`CompactTrackHeader`)

/// Cover slot (62) · title / links · heart · 更多. While the big cover is
/// up, the metadata slides over the empty slot.
final class NowPlayingCompactHeader: UIView {
    let slot = UIControl()
    /// Vinyl shows the small cover in the slot itself (no floating cover).
    let slotArtwork = NowPlayingArtworkView()
    let meta = NowPlayingTrackMetaView(
        titleFont: UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 17, weight: .bold)),
        linksFont: .preferredFont(forTextStyle: .subheadline), alignment: .leading, spacing: 4)
    let like = NowPlayingLikeButton(pointSize: 21)
    let more = NowPlayingTrackMenu.button(pointSize: 21)
    static let slotSize: CGFloat = 62
    static let spacing: CGFloat = 13

    override init(frame: CGRect) {
        super.init(frame: frame)
        fixedSize(slot, Self.slotSize)
        slotArtwork.isUserInteractionEnabled = false
        slotArtwork.cornerRadius = 12
        slotArtwork.shadowRadius = 10
        slotArtwork.shadowOpacity = 0.22
        slotArtwork.scalesWhenPaused = false
        slotArtwork.isHidden = true
        slot.addPinnedSubview(slotArtwork)
        slot.isAccessibilityElement = false
        let actions = UIStackView(arrangedSubviews: [like, more])
        actions.spacing = 0
        let row = UIStackView(arrangedSubviews: [slot, meta, actions])
        row.spacing = Self.spacing
        row.alignment = .center
        meta.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addPinnedSubview(row)
        heightAnchor.constraint(greaterThanOrEqualToConstant: Self.slotSize).isActive = true
        // As tall as its tallest item, no taller: the free space goes to
        // the cover / lyrics below.
        heightAnchor.constraint(equalToConstant: 0).nowPlayingPriority(.defaultLow + 1).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setExpanded(_ expanded: Bool) {
        meta.transform = expanded ? CGAffineTransform(translationX: -(Self.slotSize + Self.spacing), y: 0) : .identity
    }
}

// MARK: - Compact immersive / vinyl

/// `immersiveCompactLayout` and `vinylCompactLayout`: header, the big cover
/// (or the turntable) with three lyric lines, or the lyrics / queue in its
/// place, and the scrubber, transport and secondary controls.
final class NowPlayingImmersiveLayout: NowPlayingLayoutView {
    private let isVinyl: Bool
    private let header = NowPlayingCompactHeader()
    private let middle = UIView()
    private let expanded = UIView()
    private let artworkPlaceholder = UIView()
    private let miniLyrics = NowPlayingMiniLyricsView()
    private let queue = NowPlayingCompactQueueView()
    private let lyrics = NowPlayingLyricsView(kind: .immersive)
    private lazy var pager = NowPlayingLyricsPagerView(lyrics: lyrics, horizontalInset: 32)
    private let floatingArtwork = NowPlayingArtworkView()
    private let scrubber = NowPlayingScrubberView()
    private let transport = NowPlayingCompactTransportRow(minimal: false)
    private let secondary = NowPlayingSecondaryControlsRow()
    private var turntable: UIHostingController<AnyView>?
    private var artworkSize: NSLayoutConstraint!
    private var miniLyricsHeight: NSLayoutConstraint!
    private var image: UIImage?
    private var lastPageExpanded = true

    init(vinyl: Bool) {
        isVinyl = vinyl
        super.init(frame: .zero)
        let column = UIView()
        addPinnedSubview(column, insets: UIEdgeInsets(top: 0, left: 32, bottom: 0, right: 32))

        let controls = UIStackView(arrangedSubviews: [scrubber, transport, secondary])
        controls.axis = .vertical
        controls.spacing = 17
        controls.accessibilityIdentifier = "immersiveControls"
        for view in [header, middle, controls] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            column.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: column.topAnchor, constant: NowPlayingPresentationMetrics.immersiveHeaderTopInset),
            header.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            middle.topAnchor.constraint(equalTo: header.bottomAnchor, constant: isVinyl ? 10 : 14),
            middle.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            middle.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            controls.topAnchor.constraint(equalTo: middle.bottomAnchor, constant: 14),
            controls.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            controls.bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: -10),
        ])

        // The cover with its three lines (or the turntable).
        for view in [expanded, queue, pager] as [UIView] { middle.addPinnedSubview(view) }
        artworkPlaceholder.isUserInteractionEnabled = false
        artworkPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        miniLyrics.translatesAutoresizingMaskIntoConstraints = false
        expanded.addSubview(artworkPlaceholder)
        expanded.addSubview(miniLyrics)
        artworkSize = artworkPlaceholder.widthAnchor.constraint(equalToConstant: 250)
        miniLyricsHeight = miniLyrics.heightAnchor.constraint(equalToConstant: isVinyl ? 70 : 96)
        NSLayoutConstraint.activate([
            artworkSize,
            artworkPlaceholder.heightAnchor.constraint(equalTo: artworkPlaceholder.widthAnchor, multiplier: isVinyl ? 1.2584 : 1),
            artworkPlaceholder.centerXAnchor.constraint(equalTo: expanded.centerXAnchor),
            artworkPlaceholder.topAnchor.constraint(greaterThanOrEqualTo: expanded.topAnchor, constant: isVinyl ? 4 : 8),
            miniLyrics.topAnchor.constraint(equalTo: artworkPlaceholder.bottomAnchor, constant: isVinyl ? 12 : 18),
            miniLyrics.leadingAnchor.constraint(equalTo: expanded.leadingAnchor),
            miniLyrics.trailingAnchor.constraint(equalTo: expanded.trailingAnchor),
            miniLyricsHeight,
            miniLyrics.bottomAnchor.constraint(lessThanOrEqualTo: expanded.bottomAnchor),
        ])
        let spacerTop = UILayoutGuide(), spacerBottom = UILayoutGuide()
        expanded.addLayoutGuide(spacerTop)
        expanded.addLayoutGuide(spacerBottom)
        NSLayoutConstraint.activate([
            spacerTop.topAnchor.constraint(equalTo: expanded.topAnchor),
            spacerTop.bottomAnchor.constraint(equalTo: artworkPlaceholder.topAnchor),
            spacerBottom.topAnchor.constraint(equalTo: miniLyrics.bottomAnchor),
            spacerBottom.bottomAnchor.constraint(equalTo: expanded.bottomAnchor),
            // `Spacer(minLength: 8)` above, `Spacer(minLength: 0)` below.
            spacerTop.heightAnchor.constraint(equalTo: spacerBottom.heightAnchor).nowPlayingPriority(UILayoutPriority(500)),
        ])

        miniLyrics.addAction(UIAction { [weak self] _ in self?.host?.setPage(lyrics: true, queue: false) }, for: .touchUpInside)
        if isVinyl {
            installTurntable()
            lyrics.onTapBackground = { [weak self] in self?.host?.setPage(lyrics: false, queue: false) }
        } else {
            floatingArtwork.isUserInteractionEnabled = false
            addSubview(floatingArtwork)
        }
        header.slot.addAction(UIAction { [weak self] _ in self?.collapseToArtwork() }, for: .touchUpInside)

        secondary.lyrics.addAction(UIAction { [weak self] _ in self?.toggleLyrics() }, for: .touchUpInside)
        secondary.queue.addAction(UIAction { [weak self] _ in
            guard let host = self?.host else { return }
            host.setPage(lyrics: host.showsLyrics, queue: !host.showsQueue)
        }, for: .touchUpInside)
        secondary.volume.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.host?.toggleVolume(from: self.secondary.volume)
        }, for: .touchUpInside)
        secondary.soundEffects.onOpenEqualizer = { [weak self] in self?.host?.openSoundEffects() }

        player.$currentTrack
            .sinkOnMain { [weak self] track in self?.show(track) }
            .store(in: &bag)
        player.$isPlaying
            .sinkDistinctOnMain { [weak self] playing in
                self?.floatingArtwork.setPlaying(true, animated: false)
                self?.updateTurntable(playing: playing)
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var volumeButton: UIView? { secondary.volume }

    private func show(_ track: Track?) {
        header.meta.show(track)
        if isVinyl { updateTurntable(playing: player.isPlaying) }
    }

    // MARK: Page

    private var showsExpanded: Bool { !(host?.showsLyrics ?? false) && !(host?.showsQueue ?? false) }

    override func applyPage(animated: Bool) {
        guard let host else { return }
        let expandedShown = showsExpanded
        secondary.apply(showsLyrics: host.showsLyrics, showsQueue: host.showsQueue, showsVolume: host.showsVolume)
        pager.isShown = host.showsLyrics && !host.showsQueue
        let changes = {
            self.expanded.alpha = expandedShown ? 1 : 0
            self.queue.alpha = host.showsQueue ? 1 : 0
            self.pager.alpha = host.showsLyrics && !host.showsQueue ? 1 : 0
            if self.isVinyl {
                self.expanded.transform = expandedShown ? .identity : CGAffineTransform(scaleX: 0.95, y: 0.95)
                self.pager.transform = self.pager.alpha == 1 ? .identity : CGAffineTransform(scaleX: 1.05, y: 1.05)
                self.header.slotArtwork.alpha = expandedShown ? 0 : 1
            }
            self.header.setExpanded(expandedShown)
            self.lastPageExpanded = expandedShown
            self.layoutFloatingArtwork()
        }
        expanded.isUserInteractionEnabled = expandedShown
        queue.isUserInteractionEnabled = host.showsQueue
        pager.isUserInteractionEnabled = host.showsLyrics && !host.showsQueue
        expanded.accessibilityElementsHidden = !expandedShown
        queue.accessibilityElementsHidden = !host.showsQueue
        pager.accessibilityElementsHidden = !(host.showsLyrics && !host.showsQueue)
        if isVinyl {
            header.slotArtwork.isHidden = false
            animate(animated, duration: 0.25, changes)
        } else {
            animate(animated, duration: 0.42, timing: Self.immersiveCurve, changes)
        }
    }

    private func toggleLyrics() {
        guard let host else { return }
        if host.showsQueue {
            host.setPage(lyrics: true, queue: false)
        } else {
            host.setPage(lyrics: !host.showsLyrics, queue: false)
        }
    }

    /// Tapping the small cover while lyrics or the queue are up returns to
    /// the big cover — the Apple Music gesture requested in #50.
    private func collapseToArtwork() {
        guard let host, host.showsLyrics || host.showsQueue else { return }
        host.setPage(lyrics: false, queue: false)
    }

    // MARK: Artwork

    override func applyArtwork(_ image: UIImage?, colors: ArtworkColors, animated: Bool) {
        self.image = image
        floatingArtwork.setImage(image, animated: animated)
        header.slotArtwork.setImage(image, animated: animated)
        if isVinyl { updateTurntable(playing: player.isPlaying) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // `min(w − 112, h × 0.3, 250)`; the vinyl disc `min(w − 64, h × 0.42, 320)`.
        let width = bounds.width, height = bounds.height
        let dimension = isVinyl
            ? max(min(width - 64, height * 0.42, 320), 80)
            : max(min(width - 112, height * 0.3, 250), 60)
        if isVinyl {
            // The stage is the disc plus the tonearm overhang.
            let stage = dimension + 48
            if artworkSize.constant != stage { artworkSize.constant = stage }
        } else if artworkSize.constant != dimension {
            artworkSize.constant = dimension
        }
        super.layoutSubviews()
        layoutFloatingArtwork()
    }

    /// The cover floats above both of its places and moves between them
    /// (`immersiveArtworkSurface`): centred in the free space, or in the
    /// header's slot while lyrics / the queue are up.
    private func layoutFloatingArtwork() {
        guard !isVinyl else { return }
        // Nested frames land in their own layout passes; settle them first.
        middle.layoutIfNeeded()
        expanded.layoutIfNeeded()
        header.layoutIfNeeded()
        let expandedShown = lastPageExpanded
        let target: CGRect
        if expandedShown {
            target = artworkPlaceholder.convert(artworkPlaceholder.bounds, to: self)
        } else {
            target = header.slot.convert(header.slot.bounds, to: self)
        }
        guard target.width > 0 else { return }
        floatingArtwork.bounds = CGRect(origin: .zero, size: target.size)
        floatingArtwork.center = CGPoint(x: expandedShown ? bounds.midX : target.midX, y: target.midY)
        floatingArtwork.cornerRadius = expandedShown ? 18 : 12
        floatingArtwork.shadowRadius = expandedShown ? 36 : 10
        floatingArtwork.shadowOpacity = expandedShown ? 0.45 : 0.22
        floatingArtwork.layoutIfNeeded()
    }

    // MARK: Turntable (TRANSITIONAL: SwiftUI `VinylTurntableView`)

    private func installTurntable() {
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        host.view.backgroundColor = .clear
        if #available(iOS 16.0, *) { host.sizingOptions = [] }
        host.view.translatesAutoresizingMaskIntoConstraints = false
        artworkPlaceholder.isUserInteractionEnabled = true
        artworkPlaceholder.addPinnedSubview(host.view)
        host.view.accessibilityIdentifier = "vinylTurntable"
        turntable = host
    }

    private func updateTurntable(playing: Bool) {
        guard let turntable else { return }
        let size = max(artworkSize.constant - 48, 80)
        let view = VinylTurntableView(
            artworkImage: image, isPlaying: playing, trackId: player.currentTrack?.id, size: size,
            onTap: { [weak self] in self?.host?.setPage(lyrics: true, queue: false) },
            onNextTrack: { PlayerService.shared.next() },
            onPreviousTrack: { PlayerService.shared.previous() })
        turntable.rootView = AnyView(SwiftUIBridge.environment(view))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let turntable, turntable.parent == nil, let parent = owningViewController {
            parent.addChild(turntable)
            turntable.didMove(toParent: parent)
        }
    }
}

// MARK: - Compact classic

/// `classicCompactLayout`: cover, title and three lyric lines (or the lyrics
/// page in their place) over the scrubber and the classic controls row.
final class NowPlayingClassicCompactLayout: NowPlayingLayoutView {
    private let artwork = NowPlayingArtworkView()
    private let meta = NowPlayingTrackMetaView(titleFont: .systemFont(ofSize: 21, weight: .bold),
                                               linksFont: .systemFont(ofSize: 13.5), alignment: .center, spacing: 5,
                                               linksColor: UIColor.white.withAlphaComponent(0.65))
    private let miniLyrics = NowPlayingMiniLyricsView()
    private let lyrics = NowPlayingLyricsView(kind: .classic)
    private lazy var pager = NowPlayingLyricsPagerView(lyrics: lyrics, horizontalInset: 16)
    private let cover = UIView()
    private let scrubber = NowPlayingScrubberView()
    private let controls = NowPlayingClassicControlsRow(showsSoundEffects: false)
    private var artworkSize: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        let column = UIView()
        addPinnedSubview(column, insets: UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16))
        let middle = UIView()
        let bottom = UIView()
        for view in [middle, bottom] {
            view.translatesAutoresizingMaskIntoConstraints = false
            column.addSubview(view)
        }
        scrubber.translatesAutoresizingMaskIntoConstraints = false
        controls.translatesAutoresizingMaskIntoConstraints = false
        bottom.addSubview(scrubber)
        bottom.addSubview(controls)
        NSLayoutConstraint.activate([
            middle.topAnchor.constraint(equalTo: column.topAnchor, constant: 44 + 20),
            middle.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            middle.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            bottom.topAnchor.constraint(equalTo: middle.bottomAnchor, constant: 20),
            bottom.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: -24),
            scrubber.topAnchor.constraint(equalTo: bottom.topAnchor),
            scrubber.leadingAnchor.constraint(equalTo: bottom.leadingAnchor, constant: 24),
            scrubber.trailingAnchor.constraint(equalTo: bottom.trailingAnchor, constant: -24),
            controls.topAnchor.constraint(equalTo: scrubber.bottomAnchor, constant: 12),
            controls.leadingAnchor.constraint(equalTo: bottom.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: bottom.trailingAnchor),
            controls.bottomAnchor.constraint(equalTo: bottom.bottomAnchor),
        ])

        middle.addPinnedSubview(cover)
        middle.addPinnedSubview(pager)
        for view in [artwork, meta, miniLyrics] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cover.addSubview(view)
        }
        artworkSize = artwork.widthAnchor.constraint(equalToConstant: 300)
        NSLayoutConstraint.activate([
            artwork.topAnchor.constraint(equalTo: cover.topAnchor),
            artwork.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            artworkSize,
            artwork.heightAnchor.constraint(equalTo: artwork.widthAnchor),
            meta.topAnchor.constraint(equalTo: artwork.bottomAnchor, constant: 20),
            meta.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            meta.widthAnchor.constraint(lessThanOrEqualToConstant: 400),
            meta.widthAnchor.constraint(lessThanOrEqualTo: cover.widthAnchor),
            miniLyrics.topAnchor.constraint(equalTo: meta.bottomAnchor, constant: 20),
            miniLyrics.leadingAnchor.constraint(equalTo: cover.leadingAnchor),
            miniLyrics.trailingAnchor.constraint(equalTo: cover.trailingAnchor),
            miniLyrics.bottomAnchor.constraint(equalTo: cover.bottomAnchor),
        ])
        miniLyrics.addAction(UIAction { [weak self] _ in self?.host?.setPage(lyrics: true, queue: false) }, for: .touchUpInside)
        player.$currentTrack
            .sinkOnMain { [weak self] track in
                guard let self else { return }
                self.meta.show(track)
                self.artwork.setAlbum(of: track, opensAlbum: self.settings.openAlbumOnArtworkClick)
            }
            .store(in: &bag)
        player.$isPlaying.sinkDistinctOnMain { [weak self] playing in self?.artwork.setPlaying(playing, animated: true) }.store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        // `min(w − 64, h × 0.38, 300)` of the page.
        let dimension = max(min(bounds.width - 64, bounds.height * 0.38, 300), 80)
        if artworkSize.constant != dimension { artworkSize.constant = dimension }
        super.layoutSubviews()
    }

    override func applyPage(animated: Bool) {
        let lyricsShown = host?.showsLyrics ?? false
        pager.isShown = lyricsShown
        cover.isUserInteractionEnabled = !lyricsShown
        pager.isUserInteractionEnabled = lyricsShown
        cover.accessibilityElementsHidden = lyricsShown
        pager.accessibilityElementsHidden = !lyricsShown
        animate(animated) {
            self.cover.alpha = lyricsShown ? 0 : 1
            self.pager.alpha = lyricsShown ? 1 : 0
        }
    }

    override func applyArtwork(_ image: UIImage?, colors: ArtworkColors, animated: Bool) {
        artwork.setImage(image, animated: animated)
    }
}

// MARK: - Compact minimal

/// `minimalCompactLayout`: a big cover (tap for lyrics), the track row with
/// its actions, the scrubber and the minimal transport (queue sheet left,
/// playback order right).
final class NowPlayingMinimalLayout: NowPlayingLayoutView {
    private let topMeta = NowPlayingTrackMetaView(
        titleFont: UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17, weight: .bold)),
        linksFont: .preferredFont(forTextStyle: .footnote), alignment: .center, spacing: 4)
    private let artwork = NowPlayingArtworkView()
    private let lyrics = NowPlayingLyricsView(kind: .minimal)
    private lazy var pager = NowPlayingLyricsPagerView(lyrics: lyrics, horizontalInset: 32)
    private let middle = UIControl()
    private let infoRow = UIView()
    private let fullRow = UIStackView()
    private let actionsRow = UIStackView()
    private let rowMeta = NowPlayingTrackMetaView(
        titleFont: UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17, weight: .bold)),
        linksFont: .preferredFont(forTextStyle: .footnote), alignment: .leading, spacing: 4)
    private let scrubber = NowPlayingScrubberView()
    private let transport = NowPlayingCompactTransportRow(minimal: true)
    private let routeProxy = NowPlayingRoutePickerButton(diameter: 1, glyphSize: 1, tint: .clear, background: nil)
    private var artworkSize: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        let column = UIView()
        addPinnedSubview(column, insets: UIEdgeInsets(top: 0, left: 32, bottom: 32, right: 32))

        let top = UIView()
        top.translatesAutoresizingMaskIntoConstraints = false
        topMeta.translatesAutoresizingMaskIntoConstraints = false
        top.addSubview(topMeta)
        let controls = UIStackView(arrangedSubviews: [infoRow, scrubber, transport])
        controls.axis = .vertical
        controls.spacing = 22
        controls.setCustomSpacing(22 + 16, after: infoRow)
        controls.accessibilityIdentifier = "immersiveControls"
        for view in [top, middle, controls] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            column.addSubview(view)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: column.topAnchor),
            top.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            top.heightAnchor.constraint(equalToConstant: 90),
            topMeta.topAnchor.constraint(equalTo: top.topAnchor, constant: NowPlayingPresentationMetrics.immersiveHeaderTopInset),
            topMeta.leadingAnchor.constraint(equalTo: top.leadingAnchor, constant: 48),
            topMeta.trailingAnchor.constraint(equalTo: top.trailingAnchor, constant: -48),
            middle.topAnchor.constraint(equalTo: top.bottomAnchor),
            middle.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            middle.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            controls.topAnchor.constraint(equalTo: middle.bottomAnchor, constant: 20),
            controls.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            controls.bottomAnchor.constraint(equalTo: column.bottomAnchor),
            infoRow.heightAnchor.constraint(equalToConstant: 44),
        ])
        scrubber.transform = .identity

        // Middle: the cover top-aligned, the lyrics in its place.
        artwork.translatesAutoresizingMaskIntoConstraints = false
        middle.addSubview(artwork)
        middle.addPinnedSubview(pager)
        artworkSize = artwork.widthAnchor.constraint(equalToConstant: 300)
        NSLayoutConstraint.activate([
            artwork.topAnchor.constraint(equalTo: middle.topAnchor),
            artwork.centerXAnchor.constraint(equalTo: middle.centerXAnchor),
            artworkSize,
            artwork.heightAnchor.constraint(equalTo: artwork.widthAnchor),
        ])
        artwork.onTap = { [weak self] in self?.toggleLyrics() }
        artwork.isAccessibilityElement = true
        artwork.accessibilityLabel = String(localized: "显示歌词")
        artwork.accessibilityTraits = .button
        middle.addAction(UIAction { [weak self] _ in self?.toggleLyrics() }, for: .touchUpInside)
        lyrics.onClose = { [weak self] in self?.host?.setPage(lyrics: false, queue: false) }

        // Track row: metadata + heart + effects + more, or the actions alone.
        let effects = NowPlayingSoundEffectsButton(diameter: 44, glyphSize: 18, showsBackground: false)
        let effects2 = NowPlayingSoundEffectsButton(diameter: 44, glyphSize: 18, showsBackground: false)
        for button in [effects, effects2] { button.onOpenEqualizer = { [weak self] in self?.host?.openSoundEffects() } }
        let onAirPlay: () -> Void = { [weak self] in self?.routeProxy.presentRoutes() }
        fullRow.addArrangedSubview(rowMeta)
        fullRow.addArrangedSubview(NowPlayingLikeButton(pointSize: 22))
        fullRow.addArrangedSubview(effects)
        fullRow.addArrangedSubview(NowPlayingTrackMenu.button(pointSize: 22, onAirPlay: onAirPlay))
        fullRow.spacing = 8
        fullRow.alignment = .center
        rowMeta.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actionsRow.addArrangedSubview(NowPlayingLikeButton(pointSize: 22))
        actionsRow.addArrangedSubview(spacer)
        actionsRow.addArrangedSubview(effects2)
        actionsRow.addArrangedSubview(NowPlayingTrackMenu.button(pointSize: 22, onAirPlay: onAirPlay))
        actionsRow.alignment = .center
        infoRow.addPinnedSubview(fullRow)
        infoRow.addPinnedSubview(actionsRow)
        routeProxy.alpha = 0.01
        routeProxy.isUserInteractionEnabled = false
        routeProxy.isAccessibilityElement = false
        infoRow.addSubview(routeProxy)

        transport.onQueue = { [weak self] in
            guard let self else { return }
            self.host?.presentQueueSheet(from: self.transport)
        }

        player.$currentTrack
            .sinkOnMain { [weak self] track in
                self?.topMeta.show(track)
                self?.rowMeta.show(track)
            }
            .store(in: &bag)
        player.$isPlaying.sinkDistinctOnMain { [weak self] playing in self?.artwork.setPlaying(playing, animated: true) }.store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        // `min(contentWidth, h × 0.52, 378)`.
        let dimension = max(min(bounds.width - 64, bounds.height * 0.52, 378), 80)
        if artworkSize.constant != dimension { artworkSize.constant = dimension }
        super.layoutSubviews()
    }

    private func toggleLyrics() {
        guard let host else { return }
        guard host.showsLyrics || player.lyrics?.isEmpty == false else { return }
        host.setPage(lyrics: !host.showsLyrics, queue: false)
    }

    override func applyPage(animated: Bool) {
        let lyricsShown = host?.showsLyrics ?? false
        pager.isShown = lyricsShown
        artwork.isUserInteractionEnabled = !lyricsShown
        middle.isUserInteractionEnabled = true
        pager.isUserInteractionEnabled = lyricsShown
        artwork.accessibilityElementsHidden = lyricsShown
        pager.accessibilityElementsHidden = !lyricsShown
        topMeta.accessibilityElementsHidden = !lyricsShown
        fullRow.isUserInteractionEnabled = !lyricsShown
        actionsRow.isUserInteractionEnabled = lyricsShown
        fullRow.accessibilityElementsHidden = lyricsShown
        actionsRow.accessibilityElementsHidden = !lyricsShown
        animate(animated, duration: 0.22) {
            self.artwork.alpha = lyricsShown ? 0 : 1
            self.pager.alpha = lyricsShown ? 1 : 0
            self.topMeta.alpha = lyricsShown ? 1 : 0
            self.fullRow.alpha = lyricsShown ? 0 : 1
            self.actionsRow.alpha = lyricsShown ? 1 : 0
        }
    }

    override func applyArtwork(_ image: UIImage?, colors: ArtworkColors, animated: Bool) {
        artwork.setImage(image, animated: animated)
    }
}

// MARK: - Regular (iPad / landscape) classic

/// `regularLayout`: cover (or turntable), title and transport on the left,
/// lyrics or comments on the right, in a centred band (#62).
final class NowPlayingRegularLayout: NowPlayingLayoutView {
    private let band = UIView()
    private let left = UIView()
    private let right = UIView()
    private let artwork = NowPlayingArtworkView()
    private var turntable: UIHostingController<AnyView>?
    private let meta = NowPlayingTrackMetaView(titleFont: .systemFont(ofSize: 21, weight: .bold),
                                               linksFont: .systemFont(ofSize: 13.5), alignment: .center, spacing: 5,
                                               linksColor: UIColor.white.withAlphaComponent(0.65))
    private let scrubber = NowPlayingScrubberView()
    private let controls = NowPlayingClassicControlsRow(showsSoundEffects: true)
    private let lyrics = NowPlayingLyricsView(kind: .classic)
    private let noLyrics = UILabel()
    private let columnSwitch = NowPlayingColumnSwitch()
    private var comments: NowPlayingCommentsHost?
    private var artworkSize: NSLayoutConstraint!
    private var bandWidth: NSLayoutConstraint!
    private var leftTrailing: NSLayoutConstraint!
    private var rightWidth: NSLayoutConstraint!
    private var leftFullWidth: NSLayoutConstraint!
    private var verticalPadding: [NSLayoutConstraint] = []
    private var image: UIImage?
    private var showsComments = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        band.translatesAutoresizingMaskIntoConstraints = false
        addSubview(band)
        for view in [left, right] {
            view.translatesAutoresizingMaskIntoConstraints = false
            band.addSubview(view)
        }
        let top = band.topAnchor.constraint(equalTo: topAnchor, constant: 40)
        let bottom = band.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -40)
        verticalPadding = [top, bottom]
        bandWidth = band.widthAnchor.constraint(equalToConstant: 1040)
        bandWidth.priority = .defaultHigh
        leftTrailing = left.trailingAnchor.constraint(equalTo: right.leadingAnchor, constant: -30)
        rightWidth = right.widthAnchor.constraint(equalTo: left.widthAnchor, constant: 30)
        leftFullWidth = left.trailingAnchor.constraint(equalTo: band.trailingAnchor)
        NSLayoutConstraint.activate([
            top, bottom, bandWidth,
            band.centerXAnchor.constraint(equalTo: centerXAnchor),
            band.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 48),
            left.topAnchor.constraint(equalTo: band.topAnchor),
            left.bottomAnchor.constraint(equalTo: band.bottomAnchor),
            left.leadingAnchor.constraint(equalTo: band.leadingAnchor),
            leftTrailing,
            right.topAnchor.constraint(equalTo: band.topAnchor),
            right.bottomAnchor.constraint(equalTo: band.bottomAnchor),
            right.trailingAnchor.constraint(equalTo: band.trailingAnchor),
            rightWidth,
        ])

        // Left column, centred vertically.
        let transport = UIStackView(arrangedSubviews: [scrubber, controls])
        transport.axis = .vertical
        transport.spacing = 14
        transport.alignment = .center
        let stack = UIStackView(arrangedSubviews: [artwork, meta, transport])
        stack.axis = .vertical
        stack.spacing = 26
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        left.addSubview(stack)
        artworkSize = artwork.widthAnchor.constraint(equalToConstant: 300)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: left.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: left.trailingAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: left.topAnchor),
            artworkSize,
            artwork.heightAnchor.constraint(equalTo: artwork.widthAnchor),
            meta.widthAnchor.constraint(lessThanOrEqualToConstant: 400),
            meta.widthAnchor.constraint(lessThanOrEqualTo: left.widthAnchor),
            scrubber.widthAnchor.constraint(equalTo: transport.widthAnchor).nowPlayingPriority(.defaultHigh),
            scrubber.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            transport.widthAnchor.constraint(equalTo: left.widthAnchor),
            controls.widthAnchor.constraint(equalTo: transport.widthAnchor),
        ])

        // Right column: lyrics / comments, with 歌词 | 评论 above.
        right.addPinnedSubview(lyrics)
        noLyrics.text = String(localized: "暂无歌词")
        noLyrics.font = .systemFont(ofSize: 15)
        noLyrics.textColor = UIColor.white.withAlphaComponent(0.5)
        noLyrics.textAlignment = .center
        right.addPinnedSubview(noLyrics)
        columnSwitch.translatesAutoresizingMaskIntoConstraints = false
        right.addSubview(columnSwitch)
        NSLayoutConstraint.activate([
            columnSwitch.topAnchor.constraint(equalTo: right.topAnchor),
            columnSwitch.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 24),
        ])
        columnSwitch.onChange = { [weak self] comments in self?.setShowsComments(comments, animated: true) }

        if settings.nowPlayingMode == .vinyl { installTurntable(in: stack) }
        controls.soundEffects.onOpenEqualizer = { [weak self] in self?.host?.openSoundEffects() }

        player.$currentTrack
            .sinkOnMain { [weak self] track in DispatchQueue.main.async { self?.show(track) } }
            .store(in: &bag)
        player.$lyrics
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.updateColumns() } }
            .store(in: &bag)
        player.$isPlaying.sinkDistinctOnMain { [weak self] playing in
            self?.artwork.setPlaying(playing, animated: true)
            self?.updateTurntable(playing: playing)
        }.store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ track: Track?) {
        meta.show(track)
        artwork.setAlbum(of: track, opensAlbum: settings.openAlbumOnArtworkClick)
        if comments?.track.id != track?.id {
            comments?.removeFromSuperview()
            comments = nil
        }
        updateColumns()
        updateTurntable(playing: player.isPlaying)
    }

    private var commentsTrack: Track? {
        guard let track = player.currentTrack, SongCommentsMenuButton.isAvailable(for: track) else { return nil }
        return track
    }

    private var hasLyricsColumn: Bool {
        if let lyrics = player.lyrics { return !lyrics.isEmpty }
        return true // still loading — keep the layout stable
    }

    private var hasRightColumn: Bool { hasLyricsColumn || commentsTrack != nil }

    private func updateColumns() {
        let hasRight = hasRightColumn
        right.isHidden = !hasRight
        if hasRight {
            leftFullWidth.isActive = false
            rightWidth.isActive = true
            leftTrailing.isActive = true
        } else {
            rightWidth.isActive = false
            leftTrailing.isActive = false
            leftFullWidth.isActive = true
        }
        leftTrailing.constant = hasLyricsColumn ? -30 : 0
        bandWidth.constant = hasRight ? 1040 : 560
        columnSwitch.isHidden = commentsTrack == nil
        if commentsTrack == nil, showsComments { setShowsComments(false, animated: false) }
        applyRightColumn(animated: false)
        setNeedsLayout()
    }

    private func setShowsComments(_ show: Bool, animated: Bool) {
        showsComments = show
        columnSwitch.selection = show
        if show, comments == nil, let track = commentsTrack {
            let host = NowPlayingCommentsHost(track: track)
            host.accessibilityIdentifier = "regularNowPlayingComments"
            host.translatesAutoresizingMaskIntoConstraints = false
            right.insertSubview(host, belowSubview: columnSwitch)
            NSLayoutConstraint.activate([
                host.topAnchor.constraint(equalTo: right.topAnchor, constant: 52),
                host.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 8),
                host.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -8),
                host.bottomAnchor.constraint(equalTo: right.bottomAnchor),
            ])
            comments = host
        }
        comments?.isActive = show
        applyRightColumn(animated: animated)
    }

    private func applyRightColumn(animated: Bool) {
        let showComments = showsComments && comments != nil
        let showLyrics = !showComments && hasLyricsColumn
        animate(animated, duration: 0.2) {
            self.comments?.alpha = showComments ? 1 : 0
            self.lyrics.alpha = showLyrics ? 1 : 0
            self.noLyrics.alpha = !showComments && !showLyrics ? 1 : 0
        }
        lyrics.isUserInteractionEnabled = showLyrics
        comments?.isUserInteractionEnabled = showComments
    }

    override func layoutSubviews() {
        let height = bounds.height
        let padding: CGFloat = height < 500 ? 24 : 40
        verticalPadding[0].constant = padding
        verticalPadding[1].constant = -padding
        // Everything below the cover needs ~300pt; shrink it on short
        // displays (iPhone landscape) instead of clipping.
        let dimension = max(120, min(340, bounds.width * 0.32, height - padding * 2 - 300 + 80))
        let size = settings.nowPlayingMode == .vinyl ? dimension + 48 : dimension
        if artworkSize.constant != size { artworkSize.constant = size }
        super.layoutSubviews()
    }

    override func applyArtwork(_ image: UIImage?, colors: ArtworkColors, animated: Bool) {
        self.image = image
        artwork.setImage(image, animated: animated)
        updateTurntable(playing: player.isPlaying)
    }

    // MARK: Turntable (TRANSITIONAL: SwiftUI `VinylTurntableView`)

    private func installTurntable(in stack: UIStackView) {
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        host.view.backgroundColor = .clear
        if #available(iOS 16.0, *) { host.sizingOptions = [] }
        artwork.isHidden = true
        host.view.translatesAutoresizingMaskIntoConstraints = false
        stack.insertArrangedSubview(host.view, at: 0)
        NSLayoutConstraint.activate([
            host.view.widthAnchor.constraint(equalTo: artwork.widthAnchor),
            host.view.heightAnchor.constraint(equalTo: artwork.widthAnchor, multiplier: 1.2584),
        ])
        turntable = host
    }

    private func updateTurntable(playing: Bool) {
        guard let turntable else { return }
        let size = max(artworkSize.constant - 48, 80)
        let view = VinylTurntableView(
            artworkImage: image, isPlaying: playing, trackId: player.currentTrack?.id, size: size,
            onTap: { PlayerService.shared.togglePlayPause() },
            onNextTrack: { PlayerService.shared.next() },
            onPreviousTrack: { PlayerService.shared.previous() })
        turntable.rootView = AnyView(SwiftUIBridge.environment(view))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let turntable, turntable.parent == nil, let parent = owningViewController {
            parent.addChild(turntable)
            turntable.didMove(toParent: parent)
        }
    }
}

/// 歌词 | 评论 above the regular page's right column (`RegularColumnSwitch`).
final class NowPlayingColumnSwitch: UIView {
    var onChange: ((Bool) -> Void)?
    /// True for comments.
    var selection = false { didSet { apply() } }
    private let lyricsButton = UIButton(type: .custom)
    private let commentsButton = UIButton(type: .custom)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.white.withAlphaComponent(0.1)
        let stack = UIStackView(arrangedSubviews: [lyricsButton, commentsButton])
        stack.spacing = 2
        addPinnedSubview(stack, insets: UIEdgeInsets(top: 3, left: 3, bottom: 3, right: 3))
        for (button, title) in [(lyricsButton, String(localized: "歌词")), (commentsButton, String(localized: "评论"))] {
            var config = UIButton.Configuration.plain()
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
            config.attributedTitle = AttributedString(title, attributes: .init([.font: UIFont.systemFont(ofSize: 13, weight: .semibold)]))
            config.background.cornerRadius = 14
            button.configuration = config
        }
        lyricsButton.addAction(UIAction { [weak self] _ in self?.select(false) }, for: .touchUpInside)
        commentsButton.addAction(UIAction { [weak self] _ in self?.select(true) }, for: .touchUpInside)
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    private func select(_ comments: Bool) {
        guard comments != selection else { return }
        selection = comments
        onChange?(comments)
    }

    private func apply() {
        for (button, selected) in [(lyricsButton, !selection), (commentsButton, selection)] {
            button.configuration?.baseForegroundColor = UIColor.white.withAlphaComponent(selected ? 0.95 : 0.55)
            button.configuration?.background.backgroundColor = selected ? UIColor.white.withAlphaComponent(0.18) : .clear
            button.configuration?.background.cornerRadius = 14
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
    }
}

// MARK: - Landscape karaoke

/// `landscapeImmersiveLayout`: the sung line owns the middle, the track sits
/// bottom-left and the transport bottom-right; the utility buttons top-right.
final class NowPlayingKaraokeLayout: NowPlayingLayoutView {
    private let lyrics = NowPlayingLyricsView(kind: .karaoke)
    private let queue = NowPlayingCompactQueueView()
    private let middle = UIView()
    private let queueButton = NowPlayingCircleButton(symbol: "list.bullet", pointSize: 15)
    private let effects = NowPlayingSoundEffectsButton()
    private let route = NowPlayingRoutePickerButton(diameter: 40, glyphSize: 16)
    private let artwork = NowPlayingArtworkView()
    private let meta = NowPlayingTrackMetaView(titleFont: .systemFont(ofSize: 17, weight: .bold),
                                               linksFont: .systemFont(ofSize: 12), alignment: .leading, spacing: 3)
    private let transport = NowPlayingLandscapeTransportRow()
    private var bottomPadding: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        let utility = UIStackView(arrangedSubviews: [effects, queueButton, route])
        utility.spacing = 10
        utility.alignment = .center
        artwork.cornerRadius = 12
        artwork.shadowRadius = 10
        artwork.scalesWhenPaused = false
        artwork.isUserInteractionEnabled = false
        let metadata = UIStackView(arrangedSubviews: [artwork, meta])
        metadata.spacing = 12
        metadata.alignment = .center
        for view in [utility, middle, metadata, transport] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        middle.addPinnedSubview(lyrics)
        middle.addPinnedSubview(queue)
        queue.alpha = 0
        bottomPadding = metadata.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        let middleWidth = middle.widthAnchor.constraint(equalTo: widthAnchor)
        middleWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            utility.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            utility.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            middle.topAnchor.constraint(equalTo: utility.bottomAnchor),
            middle.centerXAnchor.constraint(equalTo: centerXAnchor),
            middle.widthAnchor.constraint(lessThanOrEqualToConstant: 1000),
            middleWidth,
            metadata.topAnchor.constraint(equalTo: middle.bottomAnchor),
            metadata.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            metadata.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            bottomPadding,
            artwork.widthAnchor.constraint(equalToConstant: 52),
            artwork.heightAnchor.constraint(equalToConstant: 52),
            transport.centerYAnchor.constraint(equalTo: metadata.centerYAnchor),
            transport.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            transport.leadingAnchor.constraint(greaterThanOrEqualTo: metadata.trailingAnchor, constant: 12),
        ])
        queueButton.addAction(UIAction { [weak self] _ in
            guard let host = self?.host else { return }
            host.setPage(lyrics: host.showsLyrics, queue: !host.showsQueue)
        }, for: .touchUpInside)
        effects.onOpenEqualizer = { [weak self] in self?.host?.openSoundEffects() }
        queueButton.accessibilityIdentifier = "nowPlayingQueueButton"
        player.$currentTrack
            .sinkOnMain { [weak self] track in self?.meta.show(track) }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        bottomPadding.constant = -max(16, bounds.height * 0.03)
        super.layoutSubviews()
    }

    override func applyPage(animated: Bool) {
        let queueShown = host?.showsQueue ?? false
        queueButton.isActive = queueShown
        queueButton.accessibilityLabel = queueShown ? String(localized: "关闭播放队列") : String(localized: "显示播放队列")
        lyrics.isUserInteractionEnabled = !queueShown
        queue.isUserInteractionEnabled = queueShown
        lyrics.accessibilityElementsHidden = queueShown
        queue.accessibilityElementsHidden = !queueShown
        animate(animated, duration: 0.2) {
            self.lyrics.alpha = queueShown ? 0 : 1
            self.queue.alpha = queueShown ? 1 : 0
        }
    }

    override func applyArtwork(_ image: UIImage?, colors: ArtworkColors, animated: Bool) {
        artwork.setImage(image, animated: animated)
    }
}

extension NSLayoutConstraint {
    func nowPlayingPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
#endif
