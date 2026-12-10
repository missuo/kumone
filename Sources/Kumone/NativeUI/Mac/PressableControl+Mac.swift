#if os(macOS)
// Buttons for the native macOS UI.
//
// - `PressableControl`: a borderless click target with the
//   `PressableButtonStyle` feel (scale 0.9 / opacity 0.7 while pressed,
//   0.15s ease-out), hover tracking (`isHovering`, `onHoverChange`), a
//   closure `onPress`, tooltip and accessibility as a button. Subclass it or
//   add subviews to it. A release outside the control does nothing.
// - `IconButton`: the `PlayerIconButton` — an SF Symbol in a 26×26 hit area,
//   accent tint when active, a 7pt rounded hover fill (0.08) / active fill
//   (0.05), 0.35 opacity when disabled.
import AppKit

class PressableControl: NSControl, HoverSyncing {
    var onPress: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?
    var pressScale: CGFloat = 0.9
    var pressedOpacity: CGFloat = 0.7
    var disabledOpacity: CGFloat = 0.35
    private(set) var isHovering = false
    private(set) var isPressed = false
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        focusRingType = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The whole control is one click target: image views and labels inside
    /// it never take the click themselves.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1 : disabledOpacity
            if !isEnabled, isHovering { setHovering(false) }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        setHovering(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovering(false)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, isHovering { setHovering(false) }
    }

    func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        HoverSync.track(self, hovering: hovering)
        hoverDidChange()
        onHoverChange?(hovering)
    }

    func syncHover(chain: Set<ObjectIdentifier>, point: NSPoint?) {
        setHovering(isEnabled && chain.contains(ObjectIdentifier(self)))
    }

    /// Override to restyle for hover.
    func hoverDidChange() {}

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        setPressed(true)
        var inside = true
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            let point = convert(next.locationInWindow, from: nil)
            inside = bounds.contains(point)
            if next.type == .leftMouseUp { break }
            setPressed(inside)
        }
        setPressed(false)
        if inside { performPress() }
    }

    func performPress() {
        onPress?()
        if let action { sendAction(action, to: target) }
    }

    private func setPressed(_ pressed: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        CATransaction.begin()
        CATransaction.setAnimationDuration(MacMotion.reduceMotion ? 0 : MacMotion.quick.duration)
        CATransaction.setAnimationTimingFunction(MacMotion.quick.timing)
        applyScaleTransform(pressed ? pressScale : 1)
        layer?.opacity = Float(pressed ? pressedOpacity : 1)
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        if !isPressed {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyScaleTransform(1)
            CATransaction.commit()
        }
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        performPress()
        return true
    }
}

final class IconButton: PressableControl {
    var symbolName: String { didSet { updateImage() } }
    var symbolSize: CGFloat { didSet { updateImage() } }
    var symbolWeight: NSFont.Weight = .medium { didSet { updateImage() } }
    var isActive = false { didSet { if isActive != oldValue { updateAppearance(animated: true) } } }
    var showsActiveBackground = true { didSet { updateAppearance(animated: false) } }
    /// Tint while inactive; `.labelColor` (SwiftUI `.primary`) by default.
    var tint: NSColor = .labelColor { didSet { updateAppearance(animated: false) } }
    var activeTint: NSColor = NativeTheme.accent { didSet { updateAppearance(animated: false) } }
    var backgroundRadius: CGFloat = 7 { didSet { updateAppearance(animated: false) } }
    /// Fill while hovered (and pressed, when `fillsWhilePressed`).
    var hoverFill: NSColor = .contrast(0.08) { didSet { updateAppearance(animated: false) } }

    private let imageView = NSImageView()
    private let box: NSSize

    init(symbol: String, size: CGFloat = 14, side: CGFloat = 26, height: CGFloat? = nil,
         help: String? = nil) {
        symbolName = symbol
        symbolSize = size
        box = NSSize(width: side, height: height ?? side)
        super.init(frame: NSRect(origin: .zero, size: box))
        imageView.imageScaling = .scaleNone
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            widthAnchor.constraint(equalToConstant: box.width),
            heightAnchor.constraint(equalToConstant: box.height),
        ])
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = backgroundRadius
        toolTip = help
        setAccessibilityLabel(help)
        updateImage()
        updateAppearance(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { box }

    private func updateImage() {
        imageView.image = NSImage.symbol(symbolName, pointSize: symbolSize, weight: symbolWeight)
    }

    override func hoverDidChange() { updateAppearance(animated: true) }

    override var isEnabled: Bool {
        didSet { updateAppearance(animated: false) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance(animated: false)
    }

    private func updateAppearance(animated: Bool) {
        imageView.contentTintColor = isActive ? activeTint : tint
        let fill: NSColor
        if isHovering, isEnabled {
            fill = hoverFill
        } else if isActive, showsActiveBackground {
            fill = .contrast(0.05)
        } else {
            fill = .clear
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && !MacMotion.reduceMotion ? MacMotion.quick.duration : 0)
        CATransaction.setDisableActions(!animated)
        layer?.cornerRadius = backgroundRadius
        layer?.backgroundColor = resolvedCGColor(fill)
        CATransaction.commit()
    }
}
#endif
