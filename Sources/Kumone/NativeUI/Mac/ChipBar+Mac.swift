#if os(macOS)
// Filter chips for the native macOS pages (the SwiftUI `ChipButtonStyle`).
//
// - `ChipButton`: a capsule label (12pt; semibold white on the accent when
//   selected, medium on `.primary.opacity(0.06)` otherwise, 0.1 on hover),
//   12×6 padding, 1.03 hover / 0.95 press scale.
// - `ChipBar`: a horizontally scrolling row of chips with the resting
//   inset inside the scroll; `onSelect` reports the tapped chip's value.
import AppKit

final class ChipButton: PressableControl {
    private let label = NSTextField.label(font: .systemFont(ofSize: 12, weight: .medium))
    var isSelected = false { didSet { if isSelected != oldValue { updateStyle(animated: true) } } }

    init(title: String) {
        super.init(frame: .zero)
        pressScale = 0.95
        pressedOpacity = 1
        label.stringValue = title
        label.alignment = .center
        addSubview(label)
        // Sized by the semibold title, so selecting a chip never resizes it.
        let width = textSize.width
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.widthAnchor.constraint(equalToConstant: width + 4),
            widthAnchor.constraint(equalToConstant: width + 24),
            heightAnchor.constraint(equalToConstant: textSize.height + 12),
        ])
        layer?.cornerCurve = .continuous
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
        setAccessibilityLabel(title)
        updateStyle(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static var height: CGFloat {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        return ceil(font.ascender - font.descender) + 12
    }

    private var textSize: NSSize {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let size = (label.stringValue as NSString).size(withAttributes: [.font: font])
        return NSSize(width: ceil(size.width), height: ceil(font.ascender - font.descender))
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        if isHovering, !isPressed {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyScaleTransform(1.03)
            CATransaction.commit()
        }
    }

    override func hoverDidChange() { updateStyle(animated: true) }

    override func performPress() {
        super.performPress()
        updateStyle(animated: true)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStyle(animated: false)
    }

    private func updateStyle(animated: Bool) {
        label.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .medium)
        label.textColor = isSelected ? .white : .labelColor
        label.alignment = .center
        let fill: NSColor = isSelected ? NativeTheme.accent : .primary(isHovering ? 0.1 : 0.06)
        setAccessibilityValue(isSelected ? String(localized: "已选择") : nil)
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && !MacMotion.reduceMotion ? 0.3 : 0)
        CATransaction.setDisableActions(!animated || MacMotion.reduceMotion)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.3, 1.2, 0.4, 1))
        layer?.backgroundColor = resolvedCGColor(fill)
        if !isPressed { applyScaleTransform(isHovering ? 1.03 : 1) }
        CATransaction.commit()
    }
}

final class ChipBar<Value: Hashable>: NSView {
    var onSelect: ((Value) -> Void)?
    private let scrollView = HorizontalScrollView()
    private let row = NSStackView()
    private var chips: [(value: Value, button: ChipButton)] = []

    init(items: [(value: Value, title: String)], inset: CGFloat = Theme.Layout.contentInset) {
        super.init(frame: .zero)
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 2, left: inset, bottom: 2, right: inset)
        row.translatesAutoresizingMaskIntoConstraints = false
        for item in items {
            let chip = ChipButton(title: item.title)
            chip.onPress = { [weak self] in self?.onSelect?(item.value) }
            row.addArrangedSubview(chip)
            chips.append((item.value, chip))
        }
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(row)
        scrollView.documentView = document
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            row.topAnchor.constraint(equalTo: document.topAnchor),
            row.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
            document.widthAnchor.constraint(greaterThanOrEqualTo: scrollView.contentView.widthAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 4 + ChipButton.height),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setSelection(_ value: Value) {
        for chip in chips { chip.button.isSelected = chip.value == value }
    }
}
#endif
