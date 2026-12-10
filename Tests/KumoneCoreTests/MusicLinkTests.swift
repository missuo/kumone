import Foundation
import Testing
@testable import KumoneCore

/// Tests run against the placeholder hosts: web `music.1.com`, short links `1cn.tv`.
@Suite("Music links")
struct MusicLinkTests {
    init() { TestUpstream.configure() }

    // MARK: - Building

    @Test(arguments: [
        (MusicLink.song(1), "https://music.1.com/song?id=1"),
        (.playlist(24381616), "https://music.1.com/playlist?id=24381616"),
        (.album(3), "https://music.1.com/album?id=3"),
        (.artist(6452), "https://music.1.com/artist?id=6452"),
        (.radio(792544462), "https://music.1.com/djradio?id=792544462"),
        (.program(3733590632), "https://music.1.com/program?id=3733590632"),
    ])
    func buildsCanonicalWebLinks(link: MusicLink, expected: String) {
        #expect(link.webURL?.absoluteString == expected)
        // And reads them back.
        #expect(link.webURL.flatMap(MusicLink.init(url:)) == link)
    }

    @Test func buildsAppLinksThatReadBack() {
        for link in [MusicLink.song(1), .playlist(2), .album(3), .artist(4), .radio(5), .program(6)] {
            #expect(link.appURL.absoluteString == "kumone://\(link.pathName)/\(link.id)")
            #expect(MusicLink(url: link.appURL) == link)
        }
    }

    @Test func aTrackLinksToItsEpisodeWhenItIsOne() throws {
        let song = Track(id: 9, name: "Song", artists: [], album: AlbumRef(id: 0, name: "", picUrl: nil), durationMS: 0)
        let episode = Track(id: 9, name: "Episode", artists: [], album: AlbumRef(id: 0, name: "", picUrl: nil),
                            durationMS: 0, programID: 77)
        #expect(MusicLink(track: song) == .song(9))
        #expect(MusicLink(track: episode) == .program(77))
    }

    // MARK: - Reading

    @Test(arguments: [
        ("https://music.1.com/#/playlist?id=24381616", MusicLink.playlist(24381616)),
        ("http://music.1.com/#/song?id=186016", .song(186016)),
        ("https://music.1.com/#/album?id=18905", .album(18905)),
        ("https://music.1.com/#/artist?id=6452", .artist(6452)),
        ("https://music.1.com/#/artist/album?id=6452", .artist(6452)),
        ("https://music.1.com/#/djradio?id=792544462", .radio(792544462)),
        ("https://music.1.com/#/program?id=3733590632", .program(3733590632)),
        ("https://music.1.com/#/dj?id=3733590632", .program(3733590632)),
        ("https://music.1.com/#/my/m/music/playlist?id=8", .playlist(8)),
        ("https://music.1.com/#/discover/toplist?id=3778678", .playlist(3778678)),
        ("https://music.1.com/playlist?id=24381616&userid=1234567", .playlist(24381616)),
        ("https://music.1.com/song?id=186016&uct2=abc&dlt=0846&app_version=9.1.0", .song(186016)),
        ("https://music.1.com/playlist/24381616/1234567/?userid=1234567", .playlist(24381616)),
        ("https://music.1.com/song/186016/?userid=1", .song(186016)),
        ("https://y.music.1.com/m/playlist?id=24381616&userid=1&creatorId=2", .playlist(24381616)),
        ("https://y.music.1.com/m/song?id=186016", .song(186016)),
        ("https://y.music.1.com/m/song/186016", .song(186016)),
        ("https://y.music.1.com/m/radio?id=5", .radio(5)),
        ("https://music.1.com/song/media/outer/url?id=186016.mp3", .song(186016)),
        ("HTTPS://MUSIC.1.COM/#/Playlist?ID=4", .playlist(4)),
        ("kumone://playlist/123", .playlist(123)),
        ("kumone://album?id=7", .album(7)),
        ("kumone://djradio/5", .radio(5)),
    ])
    func readsTheShapesLinksComeIn(text: String, expected: MusicLink) throws {
        let url = try #require(URL(string: text))
        #expect(MusicLink(url: url) == expected)
        #expect(MusicLink(string: "  \(text)\n") == expected)
    }

    @Test(arguments: [
        "https://music.1.com/",
        "https://music.1.com/#/discover",
        "https://music.1.com/#/user/home?id=1",
        "https://music.1.com/#/playlist",
        "https://music.1.com/#/playlist?id=abc",
        "https://music.1.com/playlist?id=0",
        "https://music.1.com.example.com/playlist?id=1",
        "https://evilmusic.1.com/playlist?id=1",
        "https://example.com/playlist?id=1",
        "ftp://music.1.com/playlist?id=1",
        "kumone://settings",
        "https://1cn.tv/AbCd",
    ])
    func rejectsWhatNamesNoPage(text: String) throws {
        let url = try #require(URL(string: text))
        #expect(MusicLink(url: url) == nil)
    }

