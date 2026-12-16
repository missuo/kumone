#if os(macOS)
// SwiftUI's `Form { Section { … } }.formStyle(.grouped)` in AppKit, for the
// Settings window and its sub-pages:
//
// - `FormScrollView`: the scrolling page; `add(_:)` appends sections.
// - `FormSection`: a bold header, the rounded group box, an optional footer.
//   It hides itself while none of its rows is visible.
// - `FormRow` and its kinds — `FormControlRow` (title, optional subtitle,
//   trailing control), `FormCaptionRow` (a `.caption` text row),
//   `FormNavigationRow` (icon, title, value, chevron; pushes a page),
//   `FormValueRow` (`LabeledContent`). Rows are separated by hairlines that
//   follow visibility: hide a row with `isHidden` and the separators and the
//   section adjust.
// - `FormSwitch`, `FormPopUp`, `FormButton`, `FormTextField`: the controls,
//   with closures.
import AppKit
import Combine

enum FormMetrics {
    static let pageInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    /// Box bottom to the next section's header (measured off SwiftUI).
    static let sectionSpacing: CGFloat = 28
    static let headerSpacing: CGFloat = 9
    static let footerSpacing: CGFloat = 6
    static let rowInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    static let rowMinHeight: CGFloat = 22
    static var boxRadius: CGFloat {
        if #available(macOS 26.0, *) { return 12 }
        return 6
    }
    static let bodyFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    static let captionFont = NSFont.systemFont(ofSize: 10)
    static let headerFont = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
    static let boxFill = NSColor.dynamic(light: NSColor(white: 0, alpha: 0.03), dark: NSColor(white: 1, alpha: 0.05))
    /// macOS 26 draws the groups without an outline.
    static var boxStroke: NSColor {
        if #available(macOS 26.0, *) { return .clear }
        return .dynamic(light: NSColor(white: 0, alpha: 0.07), dark: NSColor(white: 1, alpha: 0.07))
    }
}

// MARK: - Page

/// A scrolling grouped form. Sections stack top to bottom at the window's
/// width; the document grows with them.
final class FormScrollView: NSScrollView {
    let stack = NSStackView()
    private let document = FlippedView()

    init(insets: NSEdgeInsets = FormMetrics.pageInsets) {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = FormMetrics.sectionSpacing
        stack.setHuggingPriority(.required, for: .vertical)
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addPinned(stack, insets: insets)
        documentView = document
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: contentView.topAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func add(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    func scrollToTop() {
        contentView.scroll(to: .zero)
        reflectScrolledClipView(contentView)
    }
}

// MARK: - Section

final class FormSection: NSView {
    let box = FormBox()
    private let headerLabel = NSTextField.label(font: FormMetrics.headerFont)
    private let footerLabel = FormWrappingLabel(font: FormMetrics.captionFont, color: .secondaryLabelColor)
    private let stack = NSStackView()

    init(_ header: String? = nil, footer: String? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = FormMetrics.headerSpacing
        addPinned(stack)
        headerLabel.stringValue = header ?? ""
        headerLabel.isHidden = header == nil
        headerLabel.setAccessibilityRole(.staticText)
        stack.addArrangedSubview(headerLabel)
        stack.addArrangedSubview(box)
        stack.addArrangedSubview(footerLabel)
        stack.setCustomSpacing(FormMetrics.footerSpacing, after: box)
        NSLayoutConstraint.activate([
            headerLabel.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: FormMetrics.rowInsets.left),
            headerLabel.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor),
            box.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footerLabel.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: FormMetrics.rowInsets.left),
            footerLabel.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -FormMetrics.rowInsets.right),
        ])
        self.footer = footer
        box.onVisibleRowsChange = { [weak self] visible in self?.isHidden = !visible }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var header: String? {
        get { headerLabel.isHidden ? nil : headerLabel.stringValue }
        set {
            headerLabel.stringValue = newValue ?? ""
            headerLabel.isHidden = newValue == nil
        }
    }

    var footer: String? {
        get { footerLabel.isHidden ? nil : footerLabel.stringValue }
        set {
            footerLabel.stringValue = newValue ?? ""
            footerLabel.isHidden = newValue?.isEmpty ?? true
        }
    }

    @discardableResult
    func add<Row: FormRow>(_ row: Row) -> Row {
        box.add(row)
        return row
    }
}

