#if os(iOS)
import Testing
import UIKit
@testable import KumoneCore

@Suite("iOS Now Playing artwork tap (#274)", .serialized)
@MainActor
struct NowPlayingArtworkTests {
    private let song = Track(
        id: 101,
        name: "Test Song",
        artists: [ArtistRef(id: 1, name: "Artist")],
        album: AlbumRef(id: 777, name: "Test Album", picUrl: nil),
        durationMS: 180_000
    )

    private let episode = Track(
        id: 202,
        name: "Episode 1",
        artists: [ArtistRef(id: 0, name: "Host")],
        album: AlbumRef(id: 0, name: "Podcast Show", picUrl: nil),
        durationMS: 600_000,
        programID: 500,
        radioID: 888
    )

    @Test func artworkViewOpensAlbumOrPodcastWhenEnabled() {
        let router = AppRouter.shared
        let previousHandler = router.openDestinationHandler
        var opened: [Destination] = []
        router.openDestinationHandler = { opened.append($0) }
        defer { router.openDestinationHandler = previousHandler }

        let artwork = NowPlayingArtworkView()
        artwork.setAlbum(of: song, opensAlbum: false)
        #expect(!artwork.canOpenDestination)
        artwork.tapped()
        #expect(opened.isEmpty)

        artwork.setAlbum(of: song, opensAlbum: true)
        #expect(artwork.canOpenDestination)
        artwork.tapped()
        #expect(opened == [.album(777)])

        artwork.setAlbum(of: episode, opensAlbum: true)
        #expect(artwork.canOpenDestination)
        artwork.tapped()
        #expect(opened == [.album(777), .radio(888)])
    }

    @Test func immersiveLayoutEnablesArtworkTapOnlyWhenExpandedAndSettingIsOn() async throws {
        let router = AppRouter.shared
        let previousHandler = router.openDestinationHandler
        var opened: [Destination] = []
        router.openDestinationHandler = { opened.append($0) }
        defer { router.openDestinationHandler = previousHandler }

        let settings = SettingsManager.shared
        let previousSetting = settings.openAlbumOnArtworkClick
        defer { settings.openAlbumOnArtworkClick = previousSetting }

        let host = StubHost()
        let layout = NowPlayingImmersiveLayout(vinyl: false)
        layout.host = host
        let floating = try #require(layout.subviews.compactMap { $0 as? NowPlayingArtworkView }.first)

        settings.openAlbumOnArtworkClick = true
        layout.show(song)
        layout.applyPage(animated: false)
        #expect(floating.isUserInteractionEnabled)
        floating.tapped()
        #expect(opened == [.album(777)])

        // While lyrics or queue are shown, the cover sits over `header.slot`
        // and must stay non-interactive so tapping it still returns to the cover (#50).
        host.showsLyrics = true
        layout.applyPage(animated: false)
        #expect(!floating.isUserInteractionEnabled)

        host.showsLyrics = false
        host.showsQueue = true
        layout.applyPage(animated: false)
        #expect(!floating.isUserInteractionEnabled)

        // Returning to expanded re-enables tapping, and turning off the setting
        // disables it immediately.
        host.showsQueue = false
        layout.applyPage(animated: false)
        #expect(floating.isUserInteractionEnabled)

        settings.openAlbumOnArtworkClick = false
        #expect(!floating.isUserInteractionEnabled)
    }
}

@MainActor
private final class StubHost: NowPlayingLayoutHost {
    var showsLyrics = false
    var showsQueue = false
    var showsVolume = false
    var artworkImage: UIImage?
    func setPage(lyrics: Bool, queue: Bool) {
        showsLyrics = lyrics
        showsQueue = queue
    }
    func toggleVolume(from button: UIView) {}
    func openSoundEffects() {}
    func presentQueueSheet(from source: UIView) {}
    func close() {}
}
#endif
