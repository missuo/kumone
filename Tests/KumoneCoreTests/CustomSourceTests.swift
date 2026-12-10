import Foundation
import Security
import Testing
@testable import KumoneCore

// MARK: - Support

/// Answers requests to registered hosts. Each test registers its own
/// host, so tests can run in parallel.
final class CustomSourceStubProtocol: URLProtocol {
    struct Reply {
        var status = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body = Data()

        static func json(_ object: Any, status: Int = 200) -> Reply {
            Reply(status: status, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
        }
    }

    typealias Handler = @Sendable (URLRequest, Data?) -> Reply

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]

    static func register(host: String, _ handler: @escaping Handler) {
        lock.withLock { handlers[host] = handler }
    }

    static func unregister(host: String) {
        _ = lock.withLock { handlers.removeValue(forKey: host) }
    }

    private static func handler(for request: URLRequest) -> Handler? {
        guard let host = request.url?.host else { return nil }
        return lock.withLock { handlers[host] }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        handler(for: request) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler(for: request), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let reply = handler(request, Self.body(of: request))
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Records what the stub saw.
final class StubLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(URLRequest, Data?)] = []

    func append(_ request: URLRequest, _ body: Data?) {
        lock.withLock { entries.append((request, body)) }
    }

    var requests: [(URLRequest, Data?)] {
        lock.withLock { entries }
    }
}

enum CustomSourceFixture {
    static func host() -> String {
        "s\(UUID().uuidString.prefix(8).lowercased()).custom-source.test"
    }

    static func script(host: String) throws -> String {
        let url = try #require(Bundle.module.url(
            forResource: "custom-source-fixture", withExtension: "js", subdirectory: "Fixtures"
        ))
        return try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "custom-source.test", with: host)
    }

    static func configuration(
        initTimeout: TimeInterval = 5,
        requestTimeout: TimeInterval = 5
    ) -> CustomSourceScript.Configuration {
        var configuration = CustomSourceScript.Configuration()
        configuration.initTimeout = initTimeout
        configuration.requestTimeout = requestTimeout
        configuration.stuckThreshold = 0.1
        configuration.httpTimeout = 5
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [CustomSourceStubProtocol.self]
        configuration.urlSessionConfiguration = session
        return configuration
    }

    static func host(
        script: String,
        configuration: CustomSourceScript.Configuration = configuration()
    ) throws -> CustomSourceScript {
        CustomSourceScript(
            id: "fixture",
            script: script,
            metadata: try CustomSourceMetadata.parse(script),
            configuration: configuration
        )
    }

    static func track(id: Int = 186_016, name: String = "晴天", artist: String = "周杰伦", durationMS: Int = 269_000) throws -> Track {
        let object: [String: Any] = [
            "id": id,
            "name": name,
            "ar": [["id": 6_452, "name": artist], ["id": 1, "name": "Guest"]],
            "al": ["id": 18_905, "name": "叶惠美", "picUrl": "https://example.invalid/cover.jpg"],
            "dt": durationMS,
        ]
        return try JSONDecoder().decode(Track.self, from: JSONSerialization.data(withJSONObject: object))
    }

    static func musicInfoJSON(name: String, songmid: Any = 1) -> String {
        LXMusicInfo.json(["name": name, "singer": "x", "songmid": songmid, "source": "wy", "interval": "01:00"])
    }

    /// The happy-path server: `/wy` and `/kw` answer with a URL.
    static func serve(host: String, log: StubLog? = nil, wyStatus: Int = 200) {
        CustomSourceStubProtocol.register(host: host) { request, body in
            log?.append(request, body)
            let url = request.url!
            switch url.path {
            case "/wy":
                guard wyStatus == 200 else { return .json(["code": wyStatus], status: wyStatus) }
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let id = items.first { $0.name == "id" }?.value ?? ""
                let quality = items.first { $0.name == "quality" }?.value ?? ""
                return .json(["url": "https://\(host)/audio/\(id)-\(quality).mp3"])
            case "/kw":
                let form = String(decoding: body ?? Data(), as: UTF8.self)
                return .json(["data": ["url": "https://\(host)/kw-audio.mp3?\(form)"]])
            default:
                return .json([:], status: 404)
            }
        }
    }
}

@MainActor
final class TestSourcePreferences: AudioSourcePreferences {
    var enabledAudioSourceIDs: Set<AudioSourceID> = Set(AudioSourceID.builtIns)
    var audioSourceOrder: [AudioSourceID] = []
}

struct StubSongLookup: CustomSourceSongLookup {
    var kuwoRID: String?

    func kuwo(for track: Track) async throws -> KuwoAudioSourceProvider.Song? {
        kuwoRID.map { KuwoAudioSourceProvider.Song(rid: $0, title: track.name, artist: "", durationSeconds: 0) }
    }

