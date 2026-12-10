#if os(iOS)
// `UIBarButtonItem.shareButton(identifier:url:)` — the pages' share bar button
// (#160): the system share sheet for the page's link, anchored to the bar
// button on iPad.
import UIKit

extension UIBarButtonItem {
    @MainActor
    static func shareButton(identifier: String, url: @escaping @MainActor () -> URL?) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), primaryAction: nil)
        item.primaryAction = UIAction(image: UIImage(systemName: "square.and.arrow.up")) { [weak item] action in
            guard let item, let url = url(),
                  let presenter = (action.sender as? UIView)?.owningViewController
                    ?? UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?
                        .rootViewController else { return }
            let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            activity.popoverPresentationController?.barButtonItem = item
            presenter.topmostPresented.present(activity, animated: true)
        }
        item.accessibilityLabel = String(localized: "分享")
        item.accessibilityIdentifier = identifier
        return item
    }
}
#endif
