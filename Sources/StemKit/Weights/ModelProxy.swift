import CFNetwork
import Foundation

/// Mirrors KumoneCore's `NetworkProxy` for the checkpoints `StemKit` fetches
/// on its own. The keys and address rules must stay in sync with the app's
/// macOS Settings ▸ 网络 proxy setting.
enum ModelProxy {
    private static let enabledKey = "settings.httpProxyEnabled"
    private static let addressKey = "settings.httpProxyAddress"

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        apply(to: configuration)
        return URLSession(configuration: configuration)
    }()

    static func apply(to configuration: URLSessionConfiguration, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: enabledKey),
              let raw = defaults.string(forKey: addressKey),
              let endpoint = endpoint(from: raw) else { return }
        configuration.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: endpoint.host,
            kCFNetworkProxiesHTTPPort as String: endpoint.port,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: endpoint.host,
            kCFNetworkProxiesHTTPSPort as String: endpoint.port,
        ]
    }

    private static func endpoint(from rawAddress: String) -> (host: String, port: Int)? {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let components = URLComponents(string: candidate),
              components.scheme?.lowercased() == "http",
              components.user == nil, components.password == nil,
              let rawHost = components.host, !rawHost.isEmpty,
              let port = components.port, (1...65535).contains(port),
              components.path.isEmpty || components.path == "/",
              components.query == nil, components.fragment == nil
        else { return nil }
        let host = rawHost.hasPrefix("[") && rawHost.hasSuffix("]")
            ? String(rawHost.dropFirst().dropLast())
            : rawHost
        return host.isEmpty ? nil : (host, port)
    }
}
