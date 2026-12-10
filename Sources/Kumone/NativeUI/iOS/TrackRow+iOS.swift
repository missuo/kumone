#if os(iOS)
// `TrackRowCell` — one song row of `TrackListController` (iOS), the native
// `TrackRow`. Phone (compact) rows: 48pt artwork (Dynamic Type scaled) with
// the now-playing bars over its corner instead of a number column, callout
// title, footnote artists, the like heart only when liked. Regular (iPad)
// rows keep the desktop columns: number, 42pt artwork, alias, album.
// Manual frame layout so reuse stays cheap with thousands of rows.
import Combine
import UIKit

/// What a row shows; the list computes it, the row only draws it.
struct TrackRowContent {
    let track: Track
    let index: Int
    let playability: TrackPlayability
    let trailingText: String?
    /// Shown instead of the artists (`.episode`: date and plays).
    var detailText: String? = nil
    let isCurrent: Bool
    let isAnimating: Bool
    let isLiked: Bool
    /// Selection mode: selected or not; nil outside it.
    let selection: Bool?
    let isCompact: Bool
}

final class TrackRowCell: UICollectionViewCell {
    private(set) var trackID: Int?
    private var content: TrackRowContent?
    private var style: TrackRowStyle = .full

    private let fill = UIView()
    private let container = UIView()
    private let checkView = UIImageView()
    private let indexLabel = UILabel()
    private let bars = SpectrumBarsView()
    private let artwork = ArtworkImageView()
    private let artworkBadge = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let badgeBars = SpectrumBarsView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let vipBadge = VIPBadgeView()
    private let artistsLabel = UILabel()
    private let albumLabel = UILabel()
    private let reasonLabel = PaddedReasonLabel()
    private let trailingLabel = UILabel()
    let downloadControl = TrackDownloadControl()
    private let heartView = UIImageView()
    private let durationLabel = UILabel()
    private var downloadState: TrackDownloadState?
    private var downloadObservation: AnyCancellable?
    /// `VIPBadgeView` is Auto Layout-based (no intrinsic size): measure once.
    private lazy var vipSize = vipBadge.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)

    override init(frame: CGRect) {
        super.init(frame: frame)
        fill.layer.cornerRadius = Theme.Radius.standard
        fill.layer.cornerCurve = .continuous
        fill.isUserInteractionEnabled = false
        contentView.addSubview(fill)
        contentView.addSubview(container)
        indexLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        indexLabel.textColor = .tertiaryLabel
        indexLabel.textAlignment = .center
        artwork.animatesReveal = false
        artworkBadge.layer.cornerRadius = 7
        artworkBadge.layer.cornerCurve = .continuous
        artworkBadge.clipsToBounds = true
        artworkBadge.contentView.addSubview(badgeBars)
        artwork.addSubview(artworkBadge)
        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = .tertiaryLabel
        artistsLabel.textColor = .secondaryLabel
        albumLabel.font = .systemFont(ofSize: 12)
        albumLabel.textColor = .secondaryLabel
        trailingLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        trailingLabel.textColor = .tertiaryLabel
        durationLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        durationLabel.textColor = .tertiaryLabel
        durationLabel.textAlignment = .right
        heartView.contentMode = .center
        checkView.contentMode = .center
        [checkView, indexLabel, bars, artwork, titleLabel, subtitleLabel, vipBadge, artistsLabel, albumLabel,
         reasonLabel, trailingLabel, downloadControl, heartView, durationLabel].forEach { container.addSubview($0) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { updateFill() }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        bars.animating = false
        badgeBars.animating = false
    }

    // MARK: Content

    func configure(_ content: TrackRowContent, style: TrackRowStyle) {
        let track = content.track
        let rebinding = trackID != track.id || self.style != style
        self.content = content
        self.style = style
        trackID = track.id

        indexLabel.text = String(content.index)
        titleLabel.font = content.isCompact
            ? UIFontMetrics(forTextStyle: .callout).scaledFont(for: .systemFont(ofSize: 16, weight: .medium))
            : .systemFont(ofSize: 13, weight: .medium)
        titleLabel.adjustsFontForContentSizeCategory = content.isCompact
        artistsLabel.font = content.isCompact ? .preferredFont(forTextStyle: .footnote) : .systemFont(ofSize: 11.5)
        artistsLabel.adjustsFontForContentSizeCategory = content.isCompact
        titleLabel.text = track.name
        titleLabel.textColor = content.isCurrent ? NativeTheme.accent : .label
        subtitleLabel.text = track.subtitle.map { "(\($0))" }
        subtitleLabel.isHidden = track.subtitle == nil || content.isCompact
        vipBadge.isHidden = track.fee != 1
        artistsLabel.text = artistLine(content, style: style)
        albumLabel.text = track.album.name
        albumLabel.isHidden = style != .full || content.isCompact
        durationLabel.text = Formatters.duration(track.duration)
        artwork.isHidden = style == .albumTrack
        if rebinding {
            artwork.setURL(track.album.picUrl?.resizedImageURL(content.isCompact ? 160 : 96))
            downloadControl.track = track
            bindDownloadState(track.id)
        }
        reasonLabel.text = content.playability.reason
        trailingLabel.text = content.trailingText
        trailingLabel.isHidden = content.trailingText == nil
        setLiked(content.isLiked)
        setIndicatorAnimating(content.isAnimating)

        if let selected = content.selection {
            checkView.isHidden = false
            checkView.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 20))
            checkView.tintColor = selected ? NativeTheme.accent : .secondaryLabel
            accessibilityValue = selected ? String(localized: "已选择") : String(localized: "未选择")
            accessibilityIdentifier = "select-download-\(track.id)"
            accessibilityTraits = selected ? [.button, .selected] : .button
        } else {
            checkView.isHidden = true
            accessibilityValue = nil
            accessibilityIdentifier = "track-\(track.id)"
            accessibilityTraits = .button
        }
        accessibilityLabel = [track.name, content.detailText ?? track.artistNames, content.playability.reason]
            .compactMap { $0 }
            .joined(separator: ", ")
        updateDimming()
        updateFill()
        setNeedsLayout()
    }

    /// The line under the title: the artists, or an episode's details, led by
    /// its number on phones, where the number column gives way to the cover.
    private func artistLine(_ content: TrackRowContent, style: TrackRowStyle) -> String {
        guard let detail = content.detailText else { return content.track.artistNames }
        guard style == .episode, content.isCompact, content.index > 0 else { return detail }
        return detail.isEmpty ? "#\(content.index)" : "#\(content.index) · \(detail)"
    }

    func setLiked(_ liked: Bool) {
        heartView.image = UIImage(systemName: liked ? "heart.fill" : "heart",
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 12))
        heartView.tintColor = liked ? NativeTheme.accent : .secondaryLabel
        // No hover on touch screens: the heart shows only for liked songs.
        heartView.alpha = liked && style != .episode ? 1 : 0
    }

    func setIndicatorAnimating(_ animating: Bool) {
        guard let content else { return }
        let hidesIndex = hidesLeadingIndex
        bars.isHidden = !content.isCurrent || hidesIndex
        indexLabel.isHidden = content.isCurrent || hidesIndex
        artworkBadge.isHidden = !(hidesIndex && content.isCurrent)
        bars.animating = content.isCurrent && !hidesIndex && animating
        badgeBars.animating = content.isCurrent && hidesIndex && animating
    }

    private var hidesLeadingIndex: Bool {
        (content?.isCompact ?? false) && style != .albumTrack
    }

    private func bindDownloadState(_ trackID: Int) {
        let state = DownloadManager.shared.trackState(for: trackID)
        downloadState = state
        downloadObservation = state.$value.dropFirst().sinkOnMain { [weak self] _ in
            DispatchQueue.main.async { self?.updateDimming() }
        }
    }

    private func updateDimming() {
        guard let content else { return }
        let offline = downloadState?.isOffline ?? false
        let playable = content.playability == .playable || offline
        let needsNetwork = downloadState?.needsNetwork ?? false
        container.alpha = playable && !needsNetwork ? 1 : 0.45
        let showsReason = content.playability.reason != nil && !offline
        if reasonLabel.isHidden == showsReason {
            reasonLabel.isHidden = !showsReason
            setNeedsLayout()
        }
    }

    private func updateFill() {
        let selected = content?.selection ?? false
        if selected {
            fill.backgroundColor = NativeTheme.accent.withAlphaComponent(0.07)
        } else if isHighlighted {
            fill.backgroundColor = .dynamic(light: UIColor(white: 0, alpha: 0.85 * 0.06),
                                            dark: UIColor(white: 1, alpha: 0.85 * 0.06))
        } else {
            fill.backgroundColor = .clear
        }
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        fill.frame = contentView.bounds
        container.frame = contentView.bounds
        guard let content else { return }
        let bounds = contentView.bounds
        let midY = bounds.height / 2
        var x: CGFloat = 10
        var right = bounds.width - 10

        if content.selection != nil {
            checkView.frame = CGRect(x: 0, y: midY - 16, width: 32, height: 32)
            x = 32 + 10
        }
        if !hidesLeadingIndex {
            let slot = CGRect(x: x, y: 0, width: 28, height: bounds.height)
            indexLabel.frame = slot
            bars.frame = CGRect(x: slot.midX - SpectrumBarsView.width / 2, y: midY - SpectrumBarsView.maxHeight / 2,
                                width: SpectrumBarsView.width, height: SpectrumBarsView.maxHeight)
            x += 28 + 12
        }
        if style != .albumTrack {
            let side = content.isCompact ? UIFontMetrics(forTextStyle: .body).scaledValue(for: 48) : 42
            artwork.frame = CGRect(x: x, y: midY - side / 2, width: side, height: side)
            artwork.shape = .rounded(Theme.Radius.small)
            let badge = CGSize(width: SpectrumBarsView.width + 10, height: SpectrumBarsView.maxHeight + 10)
            artworkBadge.frame = CGRect(x: side - badge.width - 4, y: side - badge.height - 4,
                                        width: badge.width, height: badge.height)
            badgeBars.frame = CGRect(x: 5, y: 5, width: SpectrumBarsView.width, height: SpectrumBarsView.maxHeight)
            x += side + 12
        }

        // Trailing: download, heart, duration (12pt more on phones).
        durationLabel.frame = CGRect(x: right - 40, y: midY - 9, width: 40, height: 18)
        right -= 36 + 8
        if style != .episode {
            heartView.frame = CGRect(x: right - 16, y: midY - 10, width: 16, height: 20)
            right -= 16 + 8
        }
        downloadControl.frame = CGRect(x: right - 24, y: midY - 12, width: 24, height: 24)
        right -= 24 + 12 + (content.isCompact ? 12 : 0)
        if !trailingLabel.isHidden {
            let width = ceil(trailingLabel.intrinsicContentSize.width)
            trailingLabel.frame = CGRect(x: right - width, y: midY - 8, width: width, height: 16)
            right -= width + 12
        }
        if !reasonLabel.isHidden {
            let size = reasonLabel.intrinsicContentSize
            reasonLabel.frame = CGRect(x: right - size.width, y: (midY - size.height / 2).rounded(),
                                       width: size.width, height: size.height)
            right -= size.width + 12
        }
        if !albumLabel.isHidden {
            let available = max(0, right - x)
            let width = min(220, max(0, (available - 12) / 2))
            albumLabel.frame = CGRect(x: right - width, y: midY - 8, width: width, height: 16)
            right -= width + 12
        }

        let stackWidth = max(0, right - x)
        let titleHeight = ceil(titleLabel.font.lineHeight)
        let artistHeight = ceil(artistsLabel.font.lineHeight)
        let top = (midY - (titleHeight + 2 + artistHeight) / 2).rounded()
        let badgeWidth = vipBadge.isHidden ? 0 : vipSize.width + 6
        let textSpace = max(0, stackWidth - badgeWidth)
        let titleWidth = min(ceil(titleLabel.intrinsicContentSize.width), textSpace)
        titleLabel.frame = CGRect(x: x, y: top, width: titleWidth, height: titleHeight)
        var cursor = x + titleWidth
        if !subtitleLabel.isHidden {
            let width = min(ceil(subtitleLabel.intrinsicContentSize.width), max(0, textSpace - titleWidth - 6))
            subtitleLabel.frame = CGRect(x: cursor + 6, y: top, width: width, height: titleHeight)
            subtitleLabel.alpha = width < 16 ? 0 : 1
            if width >= 16 { cursor += 6 + width }
        }
        if !vipBadge.isHidden {
            let size = vipSize
            vipBadge.frame = CGRect(x: cursor + 6, y: top + (titleHeight - size.height) / 2,
                                    width: size.width, height: size.height)
        }
        artistsLabel.frame = CGRect(x: x, y: top + titleHeight + 2, width: stackWidth, height: artistHeight)
    }
}

/// The greyed playability tag: 10pt medium tertiary on a rounded quaternary fill.
private final class PaddedReasonLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        font = .systemFont(ofSize: 10, weight: .medium)
        textColor = .tertiaryLabel
        backgroundColor = UIColor { traits in
            let fill = UIColor.quaternaryLabel.resolvedColor(with: traits)
            return fill.withAlphaComponent(fill.cgColor.alpha * 0.5)
        }
        layer.cornerRadius = 4
        layer.cornerCurve = .continuous
        clipsToBounds = true
        textAlignment = .center
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: ceil(size.width) + 10, height: ceil(size.height) + 4)
    }
}
#endif
