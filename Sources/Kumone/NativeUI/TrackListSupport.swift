// Platform-neutral pieces of the native track list (`TrackListController`,
// `NativeUI/Mac/TrackList+Mac.swift` and `NativeUI/iOS/TrackList+iOS.swift`):
//
// - `TrackRowStyle` / `RecommendationContext`: how a list draws its rows and
//   whether it offers 不感兴趣.
// - `TrackPlayabilityResolver`: the row's playable / greyed decision (offline
//   copy, unblock, privilege, account), read rather than observed.
// - `TrackMenuEntry` + `TrackMenuBuilder`: the song context menu as data, so
//   AppKit (`NSMenu`) and UIKit (`UIMenu`) render the same items in the same
//   order, and `TrackActions`: what those items do.
// - `SpectrumBarsView`: the four now-playing bars (layer-only animation).
// - `PlaylistAddError`: recognises "already in this playlist" replies.
// - `ShareLinks`: the web link of a song / playlist / album (#160).
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum TrackRowStyle {
    /// Artwork + album column (playlists, search, daily).
    case full
    /// Track number, no artwork (album pages).
    case albumTrack
    /// Compact with artwork, no album column (artist hot songs, panels).
    case compact
    /// Podcast episodes (#133): the episode number, its cover, and the
    /// list's `detailTexts` (date, plays) under the title instead of the
    /// artists; no like heart.
    case episode

    var desktopRowHeight: CGFloat { self == .albumTrack ? 46 : 52 }
}

enum RecommendationContext {
    case daily
    case radar
}

// MARK: - Playability

@MainActor
enum TrackPlayabilityResolver {
    /// Whether a row is playable. Reads (does not observe) the download
    /// library: each row watches its own download state for its opacity.
    static func playability(of track: Track, privileges: [Int: TrackPrivilege]) -> TrackPlayability {
        if DownloadManager.shared.offlineTracksByID[track.id] != nil { return .playable }
        // With unblock enabled, gray tracks resolve from third-party sources.
        if SettingsManager.shared.canResolveUnblockedTracks { return .playable }
        let account = AccountStore.shared
        return track.playability(privilege: privileges[track.id], isLoggedIn: account.isLoggedIn,
                                 vipType: account.vipType)
    }

    /// The songs of `tracks` a play-all may queue.
    static func playable(_ tracks: [Track], privileges: [Int: TrackPrivilege]) -> [Track] {
        tracks.filter { playability(of: $0, privileges: privileges) == .playable }
    }
}

// MARK: - Context menu model

/// One item of a song menu, rendered by `NSMenu.trackMenu` / `UIMenu.trackMenu`.
enum TrackMenuEntry {
    case action(TrackMenuAction)
    case submenu(title: String, symbol: String?, entries: [TrackMenuEntry])
    case separator
}

struct TrackMenuAction {
    let title: String
    let symbol: String?
    var isDestructive = false
    var isEnabled = true
    let handler: @MainActor () -> Void
}

/// What the hosting list knows and how it presents things; the menu builder
/// fills in everything else from the services.
struct TrackMenuContext {
    /// Starts playback at the song (the list's own queue).
    var play: (@MainActor (Track) -> Void)?
    /// Set inside one of the user's own playlists: enables 从歌单中删除.
    var removableFromPlaylistID: Int?
    var onRemoved: (@MainActor ([Track]) -> Void)?
    /// Set for recommendation lists: enables 不感兴趣.
    var onRecommendationReplaced: (@MainActor (Track, Track) -> Void)?
    var presentAddToPlaylist: @MainActor ([Track]) -> Void
    var presentComments: @MainActor (Track) -> Void
    /// Shows the platform share sheet for a song.
    var share: (@MainActor (Track) -> Void)?
}

