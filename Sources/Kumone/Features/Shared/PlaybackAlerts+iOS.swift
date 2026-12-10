#if os(iOS)
import UIKit

/// `OfflinePlaybackAlert` as a `UIAlertController`.
@MainActor
enum OfflinePlaybackAlertController {
    static func make(issue: OfflinePlaybackIssue, onDownloads: @escaping () -> Void) -> UIAlertController {
        let player = PlayerService.shared
        let title = issue.kind == .emptyQueue
            ? String(localized: "暂无离线歌曲")
            : String(localized: "歌曲暂不可离线播放")
        let message: String
        if let name = issue.trackName {
            message = String(localized: "《\(name)》尚未下载。连接网络后可重试，或播放队列里已下载的歌曲。")
        } else {
            message = String(localized: "当前队列没有可离线播放的歌曲。连接网络后可继续，或前往已下载查看其他歌曲。")
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        if issue.kind == .missingTrack {
            alert.addAction(UIAlertAction(title: String(localized: "播放下一首离线歌曲"), style: .default) { _ in
                player.offlineIssue = nil
                player.playNextAvailableOffline()
            })
        }
        alert.addAction(UIAlertAction(title: String(localized: "查看已下载"), style: .default) { _ in
            player.offlineIssue = nil
            onDownloads()
        })
        alert.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel) { _ in
            player.offlineIssue = nil
        })
        return alert
    }
}

/// `MeteredDownloadAlert` as a `UIAlertController`.
@MainActor
enum MeteredDownloadAlertController {
    static func make(prompt: MeteredDownloadPrompt) -> UIAlertController {
        let center = MeteredDownloadCenter.shared
        let title = prompt.constrained
            ? String(localized: "当前已开启低数据模式")
            : String(localized: "当前正在使用蜂窝网络或个人热点")
        let alert = UIAlertController(title: title,
                                      message: String(localized: "下载 \(prompt.count) 首歌曲可能消耗较多流量"),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "继续下载"), style: .default) { _ in
            center.prompt = nil
            prompt.run(true)
        })
        alert.addAction(UIAlertAction(title: String(localized: "等待 Wi-Fi"), style: .default) { _ in
            center.prompt = nil
            prompt.run(false)
        })
        alert.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel) { _ in
            center.prompt = nil
        })
        return alert
    }
}
#endif
