#if os(macOS)
import AppKit
import Combine
import SwiftUI // TRANSITIONAL: Settings is still SwiftUI.

/// The menu bar player: an `NSStatusItem` drawn with `MenuBarIcon` whose
/// tooltip names the current song, shown while the `menuBarPlayer` setting is
/// on. Clicking it opens a popover with `MenuBarPlayerViewController`. Removing the item
/// from the menu bar (⌘-drag) turns the setting off, as `MenuBarExtra` did.
@MainActor
final class MenuBarPlayerController: NSObject, NSPopoverDelegate {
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
        popover.delegate = self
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
        let content = MenuBarPlayerViewController(dismiss: { [weak self] in self?.popover.performClose(nil) })
        popover.contentViewController = content
        content.view.layoutSubtreeIfNeeded()
        content.preferredContentSize = content.view.fittingSize
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Dropping the content ends its subscriptions: nothing ticks for a
    /// closed popover.
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    #if DEBUG
    /// The popover's window while it is shown, for snapshots.
    var debugPopoverWindow: NSWindow? {
        popover.isShown ? popover.contentViewController?.view.window : nil
    }
    #endif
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
/// `back`, `settings`, `login`, `toast:<text>`;
/// `menubar:on|off`, `menubar-open`, `snapshot-menubar:<path>` (the popover);
/// `devices-open` (the player bar's output-device popover),
/// `snapshot-class:<window class substring>:<path>` (e.g. `Popover`);
/// `lyrics:on|off`, `lyrics-demo:<progress 0…1|none>:<text>[|<translation>]`,
/// `lyrics-clear`, `snapshot-lyrics:<path>` (the desktop lyrics box);
/// `automix-open` (the AutoMix debug window), `front-size:<w>:<h>`.
@MainActor
enum MacShellDebugHooks {
    private static var observer: NSObjectProtocol?

    static func install() {
        guard ProcessInfo.processInfo.environment["KUMONE_DEBUG_HOOKS"] == "1", observer == nil else { return }
        // `KUMONE_DEBUG_CHANNEL=x` listens on `app.kumone.debug.x` instead, so
        // several dev instances can be driven side by side.
        let channel = ProcessInfo.processInfo.environment["KUMONE_DEBUG_CHANNEL"].map { "app.kumone.debug.\($0)" }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init(channel ?? "app.kumone.debug"), object: nil, queue: .main) { note in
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
            case "radar": Int(value).map { AppRouter.shared.open(.radarPlaylist($0)) }
            case "page":
                let pages: [String: Destination] = ["daily": .daily, "recents": .recents, "cloud": .cloud,
                                                    "downloaded": .downloaded, "tasks": .downloadTasks]
                pages[value].map { AppRouter.shared.open($0) }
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
        case "snapshot-menubar":
            guard parts.count > 1, let window = AppDelegate.shared?.debugMenuBarPopoverWindow else { return }
            snapshot(window, to: parts[1...].joined(separator: ":"))
        case "snapshot-class":
            guard parts.count == 3,
                  let window = NSApp.windows.first(where: { $0.isVisible && "\(type(of: $0))".contains(parts[1]) })
            else { return }
            snapshot(window, to: parts[2])
        case "devices-open":
            guard let content = AppDelegate.shared?.mainWindow?.contentView else { return }
            firstSubview(of: PlayerBarView.self, in: content)?.debugShowOutputDevices()
        case "lyrics":
            SettingsManager.shared.showDesktopLyrics = parts.last == "on"
        case "lyrics-demo":
            guard parts.count == 3 else { return }
            let texts = parts[2].split(separator: "|", maxSplits: 1).map(String.init)
            DesktopLyricsController.shared.debugShow(
                text: texts[0], translation: texts.count > 1 ? texts[1] : nil, progress: Double(parts[1]))
        case "lyrics-clear":
            DesktopLyricsController.shared.debugClear()
        case "snapshot-lyrics":
            guard parts.count > 1 else { return }
            DesktopLyricsController.shared.debugSnapshot(to: parts[1...].joined(separator: ":"))
        case "automix-open":
            AppDelegate.shared?.showAutoMixDebug()
        case "front-size":
            // front-size:<width>:<height> — resizes the frontmost window's content.
            guard parts.count == 3, let width = Double(parts[1]), let height = Double(parts[2]),
                  let window = NSApp.orderedWindows.first(where: { $0.isVisible }) else { return }
            window.setContentSize(NSSize(width: width, height: height))
        case "gate": AppDelegate.shared?.mainWindowController?.debugRoot.debugAnswerGate()
        case "scroll":
            // scroll:<y> — scrolls the first scroll view of the top page.
            guard let y = Double(parts.last ?? ""), let content = AppDelegate.shared?.mainWindow?.contentView,
                  let page = firstSubview(of: PageStackView.self, in: content)?.subviews.last,
                  let scroll = firstSubview(of: NSScrollView.self, in: page) else { return }
            let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(y, maxY)))
            scroll.reflectScrolledClipView(scroll.contentView)
        case "tracklist":
            // tracklist:select | tracklist:menu:<row> | tracklist:play:<row> | tracklist:hover:<row>
            guard let page = shell?.debugTopPage, let list = trackList(in: page) else { return }
            list.debugRun(Array(parts.dropFirst()))
        case "back": shell?.goBack()
        case "settings": AppRouter.shared.presentSettings()
        case "login": AppRouter.shared.openLogin()
        case "toast": ToastCenter.shared.show(parts.dropFirst().joined(separator: ":"))
        default: break
        }
    }

    private static func trackList(in controller: NSViewController) -> TrackListController? {
        if let list = controller as? TrackListController { return list }
        for child in controller.children {
            if let list = trackList(in: child) { return list }
        }
        return nil
    }

    private static func firstSubview<T: NSView>(of type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for subview in view.subviews {
            if let match = firstSubview(of: type, in: subview) { return match }
        }
        return nil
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
