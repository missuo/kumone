import Foundation

/// Maps a navigation destination to the page controller that shows it.
/// While a page is still SwiftUI it is hosted through `SwiftUIBridge.page`;
/// porting a page means replacing its case with the native controller.
@MainActor
enum DestinationControllers {
    static func make(_ destination: Destination) -> PlatformViewController {
        switch destination {
        case .downloaded:
            return DownloadedMusicViewController()
        case .downloadTasks:
            return DownloadTasksViewController()
        case .playlist(let id):
            return PlaylistDetailViewController(playlistID: id)
        case .radarPlaylist(let id):
            return PlaylistDetailViewController(playlistID: id, recommendationContext: .radar)
        case .album(let id):
            return AlbumDetailViewController(albumID: id)
        case .artist(let id):
            return SwiftUIBridge.page(ArtistDetailView(artistID: id))
        case .daily:
            return DailySongsViewController()
        case .toplists:
            return SwiftUIBridge.page(ToplistsView())
        case .recents:
            return RecentsViewController()
        case .collections:
            return SwiftUIBridge.page(CollectionsView())
        case .cloud:
            return CloudViewController()
        case .search(let query):
            return SwiftUIBridge.page(SearchView(query: query))
        }
    }
}