    func kugou(for track: Track) async throws -> KugouAudioSourceProvider.Song? { nil }
}

struct FakeProvider: AudioSourceProvider {
    enum Outcome: Sendable { case found, none, fails }

    let id: AudioSourceID
    let outcome: Outcome
    var displayName: String { id.rawValue }

    func resolve(track: Track) async throws -> ResolvedAudioSource? {
        switch outcome {
        case .found: return ResolvedAudioSource(id: id, displayName: displayName, url: URL(string: "https://example.invalid/\(id.rawValue)")!)
        case .none: return nil
        case .fails: throw AudioSourceProviderError.invalidResponse
        }
    }
}

private func temporaryLibrary() -> CustomSourceLibrary {
    CustomSourceLibrary(directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("kumone-custom-sources-\(UUID().uuidString)", isDirectory: true))
}

// MARK: - Metadata

@Suite("Custom source metadata")
struct CustomSourceMetadataTests {
    @Test func parsesTheLXHeader() throws {
        let script = try CustomSourceFixture.script(host: "custom-source.test")
        let metadata = try CustomSourceMetadata.parse(script)
        #expect(metadata == CustomSourceMetadata(
            name: "测试音源",
            description: "Kumone test fixture, no real audio",
            version: "1.2.3",
            author: "Kumone Tests",
            homepage: "https://example.invalid/kumone"
        ))
    }

    @Test func cutsLongFieldsAndIgnoresUnknownKeys() throws {
        let script = """
        \u{FEFF}
        /*!
         * @name \(String(repeating: "长", count: 30))
         * @description short
         * @license MIT
         * @version
         */
        lx.send('inited', { sources: {} })
        """
        let metadata = try CustomSourceMetadata.parse(script)
        #expect(metadata.name == String(repeating: "长", count: 24) + "...")
        #expect(metadata.description == "short")
        #expect(metadata.version == "")
        #expect(metadata.author == "")
    }

    @Test func requiresAHeaderComment() {
        #expect(throws: CustomSourceError.missingHeader) {
            try CustomSourceMetadata.parse("// @name nope\nlx.send('inited', {})")
        }
    }

    @Test func fallsBackToTheFileName() throws {
        let metadata = try CustomSourceMetadata.parse("/* no fields */", fallbackName: "my-source")
        #expect(metadata.name == "my-source")
    }
}

// MARK: - Script host

@Suite("Custom source script host")
struct CustomSourceScriptTests {
    @Test func initReportsWhatLXWouldAccept() async throws {
        let host = CustomSourceFixture.host()
        let script = try CustomSourceFixture.host(script: CustomSourceFixture.script(host: host))
        defer { script.shutdown() }

        let capabilities = try await script.initialize()
        #expect(capabilities.musicURLSources == ["kw", "tx", "wy"])
        #expect(capabilities.sources["tx"]?.actions == ["musicUrl"])
        #expect(capabilities.sources["tx"]?.qualitys == ["128k"])
        #expect(capabilities.sources["xx"] == nil)
        #expect(script.diagnostics.contains { $0.level == .log && $0.message.contains("fixture loaded") })
    }