@MainActor
enum TrackMenuBuilder {
    /// The song context menu (`TrackRow.contextMenuItems`). Several songs get
    /// the actions that apply to a selection; a podcast episode its own menu.
    static func entries(for tracks: [Track], context: TrackMenuContext) -> [TrackMenuEntry] {
        guard let track = tracks.first else { return [] }
        if tracks.count > 1 { return bulkEntries(for: tracks, context: context) }
        if track.isProgram { return episodeEntries(for: track, context: context) }
        let account = AccountStore.shared
        var entries: [TrackMenuEntry] = []
        if let play = context.play {
            entries.append(.action(.init(title: String(localized: "播放"), symbol: "play") { play(track) }))
        }
        entries += downloadEntries(for: track)
        entries.append(.action(.init(title: String(localized: "下一首播放"), symbol: "text.line.first.and.arrowtriangle.forward") {
            PlayerService.shared.addToPlayNext(track)
        }))
        entries.append(.separator)
        let liked = account.isLiked(track.id)
        entries.append(.action(.init(
            title: liked ? String(localized: "从「我喜欢」中移除") : String(localized: "添加到「我喜欢」"),
            symbol: liked ? "heart.slash" : "heart") {
            Task { await AccountStore.shared.toggleLike(trackID: track.id) }
        }))
        entries.append(.action(.init(title: String(localized: "收藏到歌单…"), symbol: "text.badge.plus") {
            context.presentAddToPlaylist([track])
        }))
        if let playlistID = context.removableFromPlaylistID {
            entries.append(.action(.init(title: String(localized: "从歌单中删除"), symbol: "trash", isDestructive: true) {
                TrackActions.remove([track], fromPlaylist: playlistID, onRemoved: context.onRemoved)
            }))
        }
        if !liked, let replaced = context.onRecommendationReplaced {
            let pending = TrackActions.isReplacingRecommendation(track.id)
            entries.append(.action(.init(title: String(localized: "不感兴趣"), symbol: "hand.thumbsdown",
                                         isEnabled: !pending) {
                TrackActions.dislikeRecommendation(track, onReplaced: replaced)
            }))
        }
        if let blacklist = blacklistEntry(for: track) { entries.append(blacklist) }
        if track.id > 0, !track.isCloud {
            entries.append(.action(.init(title: String(localized: "查看评论"), symbol: "text.bubble") {
                context.presentComments(track)
            }))
        }
        var navigation: [TrackMenuEntry] = []
        if track.album.id > 0 {
            navigation.append(.action(.init(title: String(localized: "查看专辑"), symbol: "square.stack") {
                AppRouter.shared.open(.album(track.album.id))
            }))
        }
        for artist in track.artists.filter({ $0.id > 0 && !$0.name.isEmpty }).prefix(3) {
            navigation.append(.action(.init(title: String(localized: "查看歌手：\(artist.name)"), symbol: "person") {
                AppRouter.shared.open(.artist(artist.id))
            }))
        }
        if !navigation.isEmpty {
            entries.append(.separator)
            entries += navigation
        }
        entries.append(.separator)
        entries.append(.action(.init(title: String(localized: "复制链接"), symbol: "link") {
            ShareLinks.copy(ShareLinks.url(for: track))
        }))
        if let share = context.share, ShareLinks.url(for: track) != nil {
            entries.append(.action(.init(title: String(localized: "分享"), symbol: "square.and.arrow.up") {
                share(track)
            }))
        }
        return entries
    }

    /// A podcast episode (#133): play, queue, download, its comments and its
    /// podcast, its link. Liking and playlists are for songs.
    static func episodeEntries(for track: Track, context: TrackMenuContext) -> [TrackMenuEntry] {
        var entries: [TrackMenuEntry] = []
        if let play = context.play {
            entries.append(.action(.init(title: String(localized: "播放"), symbol: "play") { play(track) }))
        }
        entries.append(.action(.init(title: String(localized: "下一首播放"), symbol: "text.line.first.and.arrowtriangle.forward") {
            PlayerService.shared.addToPlayNext(track)
        }))
        entries.append(.action(.init(title: String(localized: "添加到播放队列"), symbol: "text.append") {
            PlayerService.shared.addToQueue(track)
        }))
        entries += downloadEntries(for: track)
        entries.append(.separator)
        entries.append(.action(.init(title: String(localized: "查看评论"), symbol: "text.bubble") {
            context.presentComments(track)
        }))
        if let radioID = track.podcastRadioID {
            entries.append(.action(.init(title: String(localized: "查看播客"), symbol: "mic") {
                AppRouter.shared.open(.radio(radioID))
            }))
        }
        entries.append(.separator)
        entries.append(.action(.init(title: String(localized: "复制链接"), symbol: "link") {
            ShareLinks.copy(ShareLinks.url(for: track))
        }))
        if let share = context.share, ShareLinks.url(for: track) != nil {
            entries.append(.action(.init(title: String(localized: "分享"), symbol: "square.and.arrow.up") {
                share(track)
            }))
        }
        return entries
    }

