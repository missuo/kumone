import CommonCrypto
import Foundation
@testable import KumoneCore

/// Recorded API replies under `Fixtures/API`, captured from the service with
/// placeholder hosts swapped in and personal data cut out.
enum APIFixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/API") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "Fixtures/API/\(name).json"])
        }
        return try Data(contentsOf: url)
    }

    static func string(_ name: String) throws -> String {
        String(decoding: try data(name), as: UTF8.self)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(T.self, from: data(name))
    }
}

/// Answers a `MusicClient`'s requests from a handler that sees each eapi
/// request's path and decrypted payload. Every stub routes only the clients
/// it made, so suites using their own stubs can run side by side. Stubs stay
/// registered for the whole run, so one released early cannot strand a
/// request still in flight.
final class APIStub: @unchecked Sendable {
    struct Request {
        /// `/eapi/...` for eapi requests, `/api/...` for web API ones.
        let path: String
        let payload: [String: Any]
    }

    typealias Handler = @Sendable (Request) throws -> (status: Int, body: String)

    private let lock = NSLock()
    private var handler: Handler
    private var recorded: [Request] = []
    fileprivate let id = UUID().uuidString

    init(_ handler: @escaping Handler) {
        self.handler = handler
        APIStubProtocol.register(self)
    }

    /// A client whose requests this stub answers, with a session cookie when `signedIn`.
    func client(signedIn: Bool = false) -> MusicClient {
        TestUpstream.configure()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [APIStubProtocol.self]
        configuration.httpAdditionalHeaders = [APIStubProtocol.header: id]
        let client = MusicClient(configuration: configuration, persistsCookies: false)
        if signedIn { client.setCookies(["MUSIC_U": "api-stub-session"]) }
        return client
    }

    /// A plain session routed here, for code that takes a `URLSession`.
    func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [APIStubProtocol.self]
        configuration.httpAdditionalHeaders = [APIStubProtocol.header: id]
        return URLSession(configuration: configuration)
    }

    var requests: [Request] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func setHandler(_ handler: @escaping Handler) {
        lock.lock(); defer { lock.unlock() }
        self.handler = handler
    }

    fileprivate func answer(_ request: Request) throws -> (status: Int, body: String) {
        lock.lock()
        recorded.append(request)
        let handler = handler
        lock.unlock()
        return try handler(request)
    }
}

final class APIStubProtocol: URLProtocol, @unchecked Sendable {
    static let header = "X-Kumone-API-Stub"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stubs: [String: APIStub] = [:]

    fileprivate static func register(_ stub: APIStub) {
        lock.lock(); defer { lock.unlock() }
        stubs[stub.id] = stub
    }

    private static func stub(for request: URLRequest) -> APIStub? {
        guard let id = request.value(forHTTPHeaderField: header) else { return nil }
        lock.lock(); defer { lock.unlock() }
        return stubs[id]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let stub = Self.stub(for: request), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let body = Self.body(of: request)
        let payload = EAPIPayload.decode(body) ?? Self.form(body)
        do {
            let (status, text) = try stub.answer(APIStub.Request(path: url.path, payload: payload))
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func form(_ body: Data) -> [String: Any] {
        var fields: [String: Any] = [:]
        for pair in String(decoding: body, as: UTF8.self).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            fields[parts[0]] = parts[1].removingPercentEncoding ?? parts[1]
        }
        return fields
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Reverses `RequestCrypto.eapi` so a test can read what was sent.
private enum EAPIPayload {
    static func decode(_ form: Data) -> [String: Any]? {
        guard let text = String(data: form, encoding: .utf8),
              let hex = text.split(separator: "&").first(where: { $0.hasPrefix("params=") })?.dropFirst(7),
              let cipher = bytes(fromHex: String(hex)),
              let plain = decrypt(cipher),
              let message = String(data: plain, encoding: .utf8) else { return nil }
        let parts = message.components(separatedBy: "-36cd479b6b5-")
        guard parts.count == 3, let json = parts[1].data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: json) as? [String: Any]
    }

    private static func bytes(fromHex hex: String) -> Data? {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    private static func decrypt(_ data: Data) -> Data? {
        let key = Data("e82ckenh8dichen8".utf8)
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var written = 0
        let status = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { dataPtr in
                key.withUnsafeBytes { keyPtr in
                    CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode),
                            keyPtr.baseAddress, key.count, nil,
                            dataPtr.baseAddress, data.count,
                            outPtr.baseAddress, outPtr.count, &written)
                }
            }
        }
        return status == kCCSuccess ? out.prefix(written) : nil
    }
}
