#if os(iOS)
import UIKit

extension UIFont {
    /// The same font at another weight, keeping its (Dynamic Type) size.
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: 0)
    }
}
#endif
