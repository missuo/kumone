#if os(macOS)
import AppKit
import Combine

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

#if DEBUG
/// Development-only automation for checking the native shell without
/// clicking: set `KUMONE_DEBUG_HOOKS=1`, then post the distributed
/// notification `app.kumone.debug` with a command string as its object —
/// `snapshot:<path.png>`, `sidebar`, `nowplaying:on|off`, `panel:lyrics|queue|none`,
/// `appearance:light|dark|auto`, `select:<home|explore|fm|liked|daily|recents|collections|podcasts|cloud|downloaded>`,
/// `push:playlist:<id>` / `push:album:<id>` / `push:artist:<id>` / `push:search:<q>` /
/// `push:radio:<id>`, `play-radio:<id>` (a podcast's newest episodes),
/// `radio-order:asc|desc` (the open podcast's episode order),
/// `program-comments:<program id>` (an episode's comments sheet),
/// `back`, `settings`, `login`, `toast:<text>`;
/// `settings-pane:<general|playback|appearance|lyrics|sources|account>`,
/// `settings-push:storage|shortcuts|source[:<id>]`, `settings-back`,
/// `settings-scroll:<y>`, `source-import:<path.js>`, `login-mode:qr|sms|cookie`,
/// `automix:on|off`, `unblock:on|off`;
/// `menubar:on|off`, `menubar-open`, `snapshot-menubar:<path>` (the popover);
/// `devices-open` (the player bar's output-device popover),
/// `snapshot-class:<window class substring>:<path>` (e.g. `Popover`);
/// `lyrics:on|off`, `lyrics-demo:<progress 0…1|none>:<text>[|<translation>]`,
/// `lyrics-clear`, `snapshot-lyrics:<path>` (the desktop lyrics box);
/// `automix-open` (the AutoMix debug window), `front-size:<w>:<h>`;
/// `np:<command>` drives the now-playing page (`NowPlayingDebugHooks`).
/// search and comments: `search-type:<text>` (the toolbar field's suggestions),
/// `search-down`, `snapshot-suggestions:<path>`, `hot-search:on|off`,
/// `comments:<song id>` (the comments sheet), `comments-sort:<0|1|2>`,
/// `comments-floor` (the first thread with replies), `comments-share` (the
/// first comment's card), `snapshot-sheet:<path>` (the frontmost sheet),
/// `open-url:<url>`; `segment:<accessibility id>:<index>[:slow]` (a
/// `GlassSegmentedControl` click; `slow` plays the slide at 1/10 speed),
/// `scrollers` (prints scroll views that show a horizontal scroller).
/// `KUMONE_DEBUG_HOOKS_CHANNEL=<name>` listens on
/// `app.kumone.debug.<name>` instead, so parallel dev instances stay apart.
@MainActor
enum MacShellDebugHooks {
    private static var observer: NSObjectProtocol?

