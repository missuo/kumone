import Foundation

/// Identifies a third-party audio source used to rescue gray tracks.
///
/// Built-in sources have fixed raw values (`pyncmd`, `kugou`, `kuwo`). A
/// custom source imported by the user (an LX Music source script, see
/// `CustomSourceStore`) is `custom:<script id>`. The raw value is what
/// settings persist, so it must stay stable.
struct AudioSourceID: RawRepresentable, Hashable, Sendable {
    let rawValue: String

    /// Accepts a built-in raw value or `custom:<id>`; anything else is a
    /// source this build does not know.
    init?(rawValue: String) {
        if Self.builtIns.contains(where: { $0.rawValue == rawValue }) {
            self.rawValue = rawValue
        } else if rawValue.hasPrefix(Self.customPrefix),
                  rawValue.count > Self.customPrefix.count {
            self.rawValue = rawValue
        } else {
            return nil
        }
    }

    private init(builtIn rawValue: String) {
        self.rawValue = rawValue
    }

    static let pyncmd = AudioSourceID(builtIn: "pyncmd")
    static let kugou = AudioSourceID(builtIn: "kugou")
    static let kuwo = AudioSourceID(builtIn: "kuwo")

    /// Built-in sources in their default order.
    static let builtIns: [AudioSourceID] = [.pyncmd, .kugou, .kuwo]

    /// The built-in sources, kept under this name for code that listed the
    /// sources when they were an enum.
    static var allCases: [AudioSourceID] { builtIns }

    private static let customPrefix = "custom:"

    /// The source backed by the custom script with this id.
    static func custom(_ scriptID: String) -> AudioSourceID {
        AudioSourceID(builtIn: customPrefix + scriptID)
    }

    var isBuiltIn: Bool { Self.builtIns.contains(self) }

    /// The custom script's id, or nil for a built-in source.
    var customScriptID: String? {
        guard rawValue.hasPrefix(Self.customPrefix) else { return nil }
        return String(rawValue.dropFirst(Self.customPrefix.count))
    }

    /// The name of a built-in source. A custom source's own name lives in
    /// its script's metadata (`CustomSourceItem.metadata.name`).
    var displayName: String {
        switch rawValue {
        case Self.pyncmd.rawValue: return "pyncmd"
        case Self.kugou.rawValue: return String(localized: "酷狗音乐")
        case Self.kuwo.rawValue: return String(localized: "酷我音乐")
        default: return String(localized: "自定义音源")
        }
    }
}

/// The order unblock asks sources in, built-in and custom alike.
enum AudioSourceOrdering {
    /// `stored` with sources that no longer exist dropped and duplicates
    /// removed, followed by any built-in source it misses (default order)
    /// and any custom source it misses (in `customIDs` order). A newly
    /// imported source therefore starts last.
    static func effectiveOrder(stored: [AudioSourceID], customIDs: [AudioSourceID]) -> [AudioSourceID] {
        let known = Set(AudioSourceID.builtIns).union(customIDs)
        var seen = Set<AudioSourceID>()
        var order: [AudioSourceID] = []
        for id in stored where known.contains(id) && seen.insert(id).inserted {
            order.append(id)
        }
        for id in AudioSourceID.builtIns + customIDs where seen.insert(id).inserted {
            order.append(id)
        }
        return order
    }

    /// Reorders only the custom sources: `customOrder` is written into the
    /// slots custom sources already hold, so built-in positions stay put.
    static func reorderingCustom(_ order: [AudioSourceID], to customOrder: [AudioSourceID]) -> [AudioSourceID] {
        var remaining = customOrder[...]
        var result: [AudioSourceID] = []
        for id in order {
            if id.isBuiltIn {
                result.append(id)
            } else if let next = remaining.popFirst() {
                result.append(next)
            }
        }
        result.append(contentsOf: remaining)
        return result
    }
}

struct ResolvedAudioSource {
    let id: AudioSourceID
    let displayName: String
    let url: URL
}

protocol AudioSourceProvider: Sendable {
    var id: AudioSourceID { get }
    var displayName: String { get }

    func resolve(track: Track) async throws -> ResolvedAudioSource?
}

enum AudioSourceProviderError: LocalizedError {
    case invalidResponse
    case invalidURL
    case missingBitrate
    case missingStreamURL

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "Invalid audio-source response"
        case .invalidURL: return "Invalid audio-source URL"
        case .missingBitrate: return "Audio-source response has no bitrate"
        case .missingStreamURL: return "Audio-source response has no stream URL"
        }
    }
}

enum AudioSourceTrackMatcher {
    static func keyword(for track: Track) -> String {
        "\(track.name) \(track.artists.first?.name ?? "")"
            .trimmingCharacters(in: .whitespaces)
    }

    static func matches(
        track: Track,
        title: String,
        artist: String,
        durationMS: Int
    ) -> Bool {
        guard track.durationMS > 0,
              durationMS > 0,
              abs(durationMS - track.durationMS) <= 5_000,
              normalized(title) == normalized(track.name),
              !hasVersionConflict(original: track.name, candidate: title)
        else { return false }

        let expectedArtist = normalized(track.artists.first?.name ?? "")
        guard !expectedArtist.isEmpty else { return false }
        return artistNames(in: artist).contains(expectedArtist)
    }

    private static let versionMarkers = [
        "live", "remix", "伴奏", "dj", "cover", "翻唱", "instrumental", "karaoke"
    ]

    private static func hasVersionConflict(original: String, candidate: String) -> Bool {
        let originalMarkers = Set(versionMarkers.filter { normalized(original).contains($0) })
        let candidateMarkers = Set(versionMarkers.filter { normalized(candidate).contains($0) })
        return originalMarkers != candidateMarkers
    }

    private static func artistNames(in value: String) -> [String] {
        value.split(whereSeparator: { "/&、,，;；".contains($0) })
            .map { normalized(String($0)) }
            .filter { !$0.isEmpty }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .unicodeScalars
            .filter(CharacterSet.alphanumerics.contains)
            .map { String($0) }
            .joined()
    }
}