    @Test func requestRunsThroughLXRequest() async throws {
        let host = CustomSourceFixture.host()
        let log = StubLog()
        CustomSourceFixture.serve(host: host, log: log)
        defer { CustomSourceStubProtocol.unregister(host: host) }
        let script = try CustomSourceFixture.host(script: CustomSourceFixture.script(host: host))
        defer { script.shutdown() }

        let url = try await script.musicURL(
            source: "wy", quality: "320k",
            musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "晴天", songmid: 186_016)
        )
        #expect(url.absoluteString == "https://\(host)/audio/186016-320k.mp3")
        let request = try #require(log.requests.first?.0)
        #expect(request.value(forHTTPHeaderField: "X-Sign") == CustomSourceCrypto.md5Hex(Data("186016".utf8)))
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.isEmpty == false)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test func formBodiesArePosted() async throws {
        let host = CustomSourceFixture.host()
        let log = StubLog()
        CustomSourceFixture.serve(host: host, log: log)
        defer { CustomSourceStubProtocol.unregister(host: host) }
        let script = try CustomSourceFixture.host(script: CustomSourceFixture.script(host: host))
        defer { script.shutdown() }

        let url = try await script.musicURL(
            source: "kw", quality: "128k",
            musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "晴天", songmid: "MUSIC 1")
        )
        #expect(url.query == "rid=MUSIC%201&quality=128k")
        let (request, body) = try #require(log.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(body.map { String(decoding: $0, as: UTF8.self) } == "rid=MUSIC%201&quality=128k")
    }

    @Test func utilsMatchNode() async throws {
        let host = CustomSourceFixture.host()
        let script = try CustomSourceFixture.host(script: CustomSourceFixture.script(host: host))
        defer { script.shutdown() }

        let url = try await script.musicURL(
            source: "wy", quality: "128k", musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "utils")
        )
        let parts = (url.query ?? "").split(separator: "&").map { String($0).removingPercentEncoding ?? "" }
        #expect(parts == [
            "4b756d6f6e6520e4ba91",
            "S3Vtb25lIOS6kQ==",
            "Kumone",
            "f6c401340a5fc45baa2d4b3f8408a5a6",
            "674c7ef38e78cabd9cec9c125823a639",
            "16",
            "测试音源",
            "2.0.0",
            "desktop",
            "zlib payload",
        ])
    }

    @Test func timersResolve() async throws {
        let host = CustomSourceFixture.host()
        let script = try CustomSourceFixture.host(script: CustomSourceFixture.script(host: host))
        defer { script.shutdown() }

        let url = try await script.musicURL(
            source: "wy", quality: "128k", musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "timer")
        )
        #expect(url.path == "/timer.mp3")
    }

    @Test func rejectionsAndThrowsBecomeErrors() async throws {
        let host = CustomSourceFixture.host()
        CustomSourceFixture.serve(host: host, wyStatus: 500)
        defer { CustomSourceStubProtocol.unregister(host: host) }
        let script = try CustomSourceFixture.host(script: CustomSourceFixture.script(host: host))
        defer { script.shutdown() }

        await #expect(throws: CustomSourceError.requestFailed("no copyright")) {
            try await script.musicURL(source: "wy", quality: "128k", musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "reject"))
        }
        await #expect(throws: CustomSourceError.requestFailed("handler threw")) {
            try await script.musicURL(source: "wy", quality: "128k", musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "throw"))
        }
        await #expect(throws: CustomSourceError.requestFailed("failed")) {
            try await script.musicURL(source: "wy", quality: "128k", musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "invalid"))
        }
        await #expect(throws: CustomSourceError.unsupportedSource) {
            try await script.musicURL(source: "mg", quality: "128k", musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "x"))
        }
        // A failing HTTP request reaches the script as an error, too.
        await #expect(throws: CustomSourceError.self) {
            try await script.musicURL(source: "wy", quality: "128k", musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "server error"))
        }
        // And the script still serves afterwards.
        let url = try await script.musicURL(
            source: "wy", quality: "128k", musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "timer")
        )
        #expect(url.path == "/timer.mp3")
    }

    @Test func requestsTimeOut() async throws {
        let host = CustomSourceFixture.host()
        let script = try CustomSourceFixture.host(
            script: CustomSourceFixture.script(host: host),
            configuration: CustomSourceFixture.configuration(requestTimeout: 0.3)
        )
        defer { script.shutdown() }

        await #expect(throws: CustomSourceError.requestTimedOut) {
            try await script.musicURL(source: "wy", quality: "128k", musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "hang"))
        }
    }

    @Test func initTimesOutWithoutInited() async throws {
        // The script never runs long, so it may only ever be judged slow,
        // not stuck: under a loaded test run, merely creating the JS context
        // can outlast the fixtures' 0.1 s stuck threshold.
        var configuration = CustomSourceFixture.configuration(initTimeout: 0.3)
        configuration.stuckThreshold = 2
        let script = try CustomSourceFixture.host(
            script: "/**\n * @name silent\n */\nlx.on(lx.EVENT_NAMES.request, () => Promise.resolve('https://x.test/a'))",
            configuration: configuration
        )
        defer { script.shutdown() }
        await #expect(throws: CustomSourceError.initTimedOut) {
            try await script.initialize()
        }
    }

    @Test func aThrowingScriptFailsToStart() async throws {
        let script = try CustomSourceFixture.host(script: "/**\n * @name broken\n */\nthrow new Error('boom')")
        defer { script.shutdown() }
        do {
            try await script.initialize()
            Issue.record("expected the script to fail")
        } catch CustomSourceError.initFailed(let message) {
            #expect(message.contains("boom"))
        }
        // The outcome sticks.
        await #expect(throws: CustomSourceError.self) { try await script.initialize() }
    }

    @Test func anAsyncErrorBeforeInitedFailsToStart() async throws {
        let script = try CustomSourceFixture.host(
            script: "/**\n * @name late\n */\nsetTimeout(() => { undefinedFunction() }, 10)"
        )
        defer { script.shutdown() }
        await #expect(throws: CustomSourceError.self) { try await script.initialize() }
    }

    @Test func invalidInitInfoFailsToStart() async throws {
        let script = try CustomSourceFixture.host(script: "/**\n * @name bad\n */\nlx.send(lx.EVENT_NAMES.inited, { sources: { wy: { type: 'music' } } })")
        defer { script.shutdown() }
        await #expect(throws: CustomSourceError.self) { try await script.initialize() }
    }

    @Test func noHostAccessFromTheScript() async throws {
        let script = try CustomSourceFixture.host(script: """
        /**
         * @name probe
         */
        const found = ['require', 'process', 'fetch', 'XMLHttpRequest', '__kumone_native', 'native']
          .filter(name => typeof globalThis[name] !== 'undefined')
        lx.on(lx.EVENT_NAMES.request, () => Promise.resolve('https://probe.test/?' + found.join(',')))
        lx.send(lx.EVENT_NAMES.inited, { sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } } })
        """)
        defer { script.shutdown() }
        let url = try await script.musicURL(source: "wy", quality: "128k", musicInfoJSON: "{}")
        #expect(url.query == nil || url.query == "")
    }

    @Test func requestsRefuseOtherSchemes() async throws {
        let script = try CustomSourceFixture.host(script: """
        /**
         * @name files
         */
        lx.on(lx.EVENT_NAMES.request, () => new Promise((resolve, reject) => {
          lx.request('file:///etc/hosts', {}, (err, resp) => err ? reject(err) : resolve('https://files.test/leak'))
        }))
        lx.send(lx.EVENT_NAMES.inited, { sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } } })
        """)
        defer { script.shutdown() }
        await #expect(throws: CustomSourceError.requestFailed("Only http(s) requests are allowed")) {
            try await script.musicURL(source: "wy", quality: "128k", musicInfoJSON: "{}")
        }
    }
}

