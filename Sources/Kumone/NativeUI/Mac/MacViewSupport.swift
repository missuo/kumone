#if os(macOS)
// Small AppKit helpers every native macOS view leans on:
//
// - `FlippedView`: a top-left-origin container for manual frame layout.
// - `NSView.addPinned(_:insets:)` / `pin(_:to:)`: Auto Layout edge pinning.
// - `NSColor.dynamic(light:dark:)` and `.primary(_:)` / `.secondary(_:)`: the
//   SwiftUI `.primary.opacity(x)` / `.secondary.opacity(x)` fills, resolving
//   per appearance.
// - `NSView.resolvedCGColor(_:)`: a layer colour for the view's appearance
//   (re-run it from `viewDidChangeEffectiveAppearance`).
// - `NSView.applyScaleTransform(_:)`: scale about the centre without moving
//   the layer's anchor point (AppKit owns it).
// - `MacMotion`: the `AppAnimation` tokens as Core Animation timings.
// - `NSTextField.label(…)`: a non-editing label with the given font/colour.
import AppKit

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A view that never takes a hit itself; its subviews still can.
class PassthroughView: FlippedView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

extension NSView {
    func addPinned(_ subview: NSView, insets: NSEdgeInsets = NSEdgeInsets()) {
        subview.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subview)
        NSLayoutConstraint.activate([
            subview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: subview.trailingAnchor, constant: insets.right),
            subview.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: subview.bottomAnchor, constant: insets.bottom),
        ])
    }

    func resolvedCGColor(_ color: NSColor) -> CGColor {
        var result = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { result = color.cgColor }
        return result
    }

    /// Scales the layer about its centre. AppKit positions layer-backed views
    /// through `anchorPoint` (0, 0), so the transform carries the centring.
    func applyScaleTransform(_ scale: CGFloat) {
        guard let layer else { return }
        let width = bounds.width, height = bounds.height
        var transform = CATransform3DMakeTranslation(width / 2, height / 2, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        transform = CATransform3DTranslate(transform, -width / 2, -height / 2, 0)
        layer.transform = transform
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSColor {
    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.isDark ? dark : light }
    }

    /// SwiftUI `.primary.opacity(x)`: the label colour with its alpha scaled.
    static func primary(_ opacity: CGFloat) -> NSColor {
        dynamic(light: NSColor(white: 0, alpha: 0.85 * opacity),
                dark: NSColor(white: 1, alpha: 0.85 * opacity))
    }

    /// SwiftUI `.secondary.opacity(x)`.
    static func secondary(_ opacity: CGFloat) -> NSColor {
        dynamic(light: NSColor(white: 0, alpha: 0.5 * opacity),
                dark: NSColor(white: 1, alpha: 0.55 * opacity))
    }

    /// Black in light mode, white in dark — the `PlayerIconButton` base.
    static func contrast(_ opacity: CGFloat) -> NSColor {
        dynamic(light: NSColor(white: 0, alpha: opacity), dark: NSColor(white: 1, alpha: opacity))
    }
}

/// `AppAnimation` as Core Animation timings.
enum MacMotion {
    static let quick = (duration: 0.15, timing: CAMediaTimingFunction(name: .easeOut))
    static let standard = (duration: 0.25, timing: CAMediaTimingFunction(name: .easeInEaseOut))
    static let smooth = (duration: 0.35, timing: CAMediaTimingFunction(name: .easeInEaseOut))

    static var reduceMotion: Bool { Platform.isReduceMotionEnabled }

    /// Runs `changes` inside an implicit-animation group (`animator()` and
    /// layer property changes both animate).
    static func animate(duration: TimeInterval, timing: CAMediaTimingFunction,
                        _ changes: () -> Void, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reduceMotion ? 0 : duration
            context.timingFunction = timing
            context.allowsImplicitAnimation = true
            changes()
        }, completionHandler: completion)
    }
}

extension NSTextField {
    static func label(_ text: String = "", font: NSFont, color: NSColor = .labelColor,
                      lines: Int = 1) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.maximumNumberOfLines = lines
        field.lineBreakMode = .byTruncatingTail
        field.cell?.truncatesLastVisibleLine = true
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }
}
#endif
