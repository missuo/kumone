import Combine
import Foundation

/// Login state and the user's library: profile, liked track IDs, playlists.
@MainActor
final class AccountStore: ObservableObject {
    static let shared = AccountStore()

    @Published var profile: UserProfile?
    @Published var likedTrackIDs: Set<Int> = []
    @Published var userPlaylists: [PlaylistSummary] = []
    @Published var likedAlbums: [AlbumSummary] = []
    @Published var likedArtists: [ArtistSummary] = []
    @Published var isBootstrapped = false

    var isLoggedIn: Bool { MusicClient.shared.isLoggedIn && profile != nil }
    var hasAuthCookie: Bool { MusicClient.shared.isLoggedIn }
    var authenticatedAccountID: Int? {
        guard isLoggedIn, profileBinding == MusicClient.shared.authenticationFingerprint else { return nil }
        return profile?.userId
    }
    var vipType: Int { profile?.vipType ?? 0 }
    var offlineScope: String? {
        guard hasAuthCookie else { return "guest" }
        guard profileBinding == MusicClient.shared.authenticationFingerprint else { return nil }
        return profile.map { Upstream.accountScope(userID: $0.userId) }
    }
    private var profileBinding: String?
    private var bootstrapGeneration = 0
    private var playlistSyncTask: Task<Void, Never>?
    private var playlistSyncID = UUID()
    private var networkObserver: AnyCancellable?

    var likedSongsPlaylist: PlaylistSummary? {
        userPlaylists.first(where: \.isLikedSongsList) ?? userPlaylists.first
    }

    var createdPlaylists: [PlaylistSummary] {
        guard let uid = profile?.userId else { return [] }
        return userPlaylists.filter { $0.creator?.userId == uid && !$0.isLikedSongsList }
    }

    var subscribedPlaylists: [PlaylistSummary] {
        guard let uid = profile?.userId else { return [] }
        return userPlaylists.filter { $0.creator?.userId != uid }
    }

    private init() {
        if let snapshot = AccountSnapshotStorage.shared.load(fingerprint: MusicClient.shared.authenticationFingerprint) {
            profile = snapshot.profile
            likedTrackIDs = snapshot.likedTrackIDs
            userPlaylists = snapshot.playlists
            profileBinding = snapshot.authenticationFingerprint
        }
    }

    /// Called at launch and after login succeeds.
    func bootstrap() async {
        observeLibraryNetwork()
        bootstrapGeneration += 1
        let generation = bootstrapGeneration
        defer { if generation == bootstrapGeneration { isBootstrapped = true } }
        guard hasAuthCookie else { applyProfile(nil, binding: nil); return }
        if profileBinding != MusicClient.shared.authenticationFingerprint { applyProfile(nil, binding: nil) }
        await refreshCookieIfNeeded()
        guard generation == bootstrapGeneration, let binding = MusicClient.shared.authenticationFingerprint else { return }
        if profileBinding != binding { applyProfile(nil, binding: nil) }
        do {
            let fetched = try await MusicAPI.userAccount()
            guard generation == bootstrapGeneration, binding == MusicClient.shared.authenticationFingerprint else { return }
            applyProfile(fetched, binding: binding)
            saveSnapshot()
        } catch {
            return
        }
        await refreshLibrary()
    }

    func refreshLibrary() async {
        guard let uid = profile?.userId else { return }
        async let playlists = try? MusicAPI.userPlaylists(uid: uid)
        async let liked = try? MusicAPI.likedTrackIDs(uid: uid)
        let (fetchedPlaylists, fetchedLiked) = await (playlists, liked)
        guard profile?.userId == uid, profileBinding == MusicClient.shared.authenticationFingerprint else { return }
        userPlaylists = fetchedPlaylists ?? userPlaylists
        if let ids = fetchedLiked { likedTrackIDs = Set(ids) }
        saveSnapshot()
        syncPlaylistContents()
    }

