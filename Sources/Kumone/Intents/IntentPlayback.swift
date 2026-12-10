import Foundation

/// Why a Siri / Shortcuts request could not be carried out, phrased to be
/// spoken back: short, no error codes, and saying what to do next.
enum KumoneIntentError: Error, Equatable {
    /// The first-launch questions have not been answered, so there is no host.
    case setupRequired
    case notLoggedIn
    case songNotFound(String)
    case songUnavailable(String)
    case playlistNotFound
    case nothingToPlay
    case nothingPlaying
    case network
    case service

    /// The message Siri speaks. Keys live in Localizable.strings like every
    /// other string in the app.
    var spokenMessage: LocalizedStringResource {
        switch self {
        case .setupRequired: return "请先打开 Kumone 完成首次设置。"
        case .notLoggedIn: return "你还没有登录 Kumone，请先打开 App 登录。"
        case .songNotFound(let query): return "没有找到“\(query)”。"
        case .songUnavailable(let name): return "“\(name)”暂时无法播放。"
        case .playlistNotFound: return "没有找到这个歌单。"
        case .nothingToPlay: return "这里暂时没有可以播放的歌曲。"
        case .nothingPlaying: return "Kumone 现在没有在播放音乐。"
        case .network: return "网络好像有问题，请稍后再试。"
        case .service: return "网易云音乐暂时没有响应，请稍后再试。"
        }
    }

    /// Maps whatever the API or player threw onto one of the spoken cases.
    static func from(_ error: Error) -> KumoneIntentError {
        if let error = error as? KumoneIntentError { return error }
        switch error as? MusicAPIError {
        case .needLogin?: return .notLoggedIn
        case .notConfigured?: return .setupRequired
        default: break
        }
        if ConnectivityFailure.matches(error) { return .network }
        return .service
    }
}

extension KumoneIntentError: LocalizedError {
    var errorDescription: String? { String(localized: spokenMessage) }
}

/// What the intents do, kept apart from the `AppIntent` declarations so the
/// same path serves Siri, the Shortcuts app and Spotlight on both platforms.
/// Every entry point prepares the player the way a cold launch would, because
/// an intent may be the first thing the process runs: on iOS the system
/// launches the app in the background for it, with no window and so no
/// `IOSMainWindow.task` bootstrap.
@MainActor
enum IntentPlayback {

    // MARK: - Readiness

    /// - Parameter requiresLogin: daily recommendations, liked songs, personal
    ///   FM and playlists belong to an account; searching does not.
    static func prepare(requiresLogin: Bool) async throws {
        guard Upstream.isConfigured else { throw KumoneIntentError.setupRequired }
        // Creating the player sets up the audio session and the remote
        // commands; downloads must be restored before it can tell whether a
        // song is on disk.
        _ = PlayerService.shared
        await DownloadManager.shared.start()

        let account = AccountStore.shared
        guard requiresLogin || account.hasAuthCookie else { return }
        guard account.hasAuthCookie else { throw KumoneIntentError.notLoggedIn }
        if account.profile == nil {
            // Signed in, but no cached profile to work from (first launch
            // after an update that cleared it): this one has to be waited for.
            await account.bootstrap()
        } else if !account.isBootstrapped {
            // The cached profile and library are enough to act on now; the
            // refresh the window would have started runs alongside.
            Task { await account.bootstrap() }
        }
        if requiresLogin, !account.isLoggedIn { throw KumoneIntentError.notLoggedIn }
    }

