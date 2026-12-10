#if os(macOS)
// Cover cards for the native macOS pages (the SwiftUI `CoverCardBody`).
//
// - `CoverCardView`: a square cover (8pt continuous radius, 0.08 hairline)
//   with the title (13pt medium, `titleLines`) and an optional subtitle
//   (11pt secondary) under it; a ▶︎ play-count badge, an optional caption over
//   a darkened bottom edge (toplists), and the 40pt accent play button that
//   springs in on hover when the model has a `play` action. A click opens the
//   model's `destination` through `AppRouter`. Use `configure(with:size:)`;
//   `CoverCardView.height(titleLines:hasSubtitle:)` sizes rows and grids.
// - `CoverCardItem`: the same card as an `NSCollectionViewItem` for shelves
//   and grids (`CoverCardItem.identifier`).
// - `PlayCountBadgeView`, `CardPlayButton`: the badge and the hover button.
import AppKit

final class CoverCardView: PressableControl {
    static let titleFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let subtitleFont = NSFont.systemFont(ofSize: 11)
    static let titleLineHeight: CGFloat = 16
    static let subtitleLineHeight: CGFloat = 14
    static let spacing: CGFloat = 8

    /// Height of a card of any width: cover, title lines, subtitle.
    static func height(size: CGFloat = Theme.Layout.cardSize, titleLines: Int, hasSubtitle: Bool) -> CGFloat {
        size + spacing + titleLineHeight * CGFloat(titleLines)
            + (hasSubtitle ? spacing + subtitleLineHeight : 0)
    }

    private(set) var model: CoverCardModel?
    private var size: CGFloat = Theme.Layout.cardSize

    private let artwork = ArtworkImageView(cornerRadius: Theme.Radius.standard)
    private let captionShade = CaptionShadeView()
    private let captionLabel = NSTextField.label(font: .systemFont(ofSize: 10, weight: .medium),
                                                 color: NSColor.white.withAlphaComponent(0.9))
    private let badge = PlayCountBadgeView()
    private let playButton = CardPlayButton(side: 40)
    private let titleLabel = NSTextField.label(font: CoverCardView.titleFont, lines: 2)
    private let subtitleLabel = NSTextField.label(font: CoverCardView.subtitleFont, color: .secondaryLabelColor)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // `.buttonStyle(.plain)`: no scale, a slight dim while pressed.
        pressScale = 1
        pressedOpacity = 0.8
        artwork.borderOpacity = 0.08
        for view in [artwork, captionShade, captionLabel, badge, titleLabel, subtitleLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        addSubview(playButton)
        playButton.alphaValue = 0
        playButton.isHidden = true
        playButton.onPress = { [weak self] in
            guard let play = self?.model?.play else { return }
            CardActions.play(play)
        }
        onPress = { [weak self] in
            guard let destination = self?.model?.destination else { return }
            AppRouter.shared.open(destination)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with model: CoverCardModel, size: CGFloat = Theme.Layout.cardSize) {
        let sizeChanged = size != self.size
        self.model = model
        self.size = size
        artwork.url = model.coverURL
        titleLabel.stringValue = model.title
        titleLabel.maximumNumberOfLines = model.titleLines
        titleLabel.cell?.wraps = model.titleLines > 1
        titleLabel.lineBreakMode = model.titleLines > 1 ? .byWordWrapping : .byTruncatingTail
        titleLabel.cell?.truncatesLastVisibleLine = true
        subtitleLabel.stringValue = model.subtitle ?? ""
        subtitleLabel.isHidden = (model.subtitle ?? "").isEmpty
        badge.count = model.playCount
        badge.isHidden = model.playCount <= 0
        let caption = model.caption
        captionShade.isHidden = caption == nil
        captionLabel.isHidden = caption == nil
        captionLabel.stringValue = caption ?? ""
        if model.play == nil { setPlayButtonVisible(false, animated: false) }
        else if isHovering { setPlayButtonVisible(true, animated: false) }
        setAccessibilityLabel([model.title, model.subtitle].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: ", "))
        toolTip = nil
        if sizeChanged { invalidateIntrinsicContentSize() }
        needsLayout = true
    }

    override var intrinsicContentSize: NSSize {
        let lines = model?.titleLines ?? 2
        return NSSize(width: size, height: Self.height(size: size, titleLines: lines,
                                                         hasSubtitle: !(model?.subtitle ?? "").isEmpty))
    }

