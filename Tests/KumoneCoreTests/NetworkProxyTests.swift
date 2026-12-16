import CFNetwork
import Foundation
import Testing
@testable import KumoneCore

@Suite("HTTP proxy")
struct NetworkProxyTests {
    @Test func parsesHTTPProxyAddresses() {
        let examples = [
            ("http://127.0.0.1:7890", "127.0.0.1", 7890),
            ("  http://proxy.local:8080/  ", "proxy.local", 8080),
            ("127.0.0.1:7890", "127.0.0.1", 7890),
            ("HTTP://[::1]:7890", "::1", 7890),
        ]
        for (raw, host, port) in examples {
            let endpoint = NetworkProxy.endpoint(from: raw)
            #expect(endpoint == NetworkProxy.Endpoint(host: host, port: port), "\(raw)")
        }
    }

    @Test func rejectsInvalidProxyAddresses() {
        let invalid = [
            "",
            "   ",
            "http://",
            "http://127.0.0.1",
            "http://127.0.0.1:0",
            "http://127.0.0.1:65536",
            "http://127.0.0.1:abc",
            "http://:7890",
            "socks5://127.0.0.1:1080",
            "https://127.0.0.1:8443",
            "http://user:pass@127.0.0.1:7890",
            "http://127.0.0.1:7890/path",
            "http://127.0.0.1:7890?x=1",
        ]
        for raw in invalid {
            #expect(NetworkProxy.endpoint(from: raw) == nil, "\(raw)")
        }
    }

    @Test func appliesProxyToHTTPAndHTTPS() throws {
        let configuration = URLSessionConfiguration.ephemeral
        NetworkProxy.apply(enabled: true, address: "http://127.0.0.1:7890", to: configuration)
        let dictionary = try #require(configuration.connectionProxyDictionary)

        func number(_ key: CFString) -> NSNumber? {
            dictionary[key as String] as? NSNumber
        }

        #expect(number(kCFNetworkProxiesHTTPEnable)?.boolValue == true)
        #expect(dictionary[kCFNetworkProxiesHTTPProxy as String] as? String == "127.0.0.1")
        #expect(number(kCFNetworkProxiesHTTPPort)?.intValue == 7890)
        #expect(number(kCFNetworkProxiesHTTPSEnable)?.boolValue == true)
        #expect(dictionary[kCFNetworkProxiesHTTPSProxy as String] as? String == "127.0.0.1")
        #expect(number(kCFNetworkProxiesHTTPSPort)?.intValue == 7890)
    }

    @Test func disabledOrInvalidProxyLeavesSystemSettings() {
        for (enabled, address) in [(false, "http://127.0.0.1:7890"), (true, "not a proxy")] {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.connectionProxyDictionary = [kCFNetworkProxiesHTTPEnable as String: true]
            NetworkProxy.apply(enabled: enabled, address: address, to: configuration)
            #expect(configuration.connectionProxyDictionary == nil)
        }
    }

    @Test func readsSettingFromDefaults() throws {
        let suite = "NetworkProxyTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: NetworkProxy.enabledKey)
        defaults.set(" 127.0.0.1:8888 ", forKey: NetworkProxy.addressKey)

        let configuration = URLSessionConfiguration.ephemeral
        NetworkProxy.apply(to: configuration, defaults: defaults)
        let dictionary = try #require(configuration.connectionProxyDictionary)
        #expect(dictionary[kCFNetworkProxiesHTTPProxy as String] as? String == "127.0.0.1")
        #expect((dictionary[kCFNetworkProxiesHTTPPort as String] as? NSNumber)?.intValue == 8888)
    }
}
