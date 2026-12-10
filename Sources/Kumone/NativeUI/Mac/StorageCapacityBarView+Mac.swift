#if os(macOS)
import AppKit

/// The segmented storage indicator of system settings (`StorageCapacityBar`):
/// Kumone in red, other used space grey, free space faint, with a legend.
/// Public API only — no private Settings-framework dependency.
final class StorageCapacityBarView: NSView {
    static let barHeight: CGFloat = 18
    private let bar = SegmentedBar()
    private let legend = NSStackView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        for (title, color) in [(String(localized: "Kumone"), NSColor.systemRed),
                               (String(localized: "其他已用"), NSColor.systemGray.withAlphaComponent(0.55)),
                               (String(localized: "可用"), NSColor.primary(0.12))] {
            legend.addArrangedSubview(LegendItem(title: title, color: color))
        }
        legend.spacing = 16
        legend.distribution = .fill
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        legend.addArrangedSubview(spacer)
        let stack = NSStackView(views: [bar, legend])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        addPinned(stack)
        NSLayoutConstraint.activate([
            bar.heightAnchor.constraint(equalToConstant: Self.barHeight),
            bar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            legend.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        bar.setAccessibilityElement(true)
        bar.setAccessibilityRole(.progressIndicator)
        bar.setAccessibilityLabel(String(localized: "设备存储占用"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ capacity: DeviceStorageCapacity, appBytes: Int64) {
        bar.fractions = capacity.fractions(appBytes: appBytes)
        let format = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        bar.setAccessibilityValue(String(localized: "已用 \(format(capacity.used))，共 \(format(capacity.total))"))
    }
}

private final class SegmentedBar: NSView {
    var fractions: [Double] = [0, 0, 1] { didSet { needsDisplay = true } }
    private let colors: [NSColor] = [.systemRed, NSColor.systemGray.withAlphaComponent(0.45), .primary(0.04)]

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = 4
        let clip = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        var x: CGFloat = 0
        for (index, fraction) in fractions.enumerated() where index < colors.count {
            let width = bounds.width * fraction
            colors[index].setFill()
            NSRect(x: x, y: 0, width: width, height: bounds.height).fill()
            // A hairline of background between segments.
            if index < fractions.count - 1, fraction > 0 {
                NSColor.windowBackgroundColor.setFill()
                let line = min(1, width / 2)
                NSRect(x: x + width - line, y: 0, width: line, height: bounds.height).fill()
            }
            x += width
        }
        NSGraphicsContext.restoreGraphicsState()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
        border.lineWidth = 0.5
        NSColor.primary(0.06).setStroke()
        border.stroke()
    }
}

private final class LegendItem: NSStackView {
    init(title: String, color: NSColor) {
        super.init(frame: .zero)
        let dot = DotView(color: color)
        let label = NSTextField.label(title, font: FormMetrics.captionFont, color: .secondaryLabelColor)
        addArrangedSubview(dot)
        addArrangedSubview(label)
        spacing = 5
        alignment = .centerY
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private final class DotView: NSView {
    private let color: NSColor
    init(color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 7).isActive = true
        heightAnchor.constraint(equalToConstant: 7).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}
#endif