    /// The actions that apply to several selected songs at once.
    private static func bulkEntries(for tracks: [Track], context: TrackMenuContext) -> [TrackMenuEntry] {
        var entries: [TrackMenuEntry] = [
            .action(.init(title: String(localized: "下一首播放"), symbol: "text.line.first.and.arrowtriangle.forward") {
                // Queued in reverse so the first selected plays first.
                for track in tracks.reversed() { PlayerService.shared.addToPlayNext(track) }
            }),
            .action(.init(title: String(localized: "下载"), symbol: "arrow.down.circle") {
                TrackActions.download(tracks.filter { DownloadManager.shared.jobsByTrackID[$0.id] == nil })
            }),
        ]
        if tracks.allSatisfy({ DownloadManager.shared.jobsByTrackID[$0.id]?.status == .complete }) {
            entries.append(.action(.init(title: String(localized: "导出…"), symbol: "square.and.arrow.up") {
                TrackActions.export(tracks)
            }))
        }
        entries += [
            .separator,
            .action(.init(title: String(localized: "收藏到歌单…"), symbol: "text.badge.plus") {
                context.presentAddToPlaylist(tracks)
            }),
        ]
        if let playlistID = context.removableFromPlaylistID {
            entries.append(.action(.init(title: String(localized: "从歌单中删除"), symbol: "trash", isDestructive: true) {
                TrackActions.remove(tracks, fromPlaylist: playlistID, onRemoved: context.onRemoved)
            }))
        }
        return entries
    }

    /// `TrackDownloadActions`: 下载 / 暂停 + 取消 / 继续 / 移除下载.
    static func downloadEntries(for track: Track) -> [TrackMenuEntry] {
        let downloads = DownloadManager.shared
        if let job = downloads.jobsByTrackID[track.id], job.status == .complete {
            return [
                .action(.init(title: String(localized: "导出…"), symbol: "square.and.arrow.up") {
                    TrackActions.export([track])
                }),
                .action(.init(title: String(localized: "移除下载"), symbol: "trash", isDestructive: true) {
                    Task { await DownloadManager.shared.deleteLocalAudio(trackID: track.id) }
                }),
            ]
        }
        if let job = downloads.jobsByTrackID[track.id],
           [.queued, .resolving, .downloading, .verifying, .waitingNetwork].contains(job.status) {
            var entries: [TrackMenuEntry] = []
            if job.status != .verifying {
                entries.append(.action(.init(title: String(localized: "暂停下载"), symbol: "pause") {
                    Task { await DownloadManager.shared.pause(job.id) }
                }))
            }
            entries.append(.action(.init(title: String(localized: "取消下载"), symbol: "xmark", isDestructive: true) {
                Task { await DownloadManager.shared.cancel(job.id) }
            }))
            return entries
        }
        if let job = downloads.jobsByTrackID[track.id], job.status.canResume {
            return [.action(.init(title: String(localized: "继续下载"), symbol: "play") {
                TrackActions.resume(job.id)
            })]
        }
        return [.action(.init(title: String(localized: "下载"), symbol: "arrow.down.circle") {
            TrackActions.download([track])
        })]
    }

    /// `TrackBlacklistMenu`: 减少推荐 › 这首歌 / 音乐人：….
    static func blacklistEntry(for track: Track) -> TrackMenuEntry? {
        guard AccountStore.shared.authenticatedAccountID != nil, track.id > 0, !track.isCloud else { return nil }
        var entries: [TrackMenuEntry] = [blacklistAction(.song(track.id), title: String(localized: "这首歌"))]
        for artist in track.artists.filter({ $0.id > 0 && !$0.name.isEmpty }) {
            entries.append(blacklistAction(.artist(artist.id), title: String(localized: "音乐人：\(artist.name)")))
        }
        return .submenu(title: String(localized: "减少推荐"), symbol: "hand.thumbsdown", entries: entries)
    }

