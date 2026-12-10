#if os(iOS)
import UIKit

/// The segmented device-storage bar (Kumone · other used · free) with its
/// legend, like the indicator in system Settings (`StorageCapacityBar`).
final class StorageCapacityBarView: UIView {
    private let track = TrackView()
    private let legend = UIStackView()
    private let legendItems: [UIStackView]
    private var barHeight: NSLayoutConstraint!

    override init(frame: CGRect) {
        let colors = Self.legendColors
        legendItems = [String(localized: "Kumone"), String(localized: "其他已用"), String(localized: "可用")]
            .enumerated().map { index, title in
                let dot = UIView()
                dot.backgroundColor = colors[index]
                dot.layer.cornerRadius = 3.5
                dot.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    dot.widthAnchor.constraint(equalToConstant: 7),
                    dot.heightAnchor.constraint(equalToConstant: 7),
                ])
                let label = UILabel()
                label.text = title
                label.font = .preferredFont(forTextStyle: .caption1)
                label.adjustsFontForContentSizeCategory = true
                label.textColor = .secondaryLabel
                let item = UIStackView(arrangedSubviews: [dot, label])
                item.spacing = 5
                item.alignment = .center
                return item
            }
        super.init(frame: frame)
        track.isAccessibilityElement = true
        track.accessibilityLabel = String(localized: "设备存储占用")

        legendItems.forEach(legend.addArrangedSubview)
        legend.spacing = 16
        legend.alignment = .leading

        let stack = UIStackView(arrangedSubviews: [track, legend])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        addPinnedSubview(stack)
        track.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        barHeight = track.heightAnchor.constraint(equalToConstant: UIFontMetrics(forTextStyle: .body).scaledValue(for: 18))
        barHeight.isActive = true
        updateBorder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static var legendColors: [UIColor] {
        [.systemRed, UIColor.systemGray.withAlphaComponent(0.55), UIColor.label.withAlphaComponent(0.12)]
    }

    func show(capacity: DeviceStorageCapacity, appBytes: Int64) {
        track.fractions = capacity.fractions(appBytes: appBytes)
        let format = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        track.accessibilityValue = String(localized: "已用 \(format(capacity.used))，共 \(format(capacity.total))")
        setNeedsLayout()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateBorder()
        barHeight.constant = UIFontMetrics(forTextStyle: .body).scaledValue(for: 18)
    }

    private func updateBorder() {
        track.layer.borderColor = UIColor.label.withAlphaComponent(0.06).resolvedColor(with: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // ViewThatFits: the legend in one row, else stacked.
        let rowWidth = legendItems.reduce(0) { $0 + $1.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width }
            + CGFloat(legendItems.count - 1) * 16
        let vertical = rowWidth > bounds.width
        if (legend.axis == .vertical) != vertical {
            legend.axis = vertical ? .vertical : .horizontal
            legend.spacing = vertical ? 6 : 16
        }
    }
}

/// The bar itself: Kumone, other used and free space side by side, a 1pt
/// background-coloured gap after each non-empty segment.
private final class TrackView: UIView {
    private let segments = [UIView(), UIView(), UIView()]
    private let dividers = [UIView(), UIView()]
    var fractions: [Double] = [0, 0, 1] { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        let colors: [UIColor] = [.systemRed, UIColor.systemGray.withAlphaComponent(0.45),
                                 UIColor.label.withAlphaComponent(0.04)]
        layer.cornerRadius = 4
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        clipsToBounds = true
        for (segment, color) in zip(segments, colors) {
            segment.backgroundColor = color
            addSubview(segment)
        }
        for divider in dividers {
            divider.backgroundColor = .secondarySystemGroupedBackground
            addSubview(divider)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width, height = bounds.height
        var x: CGFloat = 0
        for (index, segment) in segments.enumerated() {
            let segmentWidth = width * fractions[index]
            segment.frame = CGRect(x: x, y: 0, width: segmentWidth, height: height)
            if index < dividers.count {
                let dividerWidth = fractions[index] > 0 ? min(1, segmentWidth / 2) : 0
                dividers[index].frame = CGRect(x: x + segmentWidth - dividerWidth, y: 0, width: dividerWidth, height: height)
            }
            x += segmentWidth
        }
    }
}
#endif
