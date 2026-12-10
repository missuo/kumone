#if os(iOS)
import Combine
import UIKit

/// A view that only takes touches landing on its subviews; empty areas pass
/// through to whatever is underneath (overlays above a whole screen).
class PassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// The glass capsule that shows one `ToastCenter` message (SwiftUI `ToastView`).
final class ToastBubbleView: UIView {
    private let surface = GlassSurfaceView(shape: .rounded(10),
                                           material: .glass(interactive: false, fallback: .systemUltraThinMaterial))
    private let label = UILabel()

    init(message: String) {
        super.init(frame: .zero)
        surface.shadow = .init(color: UIColor.black.withAlphaComponent(0.15), radius: 8, offset: CGSize(width: 0, height: 4))
        label.text = message
        label.font = .systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .label
        label.numberOfLines = 0
        label.textAlignment = .center
        surface.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        surface.contentView.addSubview(label)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: surface.topAnchor, constant: 9),
            label.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -9),
            label.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -16),
        ])
        isAccessibilityElement = true
        accessibilityLabel = message
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// Full-screen, touch-transparent overlay that shows `ToastCenter.shared`
/// messages at the top safe-area edge, sliding in from the top.
/// `accessoryStack` sits under the toast for other top banners.
final class ToastOverlayView: PassthroughView {
    /// Stack under the toast (8pt apart) for banners that share the top edge.
    let stack = UIStackView()
    private var current: (toast: Toast, view: ToastBubbleView)?
    private var bag = CancellableBag()

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 8),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
        ])
        ToastCenter.shared.$current
            .removeDuplicates()
            .sinkOnMain { [weak self] toast in self?.show(toast) }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ toast: Toast?) {
        if let old = current {
            current = nil
            let view = old.view
            // Let the old bubble leave from where it is, outside the stack,
            // so the banners below don't jump while it animates away.
            let frame = view.convert(view.bounds, to: self)
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
            view.translatesAutoresizingMaskIntoConstraints = true
            view.frame = frame
            addSubview(view)
            animate {
                view.alpha = 0
                view.transform = CGAffineTransform(translationX: 0, y: -(view.bounds.height + 16))
            } completion: {
                view.removeFromSuperview()
            }
        }
        guard let toast else { return }
        let bubble = ToastBubbleView(message: toast.message)
        current = (toast, bubble)
        stack.insertArrangedSubview(bubble, at: 0)
        stack.layoutIfNeeded()
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(translationX: 0, y: -(bubble.bounds.height + 16))
        animate {
            bubble.alpha = 1
            bubble.transform = .identity
        }
        UIAccessibility.post(notification: .announcement, argument: toast.message)
    }

    /// SwiftUI `.spring(duration: 0.3)`.
    private func animate(_ changes: @escaping () -> Void, completion: (() -> Void)? = nil) {
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else {
            changes()
            completion?()
            return
        }
        let animator = UIViewPropertyAnimator(duration: 0.3, dampingRatio: 1, animations: changes)
        animator.isUserInteractionEnabled = true
        animator.addCompletion { _ in completion?() }
        animator.startAnimation()
    }
}
#endif
