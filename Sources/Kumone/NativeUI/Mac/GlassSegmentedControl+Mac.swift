#if os(macOS)
// `GlassSegmentedControl` — the app's one top tab / segment switcher. On
// macOS 26 a Liquid Glass capsule track (`GlassBackgroundView`) with a
// selection capsule that slides between segments on a snappy spring
// (Reduce Motion: a crossfade), a hover highlight on unselected segments,
// SF Symbol + text segments, ←/→ when focused, and a VoiceOver radio group.
// It is as wide as its labels (a wider frame shares the extra equally).
// On macOS 15 it is the standard `NSSegmentedControl`.
import AppKit

final class GlassSegmentedControl: NSView, HoverSyncing {
    struct Segment: Equatable {
        var title: String
        var symbol: String?

        init(_ title: String, symbol: String? = nil) {
            self.title = title
            self.symbol = symbol
        }
    }

    var segments: [Segment] { didSet { if segments != oldValue { rebuild() } } }
    /// Setting it moves the selection without sending the action.
    var selectedSegment: Int {
        didSet {
            guard selectedSegment != oldValue else { return }
            fallback?.selectedSegment = selectedSegment
            updateSelection(animated: window != nil)
        }
    }
    weak var target: AnyObject?
    var action: Selector?
    /// Called with the new index after the user changes the selection.
    var onChange: ((Int) -> Void)?
    var isEnabled = true {
        didSet {
            fallback?.isEnabled = isEnabled
            alphaValue = isEnabled || fallback != nil ? 1 : 0.5
            if !isEnabled { hovered = nil }
        }
    }

    let controlSize: NSControl.ControlSize
    private let fallback: NSSegmentedControl?
    private let track: GlassBackgroundView?
    private let selectionLayer = CALayer()
    private let hoverLayer = CALayer()
    private var segmentViews: [SegmentView] = []
    private var hovered: Int? {
        didSet {
            guard hovered != oldValue else { return }
            HoverSync.track(self, hovering: hovered != nil)
            updateHover()
        }
    }
    private var pressed: Int?

    /// Height and font follow the system segmented control's macOS 26
    /// metrics (small 20pt / 11pt, regular 24pt / 13pt, large 28pt / 13pt).
    private var height: CGFloat {
        switch controlSize {
        case .mini: return 16
        case .small: return 20
        case .large: return 28
        case .extraLarge: return 36
        default: return 24
        }
    }
    private var fontSize: CGFloat { controlSize == .small || controlSize == .mini ? 11 : 13 }
    private var padding: CGFloat { controlSize == .small || controlSize == .mini ? 10 : 12 }
    private static let inset: CGFloat = 2