    static func install() {
        guard ProcessInfo.processInfo.environment["KUMONE_DEBUG_HOOKS"] == "1", observer == nil else { return }
        let channel = ProcessInfo.processInfo.environment["KUMONE_DEBUG_HOOKS_CHANNEL"].map { ".\($0)" } ?? ""
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init("app.kumone.debug" + channel), object: nil, queue: .main) { note in
            guard var command = note.object as? String else { return }
            // Several dev instances may listen at once: with
            // KUMONE_DEBUG_HOOKS_ID set, only "<id>@command" reaches this one.
            if let id = ProcessInfo.processInfo.environment["KUMONE_DEBUG_HOOKS_ID"], !id.isEmpty {
                guard command.hasPrefix(id + "@") else { return }
                command.removeFirst(id.count + 1)
            }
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
                "search": .search, "podcasts": .podcasts,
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
            case "artistsongs": Int(value).map { AppRouter.shared.open(.artistSongs(id: $0, name: "")) }
            case "toplists": AppRouter.shared.open(.toplists)
            case "collections": AppRouter.shared.open(.collections)
            case "radar": Int(value).map { AppRouter.shared.open(.radarPlaylist($0)) }
            case "page":
                let pages: [String: Destination] = ["daily": .daily, "recents": .recents, "cloud": .cloud,
                                                    "downloaded": .downloaded, "tasks": .downloadTasks]
                pages[value].map { AppRouter.shared.open($0) }
            case "radio": Int(value).map { AppRouter.shared.open(.radio($0)) }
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
        case "np":
            NowPlayingDebugHooks.run(command.split(separator: ":").dropFirst().map(String.init))
        case "gate": AppDelegate.shared?.mainWindowController?.debugRoot.debugAnswerGate()
        case "scroll":
            // scroll:<y> — scrolls the first scroll view of the top page.
            guard let y = Double(parts.last ?? ""), let content = AppDelegate.shared?.mainWindow?.contentView,
                  let page = firstSubview(of: PageStackView.self, in: content)?.subviews.last,
                  let scroll = firstSubview(of: NSScrollView.self, in: page) else { return }
            let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(y, maxY)))
            scroll.reflectScrolledClipView(scroll.contentView)
        case "segment":
            // segment:<accessibility id>:<index>[:slow] — selects a segment of
            // a GlassSegmentedControl as a click would; `slow` runs its slide
            // at a tenth of the speed so a capture can catch it mid-way.
            guard parts.count == 3 else { return }
            let args = parts[2].split(separator: ":")
            func find(_ view: NSView) -> GlassSegmentedControl? {
                if let control = view as? GlassSegmentedControl, control.accessibilityIdentifier() == parts[1] {
                    return control
                }
                for subview in view.subviews { if let found = find(subview) { return found } }
                return nil
            }
            let roots = NSApp.windows.compactMap(\.contentView)
            guard let index = args.first.flatMap({ Int($0) }),
                  let control = roots.lazy.compactMap(find).first else { return }
            control.debugSelect(index, slow: args.last == "slow")
        case "scrollers":
            // scrollers — every scroll view in the main window with a
            // horizontal scroller (none of the shelves may have one).
            func walk(_ view: NSView, _ out: inout [String]) {
                if let scroll = view as? NSScrollView, scroll.hasHorizontalScroller {
                    out.append("\(type(of: scroll)) \(Int(scroll.frame.width))x\(Int(scroll.frame.height))")
                }
                view.subviews.forEach { walk($0, &out) }
            }
            var found: [String] = []
            if let content = AppDelegate.shared?.mainWindowController?.window?.contentView { walk(content, &found) }
            print("SCROLLERS horizontal=\(found.count) \(found.joined(separator: "; "))")
            fflush(stdout)
        case "tracklist":
            // tracklist:select | tracklist:menu:<row> | tracklist:play:<row> | tracklist:hover:<row>
            guard let page = shell?.debugTopPage, let list = trackList(in: page) else { return }
            list.debugRun(Array(parts.dropFirst()))
        case "program-comments":
            // program-comments:<program id> — an episode's comments sheet.
            guard let id = Int(parts.last ?? "") else { return }
            Task { @MainActor in
                guard let track = try? await MusicAPI.programDetail(id: id).track else { return }
                SongCommentsPresenter.present(track: track)
            }
        case "radio-order":
            PodcastRadioViewController.debugCurrent?.debugSetAscending(parts.last == "asc")
        case "play-radio":
            Int(parts.last ?? "").map { CardActions.playRadio($0) }
        case "back": shell?.goBack()
        case "scroll":
            // scroll:<y> — scrolls the top page's main scroll view.
            guard let y = Double(parts.last ?? "") else { return }
            shell?.debugScrollTopPage(to: y)
        case "settings": AppRouter.shared.presentSettings()
        case "settings-pane":
            guard parts.count > 1, let pane = SettingsPane(rawValue: parts[1]) else { return }
            AppDelegate.shared?.debugSettingsNavigation?.select(pane)
        case "settings-push":
            // settings-push:storage|shortcuts|source:<script id>
            guard let navigation = AppDelegate.shared?.debugSettingsNavigation else { return }
            switch parts.count > 1 ? parts[1] : "" {
            case "storage":
                navigation.select(.general)
                navigation.push(StorageSpaceViewController())
            case "shortcuts":
                navigation.select(.general)
                navigation.push(ShortcutSettingsViewController())
            case "source":
                let id = parts.count > 2 ? parts[2] : CustomSourceStore.shared.items.first?.id
                if let id {
                    navigation.select(.sources)
                    navigation.push(CustomSourceDetailViewController(scriptID: id))
                }
            default: break
            }
        case "settings-back": AppDelegate.shared?.debugSettingsNavigation?.pop()
        case "automix": SettingsManager.shared.automixEnabled = parts.last == "on"
        case "unblock": SettingsManager.shared.enableUnblock = parts.last == "on"
        case "settings-scroll":
            guard parts.count > 1, let y = Double(parts[1]),
                  let pane = AppDelegate.shared?.debugSettingsNavigation?.topPage as? SettingsViewController else { return }
            pane.debugScroll(to: y)
        case "source-import":
            // source-import:<path to a .js script>
            guard parts.count > 1 else { return }
            let url = URL(fileURLWithPath: parts[1...].joined(separator: ":"))
            CustomSourceImport.run { try await CustomSourceStore.shared.import(from: url) }
        case "login-mode":
            // login-mode:qr|sms|cookie — the login sheet's segmented picker.
            guard let sheet = AppDelegate.shared?.mainWindow?.attachedSheet?.contentViewController as? LoginViewController
            else { return }
            sheet.debugSetMode(parts.last ?? "qr")
        case "login": AppRouter.shared.openLogin()
        case "toast": ToastCenter.shared.show(parts.dropFirst().joined(separator: ":"))
        case "search-type":
            guard let suggestions = AppDelegate.shared?.mainWindowController?.debugSuggestions else { return }
            suggestions.debugType(parts.dropFirst().joined(separator: ":"))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { suggestions.debugShow() }
        case "search-tab":
            Int(parts.last ?? "").map { SearchViewController.debugCurrent?.debugSelect(tab: $0) }
        case "search-scroll":
            Double(parts.last ?? "").map { SearchViewController.debugCurrent?.debugScroll(to: $0) }
        case "search-submit":
            SearchSubmission.submit(parts.dropFirst().joined(separator: ":")) { AppRouter.shared.open(.search($0)) }
        case "search-down":
            AppDelegate.shared?.mainWindowController?.debugSuggestions.debugMove(down: true)
        case "snapshot-suggestions":
            guard parts.count > 1, let panel = AppDelegate.shared?.mainWindowController?.debugSuggestions.debugPanel
            else { return }
            snapshot(panel, to: parts[1...].joined(separator: ":"))
        case "hot-search": SettingsManager.shared.showHotSearch = parts.last == "on"
        case "comments":
            guard let id = Int(parts.last ?? "") else { return }
            Task { @MainActor in
                guard let track = try? await MusicAPI.songDetails(ids: [id]).songs.first else { return }
                SongCommentsPresenter.present(track: track)
            }
        case "comments-embedded":
            // A stand-in for the now-playing column: switch + embedded comments on a dark backdrop.
            guard let id = Int(parts.last ?? "") else { return }
            Task { @MainActor in
                guard let track = try? await MusicAPI.songDetails(ids: [id]).songs.first else { return }
                let host = NSViewController()
                host.view = FlippedView(frame: NSRect(x: 0, y: 0, width: 460, height: 700))
                host.view.wantsLayer = true
                host.view.layer?.backgroundColor = NSColor(red: 0.18, green: 0.12, blue: 0.14, alpha: 1).cgColor
                let toggle = RegularColumnSwitchView()
                toggle.selection = .comments
                toggle.frame = NSRect(origin: NSPoint(x: 24, y: 12), size: toggle.intrinsicContentSize)
                host.view.addSubview(toggle)
                let comments = SongCommentsViewController(track: track, style: .embedded)
                host.addChild(comments)
                comments.view.frame = NSRect(x: 8, y: 52, width: 444, height: 648)
                host.view.addSubview(comments.view)
                comments.isActive = true
                let window = NSWindow(contentViewController: host)
                window.title = "embedded-comments"
                window.setContentSize(NSSize(width: 460, height: 700))
                window.makeKeyAndOrderFront(nil)
            }
        case "comments-sort":
            guard let sort = Int(parts.last ?? "").flatMap(SongCommentsContent.Sort.init(rawValue:)) else { return }
            Task { await topComments?.content.setSort(sort) }
        case "comments-floor": topComments?.debugOpenFirstFloor()
        case "comments-share": topComments?.debugShareFirst()
        case "snapshot-sheet":
            guard parts.count > 1, var sheet = AppDelegate.shared?.mainWindow?.attachedSheet else { return }
            while let next = sheet.attachedSheet { sheet = next }
            snapshot(sheet, to: parts[1...].joined(separator: ":"))
        case "open-url":
            guard let url = URL(string: parts.dropFirst().joined(separator: ":")) else { return }
            MusicLinkOpener.open(url: url)
        default: break
        }
    }

    /// The comments sheet on top of the main window, if any.
    private static var topComments: SongCommentsViewController? {
        var sheet = AppDelegate.shared?.mainWindow?.attachedSheet
        while let current = sheet {
            if let controller = current.contentViewController as? SongCommentsViewController { return controller }
            sheet = current.attachedSheet
        }
        return nil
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
