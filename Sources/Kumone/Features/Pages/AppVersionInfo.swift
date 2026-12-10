import Foundation

/// The version footer of the Settings page.
enum AppVersionInfo {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    static var build: String? {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    }

    /// "0.1.0 (2)": version, then build in brackets, both read from the bundle.
    static var versionAndBuild: String {
        guard let build, !build.isEmpty else { return version }
        return "\(version) (\(build))"
    }

    static var accessibilityLabel: String {
        if let build, !build.isEmpty {
            return "Kumone, version \(version), build \(build)"
        }
        return "Kumone, version \(version)"
    }
}
