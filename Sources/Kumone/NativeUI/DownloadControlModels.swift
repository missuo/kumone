// Platform-neutral logic behind the native download buttons
// (`TrackDownloadControl` / `CollectionDownloadControl` in
// `NativeUI/Mac/DownloadControls+Mac.swift` and `NativeUI/iOS/DownloadControls+iOS.swift`).
//
// - `TrackDownloadModel`: one song's button (`TrackDownloadButton`): what it
//   shows, what a click does, its pause / resume / stop menu. Observes only
//   that song's `TrackDownloadState`.
// - `CollectionDownloadModel`: a playlist's or album's 下载全部 button
//   (`DownloadCollectionButton`), coalescing manager and progress updates.
//
// Views own a model, set `onChange`, and supply `confirm` to put up the
// removal alert their platform's way.
import Combine
import Foundation

/// A removal confirmation the view presents: title, message, destructive
/// button title, and what to run when confirmed.
struct DownloadRemovalPrompt {
    let title: String
    let message: String?
    let confirmTitle: String
    let confirm: @MainActor () -> Void
}

/// The icon a download button draws.
enum DownloadIconState: Equatable {
    case idle
    /// A transfer: `progress` nil spins, otherwise fills the ring.
    case active(progress: Double?)
    case complete
}

@MainActor
final class TrackDownloadModel {
    let track: Track
    let state: TrackDownloadState
    var onChange: (() -> Void)?
    var onProgress: ((Double?) -> Void)?
    var confirm: ((DownloadRemovalPrompt) -> Void)?
    private(set) var isSubmitting = false { didSet { onChange?() } }
    private(set) var isRemoving = false { didSet { onChange?() } }
    private var bag = CancellableBag()
    private var removalScope: String?

    init(track: Track) {
        self.track = track
        state = DownloadManager.shared.trackState(for: track.id)
        state.$value.dropFirst().sinkOnMain { [weak self] _ in
            DispatchQueue.main.async { self?.onChange?() }
        }.store(in: &bag)
        state.progress.$fraction.dropFirst().sinkOnMain { [weak self] fraction in
            self?.onProgress?(fraction)
        }.store(in: &bag)
    }

    private var downloads: DownloadManager { .shared }
    var status: DownloadStatus? { state.status }
    var isDownloaded: Bool { state.isDownloaded }
    var canResume: Bool { status.map { $0.canResume && $0 != .waitingNetwork } ?? false }
    var isActive: Bool { status?.isInProgress == true }
    var isBusy: Bool { isSubmitting || isRemoving }

    /// Shown while hovered (macOS), or whenever there is something to show.
    func showsControl(hovering: Bool) -> Bool {
        hovering || status != nil || isSubmitting || isDownloaded
    }

    /// Saved and idle: drawn in the secondary colour, not the accent.
    var isQuietlyComplete: Bool { isDownloaded && status == nil && !isSubmitting }

    var icon: DownloadIconState {
        if isActive || isSubmitting { return .active(progress: isActive ? state.progress.fraction : nil) }
        if isDownloaded && status == nil { return .complete }
        return .idle
    }

    var title: String {
        if isActive || isSubmitting { return String(localized: "停止下载") }
        if canResume { return String(localized: "继续下载") }
        if isDownloaded { return String(localized: "移除下载") }
        return String(localized: "下载")
    }

    func activate() {
        guard !isSubmitting, !isRemoving else { return }
        if !isActive, !canResume, isDownloaded {
            removalScope = downloads.accountScope
            confirm?(DownloadRemovalPrompt(title: String(localized: "要移除此下载吗？"), message: nil,
                                           confirmTitle: String(localized: "移除下载")) { [weak self] in
                self?.removeDownload()
            })
            return
        }
        guard AccountStore.shared.isLoggedIn else { AppRouter.shared.openLogin(); return }
        let jobID = state.jobID
        if isActive, let jobID { submit { await DownloadManager.shared.cancel(jobID) }; return }
        let track = track
        MeteredDownloadCenter.shared.request(bulk: false, count: 1, network: downloads.network) { [weak self] metered in
            self?.submit {
                if let jobID { await DownloadManager.shared.resume(jobID, allowsMetered: metered) }
                else {
                    await DownloadManager.shared.enqueue(track: track, quality: SettingsManager.shared.effectiveDownloadQuality.rawValue,
                                                         allowsMetered: metered)
                }
            }
        }
    }