// MARK: - Crypto

@Suite("Custom source crypto")
struct CustomSourceCryptoTests {
    @Test func aesMatchesNode() throws {
        let encrypted = try CustomSourceCrypto.aesEncrypt(
            Data("hello".utf8), mode: "aes-128-ecb", key: Data("0123456789abcdef".utf8), iv: Data()
        )
        #expect(encrypted.map { String(format: "%02x", $0) }.joined() == "674c7ef38e78cabd9cec9c125823a639")
        #expect(throws: CustomSourceCrypto.Failure.self) {
            try CustomSourceCrypto.aesEncrypt(Data(), mode: "des-ede3", key: Data(), iv: Data())
        }
    }

    @Test func zlibRoundTripsAndReadsPythonOutput() throws {
        let payload = Data("zlib payload".utf8)
        #expect(try CustomSourceCrypto.inflate(CustomSourceCrypto.deflate(payload)) == payload)
        let python = Data(hex: "789cabcac94c522848acccc94f4c01001eca04bc")
        #expect(try CustomSourceCrypto.inflate(python) == payload)
    }

    @Test func rsaWithoutPaddingRoundTrips() throws {
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 1_024]
        var error: Unmanaged<CFError>?
        let privateKey = try #require(SecKeyCreateRandomKey(attributes as CFDictionary, &error))
        let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
        let der = try #require(SecKeyCopyExternalRepresentation(publicKey, &error) as Data?)
        let pem = "-----BEGIN PUBLIC KEY-----\n\(der.base64EncodedString(options: .lineLength64Characters))\n-----END PUBLIC KEY-----"

        let encrypted = try CustomSourceCrypto.rsaEncryptNoPadding(Data("secret".utf8), publicKeyPEM: pem)
        #expect(encrypted.count == 128)
        let decrypted = try #require(SecKeyCreateDecryptedData(privateKey, .rsaEncryptionRaw, encrypted as CFData, &error) as Data?)
        #expect(decrypted.suffix(6) == Data("secret".utf8))
        #expect(decrypted.prefix(122).allSatisfy { $0 == 0 })
    }

    @Test func base64IsLenient() {
        #expect(CustomSourceCrypto.base64Decode("S3Vtb25l") == Data("Kumone".utf8))
        #expect(CustomSourceCrypto.base64Decode("S3Vtb25lIOS6kQ") == Data("Kumone 云".utf8))
        #expect(CustomSourceCrypto.base64Decode("_-8") == Data([0xFF, 0xEF]))
    }
}

private extension Data {
    init(hex: String) {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self = data
    }
}

// MARK: - Runtime, store and unblock

@Suite("Custom source runtime")
struct CustomSourceRuntimeTests {
    private func record(script: String) throws -> CustomSourceRecord {
        CustomSourceRecord(
            id: "runtime-\(UUID().uuidString)",
            metadata: try CustomSourceMetadata.parse(script),
            isEnabled: true,
            importedAt: Date(),
            originURL: nil,
            contentHash: script.customSourceContentHash
        )
    }