    @Test func recognizesShortLinks() throws {
        #expect(MusicLink.isShortLink(try #require(URL(string: "https://1cn.tv/AbCd12"))))
        #expect(MusicLink.isShortLink(try #require(URL(string: "http://1cn.tv/x"))))
        #expect(!MusicLink.isShortLink(try #require(URL(string: "https://1cn.tv/"))))
        #expect(!MusicLink.isShortLink(try #require(URL(string: "https://2cn.tv/AbCd"))))
        #expect(!MusicLink.isShortLink(try #require(URL(string: "https://music.1.com/playlist?id=1"))))
    }

    @Test(arguments: [
        ("分享Someone创建的歌单「深夜」: https://1cn.tv/AbCd12 (@某音乐)", "https://1cn.tv/AbCd12"),
        ("分享Someone的单曲《晴天》：https://1cn.tv/XyZ9 (来自@某音乐)", "https://1cn.tv/XyZ9"),
        ("看看这个 https://example.com/a 和 https://music.1.com/playlist?id=5&userid=6 吧",
         "https://music.1.com/playlist?id=5&userid=6"),
        ("用 Kumone 打开 kumone://album/7 试试", "kumone://album/7"),
        ("first https://y.music.1.com/m/song?id=1 then https://1cn.tv/zz", "https://y.music.1.com/m/song?id=1"),
    ])
    func findsTheFirstLinkInShareText(text: String, expected: String) {
        #expect(MusicLink.firstLink(in: text)?.absoluteString == expected)
    }

    @Test func findsNoLinkInPlainText() {
        #expect(MusicLink.firstLink(in: "周杰伦 晴天") == nil)
        #expect(MusicLink.firstLink(in: "https://example.com/playlist?id=1") == nil)
        #expect(MusicLink(string: "分享歌单 https://music.1.com/#/playlist?id=42 好听") == .playlist(42))
        #expect(MusicLink(string: "晴天") == nil)
    }

    // MARK: - Resolving short links

    @Test func followsAShortLinksRedirect() async throws {
        let session = RedirectStub.session([
            "https://1cn.tv/AbCd12": "https://y.music.1.com/m/playlist?id=24381616&userid=1&dlt=0846",
        ])
        let resolver = MusicLinkResolver(session: session)
        let link = try await resolver.resolve("分享Someone创建的歌单「深夜」: https://1cn.tv/AbCd12 (@某音乐)")
        #expect(link == .playlist(24381616))
        // The page itself is never fetched.
        #expect(RedirectStub.requested(in: session) == ["https://1cn.tv/AbCd12"])
    }

    @Test func followsARedirectChain() async throws {
        let session = RedirectStub.session([
            "https://1cn.tv/hop": "https://1cn.tv/hop2",
            "https://1cn.tv/hop2": "https://music.1.com/song?id=186016&userid=1",
        ])
        #expect(try await MusicLinkResolver(session: session).resolve("https://1cn.tv/hop") == .song(186016))
    }

    @Test func aDeadShortLinkNamesNothing() async throws {
        let session = RedirectStub.session(["https://1cn.tv/gone": "https://music.1.com/#404"])
        #expect(try await MusicLinkResolver(session: session).resolve("https://1cn.tv/gone") == nil)
    }

    @Test func aDirectLinkNeedsNoRequest() async throws {
        let session = RedirectStub.session([:])
        #expect(try await MusicLinkResolver(session: session).resolve("https://music.1.com/#/album?id=3") == .album(3))
        #expect(try await MusicLinkResolver(session: session).resolve("没有链接") == nil)
        #expect(RedirectStub.requested(in: session).isEmpty)
    }
}

/// Answers each request with a 302 to the mapped URL, or an empty 200 page.
private final class RedirectStub: URLProtocol, @unchecked Sendable {
    private static let header = "X-Redirect-Stub"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var routes: [String: [String: String]] = [:]
    nonisolated(unsafe) private static var log: [String: [String]] = [:]

    static func session(_ redirects: [String: String]) -> URLSession {
        let id = UUID().uuidString
        lock.lock()
        routes[id] = redirects
        log[id] = []
        lock.unlock()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RedirectStub.self]
        configuration.httpAdditionalHeaders = [header: id]
        return URLSession(configuration: configuration)
    }

    static func requested(in session: URLSession) -> [String] {
        guard let id = session.configuration.httpAdditionalHeaders?[header] as? String else { return [] }
        lock.lock(); defer { lock.unlock() }
        return log[id] ?? []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let id = request.value(forHTTPHeaderField: Self.header) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        Self.lock.lock()
        Self.log[id, default: []].append(url.absoluteString)
        let target = Self.routes[id]?[url.absoluteString]
        Self.lock.unlock()
        if let target, let next = URL(string: target) {
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": target])!
            var redirect = URLRequest(url: next)
            redirect.setValue(id, forHTTPHeaderField: Self.header)
            client?.urlProtocol(self, wasRedirectedTo: redirect, redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("<html></html>".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
