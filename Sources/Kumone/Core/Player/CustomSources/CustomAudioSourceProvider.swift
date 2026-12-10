import Foundation

/// LX Music's quality keys.
enum LXQuality: String, CaseIterable, Comparable, Sendable {
    case k128 = "128k"
    case k320 = "320k"
    case flac
    case flac24bit

    /// The LX key for the user's preferred quality. LX has no 192k, so
    /// 较高 asks for 320k rather than drop below what was chosen.
    init(_ quality: AudioQuality) {
        switch quality {
        case .standard: self = .k128
        case .higher, .exhigh: self = .k320
        case .lossless: self = .flac
        case .hires: self = .flac24bit
        }
    }

    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    static func < (lhs: LXQuality, rhs: LXQuality) -> Bool { lhs.rank < rhs.rank }

    /// The best quality the source offers at or below `preferred`, else the
    /// lowest it offers above. A source that lists none gets `preferred`.
    static func pick(preferred: LXQuality, available: [String]) -> String {
        let offered = Set(available.compactMap(LXQuality.init(rawValue:)))
        guard !offered.isEmpty else { return preferred.rawValue }
        if let atOrBelow = offered.filter({ $0 <= preferred }).max() { return atOrBelow.rawValue }
        return offered.min()?.rawValue ?? preferred.rawValue
    }
}

/// Finds a song's id on Kuwo or Kugou, for scripts that serve only those.
protocol CustomSourceSongLookup: Sendable {
    func kuwo(for track: Track) async throws -> KuwoAudioSourceProvider.Song?
    func kugou(for track: Track) async throws -> KugouAudioSourceProvider.Song?
}

/// The built-in providers' searches, title/artist/duration checked.
struct BuiltInSongLookup: CustomSourceSongLookup {
    func kuwo(for track: Track) async throws -> KuwoAudioSourceProvider.Song? {
        try await KuwoAudioSourceProvider().match(for: track)
    }

    func kugou(for track: Track) async throws -> KugouAudioSourceProvider.Song? {
        try await KugouAudioSourceProvider().match(for: track)
    }
}

/// The `musicInfo` an LX source script receives, in LX's "old" shape
/// (`toOldMusicInfo` in lx-music-desktop), built from a NetEase track.
enum LXMusicInfo {
    /// For `wy`: the NetEase track itself, `songmid` its id.
    static func netease(_ track: Track) -> [String: Any] {
        base(track, source: "wy", songmid: track.id, albumID: track.album.id)
    }

    /// For `kw`: Kuwo's rid as `songmid`.
    static func kuwo(_ track: Track, song: KuwoAudioSourceProvider.Song) -> [String: Any] {
        base(track, source: "kw", songmid: song.rid, albumID: "")
    }

    /// For `kg`: Kugou's file hash as `hash`, its audio id as `songmid`.
    static func kugou(_ track: Track, song: KugouAudioSourceProvider.Song) -> [String: Any] {
        var info = base(track, source: "kg", songmid: song.audioID ?? song.hash, albumID: song.albumID)
        info["hash"] = song.hash
        if var meta = info["meta"] as? [String: Any] {
            meta["hash"] = song.hash
            info["meta"] = meta
        }
        return info
    }

    static func json(_ info: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// LX's `interval`: `mm:ss`, minutes not wrapped at an hour.
    static func interval(milliseconds: Int) -> String? {
        guard milliseconds > 0 else { return nil }
        let seconds = milliseconds / 1_000
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private static func base(_ track: Track, source: String, songmid: Any, albumID: Any) -> [String: Any] {
        let singer = track.artists.map(\.name).joined(separator: "、")
        let types = LXQuality.allCases.map { ["type": $0.rawValue, "size": NSNull()] as [String: Any] }
        let typesByKey = Dictionary(uniqueKeysWithValues: LXQuality.allCases.map {
            ($0.rawValue, ["size": NSNull()] as [String: Any])
        })
        let interval: Any = interval(milliseconds: track.durationMS) ?? NSNull()
        let picture = track.album.picUrl ?? ""
        return [
            "name": track.name,
            "singer": singer,
            "source": source,
            "songmid": songmid,
            "interval": interval,
            "albumName": track.album.name,
            "albumId": albumID,
            "img": picture,
            "types": types,
            "_types": typesByKey,
            "typeUrl": [String: Any](),
            // The current shape too, for scripts that read `meta`.
            "meta": [
                "songId": songmid,
                "albumName": track.album.name,
                "albumId": albumID,
                "picUrl": picture,
            ] as [String: Any],
        ]
    }
}

/// An imported LX source script taking part in unblock like a built-in
/// source.
///
/// The NetEase song goes to the script as LX's `wy` source, by its own id,
/// when the script serves `wy`; otherwise (or if that fails) the song is
/// looked up on Kuwo or Kugou and passed as `kw`/`kg`. `tx` and `mg` need
/// ids Kumone cannot find, so scripts serving only those never match.
struct CustomAudioSourceProvider: AudioSourceProvider {
    let record: CustomSourceRecord
    let preferredQuality: AudioQuality
    let runtime: CustomSourceRuntime
    let songLookup: any CustomSourceSongLookup

    init(
        record: CustomSourceRecord,
        preferredQuality: AudioQuality,
        runtime: CustomSourceRuntime,
        songLookup: any CustomSourceSongLookup = BuiltInSongLookup()
    ) {
        self.record = record
        self.preferredQuality = preferredQuality
        self.runtime = runtime
        self.songLookup = songLookup
    }

    var id: AudioSourceID { record.sourceID }
    var displayName: String { record.metadata.name }

    /// LX sources tried, in order.
    static let lxSources = ["wy", "kw", "kg"]

    func resolve(track: Track) async throws -> ResolvedAudioSource? {
        let capabilities = try await runtime.capabilities(for: record)
        let candidates = Self.lxSources.filter(capabilities.supportsMusicURL)
        guard !candidates.isEmpty else { throw CustomSourceError.unsupportedSource }

        var lastError: Error?
        for source in candidates {
            try Task.checkCancellation()
            let info: [String: Any]?
            do {
                info = try await musicInfo(for: track, source: source)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                continue
            }
            guard let info else { continue }
            let quality = LXQuality.pick(
                preferred: LXQuality(preferredQuality),
                available: capabilities.sources[source]?.qualitys ?? []
            )
            do {
                let url = try await runtime.musicURL(
                    for: record,
                    source: source,
                    quality: quality,
                    musicInfoJSON: LXMusicInfo.json(info)
                )
                return ResolvedAudioSource(id: id, displayName: displayName, url: url)
            } catch is CancellationError {
                throw CancellationError()
            } catch CustomSourceError.scriptUnresponsive {
                throw CustomSourceError.scriptUnresponsive
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return nil
    }

    private func musicInfo(for track: Track, source: String) async throws -> [String: Any]? {
        switch source {
        case "wy":
            return LXMusicInfo.netease(track)
        case "kw":
            return try await songLookup.kuwo(for: track).map { LXMusicInfo.kuwo(track, song: $0) }
        case "kg":
            return try await songLookup.kugou(for: track).map { LXMusicInfo.kugou(track, song: $0) }
        default:
            return nil
        }
    }
}
