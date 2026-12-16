import Foundation

/// A page of the service that a link names: what a share link points at and
/// what a pasted or opened link opens (#160).
///
/// `webURL` builds the canonical link, `https://<web host>/playlist?id=123`,
/// which the official clients and browsers open. `init?(url:)` reads the
/// shapes links come in:
///
/// - `https://<web host>/#/playlist?id=123` and other web pages under the hash,
///   such as `/#/my/m/music/playlist?id=` or `/#/discover/toplist?id=`
/// - `https://<web host>/playlist?id=123&userid=456` and other extra parameters
/// - `https://<web host>/playlist/123/456/?userid=…`
/// - the mobile pages, `https://y.<web host>/m/playlist?id=123`
/// - Kumone's own `kumone://playlist/123` (or `kumone://playlist?id=123`)
///
/// Short links, `https://<short host>/AbCd`, name no page until followed:
/// `MusicLinkResolver` follows them.
enum MusicLink: Hashable {
    case song(Int)
    case playlist(Int)
    case album(Int)
    case artist(Int)
    /// A podcast (`djradio`).
    case radio(Int)
    /// A podcast episode.
    case program(Int)

    static let appScheme = "kumone"

    var id: Int {
        switch self {
        case .song(let id), .playlist(let id), .album(let id), .artist(let id),
             .radio(let id), .program(let id):
            return id
        }
    }

    /// The page's name in the service's paths, and in Kumone's own links.
    var pathName: String {
        switch self {
        case .song: return "song"
        case .playlist: return "playlist"
        case .album: return "album"
        case .artist: return "artist"
        case .radio: return "djradio"
        case .program: return "program"
        }
    }

    /// The link to share, `https://<web host>/<page>?id=<id>`; nil before the
    /// hosts are configured.
    var webURL: URL? { Upstream.webURL("/\(pathName)?id=\(id)") }

    /// Kumone's own link, `kumone://<page>/<id>`, for opening the page in Kumone.
    var appURL: URL { URL(string: "\(Self.appScheme)://\(pathName)/\(id)")! }

    /// The link to a track: its podcast episode when it is one, else the song.
    init(track: Track) {
        self = track.programID.map(MusicLink.program) ?? .song(track.id)
    }

    // MARK: - Reading links

