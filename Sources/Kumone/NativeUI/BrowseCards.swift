// Platform-neutral models for the native browsing cards (the SwiftUI
// `CoverCardBody` / artist card / `FeatureCard`), shared by the AppKit views
// in `NativeUI/Mac/CoverCardView+Mac.swift` and friends and the UIKit cells in
// `NativeUI/iOS/CoverCardView+iOS.swift`.
//
// Build a model with one of the factories (`.playlist(_:)`, `.album(_:)`,
// `.toplist(_:)`, `ArtistCardModel(_:)`) and hand it to a card's
// `configure(with:)`. Models are `Hashable`, so they double as diffable item
// identifiers; `id` is unique within one list.
import Foundation

/// What a cover card's play button starts.
enum CardPlayAction: Hashable {
    case playlist(Int)
    case album(id: Int, name: String)
    /// A podcast: its newest episodes (#133).
    case radio(Int)
}

/// A square cover with a title (and optional subtitle) under it.
struct CoverCardModel: Hashable {
    var id: String
    var coverURL: URL?
    var title: String
    var subtitle: String?
    /// > 0 shows the ▶︎ count badge in the top-trailing corner.
    var playCount = 0
    /// White caption over a darkened bottom edge (toplists: update frequency).
    var caption: String?
    var titleLines = 2
    /// Where a click goes; nil cards are inert.
    var destination: Destination?
    /// The hover play button (macOS) starts this.
    var play: CardPlayAction?
}

extension CoverCardModel {
    static func playlist(_ playlist: PlaylistSummary, subtitle: String? = nil, showsPlayCount: Bool = true,
                         titleLines: Int = 2, idPrefix: String = "playlist") -> CoverCardModel {
        CoverCardModel(id: "\(idPrefix)-\(playlist.id)",
                       coverURL: playlist.coverURL?.resizedImageURL(384),
                       title: playlist.name, subtitle: subtitle,
                       playCount: showsPlayCount ? playlist.playCount : 0,
                       titleLines: titleLines,
                       destination: .playlist(playlist.id), play: .playlist(playlist.id))
    }

    static func album(_ album: AlbumSummary, subtitle: String?, playable: Bool = false,
                      titleLines: Int = 2, idPrefix: String = "album") -> CoverCardModel {
        CoverCardModel(id: "\(idPrefix)-\(album.id)",
                       coverURL: album.picUrl?.resizedImageURL(384),
                       title: album.name, subtitle: subtitle,
                       titleLines: titleLines,
                       destination: .album(album.id),
                       play: playable ? .album(id: album.id, name: album.name) : nil)
    }

    /// A podcast (#133): the host or the pitch under the name; opens its page,
    /// the play button starts its newest episodes.
    static func radio(_ radio: PodcastRadio, subtitle: String? = nil, titleLines: Int = 2,
                      idPrefix: String = "radio") -> CoverCardModel {
        CoverCardModel(id: "\(idPrefix)-\(radio.id)",
                       coverURL: radio.picUrl?.resizedImageURL(384),
                       title: radio.name,
                       subtitle: subtitle ?? radio.dj?.nickname,
                       titleLines: titleLines,
                       destination: .radio(radio.id), play: .radio(radio.id))
    }

    /// The home page's 排行榜 shelf: update frequency over the cover, one line.
    static func toplist(_ toplist: ToplistItem) -> CoverCardModel {
        CoverCardModel(id: "toplist-\(toplist.id)",
                       coverURL: toplist.coverImgUrl?.resizedImageURL(384),
                       title: toplist.name, caption: toplist.updateFrequency ?? "",
                       titleLines: 1, destination: .playlist(toplist.id))
    }
}

/// A round artist portrait with the name under it.
struct ArtistCardModel: Hashable {
    var id: Int
    var imageURL: URL?
    var name: String

    init(_ artist: ArtistSummary) {
        id = artist.id
        imageURL = artist.picUrl?.resizedImageURL(256)
        name = artist.name
    }

    var destination: Destination { .artist(id) }
}

/// The big gradient (or cover-backed) cards on top of the home page.
struct FeatureCardModel: Hashable {
    enum Kind: Hashable { case daily, fm, heartbeat }

