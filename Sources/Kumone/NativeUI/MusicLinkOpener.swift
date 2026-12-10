import Foundation

/// Opens what a pasted, typed or opened link names (#160): playlists, albums,
/// artists and podcasts as pages, songs by playing them, and podcast episodes
/// by opening their podcast and playing them (#133). Share text and short
/// links are resolved first (`MusicLinkResolver`).
@MainActor
enum MusicLinkOpener {
    /// Whether `text` holds something that may be a link to open, read
    /// without a network request: a page link, or a short link to follow.
    static func containsLink(_ text: String) -> Bool {
        if MusicLink(string: text) != nil { return true }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), MusicLink.isShortLink(url) { return true }
        return MusicLink.firstLink(in: text) != nil
    }

    /// The page `text` names when it can be read directly (no short link).
    static func immediateLink(in text: String) -> MusicLink? { MusicLink(string: text) }

    private static var resolving: Task<Void, Never>?

    /// Resolves `text` and opens it. Reports through a toast when it names
    /// nothing Kumone can open. `completion` gets whether something opened.
    static func open(text: String, completion: ((Bool) -> Void)? = nil) {
        resolving?.cancel()
        if let link = MusicLink(string: text) {
            open(link)
            completion?(true)
            return
        }
        resolving = Task { @MainActor in
            let link = try? await MusicLinkResolver().resolve(text)
            guard !Task.isCancelled else { return }
            if let link {
                open(link)
                completion?(true)
            } else {
                ToastCenter.shared.show(String(localized: "无法识别这个链接"))
                completion?(false)
            }
        }
    }

    /// Opens a URL handed to the app (`kumone://…`, or a web link).
    static func open(url: URL) {
        if let link = MusicLink(url: url) {
            open(link)
        } else if MusicLink.isShortLink(url) {
            open(text: url.absoluteString)
        } else {
            ToastCenter.shared.show(String(localized: "无法识别这个链接"))
        }
    }

    static func open(_ link: MusicLink) {
        switch link {
        case .playlist(let id): AppRouter.shared.open(.playlist(id))
        case .album(let id): AppRouter.shared.open(.album(id))
        case .artist(let id): AppRouter.shared.open(.artist(id))
        case .song(let id): playSong(id: id)
        case .program(let id): playProgram(id: id)
        case .radio(let id): openRadio(id: id)
        }
    }

    /// Plays a song by id right away, after whatever is playing.
    static func playSong(id: Int) {
        Task { @MainActor in
            do {
                let detail = try await MusicAPI.songDetails(ids: [id])
                guard let track = detail.songs.first else {
                    ToastCenter.shared.show(String(localized: "找不到这首歌曲"))
                    return
                }
                play(track)
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    /// Plays a track now, keeping the queue (it goes in as the next song).
    static func play(_ track: Track) {
        PlayerService.shared.addToPlayNext(track, playNow: true)
    }

    /// An episode: opens its podcast's page and plays the episode (#133).
    private static func playProgram(id: Int) {
        Task { @MainActor in
            do {
                let program = try await MusicAPI.programDetail(id: id)
                if let radioID = program.radio?.id, radioID > 0 { AppRouter.shared.open(.radio(radioID)) }
                guard let track = program.track else {
                    ToastCenter.shared.show(String(localized: "这期节目暂时无法播放"))
                    return
                }
                play(track)
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    /// A podcast: its page (#133).
    private static func openRadio(id: Int) {
        AppRouter.shared.open(.radio(id))
    }
}