    override func layout() {
        super.layout()
        let side = size
        artwork.frame = NSRect(x: 0, y: 0, width: side, height: side)
        captionShade.frame = artwork.frame
        let captionHeight: CGFloat = 14
        captionLabel.frame = NSRect(x: 8, y: side - 8 - captionHeight, width: side - 16, height: captionHeight)
        let badgeSize = badge.fittingSize
        badge.frame = NSRect(x: side - 6 - badgeSize.width, y: 6, width: badgeSize.width, height: badgeSize.height)
        playButton.frame = NSRect(x: 8, y: side - 8 - 40, width: 40, height: 40)

        var y = side + Self.spacing
        let titleHeight = Self.textHeight(titleLabel.stringValue, font: Self.titleFont, width: side,
                                          lineHeight: Self.titleLineHeight, maxLines: model?.titleLines ?? 2)
        titleLabel.frame = NSRect(x: -2, y: y - 1, width: side + 4, height: titleHeight + 2)
        y += titleHeight + Self.spacing
        subtitleLabel.frame = NSRect(x: -2, y: y - 1, width: side + 4, height: Self.subtitleLineHeight + 2)
    }

    /// The height a row of these cards needs: the tallest card's title as it
    /// actually wraps (up to its `titleLines`), plus the subtitle line only
    /// if some card has one — so a shelf leaves no blank lines under its
    /// cards (a signed-out home has no subtitles, most titles take one line).
    static func rowHeight(for models: [CoverCardModel], size: CGFloat = Theme.Layout.cardSize) -> CGFloat? {
        guard !models.isEmpty else { return nil }
        let hasSubtitle = models.contains { !($0.subtitle ?? "").isEmpty }
        let title = models.map {
            textHeight($0.title, font: titleFont, width: size, lineHeight: titleLineHeight, maxLines: $0.titleLines)
        }.max() ?? titleLineHeight
        return size + spacing + title + (hasSubtitle ? spacing + subtitleLineHeight : 0)
    }

    /// The height `text` wraps to in `width`, at most `maxLines` lines.
    static func textHeight(_ text: String, font: NSFont, width: CGFloat, lineHeight: CGFloat, maxLines: Int) -> CGFloat {
        guard maxLines > 1, !text.isEmpty else { return lineHeight }
        let bounds = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        let lines = max(1, min(maxLines, Int((bounds.height / lineHeight).rounded())))
        return lineHeight * CGFloat(lines)
    }

    // MARK: Hover play button

    override func hoverDidChange() {
        setPlayButtonVisible(isHovering && model?.play != nil, animated: true)
    }

    private func setPlayButtonVisible(_ visible: Bool, animated: Bool) {
        if visible { playButton.isHidden = false }
        let changes = {
            self.playButton.animator().alphaValue = visible ? 1 : 0
        }
        // `AppAnimation.spring` (0.35s response) on scale; opacity follows.
        if animated, !MacMotion.reduceMotion {
            let spring = CASpringAnimation(keyPath: "transform.scale")
            spring.mass = 1
            spring.stiffness = 322
            spring.damping = 25
            spring.fromValue = visible ? 0.7 : 1
            spring.toValue = visible ? 1 : 0.7
            spring.duration = spring.settlingDuration
            playButton.addScale(spring)
            MacMotion.animate(duration: 0.25, timing: MacMotion.standard.timing, changes) { [weak self] in
                guard let self, !visible, !(self.isHovering && self.model?.play != nil) else { return }
                self.playButton.isHidden = true
            }
        } else {
            playButton.alphaValue = visible ? 1 : 0
            playButton.isHidden = !visible
        }
    }

    /// The play button takes its own clicks; the rest of the card is one target.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if !playButton.isHidden, playButton.alphaValue > 0.5,
           let hit = playButton.hitTest(convert(point, from: superview)) {
            return hit
        }
        return super.hitTest(point)
    }
}

/// The darkened lower half under a toplist caption.
private final class CaptionShadeView: NSView {
    private let gradient = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Theme.Radius.standard
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        gradient.colors = [NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.55).cgColor]
        // Unflipped layer: y 0 is the bottom edge.
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        layer?.addSublayer(gradient)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - Play count badge

