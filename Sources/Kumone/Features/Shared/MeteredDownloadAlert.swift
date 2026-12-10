import SwiftUI

/// TRANSITIONAL: the alert for SwiftUI pages that still present it
/// themselves (Now Playing). The shells present `MeteredDownloadCenter`'s
/// prompt natively (`MainWindowAlerts`, `MeteredDownloadAlertController`).
struct MeteredDownloadAlert: ViewModifier {
    @ObservedObject var center = MeteredDownloadCenter.shared
    var enabled = true

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(get: { enabled && center.prompt != nil }, set: {
            if enabled && !$0 { center.prompt = nil }
        }), presenting: enabled ? center.prompt : nil) { prompt in
            Button("继续下载") { center.prompt = nil; prompt.run(true) }
            Button("等待 Wi-Fi") { center.prompt = nil; prompt.run(false) }
            Button("取消", role: .cancel) { center.prompt = nil }
        } message: { prompt in
            Text("下载 \(prompt.count) 首歌曲可能消耗较多流量")
        }
    }

    private var title: String {
        center.prompt?.constrained == true
            ? String(localized: "当前已开启低数据模式")
            : String(localized: "当前正在使用蜂窝网络或个人热点")
    }
}
