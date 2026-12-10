#if os(iOS)
import Combine
import UIKit

/// The iPhone mini player: the iOS 26 tab bar's bottom accessory, or the
/// floating capsule above the custom tab bar before iOS 26. Tapping (or
/// swiping up on) the track opens Now Playing.
///
/// In the accessory presentations the system owns the Liquid Glass surface,
/// so the view draws no background of its own (a second material would read
/// as a nested card).
final class IOSMiniPlayerView: UIView {
    enum Presentation {
        case bottomAccessory
        case inlineAccessory
        case legacyOverlay

        var isInline: Bool { self == .inlineAccessory }
    }

    var presentation: Presentation {
        didSet { if presentation != oldValue { applyPresentation() } }
    }

    private let player = PlayerService.shared
    private var bag = CancellableBag()

    private var surface: GlassSurfaceView?
    private let row = UIStackView()
    private let summary = SummaryControl()
    private let previousButton = IconButton(symbol: "backward.fill", pointSize: 14, weight: .semibold, tint: .secondaryLabel)
    private let playButton = IconButton(symbol: "play.fill", pointSize: 15, weight: .bold, tint: .label)
    private let nextButton = IconButton(symbol: "forward.fill", pointSize: 14, weight: .semibold, tint: .secondaryLabel)

    init(presentation: Presentation) {
        self.presentation = presentation
        super.init(frame: .zero)

        if presentation == .legacyOverlay {
            let surface = GlassSurfaceView(shape: .capsule, material: .blur(.systemMaterial))
            surface.strokeColor = UIColor.label.withAlphaComponent(0.08)
            surface.shadow = .init(color: UIColor.black.withAlphaComponent(0.12), radius: 10, offset: CGSize(width: 0, height: 4))
            addPinnedSubview(surface)
            self.surface = surface
        }

        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 4
        row.addArrangedSubview(summary)
        row.addArrangedSubview(previousButton)
        row.addArrangedSubview(playButton)
        row.addArrangedSubview(nextButton)
        (surface?.contentView ?? self).addPinnedSubview(row, insets: UIEdgeInsets(top: 4, left: 12, bottom: 4, right: 6))

        summary.addTarget(self, action: #selector(expand), for: .touchUpInside)
        summary.accessibilityHint = String(localized: "打开正在播放")
        summary.accessibilityIdentifier = "mini-player-now-playing"
        previousButton.accessibilityLabel = String(localized: "上一首")
        nextButton.accessibilityLabel = String(localized: "下一首")
        previousButton.addAction(UIAction { [weak self] _ in self?.player.previous() }, for: .touchUpInside)
        playButton.addAction(UIAction { [weak self] _ in self?.player.togglePlayPause() }, for: .touchUpInside)
        nextButton.addAction(UIAction { [weak self] _ in self?.player.next() }, for: .touchUpInside)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.cancelsTouchesInView = false
        addGestureRecognizer(pan)

        applyPresentation()
        observePlayer()

        if #available(iOS 26.0, *) {
            registerForTraitChanges([UITraitTabAccessoryEnvironment.self]) { (view: IOSMiniPlayerView, _) in
                view.updateAccessoryEnvironment()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Placement

    /// The system reports no environment while it reparents the accessory
    /// (between the expanded and inline containers, and after the page hands
    /// it back). Keep the last reported placement through that window.
    private var lastKnownPlacementIsInline: Bool?

    @available(iOS 26.0, *)
    private func updateAccessoryEnvironment() {
        guard presentation != .legacyOverlay else { return }
        let placementIsInline: Bool?
        switch traitCollection.tabAccessoryEnvironment {
        case .inline: placementIsInline = true
        case .regular: placementIsInline = false
        default: placementIsInline = nil
        }
        if let placementIsInline { lastKnownPlacementIsInline = placementIsInline }
        let inline = NowPlayingPresentationMetrics.shouldUseInlineMiniPlayerLayout(
            placementIsInline: placementIsInline,
            lastKnownPlacementIsInline: lastKnownPlacementIsInline
        )
        presentation = inline ? .inlineAccessory : .bottomAccessory
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if #available(iOS 26.0, *), window != nil { updateAccessoryEnvironment() }
    }

    private func applyPresentation() {
        let inline = presentation.isInline
        previousButton.isHidden = inline
        nextButton.isHidden = inline
        summary.apply(inline: inline)
    }

    // MARK: Player

    private func observePlayer() {
        player.$currentTrack
            .sinkDistinctOnMain { [weak self] track in self?.show(track) }
            .store(in: &bag)
        player.$isPlaying
            .sinkDistinctOnMain { [weak self] playing in
                guard let self else { return }
                playButton.setSymbol(playing ? "pause.fill" : "play.fill")
                playButton.accessibilityLabel = playing ? String(localized: "暂停") : String(localized: "播放")
            }
            .store(in: &bag)
        player.$isFMMode
            .sinkDistinctOnMain { [weak self] fm in self?.previousButton.isEnabled = !fm }
            .store(in: &bag)
    }

    private func show(_ track: Track?) {
        summary.show(track)
        let title = track?.name ?? String(localized: "正在播放")
        if let artist = track?.playerSubtitle, !artist.isEmpty {
            summary.accessibilityLabel = "\(title)，\(artist)"
        } else {
            summary.accessibilityLabel = title
        }
    }

    // MARK: Expanding

    @objc private func expand() {
        player.showNowPlaying = true
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended else { return }
        let translation = pan.translation(in: self).y
        let velocity = pan.velocity(in: self).y
        if NowPlayingPresentationMetrics.shouldExpandFromMiniPlayer(
            translation: translation,
            predictedTranslation: translation + NowPlayingGestureMath.projection(velocity: velocity)
        ) {
            expand()
        }
    }
}

/// Artwork plus title/artist, one tappable control.
private final class SummaryControl: UIControl {
    private let artwork = ArtworkImageView()
    private let artworkShadow = UIView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let labels = UIStackView()
    private var artworkSize: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        artwork.shape = .rounded(Theme.Radius.small)
        artwork.placeholderSymbolPointSize = 12
        artworkShadow.layer.shadowColor = UIColor.black.cgColor
        artworkShadow.layer.shadowOpacity = 0.15
        artworkShadow.layer.shadowRadius = 2
        artworkShadow.layer.shadowOffset = CGSize(width: 0, height: 1)
        artworkShadow.isUserInteractionEnabled = false
        artwork.isUserInteractionEnabled = false
        artworkShadow.addPinnedSubview(artwork)

        titleLabel.textColor = .label
        artistLabel.textColor = .secondaryLabel
        for label in [titleLabel, artistLabel] {
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        labels.axis = .vertical
        labels.alignment = .leading
        labels.isUserInteractionEnabled = false
        labels.addArrangedSubview(titleLabel)
        labels.addArrangedSubview(artistLabel)

        artworkShadow.translatesAutoresizingMaskIntoConstraints = false
        labels.translatesAutoresizingMaskIntoConstraints = false
        addSubview(artworkShadow)
        addSubview(labels)
        artworkSize = artworkShadow.widthAnchor.constraint(equalToConstant: 32)
        NSLayoutConstraint.activate([
            artworkSize,
            artworkShadow.heightAnchor.constraint(equalTo: artworkShadow.widthAnchor),
            artworkShadow.leadingAnchor.constraint(equalTo: leadingAnchor),
            artworkShadow.topAnchor.constraint(equalTo: topAnchor),
            artworkShadow.bottomAnchor.constraint(equalTo: bottomAnchor),
            labels.leadingAnchor.constraint(equalTo: artworkShadow.trailingAnchor, constant: 8),
            labels.trailingAnchor.constraint(equalTo: trailingAnchor),
            labels.topAnchor.constraint(equalTo: topAnchor),
            labels.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(inline: Bool) {
        artworkSize.constant = inline ? 28 : 32
        titleLabel.font = .systemFont(ofSize: inline ? 10 : 13, weight: .semibold)
        artistLabel.font = .systemFont(ofSize: inline ? 8 : 10)
        labels.spacing = inline ? 2 : 3
    }

    func show(_ track: Track?) {
        titleLabel.text = track?.name ?? ""
        artistLabel.text = track?.playerSubtitle ?? ""
        artwork.setURL(track?.album.picUrl?.resizedImageURL(128))
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }
}

/// Shared math for the Now Playing drag gestures.
enum NowPlayingGestureMath {
    /// Where a fling would come to rest (UIScrollView's normal deceleration),
    /// the UIKit equivalent of SwiftUI's `predictedEndTranslation`.
    static func projection(velocity: CGFloat, decelerationRate: CGFloat = UIScrollView.DecelerationRate.normal.rawValue) -> CGFloat {
        (velocity / 1000) * decelerationRate / (1 - decelerationRate)
    }
}
#endif
