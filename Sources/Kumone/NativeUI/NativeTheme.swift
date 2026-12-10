#if os(macOS)
import AppKit
typealias PlatformViewController = NSViewController
typealias PlatformEdgeInsets = NSEdgeInsets
typealias PlatformStackView = NSStackView
typealias PlatformLabel = NSTextField
#else
import UIKit
typealias PlatformViewController = UIViewController
typealias PlatformEdgeInsets = UIEdgeInsets
typealias PlatformStackView = UIStackView
typealias PlatformLabel = UILabel
#endif

/// Platform color and font tokens mirroring `Theme` for native views.
enum NativeTheme {
    static let accent = PlatformColor(red: 0.925, green: 0.286, blue: 0.286, alpha: 1) // #EC4949
    static let accentDeep = PlatformColor(red: 0.788, green: 0.161, blue: 0.161, alpha: 1) // #C92929
    static let accentGradientStart = PlatformColor(red: 0.973, green: 0.357, blue: 0.357, alpha: 1)

    #if os(macOS)
    static var primaryText: NSColor { .labelColor }
    static var secondaryText: NSColor { .secondaryLabelColor }
    static var tertiaryText: NSColor { .tertiaryLabelColor }
    static var separator: NSColor { .separatorColor }
    static var windowBackground: NSColor { .windowBackgroundColor }
    #else
    static var primaryText: UIColor { .label }
    static var secondaryText: UIColor { .secondaryLabel }
    static var tertiaryText: UIColor { .tertiaryLabel }
    static var separator: UIColor { .separator }
    static var windowBackground: UIColor { .systemBackground }
    #endif

    /// System font with the given size/weight, optionally rounded/monospaced digits.
    static func font(_ size: CGFloat, _ weight: PlatformFont.Weight = .regular,
                     monospacedDigits: Bool = false) -> PlatformFont {
        monospacedDigits
            ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
            : .systemFont(ofSize: size, weight: weight)
    }
}

extension PlatformImage {
    /// An SF Symbol configured for the given point size and weight.
    static func symbol(_ name: String, pointSize: CGFloat,
                       weight: PlatformFont.Weight = .regular) -> PlatformImage? {
        #if os(macOS)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        return image?.withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
        #else
        let uiWeight: UIImage.SymbolWeight
        switch weight {
        case .ultraLight: uiWeight = .ultraLight
        case .thin: uiWeight = .thin
        case .light: uiWeight = .light
        case .medium: uiWeight = .medium
        case .semibold: uiWeight = .semibold
        case .bold: uiWeight = .bold
        case .heavy: uiWeight = .heavy
        case .black: uiWeight = .black
        default: uiWeight = .regular
        }
        return UIImage(systemName: name,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: uiWeight))
        #endif
    }
}
