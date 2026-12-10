import SwiftUI

/// The SwiftUI song-menu download items (Now Playing still uses them; native
/// menus use `TrackMenuBuilder.downloadEntries`).
struct TrackDownloadActions: View {
    let track: Track
    var showsIcons = false
    @ObservedObject private var downloads = DownloadManager.shared
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.openLogin) private var openLogin

    private var job: DownloadJob? { downloads.jobsByTrackID[track.id] }

    var body: some View {
        if let job, job.status == .complete {
            Button(role: .destructive) { Task { await downloads.deleteLocalAudio(trackID: track.id) } } label: {
                actionLabel("移除下载", systemImage: "trash")
            }
        } else if let job, [.queued, .resolving, .downloading, .verifying, .waitingNetwork].contains(job.status) {
            if job.status != .verifying {
                Button { Task { await downloads.pause(job.id) } } label: { actionLabel("暂停下载", systemImage: "pause") }
            }
            Button(role: .destructive) { Task { await downloads.cancel(job.id) } } label: {
                actionLabel("取消下载", systemImage: "xmark")
            }
        } else if let job, job.status.canResume {
            Button { resume(job) } label: { actionLabel("继续下载", systemImage: "play") }
        } else {
            Button { enqueue() } label: { actionLabel("下载", systemImage: "arrow.down.circle") }
        }
    }

    @ViewBuilder
    private func actionLabel(_ title: LocalizedStringKey, systemImage: String) -> some View {
        if showsIcons { Label(title, systemImage: systemImage) }
        else { Text(title) }
    }

    private func resume(_ job: DownloadJob) {
        MeteredDownloadCenter.shared.request(bulk: false, count: 1, network: downloads.network) { metered in
            Task { await downloads.resume(job.id, allowsMetered: metered) }
        }
    }

    private func enqueue() {
        guard account.isLoggedIn else { openLogin(); return }
        MeteredDownloadCenter.shared.request(bulk: false, count: 1, network: downloads.network) { metered in
            Task { await downloads.enqueue(track: track, quality: settings.audioQuality.rawValue, allowsMetered: metered) }
        }
    }
}
