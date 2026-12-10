// The 收藏到歌单 sheet's logic, shared by `AddToPlaylistController` on both
// platforms (`NativeUI/Mac/AddToPlaylist+Mac.swift`,
// `NativeUI/iOS/AddToPlaylist+iOS.swift`): add the songs to one of the
// account's own playlists, or create one and add them there. Success and
// "already there" dismiss first, then toast (so the toast is not trapped
// behind the sheet or Now Playing, #182); other errors stay in the sheet.
import Foundation

@MainActor
final class AddToPlaylistModel {
    let tracks: [Track]
    var onChange: (() -> Void)?
    var dismiss: (() -> Void)?
    private(set) var busyPlaylistID: Int? { didSet { onChange?() } }
    private(set) var isCreating = false { didSet { onChange?() } }
    private(set) var statusMessage: String? { didSet { onChange?() } }

    init(tracks: [Track]) { self.tracks = tracks }

    var isBusy: Bool { isCreating || busyPlaylistID != nil }
    var playlists: [PlaylistSummary] { AccountStore.shared.createdPlaylists }

    func add(to playlist: PlaylistSummary) {
        guard !isBusy else { return }
        statusMessage = nil
        busyPlaylistID = playlist.id
        let ids = tracks.map(\.id)
        Task {
            defer { busyPlaylistID = nil }
            do {
                try await MusicAPI.playlistTracks(op: "add", playlistID: playlist.id, trackIDs: ids)
                await finishSuccess(playlistName: playlist.name)
            } catch {
                await finishFailure(error)
            }
        }
    }

    func createAndAdd(name raw: String) {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isBusy else { return }
        statusMessage = nil
        isCreating = true
        let ids = tracks.map(\.id)
        Task {
            defer { isCreating = false }
            do {
                if let id = try await MusicAPI.createPlaylist(name: name, isPrivate: false) {
                    try await MusicAPI.playlistTracks(op: "add", playlistID: id, trackIDs: ids)
                    await finishSuccess(playlistName: name)
                }
            } catch {
                await finishFailure(error)
            }
        }
    }

    private func finishSuccess(playlistName: String) async {
        let message = String(localized: "已收藏到「\(playlistName)」")
        dismiss?()
        ToastCenter.shared.show(message)
        await AccountStore.shared.refreshLibrary()
    }

    private func finishFailure(_ error: Error) async {
        if PlaylistAddError.isAlreadyInPlaylist(error) {
            dismiss?()
            ToastCenter.shared.show(String(localized: "歌单中已有此歌曲"))
            return
        }
        let message = error.localizedDescription
        statusMessage = message
        ToastCenter.shared.show(message)
    }
}