    /// Runs `body`, translating whatever it throws into a spoken error.
    static func run<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch {
            throw KumoneIntentError.from(error)
        }
    }

    // MARK: - Starting playback

    /// Searches for `query` and plays the best match on its own, the way
    /// tapping a search result does.
    static func playSong(query: String) async throws -> Track {
        try await run {
            try await prepare(requiresLogin: false)
            let keyword = IntentMediaMatcher.searchKeyword(for: query)
            guard !keyword.isEmpty else { throw KumoneIntentError.songNotFound(query) }
            let songs = try await MusicAPI.search(keyword, type: .songs, limit: 20).songs ?? []
            let account = AccountStore.shared
            let pick = IntentMediaMatcher.bestSong(for: query, in: songs) {
                $0.playability(privilege: nil, isLoggedIn: account.isLoggedIn, vipType: account.vipType) == .playable
            }
            switch pick {
            case .play(let track):
                PlayerService.shared.play(tracks: [track], source: .none)
                return track
            case .unavailable(let track):
                throw KumoneIntentError.songUnavailable(track.name)
            case .notFound:
                throw KumoneIntentError.songNotFound(keyword)
            }
        }
    }

    static func playDailyRecommendations() async throws {
        try await run {
            try await prepare(requiresLogin: true)
            try await play(.daily)
        }
    }

    static func playLikedSongs() async throws {
        try await run {
            try await prepare(requiresLogin: true)
            guard let liked = AccountStore.shared.userPlaylists.first(where: \.isLikedSongsList)
                ?? AccountStore.shared.likedSongsPlaylist else { throw KumoneIntentError.nothingToPlay }
            try await play(.playlist(id: liked.id, name: liked.name))
        }
    }

    static func startPersonalFM() async throws {
        try await run {
            try await prepare(requiresLogin: true)
            let player = PlayerService.shared
            // Already roaming and paused: carry on rather than throw the
            // current FM batch away.
            if player.isFMMode, !player.isPlaying, player.hasCurrentTrack {
                player.togglePlayPause()
            } else {
                player.startFM()
            }
        }
    }

    static func playPlaylist(id: Int, name: String) async throws {
        try await run {
            try await prepare(requiresLogin: true)
            try await play(.playlist(id: id, name: name))
        }
    }

    /// Resolves a place the same way the recents menu does — online, or from
    /// downloads when offline — but reports a failure instead of toasting it.
    private static func play(_ context: PlayContext) async throws {
        let player = PlayerService.shared
        guard let resolved = try await player.resolve(context), !resolved.tracks.isEmpty else {
            throw KumoneIntentError.nothingToPlay
        }
        player.play(tracks: resolved.tracks, source: resolved.source, context: context)
    }

    // MARK: - Transport

    static func pause() async throws {
        try await run {
            let player = PlayerService.shared
            guard player.hasCurrentTrack else { throw KumoneIntentError.nothingPlaying }
            if player.isPlaying { player.pause() }
        }
    }

    static func resume() async throws {
        try await run {
            try await prepare(requiresLogin: false)
            let player = PlayerService.shared
            // A cold launch restores the last session without playing it;
            // resuming that is exactly what "continue playing" means.
            guard player.hasCurrentTrack else { throw KumoneIntentError.nothingPlaying }
            if !player.isPlaying { player.togglePlayPause() }
        }
    }

    static func next() async throws {
        try await run {
            let player = PlayerService.shared
            guard player.hasCurrentTrack else { throw KumoneIntentError.nothingPlaying }
            player.next()
        }
    }

    static func previous() async throws {
        try await run {
            let player = PlayerService.shared
            guard player.hasCurrentTrack else { throw KumoneIntentError.nothingPlaying }
            player.previous()
        }
    }

    // MARK: - Library

    enum LikeOutcome {
        case liked(Track)
        case alreadyLiked(Track)
    }

    static func likeCurrentSong() async throws -> LikeOutcome {
        try await run {
            try await prepare(requiresLogin: true)
            guard let track = PlayerService.shared.currentTrack else { throw KumoneIntentError.nothingPlaying }
            let account = AccountStore.shared
            if account.isLiked(track.id) { return .alreadyLiked(track) }
            try await account.setLiked(true, trackID: track.id)
            return .liked(track)
        }
    }

    // MARK: - Playlists for the entity query

    /// The account's playlists, in suggestion order. Waits for the library
    /// only when there is no cached copy to answer from.
    static func accountPlaylists() async -> [PlaylistSummary] {
        let account = AccountStore.shared
        guard Upstream.isConfigured, account.hasAuthCookie else { return [] }
        if account.userPlaylists.isEmpty {
            if account.profile == nil { await account.bootstrap() } else { await account.refreshLibrary() }
        }
        return IntentMediaMatcher.suggestionOrder(account.userPlaylists, ownerID: account.profile?.userId)
    }
}
