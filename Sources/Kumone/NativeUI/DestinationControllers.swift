import Foundation

/// Maps a navigation destination to the page controller that shows it.
/// While a page is still SwiftUI it is hosted through `SwiftUIBridge`;
/// porting a page means replacing its case with the native controller.
@MainActor
enum DestinationControllers {
    static func make(_ destination: Destination) -> PlatformViewController {
        switch destination {
        case .downloaded:
            return SwiftUIBridge.controller(DownloadedMusicView())
        case .downloadTasks:
            return SwiftUIBridge.controller(DownloadTasksView())
        case .playlist(let id):
            return SwiftUIBridge.controller(PlaylistDetailView(playlistID: id))
        case .radarPlaylist(let id):
            return SwiftUIBridge.controller(PlaylistDetailView(playlistID: id, recommendationContext: .radar))
        case .album(let id):
            return SwiftUIBridge.controller(AlbumDetailView(albumID: id))
        case .artist(let id):
            return SwiftUIBridge.controller(ArtistDetailView(artistID: id))
        case .daily:
            return SwiftUIBridge.controller(DailySongsView())
        case .toplists:
            return SwiftUIBridge.controller(ToplistsView())
        case .recents:
            return SwiftUIBridge.controller(RecentsView())
        case .collections:
            return SwiftUIBridge.controller(CollectionsView())
        case .cloud:
            return SwiftUIBridge.controller(CloudView())
        case .search(let query):
            return SwiftUIBridge.controller(SearchView(query: query))
        }
    }
}