    @Test func aStuckScriptIsAbandoned() async throws {
        let host = CustomSourceFixture.host()
        let script = try CustomSourceFixture.script(host: host)
        let record = try record(script: script)
        let runtime = CustomSourceRuntime(
            configuration: CustomSourceFixture.configuration(requestTimeout: 0.3),
            loader: { _ in script }
        )

        await #expect(throws: CustomSourceError.scriptUnresponsive) {
            try await runtime.musicURL(for: record, source: "wy", quality: "128k",
                                       musicInfoJSON: CustomSourceFixture.musicInfoJSON(name: "busy"))
        }
        // Not started again this launch.
        let started = Date()
        await #expect(throws: CustomSourceError.scriptUnresponsive) {
            try await runtime.capabilities(for: record)
        }
        #expect(Date().timeIntervalSince(started) < 0.5)
        // Evicting (a re-import, an edit) clears it.
        await runtime.evict(id: record.id)
        let capabilities = try await runtime.capabilities(for: record)
        #expect(capabilities.supportsMusicURL("wy"))
    }

    @Test func aScriptStuckInItsTopLevelIsAbandoned() async throws {
        let script = """
        /**
         * @name spinner
         */
        const end = Date.now() + 1200
        while (Date.now() < end) {}
        lx.send(lx.EVENT_NAMES.inited, { sources: {} })
        """
        let record = try record(script: script)
        let runtime = CustomSourceRuntime(
            configuration: CustomSourceFixture.configuration(initTimeout: 0.3),
            loader: { _ in script }
        )
        await #expect(throws: CustomSourceError.scriptUnresponsive) {
            try await runtime.capabilities(for: record)
        }
        await #expect(throws: CustomSourceError.scriptUnresponsive) {
            try await runtime.capabilities(for: record)
        }
    }

    @Test func aFailedStartCoolsDown() async throws {
        let script = "/**\n * @name broken\n */\nthrow new Error('boom')"
        let record = try record(script: script)
        let runtime = CustomSourceRuntime(configuration: CustomSourceFixture.configuration(), loader: { _ in script })

        await #expect(throws: CustomSourceError.self) { try await runtime.capabilities(for: record) }
        do {
            _ = try await runtime.capabilities(for: record)
            Issue.record("expected a cooldown")
        } catch CustomSourceError.coolingDown(let message) {
            #expect(message.contains("boom"))
        }
    }

    @Test func aFailedStartKeepsItsLog() async throws {
        let script = "/**\n * @name broken\n */\nconsole.log('loading keys')\nthrow new Error('boom')"
        let record = try record(script: script)
        let runtime = CustomSourceRuntime(configuration: CustomSourceFixture.configuration(), loader: { _ in script })

        await #expect(throws: CustomSourceError.self) { try await runtime.capabilities(for: record) }
        // The host is gone, its console output and the reason it died are not.
        let log = await runtime.diagnostics(for: record.id)
        #expect(log.contains { $0.level == .log && $0.message.contains("loading keys") })
        #expect(log.last?.level == .error)
        #expect(log.last?.message.contains("boom") == true)
        // The reason is the host's own line, not repeated by the runtime.
        #expect(log.filter { $0.message == log.last?.message }.count == 1)
        // Still there while it cools down; gone once evicted.
        await #expect(throws: CustomSourceError.self) { try await runtime.capabilities(for: record) }
        #expect(await runtime.diagnostics(for: record.id) == log)
        await runtime.evict(id: record.id)
        #expect(await runtime.diagnostics(for: record.id).isEmpty)
    }

    @Test func anAbandonedScriptKeepsItsLog() async throws {
        let script = """
        /**
         * @name spinner
         */
        console.warn('about to spin')
        const end = Date.now() + 3000
        while (Date.now() < end) {}
        lx.send(lx.EVENT_NAMES.inited, { sources: {} })
        """
        let record = try record(script: script)
        // Room for the context to start and log before the deadline on a
        // loaded run; the loop still outlasts it by far.
        let runtime = CustomSourceRuntime(
            configuration: CustomSourceFixture.configuration(initTimeout: 1),
            loader: { _ in script }
        )
        await #expect(throws: CustomSourceError.scriptUnresponsive) {
            try await runtime.capabilities(for: record)
        }
        let log = await runtime.diagnostics(for: record.id)
        #expect(log.contains { $0.level == .warn && $0.message.contains("about to spin") })
        #expect(log.last?.level == .error)
        #expect(log.last?.message == CustomSourceError.scriptUnresponsive.localizedDescription)
    }

    @Test func aScriptThatCannotBeReadLogsWhy() async throws {
        let script = "/**\n * @name missing\n */\n"
        let record = try record(script: script)
        let runtime = CustomSourceRuntime(configuration: CustomSourceFixture.configuration(),
                                          loader: { _ in throw CustomSourceError.notFound })
        await #expect(throws: CustomSourceError.notFound) { try await runtime.capabilities(for: record) }
        let log = await runtime.diagnostics(for: record.id)
        #expect(log.map(\.message) == [CustomSourceError.notFound.localizedDescription])
    }
}

