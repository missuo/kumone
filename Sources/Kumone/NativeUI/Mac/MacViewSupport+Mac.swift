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
// - `NSView.setDropShadow(…)`: SwiftUI's `.shadow(color:radius:x:y:)` on a
//   layer-backed view (see the note there: never set the backing layer's
//   shadow properties directly).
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

extension NSView {
    /// SwiftUI's `.shadow(color:radius:x:y:)`: `y` > 0 falls below the view.
    ///
    /// Goes through `NSView.shadow` because AppKit resets a backing layer's
    /// shadow colour/opacity/radius/offset from that property whenever the
    /// view joins a superview — shadows set on `layer` in an initializer
    /// silently vanish. Offsets account for flipped views, whose layers are
    /// geometry-flipped and take y downwards (a negative y there lifts the
    /// shadow above the view). A `layer.shadowPath` set from `layout()` is
    /// kept. `opacity` 0 removes the shadow.
    func setDropShadow(_ color: NSColor = .black, opacity: CGFloat, radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) {
        wantsLayer = true
        guard opacity > 0 else {
            shadow = nil
            return
        }
        let dropShadow = NSShadow()
        dropShadow.shadowColor = color.withAlphaComponent(color.alphaComponent * opacity)
        dropShadow.shadowBlurRadius = radius
        dropShadow.shadowOffset = NSSize(width: x, height: isFlipped ? y : -y)
        shadow = dropShadow
    }
}

extension NSView {
    /// Fades a hover lift's drop shadow (`setDropShadow`) in or out over
    /// `duration`; once faded out the shadow is removed, so a reused view
    /// never brings it back when AppKit re-applies `shadow`.
    func setLiftShadow(_ lifted: Bool, opacity: CGFloat, radius: CGFloat, y: CGFloat, duration: TimeInterval) {
        let shown = layer?.presentation()?.shadowOpacity ?? (shadow == nil ? 0 : layer?.shadowOpacity ?? 0)
        if lifted || shadow != nil { setDropShadow(opacity: opacity, radius: radius, y: y) }
        guard let layer else { return }
        layer.removeAnimation(forKey: "lift")
        let target: Float = lifted ? 1 : 0
        layer.shadowOpacity = target
        guard duration > 0, shown != target else {
            if !lifted { shadow = nil }
            return
        }
        let fade = CABasicAnimation(keyPath: "shadowOpacity")
        fade.fromValue = shown
        fade.toValue = target
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.layer?.shadowOpacity == 0 else { return }
            self.shadow = nil
        }
        layer.add(fade, forKey: "lift")
        CATransaction.commit()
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