    /// The page `url` names, or nil if it is no link to one. Short links are
    /// nil here; see `isShortLink` and `MusicLinkResolver`.
    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased() else { return nil }
        if scheme == Self.appScheme {
            // kumone://playlist/123: the page is the host.
            guard let host = components.host,
                  let link = Self.link(pages: [host] + Self.segments(components.path),
                                       query: components.queryItems) else { return nil }
            self = link
            return
        }
        guard ["http", "https"].contains(scheme), let host = components.host?.lowercased(),
              Self.isWebHost(host) else { return nil }
        // Web pages behind the hash router: /#/playlist?id=123.
        if let fragment = components.fragment, fragment.hasPrefix("/"),
           let inner = URLComponents(string: fragment),
           let link = Self.link(pages: Self.segments(inner.path), query: inner.queryItems) {
            self = link
            return
        }
        guard let link = Self.link(pages: Self.segments(components.path), query: components.queryItems) else {
            return nil
        }
        self = link
    }

    /// Reads `text` as a link, or failing that the first link in it.
    init?(string text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let link = MusicLink(url: url) {
            self = link
        } else if let url = Self.firstLink(in: text), let link = MusicLink(url: url) {
            self = link
        } else {
            return nil
        }
    }

    /// Whether `url` is one of the service's short links, which redirect to
    /// the page they name.
    static func isShortLink(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), let shortHost = Upstream.shortLinkHost else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            && (host == shortHost || host.hasSuffix("." + shortHost))
            && !segments(url.path).isEmpty
    }

    /// The first link in free text that names a page or is a short link, as
    /// in the share text the official app copies:
    /// `分享xxx的歌单《…》: https://<short host>/AbCd (@…)`.
    static func firstLink(in text: String) -> URL? {
        let candidates = links(in: text)
        return candidates.first { MusicLink(url: $0) != nil || isShortLink($0) }
    }

    // MARK: - Private

    /// Every http(s) or kumone link in `text`, in order.
    private static func links(in text: String) -> [URL] {
        var found: [(offset: Int, url: URL)] = []
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: range) {
                guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { continue }
                found.append((match.range.location, url))
            }
        }
        // The detector skips custom schemes.
        let pattern = "\(appScheme)://[A-Za-z0-9/?=&_.%-]+"
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let swiftRange = Range(match.range, in: text),
                      let url = URL(string: String(text[swiftRange])) else { continue }
                found.append((match.range.location, url))
            }
        }
        return found.sorted { $0.offset < $1.offset }.map(\.url)
    }

    private static func isWebHost(_ host: String) -> Bool {
        guard let webHost = Upstream.webHost else { return false }
        return host == webHost || host.hasSuffix("." + webHost)
    }

    private static func segments(_ path: String) -> [String] {
        path.split(separator: "/").map { $0.lowercased() }
    }

    /// The first page name among `pages`, with the id from the `id` parameter
    /// or else the segment after it. The first, so `/artist/album?id=` is the
    /// artist's album list rather than an album.
    private static func link(pages: [String], query: [URLQueryItem]?) -> MusicLink? {
        guard let index = pages.firstIndex(where: { kind(named: $0) != nil }),
              let make = kind(named: pages[index]) else { return nil }
        let queryID = query?.first { $0.name.lowercased() == "id" }?.value.flatMap(leadingNumber)
        let pathID = pages.indices.contains(index + 1) ? leadingNumber(pages[index + 1]) : nil
        guard let id = queryID ?? pathID, id > 0 else { return nil }
        return make(id)
    }

    private static func kind(named name: String) -> ((Int) -> MusicLink)? {
        switch name {
        case "song": return MusicLink.song
        // A chart is a playlist.
        case "playlist", "toplist": return MusicLink.playlist
        case "album": return MusicLink.album
        case "artist": return MusicLink.artist
        case "djradio", "radio": return MusicLink.radio
        // `dj` is the older episode page.
        case "program", "dj": return MusicLink.program
        default: return nil
        }
    }

    /// `123` from `123`, `123.mp3` or `123abc`; nil without leading digits.
    private static func leadingNumber(_ text: String) -> Int? {
        let digits = text.prefix { $0.isASCII && $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }
}

/// Turns pasted text or an opened link into the page it names, following a
/// short link's redirects to find out (#160).
struct MusicLinkResolver {
    private let session: URLSession

    init(session: URLSession = NetworkProxy.sharedSession) {
        self.session = session
    }

    /// The page `text` names: read directly when it can be, else by following
    /// its first short link. Nil when nothing in it leads to a page.
    func resolve(_ text: String) async throws -> MusicLink? {
        if let link = MusicLink(string: text) { return link }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: trimmed).flatMap { MusicLink.isShortLink($0) ? $0 : nil }
            ?? MusicLink.firstLink(in: text)
        guard let url else { return nil }
        return try await resolve(url)
    }

    /// The page `url` names, following redirects when it is a short link.
    /// Redirects are followed one hop at a time from each response's
    /// `Location`, so the page itself is never downloaded and the logic does
    /// not depend on how a URL loading system reports redirects.
    func resolve(_ url: URL) async throws -> MusicLink? {
        if let link = MusicLink(url: url) { return link }
        guard MusicLink.isShortLink(url) else { return nil }
        var current = url
        for _ in 0..<Self.maxHops {
            var request = URLRequest(url: current)
            request.timeoutInterval = 10
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            let (_, response) = try await session.data(for: request, delegate: NoRedirects.shared)
            guard let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
                  let location = http.value(forHTTPHeaderField: "Location"),
                  let next = URL(string: location, relativeTo: current)?.absoluteURL else {
                return response.url.flatMap(MusicLink.init(url:))
            }
            if let link = MusicLink(url: next) { return link }
            current = next
        }
        return nil
    }

    private static let maxHops = 5

    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
}

/// Refuses automatic redirects so `resolve(_:)` sees each 3xx response.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = NoRedirects()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
