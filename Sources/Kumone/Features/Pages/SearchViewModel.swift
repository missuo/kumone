import Combine
import Foundation

/// One query's results, a tab at a time: 综合 loads a few of every kind,
/// the other tabs load their own kind in full. Shared by the native search
/// pages on both platforms.
@MainActor
final class SearchViewModel: ObservableObject {
    enum Tab: Int, CaseIterable, Hashable {
        case all, songs, artists, albums, playlists, radios

        var title: String {
            switch self {
            case .all: return String(localized: "综合")
            case .songs: return String(localized: "单曲")
            case .artists: return String(localized: "歌手")
            case .albums: return String(localized: "专辑")
            case .playlists: return String(localized: "歌单")
            case .radios: return String(localized: "播客")
            }
        }
    }

    private(set) var query: String
    @Published var tab: Tab = .all
    @Published private(set) var songs: [Track] = []
    @Published private(set) var artists: [ArtistSummary] = []
    @Published private(set) var albums: [AlbumSummary] = []
    @Published private(set) var playlists: [PlaylistSummary] = []
    /// Podcasts (#133).
    @Published private(set) var radios: [PodcastRadio] = []
    @Published private(set) var loadedTabs: Set<Tab> = []
    @Published private(set) var loadingTabs: Set<Tab> = []
    /// Bumped on every query change so responses to an older query are dropped.
    private var generation = 0
    private let client: MusicClient

    var isLoading: Bool { !loadingTabs.isEmpty }
    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    init(query: String, client: MusicClient = .shared) {
        self.query = query
        self.client = client
    }

    func setQuery(_ newQuery: String) {
        guard newQuery != query else { return }
        query = newQuery
        generation &+= 1
        loadedTabs.removeAll()
        loadingTabs.removeAll()
        songs = []
        artists = []
        albums = []
        playlists = []
        radios = []
    }

    /// Whether the tab shows nothing yet (what a spinner or the empty state replaces).
    func isEmpty(_ tab: Tab) -> Bool {
        switch tab {
        case .all: return songs.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty && radios.isEmpty
        case .songs: return songs.isEmpty
        case .artists: return artists.isEmpty
        case .albums: return albums.isEmpty
        case .playlists: return playlists.isEmpty
        case .radios: return radios.isEmpty
        }
    }

    func load(tab: Tab) async {
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else { return }
        guard !loadedTabs.contains(tab) else { return }
        let requestGeneration = generation
        loadedTabs.insert(tab)
        loadingTabs.insert(tab)
        defer {
            if generation == requestGeneration { loadingTabs.remove(tab) }
        }

        // A failed request leaves the tab unloaded so submitting again retries
        // instead of keeping an empty result for this query.
        switch tab {
        case .all:
            async let songsTask = try? MusicAPI.search(trimmed, type: .songs, limit: 12, using: client)
            async let artistsTask = try? MusicAPI.search(trimmed, type: .artists, limit: 10, using: client)
            async let albumsTask = try? MusicAPI.search(trimmed, type: .albums, limit: 10, using: client)
            async let playlistsTask = try? MusicAPI.search(trimmed, type: .playlists, limit: 10, using: client)
            async let radiosTask = try? MusicAPI.search(trimmed, type: .radios, limit: 10, using: client)
            let (songResult, artistResult, albumResult, playlistResult, radioResult) =
                await (songsTask, artistsTask, albumsTask, playlistsTask, radiosTask)
            guard generation == requestGeneration else { return }
            // The 综合 tab must not shorten a full tab already loaded.
            if !loadedTabs.contains(.songs) || songs.isEmpty { songs = songResult?.songs ?? [] }
            if !loadedTabs.contains(.artists) || artists.isEmpty { artists = artistResult?.artists ?? [] }
            if !loadedTabs.contains(.albums) || albums.isEmpty { albums = albumResult?.albums ?? [] }
            if !loadedTabs.contains(.playlists) || playlists.isEmpty { playlists = playlistResult?.playlists ?? [] }
            if !loadedTabs.contains(.radios) || radios.isEmpty { radios = radioResult?.djRadios ?? [] }
            if songResult == nil || artistResult == nil || albumResult == nil || playlistResult == nil {
                loadedTabs.remove(tab)
            }
        case .songs:
            let result = try? await MusicAPI.search(trimmed, type: .songs, limit: 100, using: client)
            guard generation == requestGeneration else { return }
            if let result { songs = result.songs ?? songs } else { loadedTabs.remove(tab) }
        case .artists:
            let result = try? await MusicAPI.search(trimmed, type: .artists, limit: 50, using: client)
            guard generation == requestGeneration else { return }
            if let result { artists = result.artists ?? artists } else { loadedTabs.remove(tab) }
        case .albums:
            let result = try? await MusicAPI.search(trimmed, type: .albums, limit: 50, using: client)
            guard generation == requestGeneration else { return }
            if let result { albums = result.albums ?? albums } else { loadedTabs.remove(tab) }
        case .playlists:
            let result = try? await MusicAPI.search(trimmed, type: .playlists, limit: 50, using: client)
            guard generation == requestGeneration else { return }
            if let result { playlists = result.playlists ?? playlists } else { loadedTabs.remove(tab) }
        case .radios:
            let result = try? await MusicAPI.search(trimmed, type: .radios, limit: 50, using: client)
            guard generation == requestGeneration else { return }
            if let result { radios = result.djRadios ?? radios } else { loadedTabs.remove(tab) }
        }
    }

