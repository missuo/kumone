#if os(iOS)
// UIKit renderings of the platform-neutral track-list models:
//
// - `UIMenu(trackEntries:)`: a `[TrackMenuEntry]` as a context menu (inline
//   groups between separators, SF Symbols, destructive/disabled attributes).
// - `UIViewController.presentRemovalPrompt(_:)`: a destructive confirmation.
// - `UIViewController.presentShare(_:from:)`: the share sheet for a link (#160).
import UIKit

extension UIMenu {
    convenience init(trackEntries entries: [TrackMenuEntry], title: String = "") {
        self.init(title: title, children: UIMenu.elements(for: entries))
    }

    static func elements(for entries: [TrackMenuEntry]) -> [UIMenuElement] {
        // Separators become inline groups, as UIKit draws them.
        var groups: [[UIMenuElement]] = [[]]
        for entry in entries {
            switch entry {
            case .separator:
                if !(groups.last?.isEmpty ?? true) { groups.append([]) }
            case .action(let action):
                groups[groups.count - 1].append(UIAction(trackAction: action))
            case .submenu(let title, let symbol, let children):
                groups[groups.count - 1].append(UIMenu(title: title, image: symbol.flatMap { UIImage(systemName: $0) },
                                                       children: elements(for: children)))
            }
        }
        groups.removeAll { $0.isEmpty }
        if groups.count == 1 { return groups[0] }
        return groups.map { UIMenu(title: "", options: .displayInline, children: $0) }
    }
}

extension UIAction {
    convenience init(trackAction action: TrackMenuAction) {
        var attributes: UIMenuElement.Attributes = []
        if action.isDestructive { attributes.insert(.destructive) }
        if !action.isEnabled { attributes.insert(.disabled) }
        let handler = action.handler
        self.init(title: action.title, image: action.symbol.flatMap { UIImage(systemName: $0) },
                  attributes: attributes) { _ in handler() }
    }
}

extension UIViewController {
    func presentRemovalPrompt(_ prompt: DownloadRemovalPrompt) {
        let alert = UIAlertController(title: prompt.title, message: prompt.message, preferredStyle: .alert)
        let confirm = prompt.confirm
        alert.addAction(UIAlertAction(title: prompt.confirmTitle, style: .destructive) { _ in confirm() })
        alert.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel))
        topmostPresented.present(alert, animated: true)
    }

    /// The system share sheet for `url`, anchored to `source` on iPad (#160).
    func presentShare(_ url: URL?, from source: UIView?) {
        guard let url else { return }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            let anchor = source ?? view
            popover.sourceView = anchor
            popover.sourceRect = anchor?.bounds ?? .zero
        }
        topmostPresented.present(activity, animated: true)
    }
}

extension UIView {
    /// The controller whose view contains this one.
    var owningViewController: UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }
}
#endif
