#if os(iOS) && DEBUG
import UIKit

/// DEBUG: `KUMONE_DEBUG_OPEN=playlist:3778678` (or `album:`, `radar:`, `radio:`, `daily`,
/// `recents`, `cloud`, `downloaded`, `tasks`) pushes that page once the
/// shell is up; `KUMONE_DEBUG_SEARCH=<text>` then reveals the page's in-list
/// search with that text. For simulator screenshots without taps.
@MainActor
enum IOSDebugLaunch {
    private static var done = false

    static func openIfRequested() {
        guard !done, let spec = ProcessInfo.processInfo.environment["KUMONE_DEBUG_OPEN"] else { return }
        done = true
        let parts = spec.split(separator: ":").map(String.init)
        let id = parts.count > 1 ? Int(parts[1]) : nil
        let destination: Destination?
        switch parts.first {
        case "playlist": destination = id.map(Destination.playlist)
        case "radar": destination = id.map(Destination.radarPlaylist)
        case "album": destination = id.map(Destination.album)
        case "radio": destination = id.map(Destination.radio)
        case "daily": destination = .daily
        case "recents": destination = .recents
        case "cloud": destination = .cloud
        case "downloaded": destination = .downloaded
        case "tasks": destination = .downloadTasks
        default: destination = nil
        }
        guard let destination else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            AppRouter.shared.open(destination)
            guard let text = ProcessInfo.processInfo.environment["KUMONE_DEBUG_SEARCH"] else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                NotificationCenter.default.post(name: .kumoneDebugSearch, object: text)
            }
        }
    }
}

extension Notification.Name {
    static let kumoneDebugSearch = Notification.Name("Kumone.debugSearch")
}
#endif
