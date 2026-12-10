#if os(iOS)
import SwiftUI // TRANSITIONAL: the add-to-playlist and comments sheets are still SwiftUI.
import UIKit

/// The now-playing 更多 menu (`CompactTrackHeader` / `MinimalTrackInfoRow`):
/// download actions, 减少推荐, 查看评论, (AirPlay), 下一首播放, 加入歌单…,
/// 睡眠定时 and 复制链接. Rebuilt every time it opens, so download and
/// sleep-timer state are current.
@MainActor
enum NowPlayingTrackMenu {
    /// A 44pt ellipsis button that opens the menu for the playing track.
    static func button(pointSize: CGFloat, onAirPlay: (() -> Void)? = nil) -> UIButton {
        let button = NowPlayingMenuButton(type: .system)
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        config.image = UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .medium))
        config.baseForegroundColor = UIColor.white.withAlphaComponent(0.88)
        button.configuration = config
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = String(localized: "更多操作")
        button.accessibilityIdentifier = "immersiveMoreMenu"
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak button] completion in
            guard let track = PlayerService.shared.currentTrack else { completion([]); return }
            completion(elements(for: track, from: button, onAirPlay: onAirPlay))
        }])
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 44),
        ])
        return button
    }

    static func elements(for track: Track, from anchor: UIView?, onAirPlay: (() -> Void)?) -> [UIMenuElement] {
        let player = PlayerService.shared
        var first: [UIMenuElement] = downloadActions(for: track)
        if let blacklist = blacklistMenu(for: track) { first.append(blacklist) }
        if SongCommentsMenuButton.isAvailable(for: track) {
            first.append(UIAction(title: String(localized: "查看评论"), image: UIImage(systemName: "text.bubble")) { [weak anchor] _ in
                presentComments(for: track, from: anchor)
            })
        }

        var second: [UIMenuElement] = []
        if let onAirPlay {
            second.append(UIAction(title: "AirPlay", image: UIImage(systemName: "airplayaudio")) { _ in onAirPlay() })
        }
        second.append(UIAction(title: String(localized: "下一首播放"),
                               image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")) { _ in
            player.addToPlayNext(track)
        })
        second.append(UIAction(title: String(localized: "加入歌单…"), image: UIImage(systemName: "music.note.list")) { [weak anchor] _ in
            presentAddToPlaylist(track, from: anchor)
        })

        let copy = UIAction(title: String(localized: "复制链接"), image: UIImage(systemName: "link")) { _ in
            Platform.copyToPasteboard(string: Upstream.songPageURL(id: track.id)?.absoluteString ?? "")
            ToastCenter.shared.show(String(localized: "链接已复制"))
        }
        return [
            UIMenu(options: .displayInline, children: first),
            UIMenu(options: .displayInline, children: second),
            UIMenu(options: .displayInline, children: [sleepTimerMenu()]),
            UIMenu(options: .displayInline, children: [copy]),
        ]
    }

    // MARK: Downloads (`TrackDownloadActions`)

    static func downloadActions(for track: Track) -> [UIMenuElement] {
        let downloads = DownloadManager.shared
        let job = downloads.jobsByTrackID[track.id]
        if let job, job.status == .complete {
            return [UIAction(title: String(localized: "移除下载"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                Task { await downloads.deleteLocalAudio(trackID: track.id) }
            }]
        }
        if let job, [.queued, .resolving, .downloading, .verifying, .waitingNetwork].contains(job.status) {
            var actions: [UIMenuElement] = []
            if job.status != .verifying {
                actions.append(UIAction(title: String(localized: "暂停下载"), image: UIImage(systemName: "pause")) { _ in
                    Task { await downloads.pause(job.id) }
                })
            }
            actions.append(UIAction(title: String(localized: "取消下载"), image: UIImage(systemName: "xmark"), attributes: .destructive) { _ in
                Task { await downloads.cancel(job.id) }
            })
            return actions
        }
        if let job, job.status.canResume {
            return [UIAction(title: String(localized: "继续下载"), image: UIImage(systemName: "play")) { _ in
                MeteredDownloadCenter.shared.request(bulk: false, count: 1, network: downloads.network) { metered in
                    Task { await downloads.resume(job.id, allowsMetered: metered) }
                }
            }]
        }
        return [UIAction(title: String(localized: "下载"), image: UIImage(systemName: "arrow.down.circle")) { _ in
            guard AccountStore.shared.isLoggedIn else { AppRouter.shared.openLogin(); return }
            MeteredDownloadCenter.shared.request(bulk: false, count: 1, network: downloads.network) { metered in
                Task {
                    await downloads.enqueue(track: track, quality: SettingsManager.shared.audioQuality.rawValue,
                                            allowsMetered: metered)
                }
            }
        }]
    }

    // MARK: 减少推荐 (`TrackBlacklistMenu`)

    static func blacklistMenu(for track: Track) -> UIMenu? {
        guard AccountStore.shared.authenticatedAccountID != nil, track.id > 0, !track.isCloud else { return nil }
        var items: [UIMenuElement] = [blacklistAction(.song(track.id), title: String(localized: "这首歌"))]
        for artist in track.artists where artist.id > 0 && !artist.name.isEmpty {
            items.append(blacklistAction(.artist(artist.id), title: String(localized: "音乐人：\(artist.name)")))
        }
        return UIMenu(title: String(localized: "减少推荐"), image: UIImage(systemName: "hand.thumbsdown"), children: items)
    }

    private static var pendingBlacklist: Set<MusicBlacklistTarget> = []

    private static func blacklistAction(_ target: MusicBlacklistTarget, title: String) -> UIAction {
        UIAction(title: title, attributes: pendingBlacklist.contains(target) ? .disabled : []) { _ in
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

    // MARK: 睡眠定时 (`SleepTimerMenu`)

    static func sleepTimerMenu() -> UIMenu {
        let player = PlayerService.shared
        let timer = player.sleepTimer
        let hasTrack = player.hasCurrentTrack
        var items: [UIMenuElement] = []
        let remaining: String = {
            guard case .countdown(let deadline) = timer.state else { return "" }
            return Formatters.duration(max(0, deadline.timeIntervalSinceNow))
        }()
        switch timer.state {
        case .inactive: break
        case .countdown:
            items.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String.localizedStringWithFormat(String(localized: "剩余 %@"), remaining),
                         image: UIImage(systemName: "timer"), attributes: .disabled) { _ in },
            ]))
        case .endOfCurrentTrack:
            items.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "将在当前歌曲结束时停止"),
                         image: UIImage(systemName: "timer"), attributes: .disabled) { _ in },
            ]))
        }
        var choices: [UIMenuElement] = [15, 30, 45, 60, 90].map { minutes in
            UIAction(title: String(localized: "\(minutes) 分钟"), attributes: hasTrack ? [] : .disabled) { _ in
                timer.schedule(afterMinutes: minutes)
            }
        }
        choices.append(UIAction(title: String(localized: "当前歌曲结束时停止"), image: UIImage(systemName: "music.note"),
                                attributes: hasTrack ? [] : .disabled) { _ in
            timer.scheduleAtEndOfCurrentTrack()
        })
        items.append(UIMenu(options: .displayInline, children: choices))
        if timer.state.isActive {
            items.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "取消睡眠定时"), attributes: .destructive) { _ in timer.cancel() },
            ]))
        }
        let title: String
        switch timer.state {
        case .inactive: title = String(localized: "睡眠定时")
        case .countdown: title = String.localizedStringWithFormat(String(localized: "睡眠定时（剩余 %@）"), remaining)
        case .endOfCurrentTrack: title = String(localized: "睡眠定时（本曲结束）")
        }
        let menu = UIMenu(title: title, image: UIImage(systemName: timer.state.isActive ? "timer.circle.fill" : "timer"),
                          children: items)
        return menu
    }

    // MARK: Sheets

    static func presentAddToPlaylist(_ track: Track, from anchor: UIView?) {
        present(BridgedSheetController(AddToPlaylistSheet(track: track)), from: anchor)
    }

    static func presentComments(for track: Track, from anchor: UIView?) {
        present(BridgedSheetController(SongCommentsView(track: track)), from: anchor)
    }

    /// Sheets raised from the (always dark) now-playing page are dark too,
    /// as the SwiftUI page's `preferredColorScheme(.dark)` made them.
    static func present(_ sheet: UIViewController, from anchor: UIView?) {
        guard let anchor, let presenter = anchor.presentationAnchor else { return }
        if anchor.isInNowPlaying { sheet.overrideUserInterfaceStyle = .dark }
        presenter.present(sheet, animated: true)
    }
}

/// A menu button with the app's press feedback.
final class NowPlayingMenuButton: UIButton {
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            NowPlayingPress.animate(self, pressed: isHighlighted)
        }
    }
}
#endif
