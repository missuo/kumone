#if os(macOS)
// `FeatureCardView` — the home page's big 230×132 cards (the SwiftUI
// `FeatureCard`): a cover darkened toward the bottom (每日推荐, with today's
// date inside its calendar glyph) or a diagonal gradient with a soft
// top-leading glow (私人漫游, 心动模式); a white symbol at the top, title and
// subtitle at the bottom, a 12pt continuous corner and a white hairline.
// `scalesOnHover` gives the `.interactiveCard` hover lift (1.02 + shadow)
// and 0.98 press. Configure with a `FeatureCardModel`; `onPress` acts.
import AppKit

final class FeatureCardView: PressableControl {
    private let clip = FlippedView()
    private let cover = ArtworkImageView(frame: .zero)
    private let coverShade = CAGradientLayer()
    private let gradient = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let content = FlippedView()
    private let icon = NSImageView()
    private let dateLabel = NSTextField.label(font: .systemFont(ofSize: 10, weight: .bold), color: .white)
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 15, weight: .bold), color: .white)
    private let subtitleLabel = NSTextField.label(font: .systemFont(ofSize: 11),
                                                  color: NSColor.white.withAlphaComponent(0.75))
    private let border = CALayer()
    private(set) var model: FeatureCardModel?
    /// `.interactiveCard`: lift on hover, shrink on press.
    var scalesOnHover = false {
        didSet { pressScale = scalesOnHover ? 0.98 : 1; pressedOpacity = scalesOnHover ? 1 : 0.8 }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 1
        pressedOpacity = 0.8
        clip.wantsLayer = true
        clip.layer?.cornerRadius = Theme.Radius.large
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        addSubview(clip)
        clip.layer?.addSublayer(gradient)
        clip.layer?.addSublayer(glow)
        clip.addSubview(cover)
        cover.layer?.addSublayer(coverShade)
        cover.animatesReveal = true
        // Flipped layers: y 0 is the top.
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        glow.type = .radial
        glow.colors = [NSColor.white.withAlphaComponent(0.18).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        glow.startPoint = CGPoint(x: 0, y: 0)
        coverShade.colors = [NSColor.black.withAlphaComponent(0.1).cgColor, NSColor.black.withAlphaComponent(0.68).cgColor]
        coverShade.startPoint = CGPoint(x: 0.5, y: 0)
        coverShade.endPoint = CGPoint(x: 0.5, y: 1)

        clip.addSubview(content)
        for view in [icon, dateLabel, titleLabel, subtitleLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            content.addSubview(view)
        }
        icon.contentTintColor = .white
        icon.imageScaling = .scaleNone
        dateLabel.alignment = .center
        // `.shadow(color: .black.opacity(0.4), radius: 2, y: 1)` on the text.
        content.wantsLayer = true
        content.shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
            shadow.shadowBlurRadius = 2
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            return shadow
        }()

        border.borderWidth = 0.5
        border.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        border.cornerRadius = Theme.Radius.large
        border.cornerCurve = .continuous
        layer?.addSublayer(border)
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0
        onHoverChange = { [weak self] _ in self?.updateLift() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { FeatureCardModel.size }

    func configure(with model: FeatureCardModel) {
        self.model = model
        let hasCover = model.coverURL != nil
        cover.isHidden = !hasCover
        cover.url = model.coverURL
        gradient.isHidden = hasCover
        glow.isHidden = hasCover
        gradient.colors = model.gradient.map { NSColor.sRGB(red: $0.r, green: $0.g, blue: $0.b).cgColor }
        icon.image = NSImage.symbol(model.symbol, pointSize: 22, weight: .medium)
        dateLabel.isHidden = !model.showsDate
        dateLabel.stringValue = String(Calendar.current.component(.day, from: Date()))
        titleLabel.stringValue = model.title
        subtitleLabel.stringValue = model.subtitle
        setAccessibilityLabel(model.title + ", " + model.subtitle)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        clip.frame = bounds
        cover.frame = bounds
        content.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        glow.frame = bounds
        // A radial gradient to a 220pt radius from the top-leading corner.
        glow.endPoint = CGPoint(x: 220 / max(bounds.width, 1), y: 220 / max(bounds.height, 1))
        coverShade.frame = bounds
        border.frame = bounds
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Theme.Radius.large,
                                   cornerHeight: Theme.Radius.large, transform: nil)
        CATransaction.commit()

        let padding: CGFloat = 14
        let iconSize = icon.image?.size ?? .zero
        icon.frame = NSRect(x: padding, y: padding, width: ceil(iconSize.width), height: ceil(iconSize.height))
        dateLabel.frame = NSRect(x: icon.frame.minX, y: icon.frame.midY - 7 + 3, width: icon.frame.width, height: 14)
        let subtitleHeight: CGFloat = 14
        let titleHeight: CGFloat = 19
        subtitleLabel.frame = NSRect(x: padding - 2, y: bounds.height - padding - subtitleHeight,
                                     width: bounds.width - 2 * padding + 4, height: subtitleHeight)
        titleLabel.frame = NSRect(x: padding - 2, y: subtitleLabel.frame.minY - 3 - titleHeight,
                                  width: bounds.width - 2 * padding + 4, height: titleHeight)
        // `PressableControl.layout` resets the scale; keep a hovered lift.
        if scalesOnHover, isHovering, !isPressed {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyScaleTransform(1.02)
            CATransaction.commit()
        }
    }

    override func performPress() {
        super.performPress()
        updateLift()
    }

    private func updateLift() {
        guard scalesOnHover else { return }
        let lifted = isHovering
        CATransaction.begin()
        CATransaction.setAnimationDuration(MacMotion.reduceMotion ? 0 : 0.3)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.3, 1.2, 0.4, 1))
        applyScaleTransform(lifted ? 1.02 : 1)
        layer?.shadowOpacity = lifted ? 0.15 : 0
        layer?.shadowRadius = lifted ? 12 : 0
        layer?.shadowOffset = CGSize(width: 0, height: lifted ? 4 : 0)
        CATransaction.commit()
    }
}
#endif