/// ▶︎ 1.2万 on a dark translucent capsule.
final class PlayCountBadgeView: NSView {
    var count = 0 {
        didSet {
            guard count != oldValue else { return }
            label.stringValue = Formatters.playCount(count)
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    private let material = NSVisualEffectView()
    private let shade = NSView()
    private let icon = NSImageView()
    private let label = NSTextField.label(font: .systemFont(ofSize: 10, weight: .semibold), color: .white)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        material.material = .hudWindow
        material.blendingMode = .withinWindow
        material.state = .active
        material.alphaValue = 0.6
        shade.wantsLayer = true
        shade.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
        icon.image = NSImage.symbol("play.fill", pointSize: 8, weight: .bold)
        icon.contentTintColor = .white
        icon.imageScaling = .scaleNone
        label.translatesAutoresizingMaskIntoConstraints = true
        for view in [material, shade, icon, label] as [NSView] { addSubview(view) }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var textWidth: CGFloat {
        ceil((label.stringValue as NSString).size(withAttributes: [.font: label.font!]).width)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 7 + 8 + 3 + textWidth + 7, height: 20)
    }

    override var fittingSize: NSSize { intrinsicContentSize }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        material.frame = bounds
        shade.frame = bounds
        icon.frame = NSRect(x: 7, y: 0, width: 8, height: bounds.height)
        label.frame = NSRect(x: 7 + 8 + 3 - 2, y: (bounds.height - 14) / 2, width: textWidth + 4, height: 14)
    }
}

// MARK: - Hover play button

/// The accent play circle that appears over a hovered cover.
final class CardPlayButton: PressableControl {
    private let circle = CALayer()
    private let icon = NSImageView()
    private let side: CGFloat

    init(side: CGFloat) {
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        circle.backgroundColor = NativeTheme.accent.withAlphaComponent(0.92).cgColor
        layer?.addSublayer(circle)
        setDropShadow(opacity: 0.3, radius: 8, y: 3)
        icon.image = NSImage.symbol("play.fill", pointSize: side * 0.38, weight: .bold)
        icon.contentTintColor = .white
        icon.imageScaling = .scaleNone
        addSubview(icon)
        setAccessibilityLabel(String(localized: "播放"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        circle.frame = bounds
        circle.cornerRadius = bounds.width / 2
        layer?.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        CATransaction.commit()
        icon.frame = bounds.offsetBy(dx: 1, dy: 0)
    }

    /// Adds a centred scale animation (AppKit owns the layer's anchor point).
    func addScale(_ animation: CABasicAnimation) {
        guard let layer else { return }
        let width = bounds.width, height = bounds.height
        let transform = CAKeyframeAnimation(keyPath: "transform")
        // Sample the spring into centred transforms.
        let from = (animation.fromValue as? CGFloat) ?? 1
        let to = (animation.toValue as? CGFloat) ?? 1
        let steps = 24
        var values: [NSValue] = []
        let spring = animation as? CASpringAnimation
        let duration = spring?.settlingDuration ?? animation.duration
        for step in 0...steps {
            let t = Double(step) / Double(steps) * duration
            let progress = spring.map { Self.springProgress($0, at: t) } ?? (t / duration)
            let scale = from + (to - from) * CGFloat(progress)
            var matrix = CATransform3DMakeTranslation(width / 2, height / 2, 0)
            matrix = CATransform3DScale(matrix, scale, scale, 1)
            matrix = CATransform3DTranslate(matrix, -width / 2, -height / 2, 0)
            values.append(NSValue(caTransform3D: matrix))
        }
        transform.values = values
        transform.duration = duration
        layer.add(transform, forKey: "hoverScale")
    }

    /// Damped spring step response (1 → settled).
    private static func springProgress(_ spring: CASpringAnimation, at t: Double) -> Double {
        let omega0 = sqrt(Double(spring.stiffness / spring.mass))
        let zeta = Double(spring.damping) / (2 * sqrt(Double(spring.stiffness * spring.mass)))
        if zeta < 1 {
            let omegaD = omega0 * sqrt(1 - zeta * zeta)
            return 1 - exp(-zeta * omega0 * t) * (cos(omegaD * t) + zeta * omega0 / omegaD * sin(omegaD * t))
        }
        return 1 - exp(-omega0 * t) * (1 + omega0 * t)
    }
}

// MARK: - Collection item

final class CoverCardItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("CoverCardItem")

    let card = CoverCardView()

    override func loadView() {
        view = card
    }

    func configure(with model: CoverCardModel, size: CGFloat) {
        card.configure(with: model, size: size)
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        card.setHovering(false)
        HoverSync.schedule(view.window)
    }
}

/// Centres a fixed-size card in a wider grid column.
final class CenteredCoverCardItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("CenteredCoverCardItem")

    let card = CoverCardView()
    private var cardSize = Theme.Layout.cardSize

    override func loadView() {
        let container = FlippedView()
        container.addSubview(card)
        view = container
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        card.setHovering(false)
        HoverSync.schedule(view.window)
    }

    func configure(with model: CoverCardModel, size: CGFloat) {
        cardSize = size
        card.configure(with: model, size: size)
        view.needsLayout = true
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let bounds = view.bounds
        card.frame = NSRect(x: ((bounds.width - cardSize) / 2).rounded(), y: 0,
                            width: cardSize, height: bounds.height)
    }
}
#endif
