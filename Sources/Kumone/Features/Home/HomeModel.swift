import Foundation

/// 推荐 — the home page's content, shared by the AppKit and UIKit pages.
@MainActor
final class HomeViewModel: ObservableObject {
    /// Shared so the loaded page survives sidebar switches (no skeleton flash).
    static let shared = HomeViewModel()

    enum State {
        case idle, loading, loaded
        case error(String)
    }

    /// The personalized radar family — global playlist IDs whose content is
    /// generated per logged-in account (same list YesPlayMusic special-cases).
    static let radarPlaylistIDs = [
        3_136_952_023, // 私人雷达
        2_829_883_282, // 华语私人雷达
        2_829_816_518, // 欧美私人雷达
        2_829_896_389, // 日系私人雷达
    ]

    struct RadarPlaylist: Identifiable, Hashable {
        let id: Int
        let title: String
        let subtitle: String?
        let coverURL: String?
    }

    @Published var state: State = .idle
    @Published var recommendPlaylists: [PlaylistSummary] = []
    @Published var radarPlaylists: [RadarPlaylist] = []
    @Published var toplists: [ToplistItem] = []
    @Published var newAlbums: [AlbumSummary] = []
    @Published var topArtists: [ArtistSummary] = []
    @Published var dailyFirstCover: String?
    /// The login state the loaded page was built for: a login or logout
    /// rebuilds the page (feature cards, radar playlists, personal picks).
    private(set) var loadedLoggedIn: Bool?
    private var loadGeneration = 0

    /// Loads the page unless it is already loaded for this login state.
    func load(loggedIn: Bool) async {
        if case .loaded = state, loadedLoggedIn == loggedIn { return }
        if case .loading = state, loadedLoggedIn == loggedIn { return }
        loadGeneration += 1
        let generation = loadGeneration
        loadedLoggedIn = loggedIn
        // A login or logout refreshes a loaded page in place, without the skeleton.
        if case .loaded = state {} else { state = .loading }

        async let playlistsTask = fetchRecommendPlaylists(loggedIn: loggedIn)
        async let toplistsTask = try? MusicAPI.toplists()
        async let albumsTask = try? MusicAPI.newAlbums(limit: 20)
        async let artistsTask = try? MusicAPI.topArtists()

        let playlists = await playlistsTask
        let lists = (await toplistsTask ?? []).filter {
            [19_723_756, 3_779_629, 2_884_035, 3_778_678, 60198].contains($0.id)
        }
        let albums = await albumsTask ?? []
        let artists = await artistsTask ?? []
        var dailyCover: String?
        var radars: [RadarPlaylist] = []
        if loggedIn {
            if let daily = try? await MusicAPI.dailyRecommendSongs() {
                dailyCover = daily.first?.album.picUrl
            }
            radars = await loadRadarPlaylists()
        }
        // A newer load (login state changed meanwhile) owns the page.
        guard generation == loadGeneration else { return }

        recommendPlaylists = playlists
        toplists = lists
        newAlbums = albums
        topArtists = Array(artists.shuffled().prefix(6))
        dailyFirstCover = loggedIn ? dailyCover : nil
        radarPlaylists = radars
        state = playlists.isEmpty && albums.isEmpty ? .error(String(localized: "网络连接失败")) : .loaded
    }

    func reload(loggedIn: Bool) async {
        state = .idle
        loadedLoggedIn = nil
        await load(loggedIn: loggedIn)
    }

    private func loadRadarPlaylists() async -> [RadarPlaylist] {
        let briefs = await withTaskGroup(of: (Int, MusicAPI.PlaylistBrief.Body?).self) { group in
            for id in Self.radarPlaylistIDs {
                group.addTask {
                    (id, try? await MusicAPI.playlistBrief(id: id))
                }
            }
            var byID: [Int: MusicAPI.PlaylistBrief.Body] = [:]
            for await (id, brief) in group {
                if let brief { byID[id] = brief }
            }
            return byID
        }
        return Self.radarPlaylistIDs.compactMap { id in
            guard let brief = briefs[id] else { return nil }
            // Names arrive as "今天从《…》听起|私人雷达" — split into title/subtitle.
            let parts = (brief.name ?? "").components(separatedBy: "|")
            let title = parts.count > 1 ? parts.last! : (brief.name ?? String(localized: "雷达歌单"))
            let subtitle = parts.count > 1 ? parts.dropLast().joined(separator: "|") : nil
            return RadarPlaylist(id: id, title: title, subtitle: subtitle, coverURL: brief.coverImgUrl)
        }
    }

    private func fetchRecommendPlaylists(loggedIn: Bool) async -> [PlaylistSummary] {
        if loggedIn {
            async let recommend = try? MusicAPI.recommendResource()
            async let personalized = try? MusicAPI.personalizedPlaylists(limit: 30)
            let head = await recommend ?? []
            let tail = await personalized ?? []
            var seen = Set<Int>()
            return (head + tail).filter { seen.insert($0.id).inserted }
        }
        return (try? await MusicAPI.personalizedPlaylists(limit: 30)) ?? []
    }
}
