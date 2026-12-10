import Foundation

/// How strongly the artwork tint washes the main window (macOS) and the
/// iOS pages: the gradient and the glow, per appearance.
enum MainWindowAmbientOpacity {
    static func gradient(isDark: Bool, intensity: Double) -> Double {
        (isDark ? 0.14 : 0.08) * intensity
    }

    static func glow(isDark: Bool, intensity: Double) -> Double {
        (isDark ? 0.18 : 0.12) * intensity
    }
}
