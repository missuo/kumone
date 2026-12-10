#if os(macOS)
// `BadgeLabel` — the small outlined accent tags: `.vip` is `VIPBadge`
// ("VIP", 8.5pt bold, 3pt radius), `.quality(text)` is `QualityTag` (9pt
// semibold, 3.5pt radius). Sizes itself (intrinsic content size).
import AppKit

final class BadgeLabel: NSView {
    enum Style {
        case vip
        case quality(String)
    }

    private let label = NSTextField(labelWithString: "")
    private let padding: NSSize

    var text: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            invalidateIntrinsicContentSize()
        }
    }

    init(_ style: Style) {
        let radius: CGFloat
        let borderAlpha: CGFloat
        switch style {
        case .vip:
            label.stringValue = "VIP"
            label.font = .systemFont(ofSize: 8.5, weight: .bold)
            padding = NSSize(width: 4, height: 1)
            radius = 3
            borderAlpha = 0.8
        case .quality(let text):
            label.stringValue = text
            label.font = .systemFont(ofSize: 9, weight: .semibold)
            padding = NSSize(width: 5, height: 2)
            radius = 3.5
            borderAlpha = 0.7
        }
        super.init(frame: .zero)
        label.textColor = NativeTheme.accent
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.borderColor = NativeTheme.accent.withAlphaComponent(borderAlpha).cgColor
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let size = label.intrinsicContentSize
        return NSSize(width: ceil(size.width) + padding.width * 2 - 4,
                      height: ceil(size.height) + padding.height * 2 - 2)
    }
}
#endif