    var kind: Kind
    var coverURL: URL?

    var title: String {
        switch kind {
        case .daily: return String(localized: "每日推荐")
        case .fm: return String(localized: "私人漫游")
        case .heartbeat: return String(localized: "心动模式")
        }
    }

    var subtitle: String {
        switch kind {
        case .daily: return String(localized: "根据你的口味生成")
        case .fm: return String(localized: "从喜欢的歌开始漫游")
        case .heartbeat: return String(localized: "你的红心歌曲和相似推荐")
        }
    }

    var symbol: String {
        switch kind {
        case .daily: return "calendar"
        case .fm: return "wave.3.right.circle.fill"
        case .heartbeat: return "heart.circle.fill"
        }
    }

    /// Top-leading → bottom-trailing sRGB stops when there is no cover.
    var gradient: [(r: CGFloat, g: CGFloat, b: CGFloat)] {
        switch kind {
        case .daily: return [(0.75, 0.16, 0.22), (0.95, 0.35, 0.28)]
        case .fm: return [(0.16, 0.20, 0.42), (0.36, 0.24, 0.62)]
        case .heartbeat: return [(0.85, 0.19, 0.41), (0.98, 0.42, 0.34)]
        }
    }

    /// 每日推荐 draws today's date inside its calendar glyph.
    var showsDate: Bool { kind == .daily }

    static let size = CGSize(width: 230, height: 132)
}

/// What the cards do when used; one implementation for both platforms.
@MainActor
enum CardActions {
    static func play(_ action: CardPlayAction) {
        switch action {
        case .playlist(let id): playPlaylist(id)
        case .album(let id, let name): playAlbum(id: id, name: name)
        case .radio(let id): playRadio(id)
        }
    }

    /// A podcast's newest episodes, newest first (#133).
    static func playRadio(_ id: Int) {
        Task {
            do {
                let tracks = try await MusicAPI.radioPrograms(radioID: id, limit: 30).programs.tracks
                guard !tracks.isEmpty else {
                    ToastCenter.shared.show(String(localized: "这个播客还没有节目"))
                    return
                }
                PlayerService.shared.play(tracks: tracks, source: .none)
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    static func playPlaylist(_ id: Int) {
        Task {
            guard let detail = try? await MusicAPI.playlistDetail(id: id) else { return }
            var tracks = detail.playlist.tracks
            if tracks.isEmpty {
                let ids = detail.playlist.trackIds.map(\.id)
                tracks = (try? await MusicAPI.songDetails(ids: Array(ids.prefix(500))))?.songs ?? []
            }
            PlayerService.shared.play(tracks: tracks, source: .playlist(id),
                                      context: .playlist(id: id, name: detail.playlist.name))
        }
    }

    static func playAlbum(id: Int, name: String) {
        Task {
            if let detail = try? await MusicAPI.album(id: id) {
                PlayerService.shared.play(tracks: detail.songs, source: .album(id),
                                          context: .album(id: id, name: name))
            }
        }
    }

    /// The home page's feature cards.
    static func open(_ feature: FeatureCardModel.Kind) {
        switch feature {
        case .daily: AppRouter.shared.open(.daily)
        case .fm: PlayerService.shared.startFM()
        case .heartbeat: startHeartbeatMode()
        }
    }

    /// 心动模式: an intelligence list seeded by a random liked song.
    static func startHeartbeatMode() {
        let account = AccountStore.shared
        guard let likedList = account.likedSongsPlaylist else { return }
        Task {
            guard let seed = account.likedTrackIDs.randomElement() else {
                ToastCenter.shared.show(String(localized: "先收藏一些喜欢的歌曲吧"))
                return
            }
            do {
                let tracks = try await MusicAPI.intelligenceList(songID: seed, playlistID: likedList.id)
                guard !tracks.isEmpty else {
                    ToastCenter.shared.show(String(localized: "心动模式暂时不可用"))
                    return
                }
                PlayerService.shared.play(tracks: tracks, source: .playlist(likedList.id),
                                          context: .heartbeat)
                ToastCenter.shared.show(String(localized: "已开启心动模式"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}