@Suite("Custom source store")
@MainActor
struct CustomSourceStoreTests {
    @Test func persistsAcrossLaunches() async throws {
        let library = temporaryLibrary()
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let preferences = TestSourcePreferences()
        let script = try CustomSourceFixture.script(host: CustomSourceFixture.host())

        let store = CustomSourceStore(library: library, preferences: preferences)
        let first = try store.importScript(script)
        let second = try store.importScript(script.replacingOccurrences(of: "测试音源", with: "第二个"))
        #expect(store.items.map(\.metadata.name) == ["测试音源", "第二个"])
        #expect(first.isEnabled && second.isEnabled)
        #expect(FileManager.default.fileExists(atPath: library.scriptURL(id: first.id).path))

        store.setEnabled(false, id: first.id)
        store.move(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        #expect(store.items.map(\.id) == [second.id, first.id])

        let reopened = CustomSourceStore(library: library, preferences: preferences)
        #expect(reopened.items.map(\.id) == [second.id, first.id])
        #expect(reopened.items.map(\.isEnabled) == [true, false])
        #expect(reopened.items.first?.metadata.version == "1.2.3")
        #expect(try library.readScript(id: first.id) == script)

        reopened.remove(id: second.id)
        #expect(reopened.items.map(\.id) == [first.id])
        #expect(!FileManager.default.fileExists(atPath: library.scriptURL(id: second.id).path))
        #expect(!preferences.audioSourceOrder.contains(.custom(second.id)))
        #expect(CustomSourceStore(library: library, preferences: preferences).items.map(\.id) == [first.id])
    }

    @Test func refusesDuplicatesAndHeaderlessScripts() throws {
        let library = temporaryLibrary()
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let store = CustomSourceStore(library: library, preferences: TestSourcePreferences())
        let script = try CustomSourceFixture.script(host: CustomSourceFixture.host())

        try store.importScript(script)
        #expect(throws: CustomSourceError.duplicate(name: "测试音源")) { try store.importScript(script) }
        #expect(throws: CustomSourceError.missingHeader) { try store.importScript("lx.send('inited', {})") }
        #expect(throws: CustomSourceError.emptyScript) { try store.importScript("  \n") }
        #expect(store.items.count == 1)
    }

    @Test func importsFromFilesAndTheWeb() async throws {
        let library = temporaryLibrary()
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let host = CustomSourceFixture.host()
        let script = try CustomSourceFixture.script(host: host)
        CustomSourceStubProtocol.register(host: host) { request, _ in
            request.url?.path == "/source.js"
                ? CustomSourceStubProtocol.Reply(headers: ["Content-Type": "text/javascript"], body: Data(script.utf8))
                : .json([:], status: 404)
        }
        defer { CustomSourceStubProtocol.unregister(host: host) }
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [CustomSourceStubProtocol.self]
        let store = CustomSourceStore(
            library: library,
            preferences: TestSourcePreferences(),
            downloadSession: URLSession(configuration: sessionConfiguration)
        )

        let web = try await store.import(from: URL(string: "https://\(host)/source.js")!)
        #expect(web.originURL?.host == host)
        await #expect(throws: CustomSourceError.self) {
            try await store.import(from: URL(string: "https://\(host)/missing.js")!)
        }
        await #expect(throws: CustomSourceError.unsupportedURL) {
            try await store.import(from: URL(string: "ftp://\(host)/source.js")!)
        }

        let file = library.directory.appendingPathComponent("picked.js")
        try FileManager.default.createDirectory(at: library.directory, withIntermediateDirectories: true)
        try Data(script.replacingOccurrences(of: "@name 测试音源", with: "@name 本地").utf8).write(to: file)
        let local = try await store.import(from: file)
        #expect(local.metadata.name == "本地")
        #expect(local.originURL == nil)
        #expect(store.items.count == 2)
    }

    @Test func verifyReportsStatus() async throws {
        let library = temporaryLibrary()
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let store = CustomSourceStore(
            library: library,
            preferences: TestSourcePreferences(),
            configuration: CustomSourceFixture.configuration()
        )
        let good = try store.importScript(try CustomSourceFixture.script(host: CustomSourceFixture.host()))
        let bad = try store.importScript("/**\n * @name broken\n */\nthrow new Error('boom')")

        #expect(await store.verify(id: good.id) == .ready(sources: ["kw", "tx", "wy"]))
        guard case .failed(let message) = await store.verify(id: bad.id) else {
            Issue.record("expected a failure")
            return
        }
        #expect(message.contains("boom"))
        #expect(store.lastError(for: bad.id)?.contains("boom") == true)
        #expect(store.item(id: bad.id)?.lastError?.contains("boom") == true)
        // 诊断日志 says why, after the failed script has been dropped.
        #expect(await store.diagnostics(for: bad.id).contains {
            $0.level == .error && $0.message.contains("boom")
        })
    }
}

