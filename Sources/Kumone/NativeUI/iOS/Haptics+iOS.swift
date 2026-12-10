#if os(iOS)
import UIKit

/// Prepared UIKit feedback generators for the app's few haptic moments.
/// All of them stay silent when 触感反馈 is off in Settings.
@MainActor
enum Haptics {
    private static var isEnabled: Bool { SettingsManager.shared.hapticsEnabled }

    private static let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private static let softImpact = UIImpactFeedbackGenerator(style: .soft)
    private static let selectionFeedback = UISelectionFeedbackGenerator()

    /// Call when a gesture that may end in feedback starts, so the first tap isn't late.
    static func prepare() {
        guard isEnabled else { return }
        lightImpact.prepare()
        softImpact.prepare()
    }

    /// A light tap: presentations opening, a drag crossing its commit threshold.
    static func light(intensity: CGFloat = 1) {
        guard isEnabled else { return }
        lightImpact.impactOccurred(intensity: intensity)
    }

    /// A softer tap for secondary confirmations.
    static func soft(intensity: CGFloat = 1) {
        guard isEnabled else { return }
        softImpact.impactOccurred(intensity: intensity)
    }

    /// Discrete selection changes (tab switches while dragging the tab pill).
    static func selection() {
        guard isEnabled else { return }
        selectionFeedback.selectionChanged()
    }
}
#endif
