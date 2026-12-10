#if os(iOS)
import UIKit

extension UIView {
    /// Adds `subview` and pins its edges to this view (or to `guide`) with Auto Layout.
    @discardableResult
    func addPinnedSubview(_ subview: UIView, to guide: UILayoutGuide? = nil,
                          insets: UIEdgeInsets = .zero) -> [NSLayoutConstraint] {
        subview.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subview)
        let top = guide?.topAnchor ?? topAnchor
        let bottom = guide?.bottomAnchor ?? bottomAnchor
        let leading = guide?.leadingAnchor ?? leadingAnchor
        let trailing = guide?.trailingAnchor ?? trailingAnchor
        let constraints = [
            subview.topAnchor.constraint(equalTo: top, constant: insets.top),
            subview.bottomAnchor.constraint(equalTo: bottom, constant: -insets.bottom),
            subview.leadingAnchor.constraint(equalTo: leading, constant: insets.left),
            subview.trailingAnchor.constraint(equalTo: trailing, constant: -insets.right),
        ]
        NSLayoutConstraint.activate(constraints)
        return constraints
    }
}

extension UIViewController {
    /// Adds `child` as a child controller filling `container` (default: `view`).
    func embed(_ child: UIViewController, in container: UIView? = nil) {
        addChild(child)
        (container ?? view).addPinnedSubview(child.view)
        child.didMove(toParent: self)
    }

    /// Removes a child controller added with `embed`.
    func unembed(_ child: UIViewController) {
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
    }

    /// The controller currently on top of this one's presentation chain.
    var topmostPresented: UIViewController {
        var top: UIViewController = self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

extension UIColor {
    /// A color with separate light/dark values.
    static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}
#endif