    init(segments: [Segment], selected: Int = 0, controlSize: NSControl.ControlSize = .regular) {
        self.segments = segments
        selectedSegment = selected
        self.controlSize = controlSize
        if #available(macOS 26.0, *) {
            fallback = nil
            track = GlassBackgroundView(shape: .capsule)
        } else {
            fallback = NSSegmentedControl()
            track = nil
        }
        super.init(frame: .zero)
        if let fallback {
            fallback.trackingMode = .selectOne
            fallback.controlSize = controlSize
            fallback.target = self
            fallback.action = #selector(fallbackChanged)
            fallback.translatesAutoresizingMaskIntoConstraints = false
            addPinned(fallback)
        } else if let track {
            addSubview(track)
            track.contentView.wantsLayer = true
            hoverLayer.opacity = 0
            track.contentView.layer?.addSublayer(hoverLayer)
            track.contentView.layer?.addSublayer(selectionLayer)
            setAccessibilityElement(true)
            setAccessibilityRole(.radioGroup)
        }
        rebuild()
    }

    convenience init(titles: [String], selected: Int = 0, controlSize: NSControl.ControlSize = .regular) {
        self.init(segments: titles.map { Segment($0) }, selected: selected, controlSize: controlSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func setAccessibilityIdentifier(_ identifier: String?) {
        super.setAccessibilityIdentifier(identifier)
        fallback?.setAccessibilityIdentifier(identifier)
    }

    // MARK: Building

    private func rebuild() {
        if let fallback {
            fallback.segmentCount = segments.count
            for (index, segment) in segments.enumerated() {
                fallback.setLabel(segment.title, forSegment: index)
                fallback.setImage(segment.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) },
                                  forSegment: index)
                fallback.setWidth(0, forSegment: index)
            }
            fallback.selectedSegment = selectedSegment
            invalidateIntrinsicContentSize()
            return
        }
        segmentViews.forEach { $0.removeFromSuperview() }
        segmentViews = segments.enumerated().map { index, segment in
            let view = SegmentView(segment: segment, fontSize: fontSize, owner: self, index: index)
            track?.contentView.addSubview(view)
            return view
        }
        setAccessibilityChildren(segmentViews)
        invalidateIntrinsicContentSize()
        needsLayout = true
        updateSelection(animated: false)
    }

    private func naturalWidth(_ index: Int) -> CGFloat {
        ceil(segmentViews[index].contentWidth) + padding * 2
    }

    override var intrinsicContentSize: NSSize {
        if let fallback { return fallback.intrinsicContentSize }
        let widths = segmentViews.indices.map(naturalWidth)
        return NSSize(width: widths.reduce(0, +) + Self.inset * 2, height: height)
    }

    /// Segment frames in the track's (flipped) coordinates.
    private func segmentFrames() -> [NSRect] {
        let widths = segmentViews.indices.map(naturalWidth)
        let natural = widths.reduce(0, +)
        let extra = segmentViews.isEmpty ? 0 : max(0, bounds.width - Self.inset * 2 - natural) / CGFloat(widths.count)
        var x = Self.inset
        return widths.map { width in
            defer { x += width + extra }
            return NSRect(x: x, y: Self.inset, width: width + extra, height: bounds.height - Self.inset * 2)
        }
    }

    override func layout() {
        super.layout()
        guard let track else { return }
        track.frame = bounds
        for (view, frame) in zip(segmentViews, segmentFrames()) { view.frame = frame }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeSelection()
        updateHover()
        CATransaction.commit()
        updateColors()
    }

    // MARK: Selection

    private func placeSelection() {
        let frames = segmentFrames()
        guard frames.indices.contains(selectedSegment) else {
            selectionLayer.opacity = 0
            return
        }
        selectionLayer.opacity = 1
        selectionLayer.frame = frames[selectedSegment]
        selectionLayer.cornerRadius = frames[selectedSegment].height / 2
    }

    private func updateSelection(animated: Bool) {
        for (index, view) in segmentViews.enumerated() { view.isSelected = index == selectedSegment }
        guard track != nil else { return }
        updateHover()
        guard animated, selectionLayer.opacity > 0, selectionLayer.bounds.width > 0 else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            placeSelection()
            CATransaction.commit()
            return
        }
        let from = selectionLayer.presentation() ?? selectionLayer
        let fromPosition = from.position, fromBounds = from.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeSelection()
        if MacMotion.reduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            track?.contentView.layer?.add(fade, forKey: "selectionFade")
        } else {
            // A snappy spring (response 0.3, damping fraction 0.85).
            let response = 0.3, dampingFraction = 0.85
            for (key, value) in [("position", NSValue(point: fromPosition)), ("bounds", NSValue(rect: fromBounds))] {
                let spring = CASpringAnimation(keyPath: key)
                spring.mass = 1
                spring.stiffness = pow(2 * .pi / response, 2)
                spring.damping = 4 * .pi * dampingFraction / response
                spring.fromValue = value
                spring.duration = spring.settlingDuration
                selectionLayer.add(spring, forKey: key)
            }
        }
        CATransaction.commit()
    }

    fileprivate func userSelect(_ index: Int) {
        guard isEnabled, segments.indices.contains(index), index != selectedSegment else { return }
        selectedSegment = index
        sendChange()
    }

    #if DEBUG
    /// The debug hooks' click; `slow` plays the slide at a tenth of the speed.
    func debugSelect(_ index: Int, slow: Bool) {
        if slow {
            selectionLayer.speed = 0.1
            track?.contentView.layer?.speed = 0.1
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                self?.selectionLayer.speed = 1
                self?.track?.contentView.layer?.speed = 1
            }
        }
        userSelect(index)
    }
    #endif

    private func sendChange() {
        onChange?(selectedSegment)
        if let action { NSApp.sendAction(action, to: target, from: self) }
    }

    @objc private func fallbackChanged() {
        guard let fallback, fallback.selectedSegment != selectedSegment else { return }
        selectedSegment = fallback.selectedSegment
        sendChange()
    }

    // MARK: Appearance

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        guard track != nil else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The selected segment's capsule: a white lens in light mode, a
        // brighter tint of the glass in dark mode.
        selectionLayer.backgroundColor = NSColor(white: 1, alpha: dark ? 0.2 : 0.92).cgColor
        selectionLayer.shadowColor = NSColor.black.cgColor
        selectionLayer.shadowOpacity = dark ? 0 : 0.18
        selectionLayer.shadowRadius = 3
        selectionLayer.shadowOffset = CGSize(width: 0, height: -1)
        selectionLayer.borderWidth = 0.5
        selectionLayer.borderColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.12 : 0.06).cgColor
        hoverLayer.backgroundColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.08 : 0.05).cgColor
        CATransaction.commit()
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard track != nil else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp,
                                                              .inVisibleRect], owner: self))
    }

    func syncHover(chain: Set<ObjectIdentifier>, point: NSPoint?) {
        guard isEnabled, track != nil, let point, chain.contains(ObjectIdentifier(self)) else { return hovered = nil }
        hovered = index(atWindowPoint: point)
    }

    private func index(at event: NSEvent) -> Int? { index(atWindowPoint: event.locationInWindow) }

    private func index(atWindowPoint windowPoint: NSPoint) -> Int? {
        let point = convert(windowPoint, from: nil)
        return segmentFrames().firstIndex { $0.insetBy(dx: 0, dy: -Self.inset).contains(point) }
    }

    override func mouseMoved(with event: NSEvent) { hovered = isEnabled ? index(at: event) : nil }
    override func mouseEntered(with event: NSEvent) { hovered = isEnabled ? index(at: event) : nil }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    private func updateHover() {
        guard track != nil else { return }
        let frames = segmentFrames()
        let show = hovered.map { $0 != selectedSegment && frames.indices.contains($0) } ?? false
        if show, let hovered {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hoverLayer.frame = frames[hovered]
            hoverLayer.cornerRadius = frames[hovered].height / 2
            CATransaction.commit()
        }
        hoverLayer.opacity = show ? 1 : 0
    }

    override func mouseDown(with event: NSEvent) {
        guard track != nil, isEnabled else { return super.mouseDown(with: event) }
        pressed = index(at: event)
        if let pressed { segmentViews[pressed].isPressed = true }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        segmentViews[pressed].isPressed = index(at: event) == pressed
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed else { return super.mouseUp(with: event) }
        self.pressed = nil
        segmentViews[pressed].isPressed = false
        if index(at: event) == pressed { userSelect(pressed) }
    }

    // MARK: Keyboard

    override var acceptsFirstResponder: Bool { track != nil && isEnabled }
    override var canBecomeKeyView: Bool { acceptsFirstResponder && NSApp.isFullKeyboardAccessEnabled }

    override func becomeFirstResponder() -> Bool {
        noteFocusRingMaskChanged()
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        noteFocusRingMaskChanged()
        return super.resignFirstResponder()
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }

    override func keyDown(with event: NSEvent) {
        guard track != nil else { return super.keyDown(with: event) }
        switch event.specialKey {
        case .leftArrow: userSelect(selectedSegment - 1)
        case .rightArrow: userSelect(selectedSegment + 1)
        default: super.keyDown(with: event)
        }
    }

    // MARK: Segment

    /// One segment's symbol and title; a VoiceOver radio button.
    private final class SegmentView: NSView {
        let index: Int
        weak var owner: GlassSegmentedControl?
        private let stack = NSStackView()
        private let label: NSTextField
        private let icon: NSImageView?

        var isSelected = false { didSet { updateTint() } }
        var isPressed = false { didSet { updateTint() } }

        var contentWidth: CGFloat { stack.fittingSize.width }

        init(segment: Segment, fontSize: CGFloat, owner: GlassSegmentedControl, index: Int) {
            self.index = index
            self.owner = owner
            label = NSTextField.label(segment.title, font: .systemFont(ofSize: fontSize, weight: .medium))
            icon = segment.symbol.map {
                let view = NSImageView(image: NSImage(systemSymbolName: $0, accessibilityDescription: nil) ?? NSImage())
                view.symbolConfiguration = .init(pointSize: fontSize, weight: .medium)
                return view
            }
            super.init(frame: .zero)
            stack.orientation = .horizontal
            stack.spacing = 4
            if let icon { stack.addArrangedSubview(icon) }
            stack.addArrangedSubview(label)
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            setAccessibilityElement(true)
            setAccessibilityRole(.radioButton)
            setAccessibilityLabel(segment.title)
            updateTint()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        // Clicks go to the control, which tracks across segments.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func updateTint() {
            let color: NSColor = isSelected ? .labelColor : .secondaryLabelColor
            label.textColor = color
            icon?.contentTintColor = color
            alphaValue = isPressed ? 0.6 : 1
            setAccessibilityValue(NSNumber(value: isSelected ? 1 : 0))
        }

        override func isAccessibilitySelected() -> Bool { isSelected }

        override func accessibilityPerformPress() -> Bool {
            owner?.userSelect(index)
            return true
        }
    }
}
#endif