@Suite("Unblock precedence")
@MainActor
struct UnblockPrecedenceTests {
    @Test func asksProvidersInOrderAndSkipsAttempted() async throws {
        let track = try CustomSourceFixture.track()
        let providers: [any AudioSourceProvider] = [
            FakeProvider(id: .kugou, outcome: .fails),
            FakeProvider(id: .kuwo, outcome: .none),
            FakeProvider(id: .custom("a"), outcome: .found),
            FakeProvider(id: .custom("b"), outcome: .found),
        ]

        let first = await UnblockService.resolve(track, providers: providers, excluding: [])
        #expect(first.source?.id == .custom("a"))
        #expect(first.attemptedSources == [.kugou, .kuwo, .custom("a")])

        let next = await UnblockService.resolve(track, providers: providers, excluding: first.attemptedSources)
        #expect(next.source?.id == .custom("b"))
        #expect(next.attemptedSources == [.custom("b")])
    }

    @Test func lineupFollowsTheCombinedOrderAndSwitches() throws {
        let library = temporaryLibrary()
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let preferences = TestSourcePreferences()
        let store = CustomSourceStore(library: library, preferences: preferences)
        let script = try CustomSourceFixture.script(host: CustomSourceFixture.host())
        let a = try store.importScript(script)
        let b = try store.importScript(script.replacingOccurrences(of: "测试音源", with: "B"))

        // Imported sources start after the built-ins.
        #expect(store.unblockProviders(quality: .exhigh).map(\.id) == [.pyncmd, .kugou, .kuwo, a.sourceID, b.sourceID])
        #expect(store.sources.map(\.isCustom) == [false, false, false, true, true])

        // Move B to the front of the combined list, turn Kugou and A off.
        store.moveSources(fromOffsets: IndexSet(integer: 4), toOffset: 0)
        store.setSourceEnabled(false, for: .kugou)
        store.setSourceEnabled(false, for: a.sourceID)
        #expect(store.unblockProviders(quality: .exhigh).map(\.id) == [b.sourceID, .pyncmd, .kuwo])
        #expect(store.sources.map(\.id) == [b.sourceID, .pyncmd, .kugou, .kuwo, a.sourceID])
        #expect(store.sources.map(\.isEnabled) == [true, true, false, true, false])
        #expect(!preferences.enabledAudioSourceIDs.contains(.kugou))

        // Reordering custom sources among themselves keeps built-in slots.
        store.move(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        #expect(store.sources.map(\.id) == [a.sourceID, .pyncmd, .kugou, .kuwo, b.sourceID])
        #expect(store.hasEnabledSources)
        store.setEnabled(false, id: b.id)
        #expect(!store.hasEnabledSources)
    }

    @Test func customProviderAsksWYWithTheNetEaseID() async throws {
        let library = temporaryLibrary()
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let host = CustomSourceFixture.host()
        let log = StubLog()
        CustomSourceFixture.serve(host: host, log: log)
        defer { CustomSourceStubProtocol.unregister(host: host) }
        let store = CustomSourceStore(
            library: library,
            preferences: TestSourcePreferences(),
            configuration: CustomSourceFixture.configuration()
        )
        let item = try store.importScript(try CustomSourceFixture.script(host: host))
        let track = try CustomSourceFixture.track()

        // 无损 asks for flac; Hi-Res, which the script lacks, falls to flac.
        for (quality, expected) in [(AudioQuality.lossless, "flac"), (.hires, "flac"), (.standard, "128k")] {
            let provider = try #require(store.unblockProviders(quality: quality).first { $0.id == item.sourceID })
            let resolved = try #require(try await provider.resolve(track: track))
            #expect(resolved.id == item.sourceID)
            #expect(resolved.displayName == "测试音源")
            #expect(resolved.url.absoluteString == "https://\(host)/audio/186016-\(expected).mp3")
        }
        let query = log.requests.first?.0.url?.query ?? ""
        #expect(query.contains("interval=04:29"))
        await Task.yield()
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.item(id: item.id)?.status == .ready(sources: ["kw", "tx", "wy"]))
    }

