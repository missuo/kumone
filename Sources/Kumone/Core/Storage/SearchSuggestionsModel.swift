import Combine
import Foundation

/// What the search field suggests for the text typed so far (#238): whole
/// search terms, and songs, artists, albums and playlists that match.
struct SearchSuggestions: Equatable {
    enum Category: String, CaseIterable {
        case songs, artists, albums, playlists
    }

    var keywords: [String] = []
    var songs: [Track] = []
    var artists: [ArtistSummary] = []
    var albums: [AlbumSummary] = []
    var playlists: [PlaylistSummary] = []
    /// The categories with matches, in the order the service suggests
    /// showing them.
    var order: [Category] = []

    var isEmpty: Bool {
        keywords.isEmpty && songs.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty
    }

    init(keywords: [String] = [], songs: [Track] = [], artists: [ArtistSummary] = [],
         albums: [AlbumSummary] = [], playlists: [PlaylistSummary] = [], order: [Category] = []) {
        self.keywords = keywords
        self.songs = songs
        self.artists = artists
        self.albums = albums
        self.playlists = playlists
        self.order = order
    }

    init(keywords: [String], matches: MusicAPI.SearchSuggestResponse.Body?) {
        self.keywords = keywords
        songs = matches?.songs ?? []
        artists = matches?.artists ?? []
        albums = matches?.albums ?? []
        playlists = matches?.playlists ?? []
        let present = Category.allCases.filter { category in
            switch category {
            case .songs: return !songs.isEmpty
            case .artists: return !artists.isEmpty
            case .albums: return !albums.isEmpty
            case .playlists: return !playlists.isEmpty
            }
        }
        // The service's order first, then anything it left out.
        let suggested = (matches?.order ?? []).compactMap(Category.init(rawValue:)).filter(present.contains)
        var seen: Set<Category> = []
        order = (suggested + present).filter { seen.insert($0).inserted }
    }

    /// Asks for terms and matches at once. Either may fail alone; only both
    /// failing is an error.
    static func fetch(_ query: String) async throws -> SearchSuggestions {
        async let keywords = Result { try await MusicAPI.searchSuggestKeywords(query) }
        async let matches = Result { try await MusicAPI.searchSuggest(query) }
        let (keywordResult, matchResult) = await (keywords, matches)
        if case .failure(let error) = keywordResult, case .failure = matchResult { throw error }
        return SearchSuggestions(keywords: (try? keywordResult.get()) ?? [],
                                 matches: (try? matchResult.get()) ?? nil)
    }
}

extension Result where Failure == Error {
    /// `Result(catching:)` for async work.
    fileprivate init(_ body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}

/// Search-as-you-type (#238): set `query` as the field changes and show
/// `suggestions`. A lookup waits for typing to pause (`debounce`), a newer
/// query cancels an older lookup and its late reply, and a blank query
/// clears the suggestions at once. Suggestions are a convenience, so a
/// failed lookup just shows none.
@MainActor
final class SearchSuggestionsModel: ObservableObject {
    typealias Loader = (_ query: String) async throws -> SearchSuggestions

    @Published var query = "" {
        didSet { if query != oldValue { schedule() } }
    }
    @Published private(set) var suggestions = SearchSuggestions()
    /// The trimmed query `suggestions` answer; nil while there are none.
    @Published private(set) var suggestionsQuery: String?
    @Published private(set) var isLoading = false

    private let debounce: Duration
    private let loader: Loader
    /// The lookup in flight, if any. Internal for tests to await.
    private(set) var lookup: Task<Void, Never>?

    init(debounce: Duration = .milliseconds(250), loader: @escaping Loader = SearchSuggestions.fetch) {
        self.debounce = debounce
        self.loader = loader
    }

    /// Clears the query and the suggestions, as when a search is submitted.
    func clear() {
        query = ""
        reset()
    }

    private func schedule() {
        lookup?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            reset()
            return
        }
        // The same words with other spacing need no new lookup.
        if trimmed == suggestionsQuery, !isLoading { return }
        isLoading = true
        lookup = Task { [debounce, loader] in
            do {
                if debounce > .zero { try await Task.sleep(for: debounce) }
                try Task.checkCancellation()
                let result = try await loader(trimmed)
                try Task.checkCancellation()
                self.show(result, for: trimmed)
            } catch {
                guard !Task.isCancelled else { return }
                self.show(SearchSuggestions(), for: trimmed)
            }
        }
    }

    private func show(_ result: SearchSuggestions, for query: String) {
        guard query == self.query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        suggestions = result
        suggestionsQuery = result.isEmpty ? nil : query
        isLoading = false
        lookup = nil
    }

    private func reset() {
        lookup?.cancel()
        lookup = nil
        suggestions = SearchSuggestions()
        suggestionsQuery = nil
        isLoading = false
    }
}
