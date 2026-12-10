#if os(macOS)
// `TrackRowView` — one song row of `TrackListController` (macOS), the native
// `TrackRow`. Manual frame layout (no Auto Layout) so reuse while scrolling
// thousands of rows stays cheap. See `TrackList+Mac.swift` for the list.
import AppKit
import Combine

/// What a row shows; the list computes it, the row only draws it.
struct TrackRowContent {
    let track: Track
    /// Shown number (album track number on album pages).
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
    let inset: CGFloat
}

@MainActor
protocol TrackRowViewDelegate: AnyObject {
    func trackRowDidRequestPlay(_ row: TrackRowView)
}

final class TrackRowView: NSTableCellView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("TrackRowView")

    weak var delegate: TrackRowViewDelegate?
    private(set) var trackID: Int?
    var isHovering = false { didSet { if isHovering != oldValue { updateHover() } } }

    private let style: TrackRowStyle
    private var content: TrackRowContent?
    private let container = FlippedView()
    private let checkView = NSImageView()
    private let indexLabel = NSTextField.label(font: NativeTheme.font(12, monospacedDigits: true), color: .tertiaryLabelColor)
    private let bars = SpectrumBarsView()
    private let playButton = GlyphButton(symbol: "play.fill", size: 11, weight: .semibold)
    private let artwork = TrackArtworkButton()
    private let titleLabel = NSTextField.label(font: NativeTheme.font(13, .medium))
    private let subtitleLabel = NSTextField.label(font: NativeTheme.font(12), color: .tertiaryLabelColor)
    private let vipBadge = BadgeLabel(.vip)
    private let artistsLabel = InlineLinksLabel()
    private let albumLabel = InlineLinksLabel()
    private let reasonBadge = ReasonBadgeView()
    private let trailingLabel = NSTextField.label(font: NativeTheme.font(11, monospacedDigits: true), color: .tertiaryLabelColor)
    private let downloadControl = TrackDownloadControl()
    private let heartButton = GlyphButton(symbol: "heart", size: 12, weight: .regular)
    private let durationLabel = NSTextField.label(font: NativeTheme.font(11.5, monospacedDigits: true), color: .tertiaryLabelColor)
    private var downloadState: TrackDownloadState?
    private var downloadObservation: AnyCancellable?

    init(style: TrackRowStyle) {
        self.style = style
        super.init(frame: .zero)
        identifier = Self.reuseIdentifier
        wantsLayer = true
        container.wantsLayer = true
        addSubview(container)
        for label in [indexLabel, titleLabel, subtitleLabel, trailingLabel, durationLabel] {
            label.translatesAutoresizingMaskIntoConstraints = true
        }
        indexLabel.alignment = .center
        indexLabel.lineBreakMode = .byClipping
        durationLabel.alignment = .right
        checkView.imageScaling = .scaleNone
        albumLabel.font = NativeTheme.font(12)
        artistsLabel.font = NativeTheme.font(11.5)
        [checkView, indexLabel, bars, playButton, artwork, titleLabel, subtitleLabel, vipBadge, artistsLabel,
         albumLabel, reasonBadge, trailingLabel, downloadControl, heartButton, durationLabel]
            .forEach { container.addSubview($0) }
        vipBadge.translatesAutoresizingMaskIntoConstraints = true
        artwork.isHidden = style == .albumTrack
        albumLabel.isHidden = style != .full
        heartButton.isHidden = style == .episode
        playButton.tint = .labelColor
        playButton.onPress = { [weak self] in
            guard let self else { return }
            self.delegate?.trackRowDidRequestPlay(self)
        }
        heartButton.onPress = { [weak self] in
            guard let id = self?.trackID else { return }
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }
        artwork.onPress = { [weak self] in
            guard let album = self?.content?.track.album, album.id > 0 else { return }
            AppRouter.shared.open(.album(album.id))
        }
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovering = false
    }

    // MARK: Content

    func configure(_ content: TrackRowContent) {
        let track = content.track
        let rebinding = trackID != track.id || content.detailText != self.content?.detailText
        self.content = content
        trackID = track.id

        indexLabel.stringValue = String(content.index)
        titleLabel.stringValue = track.name
        titleLabel.textColor = content.isCurrent ? NativeTheme.accent : .labelColor
        if let subtitle = track.subtitle {
            subtitleLabel.stringValue = "(\(subtitle))"
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.isHidden = true
        }
        vipBadge.isHidden = track.fee != 1

        if rebinding {
            artwork.imageView.url = track.album.picUrl?.resizedImageURL(96)
            artwork.isEnabled = track.album.id > 0 && !track.album.name.isEmpty
            artwork.setAccessibilityLabel(String(localized: "打开专辑：\(track.album.name)"))
            let artists = track.artists.filter { $0.id > 0 && !$0.name.isEmpty }
            if let detail = content.detailText {
                artistsLabel.segments = [.init(text: detail)]
            } else if artists.isEmpty {
                artistsLabel.segments = [.init(text: track.artistNames)]
            } else {
                artistsLabel.segments = artists.map { artist in
                    .init(text: artist.name, accessibilityLabel: String(localized: "打开歌手：\(artist.name)")) {
                        AppRouter.shared.open(.artist(artist.id))
                    }
                }
            }
            let album = track.album
            albumLabel.segments = [.init(
                text: album.name, accessibilityLabel: String(localized: "打开专辑：\(album.name)"),
                action: album.id > 0 && !album.name.isEmpty ? { AppRouter.shared.open(.album(album.id)) } : nil)]
            durationLabel.stringValue = Formatters.duration(track.duration)
            downloadControl.track = track
            bindDownloadState(track.id)
            setAccessibilityLabel("\(track.name), \(content.detailText ?? track.artistNames)")
        }

        if let reason = content.playability.reason {
            reasonBadge.text = reason
        }
        trailingLabel.stringValue = content.trailingText ?? ""
        trailingLabel.isHidden = content.trailingText == nil
        setLiked(content.isLiked)
        bars.animating = content.isCurrent && content.isAnimating

        if let selected = content.selection {
            checkView.isHidden = false
            checkView.image = NSImage.symbol(selected ? "checkmark.circle.fill" : "circle", pointSize: 20)
            checkView.contentTintColor = selected ? NativeTheme.accent : .secondaryLabelColor
            setAccessibilityValue(selected ? String(localized: "已选择") : String(localized: "未选择"))
            setAccessibilityIdentifier("select-download-\(track.id)")
        } else {
            checkView.isHidden = true
            setAccessibilityValue(nil)
            setAccessibilityIdentifier("track-\(track.id)")
        }
        updateDimming()
        updateHover()
        needsLayout = true
    }

    func setLiked(_ liked: Bool) {
        guard let content else { return }
        heartButton.symbolName = liked ? "heart.fill" : "heart"
        heartButton.tint = liked ? NativeTheme.accent : .secondaryLabelColor
        heartButton.setAccessibilityLabel(liked ? String(localized: "取消喜欢") : String(localized: "喜欢"))
        self.content = TrackRowContent(track: content.track, index: content.index, playability: content.playability,
                                       trailingText: content.trailingText, detailText: content.detailText,
                                       isCurrent: content.isCurrent,
                                       isAnimating: content.isAnimating, isLiked: liked, selection: content.selection,
                                       inset: content.inset)
        updateHover()
    }

    func setIndicatorAnimating(_ animating: Bool) {
        bars.animating = (content?.isCurrent ?? false) && animating
    }

    private func bindDownloadState(_ trackID: Int) {
        let state = DownloadManager.shared.trackState(for: trackID)
        downloadState = state
        downloadObservation = state.$value.dropFirst().sinkOnMain { [weak self] _ in
            DispatchQueue.main.async { self?.updateDimming() }
        }
    }

    private var isPlayable: Bool {
        guard let content else { return true }
        return content.playability == .playable || (downloadState?.isOffline ?? false)
    }

    private func updateDimming() {
        let needsNetwork = downloadState?.needsNetwork ?? false
        container.alphaValue = isPlayable && !needsNetwork ? 1 : 0.45
        let showsReason = content?.playability.reason != nil && !(downloadState?.isOffline ?? false)
        if reasonBadge.isHidden == showsReason {
            reasonBadge.isHidden = !showsReason
            needsLayout = true
        }
    }

    private func updateHover() {
        guard let content else { return }
        let selecting = content.selection != nil
        let hovering = isHovering && !selecting
        let current = content.isCurrent
        bars.isHidden = !current
        playButton.isHidden = current || !(hovering && isPlayable)
        indexLabel.isHidden = current || !playButton.isHidden
        downloadControl.isHoverVisible = hovering
        heartButton.alphaValue = content.isLiked || hovering ? 1 : 0
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        container.frame = bounds
        guard let content else { return }
        let height = bounds.height - 1
        let midY = height / 2
        var x = content.inset + 10
        var right = bounds.width - content.inset - 10

        if content.selection != nil {
            checkView.frame = NSRect(x: content.inset, y: midY - 12, width: 32, height: 24)
            x += 32
        }
        // Leading 28pt slot: number, bars or the hover play button.
        let slot = NSRect(x: x, y: 0, width: 28, height: height)
        // Four-digit numbers (long lists) overflow the 28pt slot symmetrically
        // into the gaps around it rather than truncating.
        indexLabel.frame = centered(indexLabel, in: slot.insetBy(dx: -8, dy: 0))
        bars.frame = NSRect(x: slot.midX - SpectrumBarsView.width / 2, y: midY - SpectrumBarsView.maxHeight / 2,
                            width: SpectrumBarsView.width, height: SpectrumBarsView.maxHeight)
        playButton.frame = NSRect(x: slot.midX - 11, y: midY - 11, width: 22, height: 22)
        x += 28 + 12
        if style != .albumTrack {
            artwork.frame = NSRect(x: x, y: midY - 21, width: 42, height: 42)
            x += 42 + 12
        }

        // Trailing group, laid out from the right edge.
        durationLabel.frame = NSRect(x: right - 36 - 4, y: midY - 8, width: 40, height: 16)
        right -= 36 + 8
        if style != .episode {
            heartButton.frame = NSRect(x: right - 16, y: midY - 10, width: 16, height: 20)
            right -= 16 + 8
        }
        downloadControl.frame = NSRect(x: right - 24, y: midY - 12, width: 24, height: 24)
        right -= 24 + 12
        if !trailingLabel.isHidden {
            let width = textWidth(trailingLabel)
            trailingLabel.frame = NSRect(x: right - width, y: midY - 7, width: width, height: 15)
            right -= width + 12
        }
        if !reasonBadge.isHidden {
            let size = reasonBadge.fittingSize
            reasonBadge.frame = NSRect(x: right - size.width, y: (midY - size.height / 2).rounded(),
                                       width: size.width, height: size.height)
            right -= size.width + 12
        }
        if style == .full {
            // Title and album share what is left; the album column caps at 220.
            let available = max(0, right - x)
            let albumWidth = min(220, max(0, (available - 12) / 2))
            albumLabel.frame = NSRect(x: right - albumWidth, y: midY - 8, width: albumWidth, height: 16)
            right -= albumWidth + 12
        }

        // Title stack: name (+ alias) + VIP, artists below.
        let stackWidth = max(0, right - x)
        let titleHeight: CGFloat = 17
        let artistHeight: CGFloat = 15
        let top = (midY - (titleHeight + 2 + artistHeight) / 2).rounded()
        var badgeWidth: CGFloat = 0
        if !vipBadge.isHidden { badgeWidth = vipBadge.intrinsicContentSize.width + 6 }
        let textSpace = max(0, stackWidth - badgeWidth)
        let titleWidth = min(textWidth(titleLabel), textSpace)
        titleLabel.frame = NSRect(x: x, y: top, width: titleWidth, height: titleHeight)
        var cursor = x + titleWidth
        if !subtitleLabel.isHidden {
            let remaining = textSpace - titleWidth - 6
            let width = min(textWidth(subtitleLabel), max(0, remaining))
            subtitleLabel.frame = NSRect(x: cursor + 6, y: top + 1, width: width, height: titleHeight - 1)
            subtitleLabel.alphaValue = width < 16 ? 0 : 1
            if width >= 16 { cursor += 6 + width }
        }
        if !vipBadge.isHidden {
            let size = vipBadge.intrinsicContentSize
            vipBadge.frame = NSRect(x: cursor + 6, y: top + (titleHeight - size.height) / 2, width: size.width,
                                    height: size.height)
        }
        artistsLabel.frame = NSRect(x: x, y: top + titleHeight + 2, width: stackWidth, height: artistHeight)
    }

    /// The single-line width a label's text needs (NSTextField's intrinsic
    /// width follows its current frame for truncating labels).
    private func textWidth(_ label: NSTextField) -> CGFloat {
        let font = label.font ?? .systemFont(ofSize: 13)
        return ceil((label.stringValue as NSString).size(withAttributes: [.font: font]).width) + 4
    }

    private func centered(_ label: NSTextField, in rect: NSRect) -> NSRect {
        let height = ceil(label.intrinsicContentSize.height)
        return NSRect(x: rect.minX, y: (rect.midY - height / 2).rounded(), width: rect.width, height: height)
    }
}

