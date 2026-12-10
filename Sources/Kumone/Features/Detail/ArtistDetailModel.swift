import Combine
import Foundation

/// An artist page's content (header, 热门单曲, albums, EPs and singles,
/// similar artists) and its follow state, shared by the AppKit and UIKit pages.
@MainActor
final class ArtistDetailModel: ObservableObject {
    let artistID: Int

    @Published private(set) var artist: ArtistSummary?
    @Published private(set) var hotSongs: [Track] = []
    @Published private(set) var albums: [AlbumSummary] = []
    @Published private(set) var epsAndSingles: [AlbumSummary] = []
    @Published private(set) var similar: [ArtistSummary] = []
    @Published private(set) var isFollowed = false
    @Published private(set) var isLoading = true
    @Published private(set) var errorMessage: String?

    private var generation = 0

    init(artistID: Int) {
        self.artistID = artistID
    }

    var playContext: PlayContext? {
        artist.map { .artist(id: artistID, name: $0.name) }
    }

    func load() async {
        generation += 1
        let generation = generation
        isLoading = true
        errorMessage = nil
        do {
            let response = try await MusicAPI.artist(id: artistID)
            guard generation == self.generation else { return }
            artist = response.artist
            hotSongs = response.hotSongs
            isFollowed = response.artist.followed
            isLoading = false

            if let result = try? await MusicAPI.artistAlbums(id: artistID, limit: 60),
               generation == self.generation {
                albums = result.hotAlbums.filter { $0.size > 1 }
                epsAndSingles = result.hotAlbums.filter { $0.size <= 1 }
            }
            if AccountStore.shared.isLoggedIn {
                let found = (try? await MusicAPI.similarArtists(id: artistID)) ?? []
                if generation == self.generation { similar = found }
            }
        } catch {
            guard generation == self.generation else { return }
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    func playHotSongs() {
        guard let artist else { return }
        PlayerService.shared.play(tracks: hotSongs, source: .artist(artistID),
                                  context: .artist(id: artistID, name: artist.name))
    }

    func toggleFollow() {
        Task {
            do {
                try await MusicAPI.subscribeArtist(id: artistID, subscribe: !isFollowed)
                isFollowed.toggle()
                ToastCenter.shared.show(isFollowed ? String(localized: "已关注歌手") : String(localized: "已取消关注"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    /// 减少推荐 for this artist (the header's ⋯ menu); signed-in accounts only.
    var canReduceRecommendations: Bool {
        AccountStore.shared.authenticatedAccountID != nil && artistID > 0
    }

    func reduceRecommendations() {
        TrackActions.addToBlacklist(.artist(artistID))
    }

    /// "12 首歌曲 · 3 张专辑"
    static func statsLine(_ artist: ArtistSummary) -> String {
        String(localized: "\(artist.musicSize) 首歌曲 · \(artist.albumSize) 张专辑")
    }
}
