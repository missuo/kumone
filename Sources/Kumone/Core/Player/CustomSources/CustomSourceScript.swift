import Foundation
import JavaScriptCore
import os.log

/// Runs one LX Music custom source script in its own JavaScriptCore VM.
///
/// The script sees what LX gives it — the `lx` global (`lx.request`,
/// `lx.send`, `lx.on`, `lx.utils`, `lx.currentScriptInfo`, `lx.version`,
/// `lx.env`), `console`, timers — and nothing else: no file system, no
/// `fetch`, no access to the app. Every JavaScript call happens on the
/// host's own serial queue; callers wait on continuations with timeouts
/// that fire from another queue, so a script that throws, never answers or
/// even spins forever costs that one request a timeout and never blocks
/// playback.
final class CustomSourceScript: @unchecked Sendable {
    struct Configuration: @unchecked Sendable {
        /// How long the script may take to call `lx.send('inited', …)`.
        var initTimeout: TimeInterval = 10
        /// How long one `musicUrl` request may take, all its HTTP included.
        var requestTimeout: TimeInterval = 15
        /// Default and ceiling for a single `lx.request`.
        var httpTimeout: TimeInterval = 15
        /// Largest response body `lx.request` reads.
        var maxResponseBytes = 5 * 1_048_576
        /// `lx.request`s in flight at once.
        var maxConcurrentHTTP = 8
        /// Console and error lines kept for diagnostics.
        var maxLogEntries = 200
        /// A script whose JavaScript has run without returning for this
        /// long when a timeout fires is stuck (an endless loop), not slow.
        var stuckThreshold: TimeInterval = 2
        /// Test seam: the session configuration `lx.request` uses.
        var urlSessionConfiguration: URLSessionConfiguration?

        static let standard = Configuration()
    }

    /// What the script declared in `lx.send('inited', { sources })`,
    /// filtered to what LX itself would accept.
    struct Capabilities: Sendable, Hashable {
        struct Source: Sendable, Hashable {
            let actions: [String]
            let qualitys: [String]
        }

        let sources: [String: Source]

        func supportsMusicURL(_ source: String) -> Bool {
            sources[source]?.actions.contains("musicUrl") == true
        }

        /// LX source keys that can serve `musicUrl`, in LX's order.
        var musicURLSources: [String] {
            ["kw", "kg", "tx", "wy", "mg"].filter(supportsMusicURL)
        }
    }

    struct LogEntry: Sendable, Hashable {
        enum Level: String, Sendable {
            case debug, log, info, warn, error
        }

        let date: Date
        let level: Level
        let message: String
    }

    /// `lx.send('updateAlert', { log, updateUrl })`.
    struct UpdateAlert: Sendable, Hashable {
        let log: String
        let updateURL: URL?
    }

    enum Event: Sendable {
        case log(LogEntry)
        case updateAlert(UpdateAlert)
    }

    private enum State {
        case idle
        case initializing
        case ready(Capabilities)
        case failed(Error)
    }

    let id: String
    let metadata: CustomSourceMetadata
    let configuration: Configuration

    private static let log = Logger(subsystem: "sb.moe.kumone", category: "custom-source")

    private let scriptText: String
    private let queue: DispatchQueue
    /// Timeouts fire here, never on `queue`, which a stuck script holds.
    private let timeoutQueue: DispatchQueue
    private let http: CustomSourceHTTPClient
    private let onEvent: (@Sendable (Event) -> Void)?

    private let lock = NSLock()
    // Guarded by `lock`.
    private var state = State.idle
    private var initWaiters: [UUID: CheckedContinuation<Capabilities, Error>] = [:]
    private var calls: [Int: CheckedContinuation<URL, Error>] = [:]
    private var nextCallID = 0
    private var logEntries: [LogEntry] = []
    private var isShutDown = false
    private var jsEnteredAt: Date?

    // Confined to `queue`.
    private var virtualMachine: JSVirtualMachine?
    private var context: JSContext?
    private var hooks: JSValue?
    private var httpTasks: [Int: URLSessionTask] = [:]