/// The rounded group background holding a section's rows.
final class FormBox: NSView {
    private let stack = NSStackView()
    private(set) var rows: [FormRow] = []
    var onVisibleRowsChange: ((Bool) -> Void)?
    private var lastVisible: Bool?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = FormMetrics.boxRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        addPinned(stack)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func add(_ row: FormRow) {
        rows.append(row)
        row.box = self
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        rowsDidChange()
    }

    /// Separators go between visible rows only.
    func rowsDidChange() {
        var first = true
        for row in rows where !row.isHidden {
            row.showsSeparator = !first
            first = false
        }
        let visible = !first
        if visible != lastVisible {
            lastVisible = visible
            onVisibleRowsChange?(visible)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        layer?.backgroundColor = resolvedCGColor(FormMetrics.boxFill)
        layer?.borderColor = resolvedCGColor(FormMetrics.boxStroke)
    }
}

// MARK: - Rows

/// One row of a group box: content inset like SwiftUI's form rows, with a
/// hairline above it when another visible row precedes it.
class FormRow: NSView {
    weak var box: FormBox?
    let contentInsets: NSEdgeInsets
    private let separator = NSBox()

    var showsSeparator = false {
        didSet { separator.isHidden = !showsSeparator }
    }

    override var isHidden: Bool {
        didSet { if oldValue != isHidden { box?.rowsDidChange() } }
    }

    init(insets: NSEdgeInsets = FormMetrics.rowInsets) {
        contentInsets = insets
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        separator.boxType = .separator
        separator.isHidden = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: FormMetrics.rowInsets.left),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -FormMetrics.rowInsets.right),
        ])
    }

    /// A row around an arbitrary content view.
    convenience init(content: NSView, insets: NSEdgeInsets = FormMetrics.rowInsets) {
        self.init(insets: insets)
        setContent(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setContent(_ content: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content, positioned: .below, relativeTo: separator)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: contentInsets.left),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -contentInsets.right),
            content.topAnchor.constraint(equalTo: topAnchor, constant: contentInsets.top),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -contentInsets.bottom),
            heightAnchor.constraint(greaterThanOrEqualToConstant:
                FormMetrics.rowMinHeight + contentInsets.top + contentInsets.bottom),
        ])
    }
}

/// Title (and optional caption under it) on the left, a control on the right.
final class FormControlRow: FormRow {
    let titleLabel = FormWrappingLabel(font: FormMetrics.bodyFont)
    let subtitleLabel = FormWrappingLabel(font: FormMetrics.captionFont, color: .secondaryLabelColor)
    let iconView = NSImageView()
    private(set) var accessory: NSView?
    private let accessorySlot = NSStackView()
    private let texts = NSStackView()

    init(_ title: String, subtitle: String? = nil, symbol: String? = nil, accessory: NSView? = nil) {
        super.init(insets: FormMetrics.rowInsets)
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = subtitle == nil
        texts.setViews([titleLabel, subtitleLabel], in: .leading)
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 4
        // The texts take all the width the accessory leaves, and the labels
        // span it: a wrapping label sized from its own text settles on
        // whatever width it was first laid out at, and a subtitle first laid
        // out narrow stayed a column a few characters wide (#255).
        texts.setHuggingPriority(.init(1), for: .horizontal)
        texts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.wrapsToOwnWidth = false
        subtitleLabel.wrapsToOwnWidth = false
        iconView.isHidden = symbol == nil
        if let symbol { setSymbol(symbol) }
        iconView.fixLabelIconWidth()
        accessorySlot.setContentHuggingPriority(.required, for: .horizontal)
        accessorySlot.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [iconView, texts, accessorySlot])
        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 8
        row.setCustomSpacing(16, after: texts)
        setContent(row)
        if let accessory { setAccessory(accessory) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // The labels wrap at the width the texts column has.
        let width = texts.bounds.width
        guard width > 0 else { return }
        for label in [titleLabel, subtitleLabel] where abs(label.preferredMaxLayoutWidth - width) > 0.5 {
            label.preferredMaxLayoutWidth = width
            label.invalidateIntrinsicContentSize()
        }
    }

