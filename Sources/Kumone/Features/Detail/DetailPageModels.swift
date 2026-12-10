// Platform-neutral state for the native song-list pages (playlist, album,
// 每日推荐, 最近播放). The AppKit / UIKit controllers draw it; loading,
// play-all, subscribe and heartbeat logic lives once, here. Each model calls
// `onChange` (coalesced to one call per main-queue turn) when what the page
// shows may have changed.
import Combine
import Foundation

// MARK: - Playlist

@MainActor
final class PlaylistPageModel {
    let playlistID: Int
    let isLikedList: Bool
    let recommendationContext: RecommendationContext?
    let content: PlaylistContent
    var onChange: (() -> Void)?
    private var bag = CancellableBag()
    private var loadKey: String?
    private var loadTask: Task<Void, Never>?

    init(playlistID: Int, isLikedList: Bool = false, recommendationContext: RecommendationContext? = nil) {
        self.playlistID = playlistID
        self.isLikedList = isLikedList
        self.recommendationContext = recommendationContext
        content = PlaylistContent(playlistID: playlistID)
        coalescedChanges(of: content, AccountStore.shared) { [weak self] in self?.onChange?() }.store(in: &bag)
        // Reload when the account or the network changes (the SwiftUI `.task(id:)`).
        DownloadManager.shared.$network
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.reloadIfNeeded() } }
            .store(in: &bag)
        AccountStore.shared.$profile
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.reloadIfNeeded() } }
            .store(in: &bag)
    }

    deinit { loadTask?.cancel() }

    private var account: AccountStore { .shared }
    private var downloads: DownloadManager { .shared }

    var detail: PlaylistDetail? { content.loadedScope == account.offlineScope ? content.detail : nil }
    var isOwnPlaylist: Bool { content.detail?.creator?.userId == account.profile?.userId }
    /// The account's own 我喜欢的音乐, which also offers sorting.
    var isOwnLikedSongs: Bool { content.detail?.specialType == 5 && isOwnPlaylist }
    var playContext: PlayContext? { content.detail.map { .playlist(id: playlistID, name: $0.name) } }
    var shareURL: URL? { ShareLinks.url(.playlist(playlistID)) }
    var isFiltering: Bool { TrackSearch.query(content.filter) != nil }

    var playable: [Track] { TrackPlayabilityResolver.playable(content.orderedTracks, privileges: content.privileges) }

    /// Starts (or restarts) loading when its inputs changed since the last load.
    func reloadIfNeeded() {
        let network = downloads.network
        let key = "\(playlistID):\(account.offlineScope ?? ""):\(network.isKnown):\(network.connected)"
        guard key != loadKey else { return }
        loadKey = key
        load()
    }

    func load() {
        loadTask?.cancel()
        let network = downloads.network
        let summary = account.userPlaylists.first { $0.id == playlistID }
        loadTask = Task { [content] in
            await content.load(allowNetwork: !network.isKnown || network.connected, summary: summary)
        }
    }

    func cancel() {
        loadTask?.cancel()
        loadKey = nil
    }

    func playAll() {
        PlayerService.shared.play(tracks: playable, source: .playlist(playlistID), context: playContext)
    }

    func startHeartbeat() {
        let playlistID = playlistID
        Task {
            guard let seed = playable.randomElement() else { return }
            do {
                let tracks = try await MusicAPI.intelligenceList(songID: seed.id, playlistID: playlistID)
                guard !tracks.isEmpty else {
                    ToastCenter.shared.show(String(localized: "心动模式暂时不可用"))
                    return
                }
                PlayerService.shared.play(tracks: tracks, source: .playlist(playlistID), context: .heartbeat)
                ToastCenter.shared.show(String(localized: "已开启心动模式"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    func toggleSubscribe() {
        guard let detail = content.detail else { return }
        Task {
            do {
                try await MusicAPI.subscribePlaylist(id: detail.id, subscribe: !detail.subscribed)
                content.detail?.subscribed.toggle()
                await AccountStore.shared.refreshLibrary()
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    func remove(_ tracks: [Track]) {
        Task { for track in tracks { await content.remove(track) } }
    }

    // MARK: Text

    var metaLine: String {
        guard let detail else { return "" }
        return String(localized: "\(detail.trackCount) 首 · \(Formatters.playCount(detail.playCount)) 次播放 · 更新于 \(Formatters.date(fromMS: detail.updateTime))")
    }

    var compactMetaLine: String {
        guard let detail else { return "" }
        return String(localized: "\(detail.trackCount) 首 · \(Formatters.playCount(detail.playCount)) 次播放")
    }

    /// The footer's status: loading, empty, or partially loaded.
    enum Status: Equatable {
        case none
        case loading(searchNote: Bool)
        case empty(String)
        case partial(String)
    }

    /// Loading notes that mention search: always on the liked list (iOS), and
    /// on any other playlist while it is being searched.
    func status(searchNotes: Bool) -> Status {
        guard let detail else { return .none }
        if content.isLoading || content.isLoadingMore {
            return .loading(searchNote: searchNotes && (isOwnLikedSongs || isFiltering))
        }
        if content.tracks.isEmpty {
            return .empty(detail.trackCount == 0 ? String(localized: "歌单暂无歌曲") : String(localized: "联网后载入歌曲"))
        }
        if content.tracks.count < detail.trackCount {
            return .partial(String(localized: "已载入 \(content.tracks.count)/\(detail.trackCount) 首"))
        }
        return .none
    }

    /// iOS: 歌单未完整加载 with the error and 重试, while searching a partial list.
    var incompleteSearchError: String? {
        guard let detail, content.tracks.count < detail.trackCount else { return nil }
        return content.errorMessage
    }
}

// MARK: - Album

@MainActor
final class AlbumPageModel {
    let albumID: Int
    var onChange: (() -> Void)?
    private(set) var album: AlbumDetail?
    private(set) var tracks: [Track] = []
    private(set) var otherAlbums: [AlbumSummary] = []
    private(set) var isSubscribed = false
    private(set) var isLoading = true
    private(set) var errorMessage: String?
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    private var bag = CancellableBag()
    private var lastConnected: Bool?

    init(albumID: Int) {
        self.albumID = albumID
        coalescedChanges(of: DownloadManager.shared) { [weak self] in self?.onChange?() }.store(in: &bag)
        DownloadManager.shared.$network.map(\.connected)
            .sinkDistinctOnMain { [weak self] _ in DispatchQueue.main.async { self?.networkChanged() } }
            .store(in: &bag)
    }

    deinit { loadTask?.cancel() }

    private var downloads: DownloadManager { .shared }
    var playContext: PlayContext? { album.map { .album(id: albumID, name: $0.name) } }
    var shareURL: URL? { ShareLinks.url(.album(albumID)) }
    var owner: String { "album:\(albumID)" }

    /// Only a collection with songs to show may replace the online page,
    /// otherwise an empty list would hide the error and its retry button.
    var savedCollectionID: String? {
        downloads.downloadedSongs(in: owner).isEmpty ? nil : owner
    }

    /// Offline, or failed, with songs saved: the page shows the downloads.
    var showsSavedCollection: Bool {
        savedCollectionID != nil && (!downloads.network.connected || errorMessage != nil)
    }

    private func networkChanged() {
        let connected = downloads.network.connected
        guard connected != lastConnected else { return }
        lastConnected = connected
        if connected || savedCollectionID == nil { load() }
    }

    func load() {
        loadTask?.cancel()
        generation += 1
        let generation = generation
        isLoading = true
        errorMessage = nil
        onChange?()
        let albumID = albumID
        loadTask = Task { [weak self] in
            do {
                let response = try await MusicAPI.album(id: albumID)
                guard let self, generation == self.generation, !Task.isCancelled else { return }
                self.album = response.album
                self.tracks = response.songs
                self.isLoading = false
                self.onChange?()
                if let dynamic = try? await MusicAPI.albumDynamic(id: albumID) {
                    guard generation == self.generation, !Task.isCancelled else { return }
                    self.isSubscribed = dynamic.isSub ?? false
                    self.onChange?()
                }
                if let artistID = response.album.artist?.id,
                   let albums = try? await MusicAPI.artistAlbums(id: artistID, limit: 12) {
                    guard generation == self.generation, !Task.isCancelled else { return }
                    self.otherAlbums = albums.hotAlbums.filter { $0.id != albumID }
                    self.onChange?()
                }
            } catch {
                guard let self, generation == self.generation, !Task.isCancelled else { return }
                self.errorMessage = error.localizedDescription
                self.isLoading = false
                self.onChange?()
            }
        }
    }

    func playAll() {
        guard let album else { return }
        PlayerService.shared.play(tracks: tracks, source: .album(albumID), context: .album(id: albumID, name: album.name))
    }

    func toggleSubscribe() {
        Task {
            do {
                try await MusicAPI.subscribeAlbum(id: albumID, subscribe: !isSubscribed)
                isSubscribed.toggle()
                onChange?()
                ToastCenter.shared.show(isSubscribed ? String(localized: "已收藏专辑") : String(localized: "已取消收藏"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    var kicker: String {
        if let subType = album?.subType, !subType.isEmpty { return subType }
        return String(localized: "专辑")
    }

    var totalDuration: String {
        let totalMS = tracks.reduce(into: 0) { $0 += $1.durationMS }
        return Formatters.longDuration(TimeInterval(totalMS) / 1000)
    }

    var metaLine: String {
        guard let album else { return "" }
        return String(localized: "\(tracks.count) 首 · \(totalDuration) · \(Formatters.date(fromMS: album.publishTime))")
    }

    var compactMetaLine: String {
        guard let album else { return "" }
        return String(localized: "\(tracks.count) 首 · \(Formatters.date(fromMS: album.publishTime))")
    }
}

// MARK: - 每日推荐

@MainActor
final class DailySongsModel {
    var onChange: (() -> Void)?
    private(set) var tracks: [Track] = []
    private(set) var isLoading = true
    private(set) var errorMessage: String?

    var displayed: [Track] { isLoading || errorMessage != nil ? [] : tracks }

    func loadIfNeeded() {
        guard tracks.isEmpty else { return }
        load()
    }

    func load() {
        guard AccountStore.shared.isLoggedIn else {
            isLoading = false
            errorMessage = String(localized: "登录后才能查看每日推荐")
            onChange?()
            return
        }
        isLoading = true
        errorMessage = nil
        onChange?()
        Task {
            do {
                tracks = try await MusicAPI.dailyRecommendSongs()
                isLoading = false
            } catch {
                isLoading = false
                errorMessage = error.localizedDescription
            }
            onChange?()
        }
    }

    func replace(_ rejected: Track, with replacement: Track) {
        tracks.replaceRecommendation(rejected, with: replacement)
        onChange?()
    }

    func playAll() {
        PlayerService.shared.play(tracks: tracks, source: .daily, context: .daily)
    }

    static var dateString: String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("MMMdEEEE")
        return formatter.string(from: .now)
    }
}

// MARK: - 最近播放

/// 最近播放 lists songs by when they were last played, like the official
/// client; the two ranking tabs are its 听歌排行, ordered by play count.
@MainActor
final class RecentsModel {
    enum Mode: Int, CaseIterable {
        case recent, week, allTime

        var title: String {
            switch self {
            case .recent: return String(localized: "最近播放")
            case .week: return String(localized: "本周排行")
            case .allTime: return String(localized: "总排行")
            }
        }
    }

    struct Record: Hashable {
        let song: Track
        let detail: String?
    }

    var onChange: (() -> Void)?
    private(set) var records: [Record] = []
    private(set) var mode = Mode.recent
    /// Which tab `records` holds, so a revisit refreshes in place.
    private var loadedMode: Mode?
    private(set) var isLoading = true
    private var loadTask: Task<Void, Never>?

    var tracks: [Track] { records.map(\.song) }
    var trailingTexts: [Int: String] {
        Dictionary(records.compactMap { record in record.detail.map { (record.song.id, $0) } },
                   uniquingKeysWith: { first, _ in first })
    }

    func select(_ mode: Mode) {
        guard mode != self.mode else { return }
        self.mode = mode
        load()
    }

    func load() {
        loadTask?.cancel()
        guard let uid = AccountStore.shared.profile?.userId else {
            isLoading = false
            onChange?()
            return
        }
        let requested = mode
        // Switching tabs shows the spinner instead of the other tab's rows.
        if loadedMode != requested {
            records = []
            loadedMode = nil
        }
        isLoading = records.isEmpty
        onChange?()
        loadTask = Task { [weak self] in
            let loaded: [Record]
            switch requested {
            case .recent:
                let plays = (try? await MusicAPI.recentSongs()) ?? []
                loaded = plays.map { Record(song: $0.song, detail: Self.relativeTime($0.playedAt)) }
            case .week, .allTime:
                let ranking = (try? await MusicAPI.playRecords(uid: uid, week: requested == .week)) ?? []
                loaded = ranking.map { Record(song: $0.song, detail: String(localized: "\($0.playCount) 次")) }
            }
            guard let self, !Task.isCancelled, requested == self.mode else { return }
            self.records = loaded
            self.loadedMode = requested
            self.isLoading = false
            self.onChange?()
        }
    }

    func playAll() {
        PlayerService.shared.play(tracks: tracks, source: .none, context: .recents)
    }

    private static func relativeTime(_ date: Date?) -> String? {
        guard let date else { return nil }
        return min(date, Date()).formatted(.relative(presentation: .named))
    }
}

// MARK: - Cloud

extension CloudLibraryContent {
    var sizeInfo: String? {
        guard let size = usedBytes, let max = maxBytes, max > 0 else { return nil }
        let used = String(format: "%.1f", Double(size) / 1_073_741_824)
        let total = String(format: "%.0f", Double(max) / 1_073_741_824)
        return String(localized: "已使用 \(used) GB / \(total) GB")
    }
}

// MARK: - 已下载

/// The 已下载 page's selection and removal (`DownloadedMusicView`).
@MainActor
final class DownloadedMusicModel {
    let collectionID: String?
    var onChange: (() -> Void)?
    private(set) var isSelecting = false
    var selectedIDs: Set<Int> = [] { didSet { if selectedIDs != oldValue { onChange?() } } }
    private(set) var isRemoving = false
    private var bag = CancellableBag()
    private var lastScope: String?

    init(collectionID: String? = nil) {
        self.collectionID = collectionID
        lastScope = DownloadManager.shared.accountScope
        coalescedChanges(of: DownloadManager.shared) { [weak self] in self?.downloadsChanged() }.store(in: &bag)
    }

    private var downloads: DownloadManager { .shared }
    var collection: DownloadCollection? { downloads.collections.first { $0.id == collectionID } }
    var title: String { collection?.name ?? String(localized: "已下载") }
    var tracks: [Track] { downloads.downloadedSongs(in: collectionID) }
    var isReady: Bool { downloads.isReady || downloads.errorMessage != nil }
    var visibleTracks: [Track] { isReady ? tracks : [] }
    var pendingCount: Int { downloads.pendingJobs.count }
    var errorMessage: String? { downloads.errorMessage }

    var allSelected: Bool {
        let ids = Set(tracks.map(\.id))
        return !ids.isEmpty && ids.isSubset(of: selectedIDs)
    }

    func start() {
        Task {
            await DownloadManager.shared.start()
            await DownloadManager.shared.refreshLibrary()
        }
    }

    func toggleSelecting() {
        selectedIDs = []
        isSelecting.toggle()
        onChange?()
    }

    func toggleSelectAll() {
        selectedIDs = allSelected ? [] : Set(tracks.map(\.id))
    }

    private func downloadsChanged() {
        if downloads.accountScope != lastScope {
            lastScope = downloads.accountScope
            selectedIDs = []
            isSelecting = false
        } else {
            let ids = Set(tracks.map(\.id))
            selectedIDs.formIntersection(ids)
            if ids.isEmpty { isSelecting = false }
        }
        onChange?()
    }

    /// The removal confirmation for the current selection.
    func removalPrompt() -> DownloadRemovalPrompt? {
        let ids = selectedIDs.intersection(tracks.map(\.id))
        guard !ids.isEmpty else { return nil }
        let scope = downloads.accountScope
        return DownloadRemovalPrompt(title: String(localized: "移除所选的 \(ids.count) 首下载？"),
                                     message: String(localized: "歌曲仍会保留在歌单中。"),
                                     confirmTitle: String(localized: "移除下载")) { [weak self] in
            self?.remove(ids, scope: scope)
        }
    }

    private func remove(_ ids: Set<Int>, scope: String?) {
        guard !ids.isEmpty, downloads.accountScope == scope else { return }
        isRemoving = true
        onChange?()
        Task {
            defer { isRemoving = false; onChange?() }
            guard DownloadManager.shared.accountScope == scope else { return }
            let succeeded = await DownloadManager.shared.deleteLocalAudio(trackIDs: ids)
            guard DownloadManager.shared.accountScope == scope else { return }
            selectedIDs.subtract(ids)
            if !succeeded { ToastCenter.shared.show(String(localized: "部分下载未能移除，请重试")) }
        }
    }

    func playAll() {
        PlayerService.shared.play(tracks: tracks, source: .none)
    }
}

// MARK: - 下载任务

@MainActor
enum DownloadTaskActions {
    /// Working jobs first, then the rest.
    static var displayedJobs: [DownloadJob] {
        let jobs = DownloadManager.shared.pendingJobs
        return jobs.filter { $0.status.isWorking } + jobs.filter { !$0.status.isWorking }
    }

    static var canPauseAll: Bool {
        DownloadManager.shared.pendingJobs.contains { [.queued, .resolving, .downloading, .waitingNetwork].contains($0.status) }
    }

    static var canResumeAll: Bool { DownloadManager.shared.pendingJobs.contains { $0.status.canResume } }

    static func pauseAll() { Task { await DownloadManager.shared.pauseAll() } }

    static func resumeAll() {
        let downloads = DownloadManager.shared
        let count = downloads.pendingJobs.filter { $0.status.canResume }.count
        MeteredDownloadCenter.shared.request(bulk: true, count: count, network: downloads.network) { metered in
            Task { await downloads.resumeAll(allowsMetered: metered) }
        }
    }

    static func retryFailed() {
        let downloads = DownloadManager.shared
        let count = downloads.pendingJobs.filter { [.failed, .unavailable].contains($0.status) }.count
        MeteredDownloadCenter.shared.request(bulk: true, count: count, network: downloads.network) { metered in
            Task { await downloads.resumeAll(failedOnly: true, allowsMetered: metered) }
        }
    }

    static var cancelAllPrompt: DownloadRemovalPrompt {
        DownloadRemovalPrompt(title: String(localized: "取消未完成的下载？"), message: String(localized: "已完成的下载会保留。"),
                              confirmTitle: String(localized: "取消下载")) {
            Task { await DownloadManager.shared.cancelAll() }
        }
    }

    static func waitsForWiFi(_ job: DownloadJob) -> Bool {
        let network = DownloadManager.shared.network
        return job.status == .waitingNetwork && network.connected && !network.permits(job)
    }

    static func statusText(_ job: DownloadJob) -> String {
        job.errorMessage ?? (waitsForWiFi(job) ? String(localized: "等待 Wi-Fi") : job.status.label)
    }

    /// Received / expected bytes, live from the progress store.
    static func bytes(_ job: DownloadJob) -> (received: Int64, expected: Int64) {
        let value = DownloadManager.shared.progress.values[job.id]
        return (value?.received ?? job.receivedBytes, value?.expected ?? job.expectedBytes)
    }

    static func showsProgress(_ job: DownloadJob) -> Bool {
        [.downloading, .waitingNetwork, .paused].contains(job.status) && bytes(job).expected > 0
    }

    static func byteText(_ job: DownloadJob) -> String? {
        let (received, expected) = bytes(job)
        guard expected > 0 else { return nil }
        return "\(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: expected, countStyle: .file))"
    }

    static func resume(_ job: DownloadJob) { TrackActions.resume(job.id) }
    static func pause(_ job: DownloadJob) { Task { await DownloadManager.shared.pause(job.id) } }
    static func cancel(_ job: DownloadJob) { Task { await DownloadManager.shared.cancel(job.id) } }
    static func useCurrentNetwork(_ job: DownloadJob) {
        Task { await DownloadManager.shared.resume(job.id, allowsMetered: true) }
    }
}
