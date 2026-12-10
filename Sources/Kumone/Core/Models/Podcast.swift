import Foundation

// MARK: - Podcasts (#133)

/// A podcast (播客, the service's 电台 / djradio) as lists, search and its
/// detail page give it. Fields a reply leaves out fall back to empty or zero.
struct PodcastRadio: Decodable, Hashable, Identifiable {
    let id: Int
    let name: String
    let picUrl: String?
    /// The long description: `desc` on the detail page.
    let description: String?
    /// The one-line pitch lists show (`rcmdtext`, `rcmdText` or `copywriter`).
    let recommendText: String?
    let category: String?
    let categoryId: Int
    let programCount: Int
    let subCount: Int
    let playCount: Int
    /// The host.
    let dj: PlaylistCreator?
    /// Whether the listener subscribes; only the detail page says.
    let subscribed: Bool
    /// Nonzero for a paid podcast.
    let radioFeeType: Int
    let lastProgramName: String?
    /// Milliseconds since 1970; 0 when unknown.
    let lastProgramCreateTime: Int

    var isPaid: Bool { radioFeeType != 0 }

    private enum CodingKeys: String, CodingKey {
        case id, name, picUrl, desc, rcmdtext, rcmdText, copywriter, category, categoryId
        case programCount, subCount, playCount, dj, subed, radioFeeType
        case lastProgramName, lastProgramCreateTime
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        picUrl = try? c.decode(String.self, forKey: .picUrl)
        description = try? c.decode(String.self, forKey: .desc)
        recommendText = [CodingKeys.rcmdtext, .rcmdText, .copywriter].lazy
            .compactMap { try? c.decode(String.self, forKey: $0) }
            .first { !$0.isEmpty }
        category = try? c.decode(String.self, forKey: .category)
        categoryId = (try? c.decode(Int.self, forKey: .categoryId)) ?? 0
        programCount = (try? c.decode(Int.self, forKey: .programCount)) ?? 0
        subCount = (try? c.decode(Int.self, forKey: .subCount)) ?? 0
        playCount = Int((try? c.decode(Double.self, forKey: .playCount)) ?? 0)
        dj = try? c.decode(PlaylistCreator.self, forKey: .dj)
        subscribed = (try? c.decode(Bool.self, forKey: .subed)) ?? false
        radioFeeType = (try? c.decode(Int.self, forKey: .radioFeeType)) ?? 0
        lastProgramName = try? c.decode(String.self, forKey: .lastProgramName)
        lastProgramCreateTime = (try? c.decode(Int.self, forKey: .lastProgramCreateTime)) ?? 0
    }
}

/// One episode (节目) of a podcast. Its audio is an ordinary song, `mainSong`,
/// which plays through the song URL path like any other: see `track`.
struct PodcastProgram: Decodable, Hashable, Identifiable {
    let id: Int
    let name: String
    let description: String?
    let coverUrl: String?
    /// Milliseconds.
    let durationMS: Int
    /// Milliseconds since 1970; 0 when unknown.
    let createTime: Int
    /// The episode's number within its podcast.
    let serialNum: Int
    let listenerCount: Int
    let likedCount: Int
    let commentCount: Int
    /// The comment thread, `A_DJ_1_<id>`.
    let commentThreadId: String?
    /// Nonzero for a paid episode.
    let programFeeType: Int
    let mainSong: Track?
    let radio: PodcastRadio?
    let dj: PlaylistCreator?

    var duration: TimeInterval { TimeInterval(durationMS) / 1000 }
    var isPaid: Bool { programFeeType != 0 }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, coverUrl, duration, createTime, serialNum
        case listenerCount, likedCount, commentCount, commentThreadId, programFeeType
        case mainSong, radio, dj
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        description = try? c.decode(String.self, forKey: .description)
        coverUrl = try? c.decode(String.self, forKey: .coverUrl)
        durationMS = (try? c.decode(Int.self, forKey: .duration)) ?? 0
        createTime = (try? c.decode(Int.self, forKey: .createTime)) ?? 0
        serialNum = (try? c.decode(Int.self, forKey: .serialNum)) ?? 0
        listenerCount = (try? c.decode(Int.self, forKey: .listenerCount)) ?? 0
        likedCount = (try? c.decode(Int.self, forKey: .likedCount)) ?? 0
        commentCount = (try? c.decode(Int.self, forKey: .commentCount)) ?? 0
        commentThreadId = try? c.decode(String.self, forKey: .commentThreadId)
        programFeeType = (try? c.decode(Int.self, forKey: .programFeeType)) ?? 0
        mainSong = try? c.decode(Track.self, forKey: .mainSong)
        radio = try? c.decode(PodcastRadio.self, forKey: .radio)
        dj = try? c.decode(PlaylistCreator.self, forKey: .dj)
    }

    /// The episode as something `PlayerService` can queue, or nil when it
    /// has no main song. The id is the main song's, which is what the song
    /// URL endpoint plays; the name, cover and length are the episode's own.
    /// The artist is the host and the album the podcast, both with id 0:
    /// they are no artist or album page. `programID` marks it as an episode
    /// and `radioID` names its podcast, the page those links open instead.
    var track: Track? {
        guard let song = mainSong, song.id > 0 else { return nil }
        let host = (dj ?? radio?.dj)?.nickname
        let artists: [ArtistRef]
        if let host, !host.isEmpty {
            artists = [ArtistRef(id: 0, name: host)]
        } else if let radioName = radio?.name, !radioName.isEmpty {
            artists = [ArtistRef(id: 0, name: radioName)]
        } else {
            artists = song.artists.map { ArtistRef(id: 0, name: $0.name) }
        }
        let cover = [coverUrl, radio?.picUrl, song.album.picUrl].lazy
            .compactMap { $0 }.first { !$0.isEmpty }
        return Track(
            id: song.id,
            name: name.isEmpty ? song.name : name,
            artists: artists,
            album: AlbumRef(id: 0, name: radio?.name ?? "", picUrl: cover),
            durationMS: durationMS > 0 ? durationMS : song.durationMS,
            fee: song.fee,
            trackNo: serialNum,
            embeddedPrivilege: song.embeddedPrivilege,
            programID: id,
            radioID: radio.map(\.id)
        )
    }
}

extension Array where Element == PodcastProgram {
    /// The playable episodes, in order, for `PlayerService.play(tracks:)`.
    var tracks: [Track] { compactMap(\.track) }
}