    func setSymbol(_ name: String) {
        iconView.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        iconView.contentTintColor = NativeTheme.accent
        iconView.isHidden = false
    }

    func setAccessory(_ view: NSView?) {
        accessory?.removeFromSuperview()
        accessory = view
        if let view { accessorySlot.addArrangedSubview(view) }
    }

    var subtitle: String? {
        get { subtitleLabel.isHidden ? nil : subtitleLabel.stringValue }
        set {
            subtitleLabel.stringValue = newValue ?? ""
            subtitleLabel.isHidden = newValue?.isEmpty ?? true
        }
    }
}

/// A `.caption` secondary text row (SwiftUI forms give each `Text` its own row).
final class FormCaptionRow: FormRow {
    let label: FormWrappingLabel

    init(_ text: String, color: NSColor = .secondaryLabelColor, font: NSFont = FormMetrics.captionFont) {
        label = FormWrappingLabel(font: font, color: color)
        label.stringValue = text
        super.init(insets: FormMetrics.rowInsets)
        setContent(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }
}

/// `LabeledContent(title, value:)`: title left, secondary value right.
final class FormValueRow: FormRow {
    let titleLabel = NSTextField.label(font: FormMetrics.bodyFont)
    let valueLabel = NSTextField.label(font: FormMetrics.bodyFont, color: .secondaryLabelColor)
    let iconView = NSImageView()

    init(_ title: String, value: String = "", symbol: String? = nil) {
        super.init(insets: FormMetrics.rowInsets)
        titleLabel.stringValue = title
        valueLabel.stringValue = value
        valueLabel.alignment = .right
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        iconView.isHidden = symbol == nil
        if let symbol {
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
            iconView.contentTintColor = NativeTheme.accent
        }
        iconView.fixLabelIconWidth()
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [iconView, titleLabel, spacer, valueLabel])
        row.alignment = .centerY
        row.spacing = 8
        setContent(row)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var value: String {
        get { valueLabel.stringValue }
        set { valueLabel.stringValue = newValue; updateAccessibility() }
    }

    private func updateAccessibility() {
        setAccessibilityLabel("\(titleLabel.stringValue), \(valueLabel.stringValue)")
    }
}

/// A `NavigationLink` row: icon, title, optional value, chevron. The whole
/// row is the target.
final class FormNavigationRow: FormRow {
    var onPress: (() -> Void)?
    let titleLabel = NSTextField.label(font: FormMetrics.bodyFont)
    let valueLabel = NSTextField.label(font: FormMetrics.bodyFont, color: .secondaryLabelColor)
    private let iconView = NSImageView()
    private let chevron = NSImageView()
    private var pressed = false { didSet { updateHighlight() } }

    init(_ title: String, symbol: String? = nil, value: String? = nil, action: (() -> Void)? = nil) {
        onPress = action
        super.init(insets: FormMetrics.rowInsets)
        wantsLayer = true
        titleLabel.stringValue = title
        valueLabel.stringValue = value ?? ""
        valueLabel.isHidden = value == nil
        if let symbol {
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
            iconView.contentTintColor = NativeTheme.accent
        } else {
            iconView.isHidden = true
        }
        iconView.fixLabelIconWidth()
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        chevron.contentTintColor = .tertiaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [iconView, titleLabel, spacer, valueLabel, chevron])
        row.alignment = .centerY
        row.spacing = 8
        setContent(row)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var value: String? {
        get { valueLabel.isHidden ? nil : valueLabel.stringValue }
        set {
            valueLabel.stringValue = newValue ?? ""
            valueLabel.isHidden = newValue == nil
            setAccessibilityValue(newValue)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) {
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { onPress?() }
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    private func updateHighlight() {
        layer?.backgroundColor = pressed ? resolvedCGColor(.primary(0.06)) : nil
    }
}

// MARK: - Controls

/// A form toggle: the small switch SwiftUI's grouped form draws, in the app's
/// red as SwiftUI's `.tint` drew it. `NSSwitch` only knows the system accent
/// (blue unless the user picked otherwise), so it is drawn here (#255): the
/// track and knob of the mini `NSSwitch` — a pill knob on macOS 26, a round
/// one before.
final class FormSwitch: NSControl {
    var onChange: ((Bool) -> Void)?

    private let track = CALayer()
    private let knob = CALayer()
    private var on = false
    private var pressed = false
    private var dragStart: NSPoint?
    private var dragged = false
    private var stateAtMouseDown = false

    /// The mini `NSSwitch`'s size on this system (36 × 16 on macOS 26).
    private static let switchSize: NSSize = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: [],
                              backing: .buffered, defer: true)
        let probe = NSSwitch()
        probe.controlSize = .mini
        window.contentView?.addSubview(probe)
        let size = probe.intrinsicContentSize
        return size.width > 0 && size.height > 0 ? size : NSSize(width: 36, height: 16)
    }()

