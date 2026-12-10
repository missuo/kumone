#if os(macOS)
import AppKit
import Combine
import SwiftUI // TRANSITIONAL: the popover content and Settings are still SwiftUI.

/// The menu bar player: an `NSStatusItem` drawn with `MenuBarIcon` whose
/// tooltip names the current song, shown while the `menuBarPlayer` setting is
/// on. Clicking it opens a popover with `MenuBarPlayer`. Removing the item
/// from the menu bar (⌘-drag) turns the setting off, as `MenuBarExtra` did.
@MainActor
final class MenuBarPlayerController: NSObject {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var visibilityObservation: NSKeyValueObservation?
    private var bag = CancellableBag()

    private var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: SettingsManager.Keys.menuBarPlayer)
    }

    func start() {
        popover.behavior = .transient
        popover.animates = true
        apply()
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sinkOnMain { [weak self] _ in self?.apply() }
            .store(in: &bag)
        PlayerService.shared.$currentTrack
            .sinkOnMain { [weak self] track in
                self?.statusItem?.button?.toolTip = track.map { "\($0.name) — \($0.artistNames)" } ?? "Kumone"
            }
            .store(in: &bag)
    }

    private func apply() {
        if isEnabled, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.behavior = .removalAllowed
            if let button = item.button {
                button.image = MenuBarIcon.image
                button.setAccessibilityLabel("Kumone")
                button.toolTip = PlayerService.shared.currentTrack.map { "\($0.name) — \($0.artistNames)" } ?? "Kumone"
                button.target = self
                button.action = #selector(togglePopover(_:))
            }
            visibilityObservation = item.observe(\.isVisible, options: [.new]) { item, _ in
                let visible = item.isVisible
                MainActor.assumeIsolated {
                    if !visible, UserDefaults.standard.bool(forKey: SettingsManager.Keys.menuBarPlayer) {
                        UserDefaults.standard.set(false, forKey: SettingsManager.Keys.menuBarPlayer)
                    }
                }
            }
            statusItem = item
        } else if !isEnabled, let item = statusItem {
            popover.performClose(nil)
            visibilityObservation = nil
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    #if DEBUG
    func debugToggle() {
        if let button = statusItem?.button { togglePopover(button) }
    }
    #endif

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        popover.contentViewController = SwiftUIBridge.sizedController(
            MenuBarPlayer(dismiss: { [weak self] in self?.popover.performClose(nil) }))
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}

/// The Settings window (⌘,), hosting `SettingsView`. The view manages the
/// window's toolbar and title itself (back button, sub-page titles), so the
/// host bridges both. "查看已下载" there shows 已下载 in the main window.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    init() {
        let view = SettingsView()
            .environment(\.openDestination, { destination in
                guard destination == .downloaded else { return }
                NotificationCenter.default.post(name: .showDownloadedMusic, object: nil)
                AppDelegate.shared?.reopenMainWindow()
            })
        let host = NSHostingController(rootView: SwiftUIBridge.environment(view))
        host.sizingOptions = [.preferredContentSize]
        host.sceneBridgingOptions = [.all]
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = String(localized: "设置")
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.setContentSize(NSSize(width: 520, height: 620))
        window.center()
        window.setFrameAutosaveName("KumoneSettingsWindow")
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

#if DEBUG
/// Development-only automation for checking the native shell without
/// clicking: set `KUMONE_DEBUG_HOOKS=1`, then post the distributed
/// notification `app.kumone.debug` with a command string as its object —
/// `snapshot:<path.png>`, `sidebar`, `nowplaying:on|off`, `panel:lyrics|queue|none`,
/// `appearance:light|dark|auto`, `select:<home|explore|fm|liked|daily|recents|collections|cloud|downloaded>`,
/// `push:playlist:<id>` / `push:album:<id>` / `push:artist:<id>` / `push:search:<q>`,
/// `back`, `settings`, `login`, `toast:<text>`.
@MainActor
enum MacShellDebugHooks {
    private static var observer: NSObjectProtocol?

