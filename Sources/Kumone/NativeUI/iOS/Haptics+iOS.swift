#if os(iOS)
import UIKit

/// Prepared UIKit feedback generators for the app's few haptic moments.
@MainActor
enum Haptics {
    private static let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private static let softImpact = UIImpactFeedbackGenerator(style: .soft)
    private static let selectionFeedback = UISelectionFeedbackGenerator()

    /// Call when a gesture that may end in feedback starts, so the first tap isn't late.
    static func prepare() {
        lightImpact.prepare()
        softImpact.prepare()
    }

    /// A light tap: presentations opening, a drag crossing its commit threshold.
    static func light(intensity: CGFloat = 1) {
        lightImpact.impactOccurred(intensity: intensity)
    }

    /// A softer tap for secondary confirmations.
    static func soft(intensity: CGFloat = 1) {
        softImpact.impactOccurred(intensity: intensity)
    }

    /// Discrete selection changes (tab switches while dragging the tab pill).
    static func selection() {
        selectionFeedback.selectionChanged()
    }
}
#endif