    init(accessibilityLabel: String? = nil, onChange: ((Bool) -> Void)? = nil) {
        self.onChange = onChange
        super.init(frame: NSRect(origin: .zero, size: Self.switchSize))
        wantsLayer = true
        layer?.addSublayer(track)
        track.addSublayer(knob)
        knob.backgroundColor = NSColor.white.cgColor
        knob.shadowColor = NSColor.black.cgColor
        knob.shadowOpacity = 0.22
        knob.shadowRadius = 1.2
        knob.shadowOffset = CGSize(width: 0, height: -0.5)
        knob.borderWidth = 0.5
        knob.borderColor = NSColor.black.withAlphaComponent(0.06).cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.switch)
        if let accessibilityLabel { setAccessibilityLabel(accessibilityLabel) }
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isOn: Bool {
        get { on }
        set { set(newValue, animated: false, notify: false) }
    }

    override var intrinsicContentSize: NSSize { Self.switchSize }
    override var isFlipped: Bool { true }

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.5 }
    }

    // MARK: Drawing

    private var trackRect: CGRect {
        let size = Self.switchSize
        return CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(),
                      width: size.width, height: size.height)
    }

    private var knobFrame: CGRect {
        let rect = trackRect
        let inset: CGFloat = 1
        let height = rect.height - 2 * inset
        var width = height
        if #available(macOS 26, *) { width = (rect.width * 0.6).rounded() }
        if pressed { width += 2 }
        let x = on ? rect.width - inset - width : inset
        return CGRect(x: x, y: inset, width: width, height: height)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyGeometry()
        CATransaction.commit()
    }

    private func applyGeometry() {
        let rect = trackRect
        track.frame = rect
        track.cornerRadius = rect.height / 2
        let frame = knobFrame
        knob.frame = frame
        knob.cornerRadius = frame.height / 2
        knob.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerWidth: frame.height / 2,
                                 cornerHeight: frame.height / 2, transform: nil)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        var off = NSColor.black.withAlphaComponent(0.1).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            off = (dark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.1)).cgColor
        }
        track.backgroundColor = on ? NativeTheme.accent.cgColor : off
    }

    private func set(_ value: Bool, animated: Bool, notify: Bool) {
        guard value != on else { return }
        on = value
        setAccessibilityValue(NSNumber(value: on ? 1 : 0))
        CATransaction.begin()
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            CATransaction.setAnimationDuration(0.2)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        applyGeometry()
        updateColors()
        CATransaction.commit()
        if notify {
            onChange?(on)
            sendAction(action, to: target)
        }
    }

    private func setPressed(_ value: Bool) {
        guard value != pressed else { return }
        pressed = value
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        applyGeometry()
        CATransaction.commit()
    }

    // MARK: Input

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        dragStart = convert(event.locationInWindow, from: nil)
        dragged = false
        stateAtMouseDown = on
        setPressed(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let point = convert(event.locationInWindow, from: nil)
        if abs(point.x - start.x) > 3 { dragged = true }
        if dragged { set(point.x > trackRect.midX, animated: true, notify: false) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = dragStart else { return }
        dragStart = nil
        setPressed(false)
        let point = convert(event.locationInWindow, from: nil)
        if dragged {
            // Dragging moved the knob already; report where it settled.
            if on != stateAtMouseDown {
                onChange?(on)
                sendAction(action, to: target)
            }
        } else if bounds.contains(point) || bounds.contains(start) && bounds.insetBy(dx: -8, dy: -8).contains(point) {
            set(!on, animated: true, notify: true)
        }
    }

    override var acceptsFirstResponder: Bool { isEnabled && NSApp.isFullKeyboardAccessEnabled }
    override var canBecomeKeyView: Bool { acceptsFirstResponder }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " {
            set(!on, animated: true, notify: true)
        } else {
            super.keyDown(with: event)
        }
    }

    override var focusRingMaskBounds: NSRect { trackRect }
    override func drawFocusRingMask() {
        let rect = trackRect
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        set(!on, animated: true, notify: true)
        return true
    }
}