    static func install() {
        guard ProcessInfo.processInfo.environment["KUMONE_DEBUG_HOOKS"] == "1", observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init("app.kumone.debug"), object: nil, queue: .main) { note in
            guard let command = note.object as? String else { return }
            MainActor.assumeIsolated { run(command) }
        }
    }

    private static func run(_ command: String) {
        let parts = command.split(separator: ":", maxSplits: 2).map(String.init)
        let shell = AppDelegate.shared?.mainWindowController?.shell
        let player = PlayerService.shared
        switch parts.first {
        case "snapshot":
            guard parts.count > 1 else { return }
            snapshot(to: parts[1...].joined(separator: ":"))
        case "sidebar": shell?.toggleSidebar()
        case "nowplaying": player.showNowPlaying = parts.last == "on"
        case "panel":
            switch parts.last {
            case "lyrics": player.activePanel = .lyrics
            case "queue": player.activePanel = .queue
            default: player.activePanel = nil
            }
        case "appearance":
            SettingsManager.shared.appearance = AppAppearance(rawValue: parts.last ?? "auto") ?? .auto
        case "select":
            let items: [String: SidebarItem] = [
                "home": .home, "explore": .explore, "fm": .fm, "liked": .likedSongs, "daily": .daily,
                "recents": .recents, "collections": .collections, "cloud": .cloud, "downloaded": .downloaded,
            ]
            if let item = items[parts.last ?? ""] { shell?.debugSelect(item) }
        case "push":
            guard parts.count == 3 else { return }
            let value = parts[2]
            switch parts[1] {
            case "playlist": Int(value).map { AppRouter.shared.open(.playlist($0)) }
            case "album": Int(value).map { AppRouter.shared.open(.album($0)) }
            case "artist": Int(value).map { AppRouter.shared.open(.artist($0)) }
            case "search": AppRouter.shared.open(.search(value))
            default: break
            }
        case "snapshot-front":
            guard parts.count > 1, let window = NSApp.orderedWindows.first(where: { $0.isVisible }) else { return }
            snapshot(window, to: parts[1...].joined(separator: ":"))
        case "hittest":
            // hittest:<x>:<y> — window points from the top-left corner.
            guard let window = AppDelegate.shared?.mainWindow, let frameView = window.contentView?.superview,
                  parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]) else { return }
            let point = NSPoint(x: x, y: frameView.bounds.height - y)
            var chain: [String] = []
            var view = frameView.hitTest(point)
            while let current = view, chain.count < 6 {
                chain.append("\(type(of: current))[\(current.accessibilityIdentifier())|\(current.accessibilityLabel() ?? "")]")
                view = current.superview
            }
            print("HITTEST \(x),\(y): " + chain.joined(separator: " < "))
            fflush(stdout)
        case "windows":
            for window in NSApp.orderedWindows + NSApp.windows.filter({ !$0.isVisible }) {
                print("WINDOW \(type(of: window)) '\(window.title)' visible=\(window.isVisible) key=\(window.isKeyWindow) \(window.frame)")
            }
            fflush(stdout)
        case "snapshot-window":
            // snapshot-window:<index in orderedWindows>:<path>
            guard parts.count == 3, let index = Int(parts[1]), NSApp.orderedWindows.indices.contains(index) else { return }
            snapshot(NSApp.orderedWindows[index], to: parts[2])
        case "menubar":
            UserDefaults.standard.set(parts.last == "on", forKey: SettingsManager.Keys.menuBarPlayer)
        case "menubar-open":
            AppDelegate.shared?.debugToggleMenuBarPopover()
        case "gate": AppDelegate.shared?.mainWindowController?.debugRoot.debugAnswerGate()
        case "back": shell?.goBack()
        case "settings": AppRouter.shared.presentSettings()
        case "login": AppRouter.shared.openLogin()
        case "toast": ToastCenter.shared.show(parts.dropFirst().joined(separator: ":"))
        default: break
        }
    }

    /// Renders the key window (or the main window) into a PNG, titlebar
    /// included. Materials render flat: this checks layout, not glass.
    private static func snapshot(to path: String) {
        let window = NSApp.windows.first { $0.isKeyWindow && $0.isVisible } ?? AppDelegate.shared?.mainWindow
        guard let window else { return }
        snapshot(window, to: path)
    }

    private static func snapshot(_ window: NSWindow, to path: String) {
        guard let frameView = window.contentView?.superview else { return }
        let bounds = frameView.bounds
        guard let rep = frameView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        frameView.cacheDisplay(in: bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
#endif