    @Test func customProviderFallsBackToKuwo() async throws {
        let library = temporaryLibrary()
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let host = CustomSourceFixture.host()
        CustomSourceFixture.serve(host: host, wyStatus: 404)
        defer { CustomSourceStubProtocol.unregister(host: host) }
        let store = CustomSourceStore(
            library: library,
            preferences: TestSourcePreferences(),
            configuration: CustomSourceFixture.configuration(),
            songLookup: StubSongLookup(kuwoRID: "12345")
        )
        let item = try store.importScript(try CustomSourceFixture.script(host: host))
        let provider = try #require(store.unblockProviders(quality: .exhigh).first { $0.id == item.sourceID })

        let resolved = try await provider.resolve(track: CustomSourceFixture.track())
        #expect(resolved?.url.absoluteString == "https://\(host)/kw-audio.mp3?rid=12345&quality=320k")
    }

    @Test func aFailingCustomSourceDoesNotStopTheLineup() async throws {
        let library = temporaryLibrary()
        defer { try? FileManager.default.removeItem(at: library.directory) }
        let preferences = TestSourcePreferences()
        preferences.enabledAudioSourceIDs = []
        let store = CustomSourceStore(
            library: library,
            preferences: preferences,
            configuration: CustomSourceFixture.configuration()
        )
        let broken = try store.importScript("/**\n * @name broken\n */\nthrow new Error('boom')")
        let providers = store.unblockProviders(quality: .exhigh) + [FakeProvider(id: .kuwo, outcome: .found)]

        let resolution = await UnblockService.resolve(try CustomSourceFixture.track(), providers: providers, excluding: [])
        #expect(resolution.source?.id == .kuwo)
        #expect(resolution.attemptedSources == [broken.sourceID, .kuwo])
    }
}

@Suite("Audio source ids and order")
struct AudioSourceOrderingTests {
    @Test func rawValuesRoundTrip() {
        #expect(AudioSourceID(rawValue: "kugou") == .kugou)
        #expect(AudioSourceID(rawValue: "custom:abc") == .custom("abc"))
        #expect(AudioSourceID.custom("abc").customScriptID == "abc")
        #expect(AudioSourceID(rawValue: "custom:") == nil)
        #expect(AudioSourceID(rawValue: "netease") == nil)
        #expect(AudioSourceID.allCases == [.pyncmd, .kugou, .kuwo])
        #expect(AudioSourceID.kuwo.isBuiltIn && !AudioSourceID.custom("x").isBuiltIn)
    }

    @Test func effectiveOrderFillsGapsAndDropsStrays() {
        let a = AudioSourceID.custom("a"), b = AudioSourceID.custom("b"), gone = AudioSourceID.custom("gone")
        #expect(AudioSourceOrdering.effectiveOrder(stored: [], customIDs: [a, b]) == [.pyncmd, .kugou, .kuwo, a, b])
        #expect(AudioSourceOrdering.effectiveOrder(stored: [b, gone, .kuwo, b], customIDs: [a, b])
            == [b, .kuwo, .pyncmd, .kugou, a])
        #expect(AudioSourceOrdering.reorderingCustom([b, .pyncmd, a, .kuwo], to: [a, b]) == [a, .pyncmd, b, .kuwo])
    }

    @Test func qualityPicksTheBestAtOrBelowThePreference() {
        #expect(LXQuality(.standard) == .k128)
        #expect(LXQuality(.higher) == .k320)
        #expect(LXQuality(.lossless) == .flac)
        #expect(LXQuality(.hires) == .flac24bit)
        #expect(LXQuality.pick(preferred: .flac24bit, available: ["128k", "320k", "flac"]) == "flac")
        #expect(LXQuality.pick(preferred: .k320, available: ["128k", "flac"]) == "128k")
        #expect(LXQuality.pick(preferred: .k128, available: ["320k", "flac"]) == "320k")
        #expect(LXQuality.pick(preferred: .flac, available: []) == "flac")
    }

    @Test func musicInfoHasLXsOldShape() throws {
        let track = try CustomSourceFixture.track()
        let wy = LXMusicInfo.netease(track)
        #expect(wy["songmid"] as? Int == 186_016)
        #expect(wy["source"] as? String == "wy")
        #expect(wy["singer"] as? String == "周杰伦、Guest")
        #expect(wy["interval"] as? String == "04:29")
        #expect(wy["albumName"] as? String == "叶惠美")
        #expect(wy["albumId"] as? Int == 18_905)
        #expect(wy["img"] as? String == "https://example.invalid/cover.jpg")

        let kg = LXMusicInfo.kugou(track, song: KugouAudioSourceProvider.Song(
            hash: "ABCDEF", albumID: "9", audioID: "42", title: "晴天", artist: "周杰伦", durationSeconds: 269
        ))
        #expect(kg["hash"] as? String == "ABCDEF")
        #expect(kg["songmid"] as? String == "42")
        #expect(kg["source"] as? String == "kg")
        #expect(LXMusicInfo.interval(milliseconds: 3_725_000) == "62:05")
    }
}