    private static func blacklistAction(_ target: MusicBlacklistTarget, title: String) -> TrackMenuEntry {
        .action(.init(title: title, symbol: nil, isEnabled: !TrackActions.pendingBlacklist.contains(target)) {
            TrackActions.addToBlacklist(target)
        })
    }
}

// MARK: - Actions

@MainActor
enum TrackActions {
    private(set) static var replacingRecommendationIDs: Set<Int> = []
    fileprivate(set) static var pendingBlacklist: Set<MusicBlacklistTarget> = []

    static func isReplacingRecommendation(_ id: Int) -> Bool { replacingRecommendationIDs.contains(id) }

    /// Starts a row's song, or explains why it can't play.
    static func play(_ track: Track, needsNetwork: Bool, isPlayable: Bool, start: () -> Void) {
        if needsNetwork { ToastCenter.shared.show(String(localized: "此歌曲需要联网播放")) }
        else if isPlayable { start() }
    }

    static func download(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        guard AccountStore.shared.isLoggedIn else { AppRouter.shared.openLogin(); return }
        let downloads = DownloadManager.shared
        MeteredDownloadCenter.shared.request(bulk: tracks.count > 1, count: tracks.count,
                                             network: downloads.network) { metered in
            Task {
                for track in tracks {
                    await downloads.enqueue(track: track, quality: SettingsManager.shared.effectiveDownloadQuality.rawValue,
                                            allowsMetered: metered)
                }
            }
        }
    }

    /// Downloaded songs as files under readable names (#256): a save panel
    /// on the Mac, the share sheet (Save to Files, AirDrop…) on iOS.
    static func export(_ tracks: [Track]) {
        Task {
            let items = await DownloadExport.prepare(tracks)
            guard !items.isEmpty else {
                ToastCenter.shared.show(String(localized: "没有可导出的已下载歌曲"))
                return
            }
            DownloadExportPresenter.present(items)
        }
    }

    static func resume(_ jobID: UUID) {
        let downloads = DownloadManager.shared
        MeteredDownloadCenter.shared.request(bulk: false, count: 1, network: downloads.network) { metered in
            Task { await downloads.resume(jobID, allowsMetered: metered) }
        }
    }

