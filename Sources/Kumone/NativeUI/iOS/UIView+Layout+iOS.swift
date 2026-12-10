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
        // The bars only blur (iOS 26 scroll edge effect) or gain their
        // background (earlier) over the scroll view they know about; a
        // child's list is the page's main scroll view, so pass it up.
        if let scrollView = child.contentScrollView(for: .top) {
            adoptContentScrollView(scrollView)
        }
    }

    /// Tells the navigation and tab bars which scroll view runs under them,
    /// for pages whose main scroll view is a subview rather than `view`.
    func adoptContentScrollView(_ scrollView: UIScrollView) {
        setContentScrollView(scrollView, for: .top)
        setContentScrollView(scrollView, for: .bottom)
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

extension UIView {
    /// The controller whose view contains this one.
    var owningViewController: UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }
}

extension UILabel {
    /// A label in a fixed font (the UIKit twin of `NSTextField.label`).
    static func make(_ text: String = "", font: UIFont, color: UIColor = .label, lines: Int = 1,
                     alignment: NSTextAlignment = .natural) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textColor = color
        label.numberOfLines = lines
        label.textAlignment = alignment
        return label
    }

    /// A label in a Dynamic Type text style that follows the content size.
    static func make(_ text: String = "", style: UIFont.TextStyle, color: UIColor = .label, lines: Int = 1,
                     alignment: NSTextAlignment = .natural) -> UILabel {
        let label = make(text, font: .preferredFont(forTextStyle: style), color: color, lines: lines,
                         alignment: alignment)
        label.adjustsFontForContentSizeCategory = true
        return label
    }
}

extension UIColor {
    /// A color with separate light/dark values.
    static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}
#endif