    init(
        id: String,
        script: String,
        metadata: CustomSourceMetadata,
        configuration: Configuration = .standard,
        onEvent: (@Sendable (Event) -> Void)? = nil
    ) {
        self.id = id
        self.scriptText = script
        self.metadata = metadata
        self.configuration = configuration
        self.onEvent = onEvent
        self.queue = DispatchQueue(label: "sb.moe.kumone.custom-source.\(id)", qos: .userInitiated)
        self.timeoutQueue = DispatchQueue(label: "sb.moe.kumone.custom-source.\(id).timeouts", qos: .userInitiated)
        self.http = CustomSourceHTTPClient(
            configuration: configuration.urlSessionConfiguration,
            maxResponseBytes: configuration.maxResponseBytes
        )
    }

    deinit {
        http.invalidate()
    }

    // MARK: - Public API

    /// Runs the script, once, and waits for it to call
    /// `lx.send('inited', …)`. Later calls return the same outcome.
    @discardableResult
    func initialize() async throws -> Capabilities {
        let token = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Capabilities, Error>) in
                enum Next { case resume(Result<Capabilities, Error>), wait, start }
                let next: Next = lock.withLock {
                    if isShutDown { return .resume(.failure(CustomSourceError.initFailed("shut down"))) }
                    switch state {
                    case .ready(let capabilities): return .resume(.success(capabilities))
                    case .failed(let error): return .resume(.failure(error))
                    case .initializing:
                        initWaiters[token] = continuation
                        return .wait
                    case .idle:
                        state = .initializing
                        initWaiters[token] = continuation
                        return .start
                    }
                }
                switch next {
                case .resume(let result): continuation.resume(with: result)
                case .wait: break
                case .start: startEvaluation()
                }
            }
        } onCancel: {
            let waiter = lock.withLock { initWaiters.removeValue(forKey: token) }
            waiter?.resume(throwing: CancellationError())
        }
    }

    /// Asks the script for `musicUrl` (`lx.on('request')` with
    /// `{ source, action: 'musicUrl', info: { type: quality, musicInfo } }`).
    /// `musicInfoJSON` is the LX `musicInfo` object, serialized.
    func musicURL(source: String, quality: String, musicInfoJSON: String) async throws -> URL {
        let capabilities = try await initialize()
        guard capabilities.supportsMusicURL(source) else { throw CustomSourceError.unsupportedSource }
        let payload = #"{"source":\#(Self.jsonString(source)),"action":"musicUrl","info":{"type":\#(Self.jsonString(quality)),"musicInfo":\#(musicInfoJSON)}}"#
        let callID = lock.withLock { () -> Int in
            nextCallID += 1
            return nextCallID
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                let accepted = lock.withLock { () -> Bool in
                    guard !isShutDown else { return false }
                    calls[callID] = continuation
                    return true
                }
                guard accepted else {
                    continuation.resume(throwing: CustomSourceError.requestFailed("shut down"))
                    return
                }
                if Task.isCancelled {
                    completeCall(callID, with: .failure(CancellationError()))
                    return
                }
                let timeout = configuration.requestTimeout
                timeoutQueue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self else { return }
                    // Judged now, as the timeout fires: by the time the
                    // caller looks, a long loop may have ended.
                    let error: CustomSourceError = self.isStuck ? .scriptUnresponsive : .requestTimedOut
                    self.completeCall(callID, with: .failure(error))
                }
                queue.async { [weak self] in
                    self?.runJS { $0.dispatch(callID: callID, payload: payload) }
                }
            }
        } onCancel: {
            completeCall(callID, with: .failure(CancellationError()))
        }
    }

    /// Console output and errors, oldest first.
    var diagnostics: [LogEntry] {
        lock.withLock { logEntries }
    }

    /// Whether the script's JavaScript has been running without returning
    /// for at least `stuckThreshold` — a synchronous endless loop, which
    /// JavaScriptCore offers no public way to interrupt.
    var isStuck: Bool {
        lock.withLock {
            guard let enteredAt = jsEnteredAt else { return false }
            return Date().timeIntervalSince(enteredAt) >= configuration.stuckThreshold
        }
    }

    /// Fails everything waiting, cancels HTTP and releases the VM.
    func shutdown() {
        let (waiters, pending) = lock.withLock { () -> ([CheckedContinuation<Capabilities, Error>], [CheckedContinuation<URL, Error>]) in
            isShutDown = true
            if case .initializing = state { state = .failed(CustomSourceError.initFailed("shut down")) }
            let waiters = Array(initWaiters.values)
            let pending = Array(calls.values)
            initWaiters.removeAll()
            calls.removeAll()
            return (waiters, pending)
        }
        waiters.forEach { $0.resume(throwing: CancellationError()) }
        pending.forEach { $0.resume(throwing: CancellationError()) }
        http.invalidate()
        queue.async { [self] in
            httpTasks.values.forEach { $0.cancel() }
            httpTasks.removeAll()
            hooks = nil
            context = nil
            virtualMachine = nil
        }
    }

    // MARK: - Completion

    private func finishInit(_ result: Result<Capabilities, Error>) {
        let waiters = lock.withLock { () -> [CheckedContinuation<Capabilities, Error>]? in
            guard case .initializing = state else { return nil }
            switch result {
            case .success(let capabilities): state = .ready(capabilities)
            case .failure(let error): state = .failed(error)
            }
            let waiters = Array(initWaiters.values)
            initWaiters.removeAll()
            return waiters
        }
        guard let waiters else { return }
        if case .failure(let error) = result {
            record(.error, error.localizedDescription)
        }
        waiters.forEach { $0.resume(with: result) }
    }

    private func completeCall(_ callID: Int, with result: Result<URL, Error>) {
        let continuation = lock.withLock { calls.removeValue(forKey: callID) }
        continuation?.resume(with: result)
    }

    private var isInitializing: Bool {
        lock.withLock {
            if case .initializing = state { return true }
            return false
        }
    }

    private func record(_ level: LogEntry.Level, _ message: String) {
        let entry = LogEntry(date: Date(), level: level, message: String(message.prefix(4_096)))
        lock.withLock {
            logEntries.append(entry)
            if logEntries.count > configuration.maxLogEntries {
                logEntries.removeFirst(logEntries.count - configuration.maxLogEntries)
            }
        }
        if level == .error || level == .warn {
            Self.log.error("source=\(self.id, privacy: .public) \(level.rawValue, privacy: .public): \(entry.message, privacy: .public)")
        }
        onEvent?(.log(entry))
    }

    // MARK: - JavaScript (queue only)

    private func startEvaluation() {
        queue.async { [weak self] in
            guard let self else { return }
            // Counted from here, so the timeout measures the script's own
            // start-up, not how soon a busy machine ran this queue.
            let timeout = self.configuration.initTimeout
            self.timeoutQueue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                let error: CustomSourceError = self.isStuck ? .scriptUnresponsive : .initTimedOut
                self.finishInit(.failure(error))
            }
            self.runJS { $0.evaluate() }
        }
    }

    /// Runs `body` (on `queue`) with the time it entered JavaScript noted,
    /// for `isStuck`.
    private func runJS(_ body: (CustomSourceScript) -> Void) {
        lock.withLock { jsEnteredAt = Date() }
        body(self)
        lock.withLock { jsEnteredAt = nil }
    }

    private func evaluate() {
        guard let virtualMachine = JSVirtualMachine(),
              let context = JSContext(virtualMachine: virtualMachine)
        else {
            finishInit(.failure(CustomSourceError.initFailed("JavaScriptCore unavailable")))
            return
        }
        self.virtualMachine = virtualMachine
        self.context = context
        context.name = "Kumone custom source: \(metadata.name)"
        // Not stored on the context: an uncaught error is reported and
        // dropped, so it cannot leak into a later native call.
        context.exceptionHandler = { [weak self] _, exception in
            self?.handleUncaught(exception)
        }

        let native = makeNativeBridge(in: context)
        let scriptInfo: [String: Any] = [
            "name": metadata.name,
            "description": metadata.description,
            "version": metadata.version,
            "author": metadata.author,
            "homepage": metadata.homepage,
            "rawScript": scriptText,
        ]
        let factory = context.evaluateScript(
            CustomSourcePreload.source,
            withSourceURL: URL(string: "kumone-custom-source://preload.js")
        )
        guard let factory, factory.isObject,
              let hooks = factory.call(withArguments: [native, scriptInfo]),
              hooks.isObject
        else {
            finishInit(.failure(CustomSourceError.initFailed("preload failed")))
            return
        }
        self.hooks = hooks
        guard isInitializing else { return }
        context.evaluateScript(scriptText, withSourceURL: URL(string: "kumone-custom-source://\(id).js"))
    }

    private func handleUncaught(_ exception: JSValue?) {
        let message = Self.describe(exception)
        record(.error, message)
        // LX treats an error before `inited` as the script failing to start.
        finishInit(.failure(CustomSourceError.initFailed(message)))
    }

    private func dispatch(callID: Int, payload: String) {
        guard let dispatch = hooks?.objectForKeyedSubscript("dispatch"), dispatch.isObject else {
            completeCall(callID, with: .failure(CustomSourceError.requestFailed("script not running")))
            return
        }
        dispatch.call(withArguments: [callID, payload])
    }

    private func fireTimer(_ timerID: Int) {
        guard let fire = hooks?.objectForKeyedSubscript("fireTimer"), fire.isObject else { return }
        fire.call(withArguments: [timerID])
    }

    private func deliverHTTP(
        requestID: Int,
        result: Result<CustomSourceHTTPClient.Response, CustomSourceHTTPClient.Failure>,
        binary: Bool
    ) {
        httpTasks.removeValue(forKey: requestID)
        guard let context, let deliver = hooks?.objectForKeyedSubscript("httpResponse"), deliver.isObject else { return }
        switch result {
        case .success(let response):
            deliver.call(withArguments: [
                requestID, NSNull(), response.statusCode, response.statusMessage,
                response.headers, Self.makeUint8Array(response.body, in: context), binary,
            ])
        case .failure(let failure):
            record(.warn, "lx.request failed: \(failure.localizedDescription)")
            deliver.call(withArguments: [
                requestID, failure.localizedDescription, 0, "", [String: String](),
                Self.makeUint8Array(Data(), in: context), binary,
            ])
        }
    }

    private func startHTTP(requestID: Int, urlString: String, optionsJSON: String, body: Data?) {
        struct Options: Decodable {
            var method: String?
            var headers: [String: String]?
            var timeout: Double?
            var binary: Bool?
        }
        let options = (try? JSONDecoder().decode(Options.self, from: Data(optionsJSON.utf8)))
            ?? Options(method: nil, headers: nil, timeout: nil, binary: nil)
        let binary = options.binary ?? false
        let fail: (String) -> Void = { [weak self] message in
            self?.queue.async {
                self?.runJS { $0.deliverHTTP(requestID: requestID, result: .failure(.transport(message)), binary: binary) }
            }
        }
        guard let url = URL(string: urlString) else {
            fail("Invalid URL: \(urlString.prefix(200))")
            return
        }
        guard httpTasks.count < configuration.maxConcurrentHTTP else {
            fail("Too many concurrent requests")
            return
        }
        let cap = configuration.httpTimeout
        let requested = (options.timeout ?? 0) / 1_000
        let request = CustomSourceHTTPClient.Request(
            url: url,
            method: (options.method ?? "GET").uppercased(),
            headers: options.headers ?? [:],
            body: body,
            timeout: requested > 0 ? min(requested, cap) : cap
        )
        let task = http.start(request) { [weak self] result in
            self?.queue.async {
                self?.runJS { $0.deliverHTTP(requestID: requestID, result: result, binary: binary) }
            }
        }
        if let task { httpTasks[requestID] = task }
    }

    // MARK: - Native bridge

    private func makeNativeBridge(in context: JSContext) -> JSValue {
        let native = JSValue(newObjectIn: context)!
        func define<Block>(_ name: String, _ block: Block) {
            native.setObject(unsafeBitCast(block, to: AnyObject.self), forKeyedSubscript: name as NSString)
        }
        func fail(_ error: Error) -> JSValue {
            let context = JSContext.current() ?? context
            context.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: context)
            return JSValue(undefinedIn: context)
        }
        func bytes(_ data: Data) -> JSValue {
            Self.makeUint8Array(data, in: JSContext.current() ?? context)
        }

        let log: @convention(block) (String, String) -> Void = { [weak self] level, message in
            self?.record(LogEntry.Level(rawValue: level) ?? .log, message)
        }
        define("log", log)

        let reportError: @convention(block) (String) -> Void = { [weak self] message in
            guard let self else { return }
            self.record(.error, message)
            self.finishInit(.failure(CustomSourceError.initFailed(message)))
        }
        define("reportError", reportError)

        let setTimer: @convention(block) (JSValue, JSValue) -> Void = { [weak self] id, delay in
            guard let self else { return }
            let timerID = Int(id.toInt32())
            let milliseconds = max(0, delay.toDouble().isFinite ? delay.toDouble() : 0)
            self.queue.asyncAfter(deadline: .now() + milliseconds / 1_000) { [weak self] in
                self?.runJS { $0.fireTimer(timerID) }
            }
        }
        define("setTimer", setTimer)

        let utf8Encode: @convention(block) (String) -> JSValue = { string in
            bytes(Data(string.utf8))
        }
        define("utf8Encode", utf8Encode)

        let utf8Decode: @convention(block) (JSValue) -> String = { value in
            String(decoding: Self.data(from: value) ?? Data(), as: UTF8.self)
        }
        define("utf8Decode", utf8Decode)

        let base64Encode: @convention(block) (JSValue) -> String = { value in
            (Self.data(from: value) ?? Data()).base64EncodedString()
        }
        define("base64Encode", base64Encode)

        let base64Decode: @convention(block) (String) -> JSValue = { string in
            bytes(CustomSourceCrypto.base64Decode(string))
        }
        define("base64Decode", base64Decode)

        let md5: @convention(block) (JSValue) -> String = { value in
            CustomSourceCrypto.md5Hex(Self.data(from: value) ?? Data())
        }
        define("md5", md5)

        let aesEncrypt: @convention(block) (JSValue, String, JSValue, JSValue) -> JSValue = { data, mode, key, iv in
            do {
                return bytes(try CustomSourceCrypto.aesEncrypt(
                    Self.data(from: data) ?? Data(), mode: mode,
                    key: Self.data(from: key) ?? Data(), iv: Self.data(from: iv) ?? Data()
                ))
            } catch {
                return fail(error)
            }
        }
        define("aesEncrypt", aesEncrypt)

        let rsaEncrypt: @convention(block) (JSValue, String) -> JSValue = { data, key in
            do {
                return bytes(try CustomSourceCrypto.rsaEncryptNoPadding(Self.data(from: data) ?? Data(), publicKeyPEM: key))
            } catch {
                return fail(error)
            }
        }
        define("rsaEncrypt", rsaEncrypt)

        let randomBytes: @convention(block) (JSValue) -> JSValue = { size in
            bytes(CustomSourceCrypto.randomBytes(min(max(Int(size.toInt32()), 0), 65_536)))
        }
        define("randomBytes", randomBytes)

        let inflate: @convention(block) (JSValue) -> JSValue = { value in
            do { return bytes(try CustomSourceCrypto.inflate(Self.data(from: value) ?? Data())) } catch { return fail(error) }
        }
        define("inflate", inflate)

        let deflate: @convention(block) (JSValue) -> JSValue = { value in
            do { return bytes(try CustomSourceCrypto.deflate(Self.data(from: value) ?? Data())) } catch { return fail(error) }
        }
        define("deflate", deflate)

        let request: @convention(block) (JSValue, String, String, JSValue) -> Void = { [weak self] id, url, options, body in
            self?.startHTTP(
                requestID: Int(id.toInt32()),
                urlString: url,
                optionsJSON: options,
                body: body.isNull || body.isUndefined ? nil : Self.data(from: body)
            )
        }
        define("request", request)

        let abortRequest: @convention(block) (JSValue) -> Void = { [weak self] id in
            self?.httpTasks.removeValue(forKey: Int(id.toInt32()))?.cancel()
        }
        define("abortRequest", abortRequest)

        let inited: @convention(block) (String) -> Void = { [weak self] json in
            guard let self else { return }
            guard let capabilities = Self.parseCapabilities(json) else {
                self.finishInit(.failure(CustomSourceError.initFailed("invalid init info")))
                return
            }
            self.record(.info, "inited: \(capabilities.musicURLSources.joined(separator: ","))")
            self.finishInit(.success(capabilities))
        }
        define("inited", inited)

        let initFailed: @convention(block) (String) -> Void = { [weak self] message in
            self?.finishInit(.failure(CustomSourceError.initFailed(message)))
        }
        define("initFailed", initFailed)

        let updateAlert: @convention(block) (String, JSValue) -> Void = { [weak self] log, url in
            let updateURL = url.isString ? URL(string: url.toString()) : nil
            self?.onEvent?(.updateAlert(UpdateAlert(log: log, updateURL: updateURL)))
        }
        define("updateAlert", updateAlert)

        let respond: @convention(block) (JSValue, JSValue, String) -> Void = { [weak self] id, ok, payload in
            guard let self else { return }
            let callID = Int(id.toInt32())
            if ok.toBool() {
                guard payload.count <= 2_048,
                      let url = URL(string: payload),
                      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                      url.host?.isEmpty == false
                else {
                    self.completeCall(callID, with: .failure(CustomSourceError.invalidResult))
                    return
                }
                self.completeCall(callID, with: .success(url))
            } else {
                self.record(.warn, "musicUrl failed: \(payload)")
                self.completeCall(callID, with: .failure(CustomSourceError.requestFailed(payload)))
            }
        }
        define("respond", respond)

        return native
    }

    // MARK: - Helpers

    private static func parseCapabilities(_ json: String) -> Capabilities? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let sources = object["sources"] as? [String: [String: Any]]
        else { return nil }
        var result: [String: Capabilities.Source] = [:]
        for (key, value) in sources {
            result[key] = Capabilities.Source(
                actions: value["actions"] as? [String] ?? [],
                qualitys: value["qualitys"] as? [String] ?? []
            )
        }
        return Capabilities(sources: result)
    }

    private static func describe(_ exception: JSValue?) -> String {
        guard let exception else { return "Unknown error" }
        var message = exception.toString() ?? "Unknown error"
        if let line = exception.objectForKeyedSubscript("line"), line.isNumber {
            message += " (line \(line.toInt32()))"
        }
        return message
    }

    static func jsonString(_ value: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [value], options: [.fragmentsAllowed])) ?? Data("[\"\"]".utf8)
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }

    /// A Uint8Array holding a copy of `data`.
    static func makeUint8Array(_ data: Data, in context: JSContext) -> JSValue {
        let ref = context.jsGlobalContextRef
        var exception: JSValueRef?
        guard let object = JSObjectMakeTypedArray(ref, kJSTypedArrayTypeUint8Array, data.count, &exception) else {
            return JSValue(undefinedIn: context)
        }
        if !data.isEmpty, let pointer = JSObjectGetTypedArrayBytesPtr(ref, object, &exception) {
            data.copyBytes(to: pointer.assumingMemoryBound(to: UInt8.self), count: data.count)
        }
        return JSValue(jsValueRef: object, in: context)
    }

    /// The bytes of a typed array (the preload passes only whole,
    /// zero-offset Uint8Arrays).
    static func data(from value: JSValue) -> Data? {
        guard let context = value.context, value.isObject else { return nil }
        let ref = context.jsGlobalContextRef
        var exception: JSValueRef?
        guard JSValueGetTypedArrayType(ref, value.jsValueRef, &exception) != kJSTypedArrayTypeNone,
              let object = JSValueToObject(ref, value.jsValueRef, &exception)
        else { return nil }
        let length = JSObjectGetTypedArrayByteLength(ref, object, &exception)
        guard length > 0, let pointer = JSObjectGetTypedArrayBytesPtr(ref, object, &exception) else { return Data() }
        return Data(bytes: pointer, count: length)
    }
}