    static func remove(_ tracks: [Track], fromPlaylist playlistID: Int,
                       onRemoved: (@MainActor ([Track]) -> Void)?) {
        Task {
            do {
                try await MusicAPI.playlistTracks(op: "del", playlistID: playlistID, trackIDs: tracks.map(\.id))
                onRemoved?(tracks)
                ToastCenter.shared.show(String(localized: "已从歌单中删除"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    static func dislikeRecommendation(_ track: Track, onReplaced: @escaping @MainActor (Track, Track) -> Void) {
        let trackID = track.id
        guard replacingRecommendationIDs.insert(trackID).inserted else { return }
        Task {
            defer { replacingRecommendationIDs.remove(trackID) }
            do {
                let replacement = try await MusicAPI.dislikeRecommendedSong(id: trackID)
                onReplaced(track, replacement)
                ToastCenter.shared.show(String(localized: "已减少推荐"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    static func addToBlacklist(_ target: MusicBlacklistTarget) {
        guard pendingBlacklist.insert(target).inserted else { return }
        Task { @MainActor in
            defer { pendingBlacklist.remove(target) }
            do {
                try await MusicAPI.addToMusicBlacklist(target)
                ToastCenter.shared.show(String(localized: "已加入音乐黑名单"))
            } catch is CancellationError {
                return
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}

// MARK: - Share links (#160)

@MainActor
enum ShareLinks {
    static func url(for track: Track) -> URL? { MusicLink(track: track).webURL }
    static func url(_ link: MusicLink) -> URL? { link.webURL }

    /// Copies the link and confirms with a toast.
    static func copy(_ url: URL?) {
        guard let url else { return }
        Platform.copyToPasteboard(string: url.absoluteString)
        ToastCenter.shared.show(String(localized: "链接已复制"))
    }
}

// MARK: - Playing indicator

/// The four bars beside the row that's playing.
///
/// Scaling plain `CALayer`s on a timer is a compositing change: no `draw`, no
/// layout invalidation, nothing above it ever learns a frame happened (the
/// SwiftUI `TimelineView` version cost ~30% of a core).
final class SpectrumBarsView: PlatformView {
    static let minHeight: CGFloat = 3
    static let maxHeight: CGFloat = 14
    static let barWidth: CGFloat = 2.5
    static let spacing: CGFloat = 2
    static let width =
        CGFloat(AudioSpectrum.bandCount) * barWidth
        + CGFloat(AudioSpectrum.bandCount - 1) * spacing

    private var bars: [CALayer] = []
    private var timer: Timer?
    private var startedAt = CACurrentMediaTime()

    var animating = false {
        didSet {
            guard animating != oldValue else { return }
            animating ? start() : stop()
        }
    }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.width, height: Self.maxHeight))
        #if os(macOS)
        wantsLayer = true
        #else
        isUserInteractionEnabled = false
        #endif
        buildBars()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { timer?.invalidate() }

    /// `NSView.layer` is optional; `UIView.layer` is not.
    private var hostLayer: CALayer? { layer }

    private func buildBars() {
        guard let host = hostLayer else { return }
        let color = NativeTheme.accent.cgColor
        for _ in 0..<AudioSpectrum.bandCount {
            let bar = CALayer()
            bar.backgroundColor = color
            bar.cornerRadius = 1
            // Centered anchor so a scale grows the bar symmetrically.
            bar.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: Self.maxHeight)
            host.addSublayer(bar)
            bars.append(bar)
        }
        apply(scaleForAll: Self.minHeight / Self.maxHeight)
    }

    #if os(macOS)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        positionBars()
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        positionBars()
    }
    #endif

    private func positionBars() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            bar.position = CGPoint(
                x: CGFloat(i) * (Self.barWidth + Self.spacing) + Self.barWidth / 2,
                y: bounds.midY)
        }
        CATransaction.commit()
    }

    private func start() {
        guard timer == nil else { return }
        startedAt = CACurrentMediaTime()
        // Common mode so the bars keep moving while a list is being scrolled.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        apply(scaleForAll: Self.minHeight / Self.maxHeight)
    }

    @MainActor
    private func tick() {
        let spectrum = AudioSpectrum.shared
        let live: Bool
        switch spectrum.tapState {
        case .tapped:
            // Samples may still be a few hundred milliseconds out while the
            // source buffers. Hold still through that rather than animating,
            // which reads as a glitch right as a song starts.
            live = spectrum.isLive
            guard live else {
                apply(scaleForAll: Self.minHeight / Self.maxHeight)
                return
            }
        case .untappable:
            live = false
        case .idle, .preparing:
            // Not yet known whether this source can be tapped.
            apply(scaleForAll: Self.minHeight / Self.maxHeight)
            return
        }

        let elapsed = CACurrentMediaTime() - startedAt
        let span = Self.maxHeight - Self.minHeight

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            // Real band levels when the tap is feeding us; otherwise the old
            // decorative sine, so untappable sources still look alive.
            let level = live
                ? CGFloat(spectrum.level(at: i))
                : CGFloat(abs(sin(elapsed * 2.4 + Double(i) * 0.9)))
            let height = Self.minHeight + span * level
            bar.transform = CATransform3DMakeScale(1, height / Self.maxHeight, 1)
        }
        CATransaction.commit()
    }

    private func apply(scaleForAll scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in bars {
            bar.transform = CATransform3DMakeScale(1, scale, 1)
        }
        CATransaction.commit()
    }
}

// MARK: - Playlist add errors

enum PlaylistAddError {
    /// NetEase (and mirrored clients) report an already-present track with a
    /// business code or a Chinese/English "already exists" message.
    static func isAlreadyInPlaylist(_ error: Error) -> Bool {
        if case MusicAPIError.business(_, let message) = error,
           let message, looksLikeDuplicate(message) {
            return true
        }
        return looksLikeDuplicate(error.localizedDescription)
    }

    private static func looksLikeDuplicate(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return text.contains("重复")
            || text.contains("已存在")
            || text.contains("已在歌单")
            || lowered.contains("already")
            || lowered.contains("duplicate")
    }
}