// MARK: - Small pieces

/// A borderless SF Symbol button without a hover fill (SwiftUI `.pressable`
/// over a bare `Image`).
final class GlyphButton: PressableControl {
    var symbolName: String { didSet { if symbolName != oldValue { updateImage() } } }
    var tint: NSColor = .secondaryLabelColor { didSet { imageView.contentTintColor = tint } }
    private let size: CGFloat
    private let weight: NSFont.Weight
    private let imageView = NSImageView()

    init(symbol: String, size: CGFloat, weight: NSFont.Weight = .regular) {
        symbolName = symbol
        self.size = size
        self.weight = weight
        super.init(frame: .zero)
        imageView.imageScaling = .scaleNone
        addSubview(imageView)
        updateImage()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        imageView.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        alphaValue < 0.5 || isHidden ? nil : super.hitTest(point)
    }

    private func updateImage() {
        imageView.image = NSImage.symbol(symbolName, pointSize: size, weight: weight)
        imageView.contentTintColor = tint
    }
}

/// The row's artwork: opens the album (plain button: dims a little when pressed).
final class TrackArtworkButton: PressableControl {
    let imageView = ArtworkImageView(cornerRadius: Theme.Radius.small)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 1
        pressedOpacity = 0.8
        disabledOpacity = 1
        imageView.animatesReveal = false
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        imageView.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isEnabled ? super.hitTest(point) : nil
    }
}

/// The greyed "VIP 专属 / 无版权 …" tag: 10pt medium tertiary on a 4pt
/// rounded `.quaternary.opacity(0.5)` fill.
final class ReasonBadgeView: NSView {
    private let label = NSTextField.label(font: NativeTheme.font(10, .medium), color: .tertiaryLabelColor)

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue; invalidateIntrinsicContentSize() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.cornerCurve = .continuous
        label.translatesAutoresizingMaskIntoConstraints = true
        addSubview(label)
        isHidden = true
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override var fittingSize: NSSize { intrinsicContentSize }

    override var intrinsicContentSize: NSSize {
        let size = label.intrinsicContentSize
        return NSSize(width: ceil(size.width) + 10 - 4, height: ceil(size.height) + 4 - 2)
    }

    override func layout() {
        super.layout()
        let size = label.intrinsicContentSize
        label.frame = NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                             width: size.width, height: size.height)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let fill = NSColor.quaternaryLabelColor
        layer?.backgroundColor = resolvedCGColor(fill.withAlphaComponent(fill.alphaComponent * 0.5))
    }
}
#endif
