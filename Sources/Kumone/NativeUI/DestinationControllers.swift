import Foundation

/// Maps a navigation destination to the page controller that shows it.
/// While a page is still SwiftUI it is hosted through `SwiftUIBridge.page`;
/// porting a page means replacing its case with the native controller.
@MainActor
enum DestinationControllers {
    static func make(_ destination: Destination) -> PlatformViewController {
        switch destination {
        case .downloaded:
            return SwiftUIBridge.page(DownloadedMusicView())
        case .downloadTasks:
            return SwiftUIBridge.page(DownloadTasksView())
        case .playlist(let id):
            return SwiftUIBridge.page(PlaylistDetailView(playlistID: id))
        case .radarPlaylist(let id):
            return SwiftUIBridge.page(PlaylistDetailView(playlistID: id, recommendationContext: .radar))
        case .album(let id):
            return SwiftUIBridge.page(AlbumDetailView(albumID: id))
        case .artist(let id):
            return SwiftUIBridge.page(ArtistDetailView(artistID: id))
        case .daily:
            return SwiftUIBridge.page(DailySongsView())
        case .toplists:
            return SwiftUIBridge.page(ToplistsView())
        case .recents:
            return SwiftUIBridge.page(RecentsView())
        case .collections:
            return SwiftUIBridge.page(CollectionsView())
        case .cloud:
            return SwiftUIBridge.page(CloudView())
        case .search(let query):
            return SwiftUIBridge.page(SearchView(query: query))
        }
    }
}
