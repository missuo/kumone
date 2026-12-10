#if os(iOS)
import UIKit

/// The accent-gradient capsule button (`Theme.accentGradient` in a
/// `Capsule`) with the `.pressable` feedback: 0.9 scale and 0.7 opacity
/// while pressed. Disabled it turns into a flat secondary capsule.
final class GradientCapsuleButton: UIControl {
    let titleLabel = UILabel()
    private let gradient = CAGradientLayer()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let verticalPadding: CGFloat
    /// Disabled look: `Color.secondary.opacity(0.25)` (else the gradient stays).
    var dimsWhenDisabled = true { didSet { updateColors() } }
    var pressScale: CGFloat = 0.9

    var isBusy = false {
        didSet {
            titleLabel.alpha = isBusy ? 0 : 1
            if isBusy { spinner.startAnimating() } else { spinner.stopAnimating() }
        }
    }

    override var isEnabled: Bool { didSet { updateColors() } }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let scale = isHighlighted ? pressScale : 1
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.transform = CGAffineTransform(scaleX: scale, y: scale)
                self.alpha = self.isHighlighted ? 0.7 : 1
            }
        }
    }

    init(title: String, fontSize: CGFloat = 15, verticalPadding: CGFloat = 13) {
        self.verticalPadding = verticalPadding
        super.init(frame: .zero)
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.insertSublayer(gradient, at: 0)
        layer.masksToBounds = true
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: fontSize, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        addPinnedSubview(titleLabel, insets: UIEdgeInsets(top: verticalPadding, left: 16, bottom: verticalPadding, right: 16))
        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)
        spinner.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        spinner.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setTitle(_ title: String) {
        titleLabel.text = title
        accessibilityLabel = title
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
        layer.cornerRadius = bounds.height / 2
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateColors()
    }

    private func updateColors() {
        let flat = !isEnabled && dimsWhenDisabled
        gradient.isHidden = flat
        backgroundColor = flat ? UIColor.secondaryLabel.withAlphaComponent(0.25) : .clear
        accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
    }
}
#endif
