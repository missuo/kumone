#if os(iOS)
import UIKit

/// A capsule or rounded-rect surface: Liquid Glass (`UIGlassEffect`) on iOS 26+
/// when asked, otherwise a system material blur — with an optional hairline
/// stroke and drop shadow. Put content in `contentView`.
final class GlassSurfaceView: UIView {
    enum Shape: Equatable {
        case capsule
        case rounded(CGFloat)
    }

    enum Material: Equatable {
        /// Liquid Glass on iOS 26+, `fallback` blur before.
        case glass(interactive: Bool, fallback: UIBlurEffect.Style)
        /// Always a blur (SwiftUI `.regularMaterial` = `.systemMaterial`,
        /// `.ultraThinMaterial` = `.systemUltraThinMaterial`).
        case blur(UIBlurEffect.Style)
    }

    struct Shadow {
        var color: UIColor
        var radius: CGFloat
        var offset: CGSize
    }

    var shape: Shape { didSet { setNeedsLayout() } }
    var contentView: UIView { effectView.contentView }

    /// Hairline stroke; a dynamic color is re-resolved on trait changes.
    var strokeColor: UIColor? { didSet { applyColors() } }
    var strokeWidth: CGFloat = 0.5 { didSet { strokeLayer.lineWidth = strokeWidth } }
    /// Shadow color per appearance (dynamic colors welcome).
    var shadow: Shadow? { didSet { applyColors(); setNeedsLayout() } }

    private let effectView: UIVisualEffectView
    private let strokeLayer = CAShapeLayer()

    init(shape: Shape, material: Material) {
        self.shape = shape
        effectView = UIVisualEffectView(effect: Self.effect(for: material))
        super.init(frame: .zero)
        backgroundColor = .clear
        effectView.clipsToBounds = true
        effectView.layer.cornerCurve = .continuous
        effectView.frame = bounds
        effectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(effectView)

        strokeLayer.fillColor = nil
        strokeLayer.lineWidth = strokeWidth
        layer.addSublayer(strokeLayer)
        layer.shadowOpacity = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func effect(for material: Material) -> UIVisualEffect {
        switch material {
        case let .glass(interactive, fallback):
            if #available(iOS 26.0, *) {
                let glass = UIGlassEffect()
                glass.isInteractive = interactive
                return glass
            }
            return UIBlurEffect(style: fallback)
        case .blur(let style):
            return UIBlurEffect(style: style)
        }
    }

    var cornerRadius: CGFloat {
        switch shape {
        case .capsule: return min(bounds.width, bounds.height) / 2
        case .rounded(let radius): return radius
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = cornerRadius
        effectView.layer.cornerRadius = radius
        let path = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        let inset = strokeWidth / 2
        strokeLayer.path = UIBezierPath(
            roundedRect: bounds.insetBy(dx: inset, dy: inset),
            cornerRadius: max(0, radius - inset)
        ).cgPath
        strokeLayer.frame = bounds
        layer.shadowPath = shadow == nil ? nil : path
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            applyColors()
        }
    }

    private func applyColors() {
        let traits = traitCollection
        strokeLayer.strokeColor = strokeColor?.resolvedColor(with: traits).cgColor
        if let shadow {
            layer.shadowColor = shadow.color.resolvedColor(with: traits).cgColor
            layer.shadowOpacity = 1
            // SwiftUI's shadow radius is a blur radius; Core Animation's is
            // roughly twice as soft for the same number.
            layer.shadowRadius = shadow.radius / 2
            layer.shadowOffset = shadow.offset
        } else {
            layer.shadowOpacity = 0
        }
    }
}
#endif
