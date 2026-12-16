import Foundation

/// The transport behind `lx.request`: an ephemeral session (no cookies, no
/// cache, no credentials) that refuses anything but http(s), stops reading
/// past a size limit, and hands redirects back to the script the way LX's
/// `needle` does instead of following them.
final class CustomSourceHTTPClient: @unchecked Sendable {
    struct Request {
        var url: URL
        var method: String
        var headers: [String: String]
        var body: Data?
        var timeout: TimeInterval
    }

    struct Response {
        let statusCode: Int
        let statusMessage: String
        let headers: [String: String]
        let body: Data
    }

    enum Failure: LocalizedError {
        case unsupportedScheme
        case tooLarge(Int)
        case transport(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedScheme: return "Only http(s) requests are allowed"
            case .tooLarge(let limit): return "Response larger than \(limit) bytes"
            case .transport(let message): return message
            }
        }
    }

    static let defaultUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    private let session: URLSession
    private let maxResponseBytes: Int

    init(configuration: URLSessionConfiguration? = nil, maxResponseBytes: Int) {
        let configuration = configuration ?? .ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        NetworkProxy.apply(to: configuration)
        session = URLSession(configuration: configuration)
        self.maxResponseBytes = maxResponseBytes
    }

    deinit {
        session.invalidateAndCancel()
    }

    func invalidate() {
        session.invalidateAndCancel()
    }

    /// Starts `request`; `completion` runs once, on a URLSession queue.
    /// Returns the task so the caller can cancel it, or nil when the
    /// request was refused outright (completion has then already run).
    @discardableResult
    func start(_ request: Request, completion: @escaping @Sendable (Result<Response, Failure>) -> Void) -> URLSessionTask? {
        guard let scheme = request.url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            completion(.failure(.unsupportedScheme))
            return nil
        }
        var urlRequest = URLRequest(url: request.url, timeoutInterval: request.timeout)
        urlRequest.httpMethod = request.method
        urlRequest.httpShouldHandleCookies = false
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        if urlRequest.value(forHTTPHeaderField: "User-Agent") == nil {
            urlRequest.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        }
        if let body = request.body, request.method != "GET", request.method != "HEAD" {
            urlRequest.httpBody = body
        }
        let task = session.dataTask(with: urlRequest)
        task.delegate = Collector(limit: maxResponseBytes, completion: completion)
        task.resume()
        return task
    }

    private final class Collector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let limit: Int
        private var completion: (@Sendable (Result<Response, Failure>) -> Void)?
        private var response: HTTPURLResponse?
        private var body = Data()
        private var exceeded = false
        private let lock = NSLock()

        init(limit: Int, completion: @escaping @Sendable (Result<Response, Failure>) -> Void) {
            self.limit = limit
            self.completion = completion
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            // The 3xx itself goes back to the script, `location` and all.
            completionHandler(nil)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            lock.withLock { self.response = response as? HTTPURLResponse }
            if response.expectedContentLength > Int64(limit) {
                lock.withLock { exceeded = true }
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let overflow = lock.withLock { () -> Bool in
                guard !exceeded else { return true }
                if body.count + data.count > limit {
                    exceeded = true
                    return true
                }
                body.append(data)
                return false
            }
            if overflow { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let (completion, result) = lock.withLock { () -> ((@Sendable (Result<Response, Failure>) -> Void)?, Result<Response, Failure>) in
                let completion = self.completion
                self.completion = nil
                if exceeded { return (completion, .failure(.tooLarge(limit))) }
                if let error {
                    return (completion, .failure(.transport(error.localizedDescription)))
                }
                guard let response else {
                    return (completion, .failure(.transport("Invalid HTTP response")))
                }
                var headers: [String: String] = [:]
                for (key, value) in response.allHeaderFields {
                    headers[String(describing: key).lowercased()] = String(describing: value)
                }
                return (completion, .success(Response(
                    statusCode: response.statusCode,
                    statusMessage: HTTPURLResponse.localizedString(forStatusCode: response.statusCode),
                    headers: headers,
                    body: body
                )))
            }
            completion?(result)
        }
    }
}
