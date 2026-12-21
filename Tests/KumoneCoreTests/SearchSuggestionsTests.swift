import Foundation
import Testing
#if os(macOS)
import AppKit
#endif
@testable import KumoneCore

@Suite("Search suggestions", .timeLimit(.minutes(1)))
@MainActor
struct SearchSuggestionsTests {
    init() { TestUpstream.configure() }

    #if os(macOS)
    /// Keep the search window active without taking focus from the test runner.
    private final class SearchWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    @Test func returnKeepsSuggestionsClosedWhenALookupFinishesLate() async throws {
        _ = NSApplication.shared
        let window = SearchWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        let field = CapsuleSearchField(loadKeyword: { nil })
        window.contentView = field
        let started = AsyncGate()
        let reply = AsyncGate()
        let model = SearchSuggestionsModel(debounce: .zero) { query in
            await started.open()
            await reply.wait()
            return SearchSuggestions(keywords: [query + " Live"])
        }
        let controller = SearchSuggestionsController(field: field, model: model)
        defer {
            field.onFocusChange?(false)
            withExtendedLifetime(controller) {}
        }
        var submitted: String?
        field.onSubmit = { submitted = $0 }
        field.stringValue = "james taylor"
        field.onTextChange?(field.stringValue)
        let lookup = try #require(model.lookup)
        await started.wait()
        #expect(window.childWindows?.isEmpty == false)

        let handled = field.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(handled && submitted == "james taylor")
        #expect(window.childWindows?.isEmpty ?? true)
        await reply.open()
        await lookup.value
        // Let the panel process any rebuilds queued by the model.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(window.childWindows?.isEmpty ?? true)
        #expect(field.stringValue == "james taylor")

        field.stringValue += " l"
        field.onTextChange?(field.stringValue)
        #expect(window.childWindows?.isEmpty == false)
    }
    #endif

    // MARK: - API

    @Test func decodesTheRecordedMatches() throws {
        let body = try #require(APIFixture.decode(MusicAPI.SearchSuggestResponse.self, "search-suggest-web").result)
        #expect(body.order == ["songs", "artists", "albums", "playlists"])
        let song = try #require(body.songs?.first)
        #expect(song.id == 210049 && song.name == "布拉格广场")
        #expect(song.artists.map(\.name) == ["蔡依林", "周杰伦"])
        #expect(song.album.name == "看我72变")
        #expect(song.durationMS > 0)
        #expect(body.artists?.first?.name.isEmpty == false)
        #expect(body.albums?.first?.artistName == "蔡依林")
        #expect(body.playlists?.first?.name.isEmpty == false)

        let suggestions = SearchSuggestions(keywords: ["a"], matches: body)
        #expect(suggestions.order == [.songs, .artists, .albums, .playlists])
        #expect(suggestions.songs.count == 2 && !suggestions.isEmpty)
    }

    @Test func requestsKeywordSuggestions() async throws {
        let reply = try APIFixture.string("search-suggest-keyword")
        let stub = APIStub { _ in (200, reply) }
        let keywords = try await MusicAPI.searchSuggestKeywords("周杰伦", using: stub.client())
        #expect(keywords.first == "周杰伦")
        #expect(keywords.count == 6 && Set(keywords).count == keywords.count)
        let request = try #require(stub.requests.first)
        #expect(request.path == "/eapi/search/suggest/keyword")
        #expect(request.payload["s"] as? String == "周杰伦")
    }

    @Test func nothingMatchingIsAnEmptyResult() async throws {
        // What the service answers when nothing matches.
        let stub = APIStub { _ in (200, #"{"result":{},"code":200}"#) }
        #expect(try await MusicAPI.searchSuggestKeywords("zzqqxxj", using: stub.client()).isEmpty)
        let body = try await MusicAPI.searchSuggest("zzqqxxj", using: stub.client())
        let suggestions = SearchSuggestions(keywords: [], matches: body)
        #expect(suggestions.isEmpty && suggestions.order.isEmpty)
        #expect(stub.requests.map(\.path) == ["/eapi/search/suggest/keyword", "/eapi/search/suggest/web"])
    }

    @Test func ordersCategoriesAsSuggestedThenTheRest() throws {
        let json = #"{"songs":[{"id":1,"name":"S"}],"artists":[{"id":2,"name":"A"}],"albums":[{"id":3,"name":"B"}],"order":["albums","videos","songs"]}"#
        let body = try JSONDecoder().decode(MusicAPI.SearchSuggestResponse.Body.self, from: Data(json.utf8))
        #expect(SearchSuggestions(keywords: [], matches: body).order == [.albums, .songs, .artists])
    }

    // MARK: - Model

    @Test func debouncesTypingIntoOneLookup() async throws {
        var asked: [String] = []
        let model = SearchSuggestionsModel(debounce: .milliseconds(50)) { query in
            asked.append(query)
            return SearchSuggestions(keywords: [query + "!"])
        }
        model.query = "晴"
        model.query = "晴天"
        model.query = " 晴天 周 "
        #expect(model.isLoading)
        await model.lookup?.value

        #expect(asked == ["晴天 周"])
        #expect(model.suggestions.keywords == ["晴天 周!"])
        #expect(model.suggestionsQuery == "晴天 周")
        #expect(!model.isLoading)
    }

    @Test func aBlankQueryClearsAtOnce() async throws {
        var calls = 0
        let model = SearchSuggestionsModel(debounce: .zero) { query in
            calls += 1
            return SearchSuggestions(keywords: [query])
        }
        model.query = "a"
        await model.lookup?.value
        #expect(model.suggestions.keywords == ["a"])

        model.query = "  "
        #expect(model.suggestions.isEmpty && model.suggestionsQuery == nil && !model.isLoading)
        #expect(model.lookup == nil)

        model.query = "b"
        model.clear()
        await Task.yield()
        #expect(model.query.isEmpty && model.suggestions.isEmpty && !model.isLoading)
        #expect(calls == 1)
    }

    @Test func aLateReplyForAnOlderQueryIsDropped() async throws {
        let gate = AsyncGate()
        var asked: [String] = []
        let model = SearchSuggestionsModel(debounce: .zero) { query in
            asked.append(query)
            if query == "slow" { await gate.wait() }
            return SearchSuggestions(keywords: [query])
        }
        model.query = "slow"
        let slow = try #require(model.lookup)
        while asked.isEmpty { await Task.yield() }

        model.query = "fast"
        await model.lookup?.value
        #expect(model.suggestions.keywords == ["fast"])

        await gate.open()
        await slow.value
        #expect(model.suggestions.keywords == ["fast"])
        #expect(model.suggestionsQuery == "fast")
    }

    @Test func aFailedLookupShowsNothing() async throws {
        var fail = false
        let model = SearchSuggestionsModel(debounce: .zero) { query in
            if fail { throw URLError(.notConnectedToInternet) }
            return SearchSuggestions(keywords: [query])
        }
        model.query = "a"
        await model.lookup?.value
        fail = true
        model.query = "ab"
        await model.lookup?.value
        #expect(model.suggestions.isEmpty && model.suggestionsQuery == nil && !model.isLoading)
    }
}
