#if os(iOS)
import UIKit

/// Exports downloaded songs (#256) through the share sheet: 存储到“文件”,
/// AirDrop or another app. The copies go once the sheet closes.
@MainActor
enum DownloadExportPresenter {
    static func present(_ items: [DownloadExport.Item]) {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard let presenter = window?.rootViewController?.topmostPresented else {
            DownloadExport.cleanUp(items)
            return
        }
        let activity = UIActivityViewController(activityItems: items.map(\.url), applicationActivities: nil)
        activity.completionWithItemsHandler = { _, _, _, _ in DownloadExport.cleanUp(items) }
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(activity, animated: true)
    }
}
#endif