    /// The button's own menu: pause / resume / stop a pending job.
    func menuEntries() -> [TrackMenuEntry] {
        guard let jobID = state.jobID, let status else { return [] }
        var entries: [TrackMenuEntry] = []
        if [.queued, .resolving, .downloading, .waitingNetwork].contains(status) {
            entries.append(.action(.init(title: String(localized: "暂停下载"), symbol: "pause") {
                Task { await DownloadManager.shared.pause(jobID) }
            }))
        } else if canResume {
            entries.append(.action(.init(title: String(localized: "继续下载"), symbol: "play") {
                TrackActions.resume(jobID)
            }))
        }
        entries.append(.action(.init(title: String(localized: "停止下载"), symbol: "stop") {
            Task { await DownloadManager.shared.cancel(jobID) }
        }))
        return entries
    }

    private func submit(_ operation: @escaping () async -> Void) {
        isSubmitting = true
        Task { [weak self, scope = downloads.accountScope] in
            defer { self?.isSubmitting = false }
            guard DownloadManager.shared.accountScope == scope else { return }
            await operation()
        }
    }

    private func removeDownload() {
        let scope = removalScope
        guard downloads.accountScope == scope, !isRemoving else { return }
        isRemoving = true
        let id = track.id
        Task { [weak self] in
            defer { self?.isRemoving = false }
            guard DownloadManager.shared.accountScope == scope else { return }
            let succeeded = await DownloadManager.shared.deleteLocalAudio(trackIDs: [id])
            guard DownloadManager.shared.accountScope == scope else { return }
            if !succeeded { ToastCenter.shared.show(String(localized: "部分下载未能移除，请重试")) }
        }
    }
}