    private func observeLibraryNetwork() {
        guard networkObserver == nil else { return }
        networkObserver = DownloadManager.shared.$network.map(\.connected).removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] connected in
                guard let self else { return }
                if connected { Task { await self.refreshLibrary() } }
                else { self.cancelPlaylistSync() }
            }
    }

    private func cancelPlaylistSync() {
        playlistSyncID = UUID()
        playlistSyncTask?.cancel()
        playlistSyncTask = nil
    }

    private func syncPlaylistContents() {
        guard playlistSyncTask == nil, let scope = offlineScope, profile != nil else { return }
        let ticket = UUID()
        playlistSyncID = ticket
        let playlists = userPlaylists.sorted { $0.isLikedSongsList && !$1.isLikedSongsList }
        playlistSyncTask = Task(priority: .utility) { [weak self] in
            defer { if self?.playlistSyncID == ticket { self?.playlistSyncTask = nil } }
            for playlist in playlists {
                guard !Task.isCancelled, self?.offlineScope == scope else { return }
                let network = DownloadManager.shared.network
                guard !network.isKnown || network.connected else { return }
                let model = PlaylistContent(playlistID: playlist.id)
                await model.load(summary: playlist, background: true)
            }
        }
    }

    func refreshSublists() async {
        let scope = offlineScope
        async let albums = try? MusicAPI.likedAlbums()
        async let artists = try? MusicAPI.likedArtists()
        let (fetchedAlbums, fetchedArtists) = await (albums, artists)
        guard scope == offlineScope else { return }
        likedAlbums = fetchedAlbums ?? likedAlbums
        likedArtists = fetchedArtists ?? likedArtists
    }

    func isLiked(_ trackID: Int) -> Bool {
        likedTrackIDs.contains(trackID)
    }

    func toggleLike(trackID: Int) async {
        guard isLoggedIn else {
            ToastCenter.shared.show(String(localized: "登录后即可收藏歌曲"))
            return
        }
        do {
            try await setLiked(!likedTrackIDs.contains(trackID), trackID: trackID)
        } catch {
            ToastCenter.shared.show(error.localizedDescription)
        }
    }

    /// Likes or unlikes a track, reporting a failure to the caller instead of
    /// toasting it (Siri speaks it). The change shows at once and is rolled
    /// back if the server refuses it.
    func setLiked(_ like: Bool, trackID: Int) async throws {
        guard isLoggedIn else { throw MusicAPIError.needLogin }
        let scope = offlineScope
        // Optimistic update
        if like { likedTrackIDs.insert(trackID) } else { likedTrackIDs.remove(trackID) }
        do {
            try await MusicAPI.likeTrack(id: trackID, like: like)
        } catch {
            // Signed out or switched accounts meanwhile: that account's set is
            // gone, and so is the reason to report it.
            guard scope == offlineScope else { return }
            if like { likedTrackIDs.remove(trackID) } else { likedTrackIDs.insert(trackID) }
            throw error
        }
        guard scope == offlineScope else { return }
        saveSnapshot()
        NowPlayingManager.shared.refreshLikeState()
    }

    /// Revoke by default. A login another device still offers is kept alive
    /// for it; sync still withdraws this device's record after sign-out.
    func logout() async throws {
        let cookies = MusicClient.shared.authenticationCookies()
        let revokeSession = SyncService.shared.shouldRevokeLoginSession(accountID: authenticatedAccountID)
        try MusicClient.shared.clearAuthCookies()
        bootstrapGeneration += 1
        AccountSnapshotStorage.shared.clear()
        applyProfile(nil, binding: nil)
        if revokeSession { try await MusicAPI.logout(detachedCookies: cookies) }
    }

    /// Verify a received session in isolation. A failed or superseded import must
    /// leave the current device's cookies, profile and library intact.
    func importLogin(accountID: Int, cookies: [String: String], authorization: () -> Bool) async throws {
        guard accountID > 0, cookies["MUSIC_U"]?.isEmpty == false else { throw SyncError.invalidRecord }
        try Task.checkCancellation()
        guard authorization() else { throw CancellationError() }
        let generation = bootstrapGeneration
        let binding = MusicClient.shared.authenticationFingerprint
        let candidate = MusicClient(configuration: .ephemeral, persistsCookies: false)
        candidate.setCookies(cookies)
        guard let verified = try await MusicAPI.userAccount(using: candidate),
              verified.userId == accountID else { throw MusicAPIError.needLogin }
        try installLogin(.init(profile: verified, cookies: candidate.authenticationCookies()),
                         generation: generation, binding: binding, authorization: authorization)
    }

    func importCookieLogin(_ header: String, authorization: () -> Bool) async throws {
        try Task.checkCancellation()
        guard authorization() else { throw CancellationError() }
        let generation = bootstrapGeneration
        let binding = MusicClient.shared.authenticationFingerprint
        let verified = try await MusicAPI.loginWithCookie(header)
        try installLogin(verified, generation: generation, binding: binding, authorization: authorization)
    }

    private func installLogin(_ verified: MusicAPI.VerifiedLogin, generation: Int, binding: String?,
                              authorization: () -> Bool) throws {
        try Task.checkCancellation()
        guard authorization(), generation == bootstrapGeneration,
              binding == MusicClient.shared.authenticationFingerprint else { throw CancellationError() }
        try MusicClient.shared.replaceAuthentication(with: verified.cookies)
        bootstrapGeneration += 1
        PlayerService.shared.suspendForAccountChange()
        UserDefaults.standard.removeObject(forKey: "auth.lastCookieRefresh")
        applyProfile(verified.profile, binding: MusicClient.shared.authenticationFingerprint)
        saveSnapshot()
    }

    private func applyProfile(_ value: UserProfile?, binding: String?) {
        let oldID = profile?.userId
        profile = value
        profileBinding = binding
        if oldID != value?.userId {
            cancelPlaylistSync()
            likedTrackIDs = []
            userPlaylists = []
            likedAlbums = []
            likedArtists = []
            PlayerService.shared.activateAccount(scope: offlineScope)
        }
        DownloadManager.shared.activate(accountScope: offlineScope)
    }

    private func saveSnapshot() {
        guard let profile, let binding = profileBinding, binding == MusicClient.shared.authenticationFingerprint else { return }
        try? AccountSnapshotStorage.shared.save(.init(authenticationFingerprint: binding, profile: profile,
                                                      likedTrackIDs: likedTrackIDs, playlists: userPlaylists, savedAt: Date()))
    }

    /// Refresh the login cookie at most once per calendar day.
    private func refreshCookieIfNeeded() async {
        let key = "auth.lastCookieRefresh"
        let today = Calendar.current.startOfDay(for: .now).timeIntervalSince1970
        guard UserDefaults.standard.double(forKey: key) < today else { return }
        UserDefaults.standard.set(today, forKey: key)
        await MusicAPI.refreshLogin()
    }
}

// MARK: - Toasts

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
}

@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    @Published var current: Toast?
    private var dismissTask: Task<Void, Never>?

    private init() {}

    func show(_ message: String) {
        current = Toast(message: message)
        dismissTask?.cancel()
        dismissTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            current = nil
        }
    }
}
