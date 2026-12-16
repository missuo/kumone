import CFNetwork
import Foundation

/// The app's own HTTP proxy setting (macOS Settings ▸ 网络).
///
/// An empty or invalid setting leaves `connectionProxyDictionary` nil, which
/// makes URLSession use the system's proxy settings. A valid `http://host:port`
/// proxy is installed for both HTTP and HTTPS traffic: HTTPS requests still
/// talk to the proxy in the clear to establish their CONNECT tunnel, so the
/// same HTTP proxy serves both schemes. Credentials are not supported.
enum NetworkProxy {
    struct Endpoint: Equatable, Sendable {
        let host: String
        let port: Int
    }

    static let enabledKey = "settings.httpProxyEnabled"
    static let addressKey = "settings.httpProxyAddress"

    /// Reads `enabled` and `address` from `defaults` and applies the proxy, if
    /// any, to `configuration`. Called before a URLSession is created; sessions
    /// do not pick up later changes, hence the settings page's relaunch note.
    static func apply(to configuration: URLSessionConfiguration, defaults: UserDefaults = .standard) {
        apply(enabled: defaults.bool(forKey: enabledKey),
              address: defaults.string(forKey: addressKey) ?? "",
              to: configuration)
    }

    /// Applies an explicit setting. Exposed to tests without touching defaults.
    static func apply(enabled: Bool, address: String, to configuration: URLSessionConfiguration) {
        configuration.connectionProxyDictionary = enabled ? endpoint(from: address)?.dictionary : nil
    }

    /// Parses `http://host:port` (or bare `host:port`, assumed HTTP).
    /// Returns nil for other schemes, missing/invalid ports, embedded
    /// credentials, or a path/query/fragment beyond a trailing slash.
    static func endpoint(from rawAddress: String) -> Endpoint? {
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
        guard !host.isEmpty else { return nil }
        return Endpoint(host: host, port: port)
    }

    /// A proxy-aware replacement for `URLSession.shared` for call sites that
    /// previously used the shared session directly.
    static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        apply(to: configuration)
        return URLSession(configuration: configuration)
    }()
}

private extension NetworkProxy.Endpoint {
    /// `connectionProxyDictionary` keys from CFNetwork. Both schemes point at
    /// the same HTTP proxy: HTTPS uses CONNECT through it.
    var dictionary: [AnyHashable: Any] {
        [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: host,
            kCFNetworkProxiesHTTPPort as String: port,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: host,
            kCFNetworkProxiesHTTPSPort as String: port,
        ]
    }
}
