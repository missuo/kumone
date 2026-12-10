#if os(macOS)
// `GlassBackgroundView` — the native `compatGlass(in:)`: Liquid Glass
// (`NSGlassEffectView`) on macOS 26+, an `NSVisualEffectView` material on
// macOS 15 (`.hudWindow`, within the window, as SwiftUI's
// `.ultraThinMaterial` looked). The shape is a capsule (radius follows the
// height) or a continuous rounded rect. Put content in `contentView`; an
// optional hairline stroke (`.primary.opacity(x)`, 0.5pt) sits on top.
import AppKit

final class GlassBackgroundView: NSView {
    enum Shape: Equatable {
        case capsule
        case rounded(CGFloat)
    }

    var shape: Shape { didSet { needsLayout = true } }
    /// Where content goes; it is drawn on (inside) the glass.
    let contentView = FlippedView()
    private let effectView: NSView
    private let strokeView = PassthroughView()
    private let strokeColor: NSColor?

    /// - Parameters:
    ///   - material: The pre-26 fallback material.
    ///   - strokeOpacity: `.primary.opacity(x)` hairline; nil for none.
    ///   - interactive: Liquid Glass reacts to the pointer (macOS 27+ API).
    init(shape: Shape, material: NSVisualEffectView.Material = .hudWindow,
         strokeOpacity: CGFloat? = nil, interactive: Bool = false) {
        self.shape = shape
        strokeColor = strokeOpacity.map { NSColor.primary($0) }
        if #available(macOS 26.0, *), !Self.forcesMaterialFallback {
            let glass = NSGlassEffectView()
            glass.contentView = contentView
            // `effectIsInteractive` is new in the macOS 27 SDK (Swift 6.4);
            // CI's Xcode 26 doesn't know it.
            #if compiler(>=6.4)
            if #available(macOS 27.0, *) { glass.effectIsInteractive = interactive }
            #endif
            effectView = glass
        } else {
            let visual = NSVisualEffectView()
            visual.material = material
            visual.blendingMode = .withinWindow
            visual.state = .active
            visual.wantsLayer = true
            visual.layer?.masksToBounds = true
            visual.layer?.cornerCurve = .continuous
            visual.addSubview(contentView)
            effectView = visual
        }
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(effectView)
        if strokeColor != nil {
            strokeView.wantsLayer = true
            strokeView.layer?.cornerCurve = .continuous
            strokeView.layer?.borderWidth = 0.5
            addSubview(strokeView)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// DEBUG: `KUMONE_DEBUG_MATERIALS=1` draws the pre-26 material instead of
    /// Liquid Glass, whose content offscreen snapshots cannot capture.
    static let forcesMaterialFallback: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["KUMONE_DEBUG_MATERIALS"] == "1"
        #else
        return false
        #endif
    }()

    var cornerRadius: CGFloat {
        switch shape {
        case .capsule: return min(bounds.width, bounds.height) / 2
        case .rounded(let radius): return radius
        }
    }

    override func layout() {
        super.layout()
        effectView.frame = bounds
        contentView.frame = bounds
        let radius = cornerRadius
        if #available(macOS 26.0, *), let glass = effectView as? NSGlassEffectView {
            glass.cornerRadius = radius
        } else {
            effectView.layer?.cornerRadius = radius
        }
        strokeView.frame = bounds
        strokeView.layer?.cornerRadius = radius
        updateStroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStroke()
    }

    private func updateStroke() {
        guard let strokeColor else { return }
        strokeView.layer?.borderColor = resolvedCGColor(strokeColor)
    }
}
#endif
