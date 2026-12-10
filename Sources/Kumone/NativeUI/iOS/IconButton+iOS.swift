#if os(iOS)
import UIKit

/// Borderless SF Symbol button with the app's `PressableButtonStyle` feedback
/// (scale 0.9 and 70% opacity while pressed) and a fixed square hit area.
final class IconButton: UIControl {
    private let symbolView = UIImageView()
    private let hitSize: CGFloat
    private var pointSize: CGFloat
    private var weight: UIImage.SymbolWeight
    /// Opacity while disabled (SwiftUI pages dimmed disabled transport buttons to 0.35).
    var disabledAlpha: CGFloat = 0.35 { didSet { updateAlpha() } }

    init(symbol: String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .regular,
         tint: UIColor = .label, hitSize: CGFloat = 44) {
        self.hitSize = hitSize
        self.pointSize = pointSize
        self.weight = weight
        super.init(frame: .zero)
        tintColor = tint
        symbolView.contentMode = .center
        symbolView.isUserInteractionEnabled = false
        symbolView.frame = bounds
        symbolView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(symbolView)
        setSymbol(symbol)
        isAccessibilityElement = true
        accessibilityTraits = .button
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: hitSize),
            heightAnchor.constraint(equalToConstant: hitSize),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setSymbol(_ name: String) {
        let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        symbolView.image = UIImage(systemName: name, withConfiguration: configuration)
    }

    override var intrinsicContentSize: CGSize { CGSize(width: hitSize, height: hitSize) }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let pressed = isHighlighted
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.symbolView.transform = pressed ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
                self.updateAlpha()
            }
        }
    }

    override var isEnabled: Bool {
        didSet {
            updateAlpha()
            accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
        }
    }

    private func updateAlpha() {
        if !isEnabled {
            alpha = disabledAlpha
        } else {
            alpha = isHighlighted ? 0.7 : 1
        }
    }
}
#endif
