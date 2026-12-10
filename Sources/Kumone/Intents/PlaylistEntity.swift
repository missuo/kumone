#if canImport(AppIntents)
import AppIntents

/// One of the signed-in account's playlists, as Siri and Shortcuts see it:
/// "用 Kumone 播放歌单晨跑" resolves 晨跑 through `PlaylistEntityQuery`.
public struct PlaylistEntity: AppEntity {
    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "歌单")
    public static let defaultQuery = PlaylistEntityQuery()

    public let id: Int
    public let name: String
    public let trackCount: Int

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(trackCount) 首")
    }

    init(_ playlist: PlaylistSummary) {
        id = playlist.id
        name = playlist.name
        trackCount = playlist.trackCount
    }
}

public struct PlaylistEntityQuery: EntityStringQuery {
    public init() {}

    @MainActor
    public func entities(for identifiers: [Int]) async throws -> [PlaylistEntity] {
        let playlists = await IntentPlayback.accountPlaylists()
        return identifiers.compactMap { id in playlists.first { $0.id == id }.map(PlaylistEntity.init) }
    }

    @MainActor
    public func entities(matching string: String) async throws -> [PlaylistEntity] {
        IntentMediaMatcher.playlists(await IntentPlayback.accountPlaylists(), matching: string)
            .map(PlaylistEntity.init)
    }

    /// Also the set Siri builds "播放歌单 <name>" phrases from, refreshed by
    /// `KumoneAppShortcuts.observePlaylists` whenever the library changes.
    @MainActor
    public func suggestedEntities() async throws -> [PlaylistEntity] {
        await IntentPlayback.accountPlaylists().map(PlaylistEntity.init)
    }
}
#endif