    /// Whether a song result can play (offline copies and unblocked sources
    /// count), as the track lists decide.
    func playability(of track: Track) -> TrackPlayability {
        if DownloadManager.shared.offlineTracksByID[track.id] != nil { return .playable }
        if SettingsManager.shared.canResolveUnblockedTracks { return .playable }
        let account = AccountStore.shared
        return track.playability(privilege: nil, isLoggedIn: account.isLoggedIn, vipType: account.vipType)
    }

    /// Plays `track` in the context of the song results, skipping songs that
    /// cannot play (as the track lists do).
    func play(_ track: Track) {
        let playable = songs.filter { playability(of: $0) == .playable }
        guard !playable.isEmpty else { return }
        PlayerService.shared.play(tracks: playable, source: .none, startAt: track)
    }
}

/// The queries searched before, most recent first, kept across launches.
@MainActor
final class SearchHistoryStore: ObservableObject {
    static let shared = SearchHistoryStore()
    static let limit = 20

    @Published private(set) var queries: [String]

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "search.history") {
        self.defaults = defaults
        self.key = key
        queries = defaults.stringArray(forKey: key) ?? []
    }

    /// Moves `query` to the front (case-insensitively unique).
    func record(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 100 else { return }
        var updated = queries.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        if updated.count > Self.limit { updated.removeLast(updated.count - Self.limit) }
        store(updated)
    }

    func remove(_ query: String) {
        store(queries.filter { $0 != query })
    }

    func clear() { store([]) }

    private func store(_ updated: [String]) {
        guard updated != queries else { return }
        queries = updated
        defaults.set(updated, forKey: key)
    }
}

/// The 热搜 list, fetched once per launch and again after a failure.
@MainActor
final class HotSearchStore: ObservableObject {
    static let shared = HotSearchStore()

    @Published private(set) var items: [MusicAPI.HotSearch] = []
    @Published private(set) var isLoading = false
    private var loadedAt: Date?

    /// Loads the list unless a recent one is shown. Failures leave it empty.
    func loadIfNeeded() async {
        if let loadedAt, Date().timeIntervalSince(loadedAt) < 600, !items.isEmpty { return }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        guard let list = try? await MusicAPI.hotSearches() else { return }
        items = Array(list.prefix(20))
        loadedAt = Date()
    }
}

/// What submitting the search field does on either platform: a pasted link
/// opens what it names (#160); anything else is remembered and searched.
@MainActor
enum SearchSubmission {
    /// Returns the trimmed query to search, or nil when the text was a link
    /// (opened instead) or blank.
    @discardableResult
    static func submit(_ text: String, openSearch: (String) -> Void) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if MusicLinkOpener.containsLink(trimmed) {
            MusicLinkOpener.open(text: trimmed)
            return nil
        }
        SearchHistoryStore.shared.record(trimmed)
        openSearch(trimmed)
        return trimmed
    }
}

extension Track {
    /// Cloud uploads and local tracks have no public comment thread.
    var hasPublicComments: Bool { id > 0 && !isCloud }
}