/// A menu picker (`Picker` in a form): the current choice in a pop-up button.
final class FormPopUp<Value: Equatable>: NSPopUpButton {
    private(set) var options: [(title: String, value: Value)] = []
    var onSelect: ((Value) -> Void)?

    init(options: [(title: String, value: Value)], onSelect: ((Value) -> Void)? = nil) {
        self.onSelect = onSelect
        super.init(frame: .zero, pullsDown: false)
        controlSize = .regular
        // A form picker: the value and the chevrons, no bezel (macOS 26
        // draws the chevrons in their own circle, as SwiftUI's form does).
        isBordered = false
        font = FormMetrics.bodyFont
        target = self
        action = #selector(changed)
        setOptions(options)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setOptions(_ options: [(title: String, value: Value)]) {
        let current = selectedValue
        self.options = options
        removeAllItems()
        addItems(withTitles: options.map(\.title))
        if let current { select(current) }
    }

    var selectedValue: Value? {
        let index = indexOfSelectedItem
        return options.indices.contains(index) ? options[index].value : nil
    }

    func select(_ value: Value) {
        if let index = options.firstIndex(where: { $0.value == value }) { selectItem(at: index) }
    }

    @objc private func changed() {
        if let value = selectedValue { onSelect?(value) }
    }
}

/// A text field in a form row. Reports every edit as the user types, so a
/// setting does not wait for Return or for focus to leave the field.
final class FormTextField: NSTextField, NSTextFieldDelegate {
    var onChange: ((String) -> Void)?

    init(placeholder: String, width: CGFloat = 220, onChange: ((String) -> Void)? = nil) {
        self.onChange = onChange
        super.init(frame: .zero)
        font = FormMetrics.bodyFont
        controlSize = .regular
        placeholderString = placeholder
        delegate = self
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: width).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func controlTextDidChange(_ obj: Notification) {
        onChange?(stringValue)
    }
}

/// A push button with a closure. `destructive` tints the title red, as a
/// `role: .destructive` button in a form.
final class FormButton: NSButton {
    var onPress: (() -> Void)?

    init(_ title: String, destructive: Bool = false, small: Bool = false, onPress: (() -> Void)? = nil) {
        self.onPress = onPress
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .push
        controlSize = small ? .small : .regular
        font = small ? .systemFont(ofSize: NSFont.smallSystemFontSize) : FormMetrics.bodyFont
        if destructive { contentTintColor = .systemRed }
        target = self
        action = #selector(pressed)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func pressed() { onPress?() }
}

/// A wrapping label whose height follows its width under Auto Layout.
final class FormWrappingLabel: NSTextField {
    /// Off when the container sets `preferredMaxLayoutWidth` itself.
    var wrapsToOwnWidth = true

    init(font: NSFont, color: NSColor = .labelColor) {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        self.font = font
        textColor = color
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        cell?.wraps = true
        cell?.isScrollable = false
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if wrapsToOwnWidth, abs(preferredMaxLayoutWidth - bounds.width) > 0.5 {
            preferredMaxLayoutWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }
}

extension NSImageView {
    /// A `Label`'s icon column: titles line up whatever the symbol's width.
    func fixLabelIconWidth() {
        translatesAutoresizingMaskIntoConstraints = false
        imageAlignment = .alignCenter
        widthAnchor.constraint(equalToConstant: 20).isActive = true
    }
}

/// A small spinning progress indicator (`ProgressView().controlSize(.small)`).
func makeSmallSpinner() -> NSProgressIndicator {
    let spinner = NSProgressIndicator()
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isDisplayedWhenStopped = false
    spinner.translatesAutoresizingMaskIntoConstraints = false
    spinner.setContentHuggingPriority(.required, for: .horizontal)
    return spinner
}
#endif