@MainActor
final class CollectionDownloadModel {
    var tracks: [Track] = [] { didSet { trackIDs = Set(tracks.map(\.id)); onChange?() } }
    let owner: String
    var name: String
    /// False until the whole list has loaded (`PlaylistContent.canDownloadAll`).
    var enabled = true { didSet { if enabled != oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    var confirm: ((DownloadRemovalPrompt) -> Void)?
    private(set) var isSubmitting = false { didSet { onChange?() } }
    private(set) var isRemoving = false { didSet { onChange?() } }
    private var trackIDs: Set<Int> = []
    private var bag = CancellableBag()
    private var lastScope: String?

    init(owner: String, name: String) {
        self.owner = owner
        self.name = name
        lastScope = DownloadManager.shared.accountScope
        coalescedChanges(of: DownloadManager.shared, DownloadManager.shared.progress) { [weak self] in
            guard let self else { return }
            if DownloadManager.shared.accountScope != self.lastScope { self.lastScope = DownloadManager.shared.accountScope }
            self.onChange?()
        }.store(in: &bag)
    }

    private var downloads: DownloadManager { .shared }
    private var isAlbum: Bool { owner.hasPrefix("album:") }
    var collectionJobs: [DownloadJob] { downloads.jobs.filter { $0.owners.contains(owner) } }
    var downloadedIDs: Set<Int> { downloads.downloadedTrackIDs.intersection(trackIDs) }
    var isComplete: Bool { !trackIDs.isEmpty && trackIDs.count == downloadedIDs.count }
    var isActive: Bool { collectionJobs.contains { $0.status.isInProgress } }
    var canResume: Bool { collectionJobs.contains { $0.status.canResume && $0.status != .waitingNetwork } }

    var fraction: Double? {
        guard !trackIDs.isEmpty else { return nil }
        let jobs = Dictionary(collectionJobs.map { ($0.track.id, $0) }, uniquingKeysWith: { first, _ in first })
        let saved = downloadedIDs
        let progress = downloads.progress
        let total = trackIDs.reduce(0.0) { sum, id in
            sum + (jobs[id].flatMap { progress.fraction(for: $0) } ?? (saved.contains(id) ? 1 : 0))
        }
        return total > 0 ? total / Double(trackIDs.count) : nil
    }

    private var removalTitle: String {
        isAlbum ? String(localized: "要移除此专辑的所有下载吗？") : String(localized: "要移除此歌单的所有下载吗？")
    }

    private var removalAction: String {
        isAlbum ? String(localized: "移除专辑下载") : String(localized: "移除歌单下载")
    }

    var title: String {
        if isActive || isSubmitting { return String(localized: "停止下载") }
        if canResume { return String(localized: "继续下载") }
        if isComplete { return removalAction }
        return String(localized: "下载全部")
    }

    var icon: DownloadIconState {
        let active = isActive || isSubmitting
        if isComplete && !canResume && !isActive { return .complete }
        if active { return .active(progress: fraction) }
        return .idle
    }

    var isDisabled: Bool {
        isSubmitting || isRemoving || (!isActive && !canResume && (!enabled || tracks.isEmpty))
    }

    func activate() {
        guard !isSubmitting, !isRemoving else { return }
        if !isActive && !canResume && isComplete { requestRemoval(); return }
        guard AccountStore.shared.isLoggedIn else { AppRouter.shared.openLogin(); return }
        let owner = owner
        if isActive {
            isSubmitting = true
            Task { [weak self, scope = downloads.accountScope] in
                defer { self?.isSubmitting = false }
                guard DownloadManager.shared.accountScope == scope else { return }
                await DownloadManager.shared.cancelCollection(owner)
            }
            return
        }
        let tracks = tracks, name = name
        MeteredDownloadCenter.shared.request(bulk: true, count: tracks.count, network: downloads.network) { [weak self] metered in
            self?.isSubmitting = true
            Task { [weak self, scope = DownloadManager.shared.accountScope] in
                defer { self?.isSubmitting = false }
                let downloads = DownloadManager.shared
                guard downloads.accountScope == scope else { return }
                await downloads.resumeCollection(owner, allowsMetered: metered)
                guard downloads.accountScope == scope else { return }
                await downloads.enqueue(tracks: tracks, owner: owner, name: name,
                                        quality: SettingsManager.shared.effectiveDownloadQuality.rawValue, allowsMetered: metered)
            }
        }
    }

    func menuEntries() -> [TrackMenuEntry] {
        let owner = owner
        var entries: [TrackMenuEntry] = []
        if collectionJobs.contains(where: { [.queued, .resolving, .downloading, .waitingNetwork].contains($0.status) }) {
            entries.append(.action(.init(title: String(localized: "暂停下载"), symbol: "pause") {
                Task { [scope = DownloadManager.shared.accountScope] in
                    guard DownloadManager.shared.accountScope == scope else { return }
                    await DownloadManager.shared.pauseCollection(owner)
                }
            }))
        }
        if canResume {
            entries.append(.action(.init(title: String(localized: "继续下载"), symbol: "play") { [weak self] in
                let count = self?.collectionJobs.filter { $0.status.canResume }.count ?? 0
                MeteredDownloadCenter.shared.request(bulk: true, count: count, network: DownloadManager.shared.network) { metered in
                    Task { [scope = DownloadManager.shared.accountScope] in
                        guard DownloadManager.shared.accountScope == scope else { return }
                        await DownloadManager.shared.resumeCollection(owner, allowsMetered: metered)
                    }
                }
            }))
        }
        if isActive || canResume {
            entries.append(.action(.init(title: String(localized: "停止下载"), symbol: "stop") {
                Task { [scope = DownloadManager.shared.accountScope] in
                    guard DownloadManager.shared.accountScope == scope else { return }
                    await DownloadManager.shared.cancelCollection(owner)
                }
            }))
        }
        if !downloadedIDs.isEmpty {
            entries.append(.action(.init(title: removalAction, symbol: "trash", isDestructive: true) { [weak self] in
                self?.requestRemoval()
            }))
        }
        entries.append(.action(.init(title: String(localized: "下载任务"), symbol: "arrow.down.circle") {
            AppRouter.shared.open(.downloadTasks)
        }))
        return entries
    }

    private func requestRemoval() {
        let ids = downloadedIDs
        guard !ids.isEmpty else { return }
        let scope = downloads.accountScope
        confirm?(DownloadRemovalPrompt(title: removalTitle, message: String(localized: "其他歌单中的相同歌曲也会移除下载。"),
                                       confirmTitle: String(localized: "移除下载")) { [weak self] in
            self?.removeDownloads(ids, scope: scope)
        })
    }

    private func removeDownloads(_ ids: Set<Int>, scope: String?) {
        guard !ids.isEmpty, downloads.accountScope == scope, !isRemoving else { return }
        isRemoving = true
        Task { [weak self] in
            defer { self?.isRemoving = false }
            guard DownloadManager.shared.accountScope == scope else { return }
            let succeeded = await DownloadManager.shared.deleteLocalAudio(trackIDs: ids)
            guard DownloadManager.shared.accountScope == scope else { return }
            if !succeeded { ToastCenter.shared.show(String(localized: "部分下载未能移除，请重试")) }
        }
    }
}
