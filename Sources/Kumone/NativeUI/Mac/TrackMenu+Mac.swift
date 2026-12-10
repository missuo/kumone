#if os(macOS)
// AppKit renderings of the platform-neutral track-list models:
//
// - `NSMenu(trackEntries:)` / `NSMenu.setTrackEntries(_:)`: a
//   `[TrackMenuEntry]` as menu items (closure-backed, symbols off as in the
//   SwiftUI context menus, submenus, separators collapsed at the ends).
// - `NSView.presentRemovalPrompt(_:)`: a `DownloadRemovalPrompt` (or any
//   destructive confirmation) as a sheet on the view's window.
// - `NSView.presentShare(_:title:)`: the share picker for a link (#160),
//   with 复制链接 added to the system services.
import AppKit

extension NSMenu {
    convenience init(trackEntries entries: [TrackMenuEntry]) {
        self.init()
        autoenablesItems = false
        setTrackEntries(entries)
    }

    func setTrackEntries(_ entries: [TrackMenuEntry]) {
        removeAllItems()
        autoenablesItems = false
        for entry in entries {
            switch entry {
            case .separator:
                if let last = items.last, !last.isSeparatorItem { addItem(.separator()) }
            case .action(let action):
                let item = TrackMenuItem(action: action)
                addItem(item)
            case .submenu(let title, _, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = NSMenu(trackEntries: children)
                addItem(item)
            }
        }
        while let last = items.last, last.isSeparatorItem { removeItem(last) }
    }
}

/// A menu item running a `TrackMenuAction`.
private final class TrackMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(action: TrackMenuAction) {
        handler = action.handler
        super.init(title: action.title, action: #selector(run), keyEquivalent: "")
        target = self
        isEnabled = action.isEnabled
        if action.isDestructive, #available(macOS 26.0, *) {
            // Matches SwiftUI's `role: .destructive` styling on Tahoe.
            attributedTitle = NSAttributedString(string: action.title,
                                                 attributes: [.foregroundColor: NSColor.systemRed])
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { MainActor.assumeIsolated { handler() } }
}

extension NSView {
    /// Puts up a destructive confirmation as a sheet (or app-modal without a window).
    func presentRemovalPrompt(_ prompt: DownloadRemovalPrompt) {
        let alert = NSAlert()
        alert.messageText = prompt.title
        if let message = prompt.message { alert.informativeText = message }
        let confirm = alert.addButton(withTitle: prompt.confirmTitle)
        if #available(macOS 11.0, *) { confirm.hasDestructiveAction = true }
        alert.addButton(withTitle: String(localized: "取消"))
        let run = prompt.confirm
        if let window {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn { MainActor.assumeIsolated { run() } }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            run()
        }
    }

    /// The system share picker for `url`, anchored to this view (#160).
    func presentShare(_ url: URL?) {
        guard let url else { return }
        let picker = NSSharingServicePicker(items: [url])
        let delegate = SharePickerDelegate(url: url)
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &SharePickerDelegate.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        picker.show(relativeTo: bounds, of: self, preferredEdge: .minY)
    }
}

/// Adds 复制链接 in front of the system's services.
private final class SharePickerDelegate: NSObject, NSSharingServicePickerDelegate {
    nonisolated(unsafe) static var key: UInt8 = 0
    let url: URL

    init(url: URL) { self.url = url }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker,
                              sharingServicesForItems items: [Any],
                              proposedSharingServices proposedServices: [NSSharingService]) -> [NSSharingService] {
        let url = url
        let copy = NSSharingService(title: String(localized: "复制链接"),
                                    image: NSImage(systemSymbolName: "link", accessibilityDescription: nil) ?? NSImage(),
                                    alternateImage: nil) {
            MainActor.assumeIsolated { ShareLinks.copy(url) }
        }
        return [copy] + proposedServices
    }
}
#endif
