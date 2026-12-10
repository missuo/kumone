#if os(macOS)
import AppKit
import Combine

/// The main menu bar, built in code: the app menu (About, Check for Updates…,
/// Settings…), File, Edit (so text fields get copy/paste), View (sidebar,
/// back, full screen), 播放 (transport, queue order, repeat, sleep timer,
/// like, lyrics, queue — titles follow the player, key equivalents follow
/// `ShortcutManager`), a DEBUG-only AutoMix menu, Window and Help.
@MainActor
final class MainMenuController: NSObject, NSMenuDelegate, NSMenuItemValidation {
    private(set) var windowsMenu = NSMenu(title: String(localized: "窗口"))
    private(set) var helpMenu = NSMenu(title: String(localized: "帮助"))

    private let playbackMenu = NSMenu(title: String(localized: "播放"))
    private let viewMenu = NSMenu(title: String(localized: "显示"))
    private var bag = CancellableBag()

    private var player: PlayerService { .shared }

    // 播放 menu items that carry a user shortcut.
    private var shortcutItems: [ShortcutAction: NSMenuItem] = [:]

    func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenuItem(appMenu()))
        main.addItem(submenuItem(fileMenu()))
        main.addItem(submenuItem(editMenu()))
        buildViewMenu()
        main.addItem(submenuItem(viewMenu))
        buildPlaybackMenu()
        main.addItem(submenuItem(playbackMenu))
        #if DEBUG
        main.addItem(submenuItem(debugMenu()))
        #endif
        buildWindowsMenu()
        main.addItem(submenuItem(windowsMenu))
        main.addItem(submenuItem(helpMenu))

        // Key equivalents follow the user's shortcuts as they change.
        ShortcutManager.shared.objectWillChange
            .sinkOnMain { [weak self] _ in
                DispatchQueue.main.async { self?.applyShortcuts() }
            }
            .store(in: &bag)
        applyShortcuts()
        return main
    }

    private func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                     _ modifiers: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        menu.addItem(item)
        return item
    }

    // MARK: App, File, Edit

    private func appMenu() -> NSMenu {
        let menu = NSMenu(title: "Kumone")
        add(menu, String(localized: "关于 Kumone"),
            #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        let updates = add(menu, String(localized: "检查更新…"), #selector(checkForUpdates), target: self)
        updates.tag = MenuTag.checkForUpdates
        menu.addItem(.separator())
        add(menu, String(localized: "设置…"), #selector(AppDelegate.showSettings), ",")
        menu.addItem(.separator())
        let services = NSMenuItem(title: String(localized: "服务"), action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: services.title)
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(services)
        menu.addItem(.separator())
        add(menu, String(localized: "隐藏 Kumone"), #selector(NSApplication.hide(_:)), "h")
        add(menu, String(localized: "隐藏其他"), #selector(NSApplication.hideOtherApplications(_:)),
            "h", [.command, .option])
        add(menu, String(localized: "全部显示"), #selector(NSApplication.unhideAllApplications(_:)))
        menu.addItem(.separator())
        add(menu, String(localized: "退出 Kumone"), #selector(NSApplication.terminate(_:)), "q")
        return menu
    }

    private func fileMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "文件"))
        add(menu, String(localized: "关闭"), #selector(NSWindow.performClose(_:)), "w")
        return menu
    }

    private func editMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "编辑"))
        add(menu, String(localized: "撤销"), Selector(("undo:")), "z")
        add(menu, String(localized: "重做"), Selector(("redo:")), "z", [.command, .shift])
        menu.addItem(.separator())
        add(menu, String(localized: "剪切"), #selector(NSText.cut(_:)), "x")
        add(menu, String(localized: "拷贝"), #selector(NSText.copy(_:)), "c")
        add(menu, String(localized: "粘贴"), #selector(NSText.paste(_:)), "v")
        add(menu, String(localized: "粘贴并匹配样式"), #selector(NSTextView.pasteAsPlainText(_:)),
            "v", [.command, .option, .shift])
        add(menu, String(localized: "删除"), #selector(NSText.delete(_:)))
        add(menu, String(localized: "全选"), #selector(NSText.selectAll(_:)), "a")
        return menu
    }

    // MARK: View

    private func buildViewMenu() {
        viewMenu.delegate = self
        // What `NavigationSplitView` used to add: View ▸ Show/Hide Sidebar, ⌃⌘S.
        let sidebar = add(viewMenu, String(localized: "隐藏边栏"), #selector(toggleSidebar),
                          "s", [.command, .control], target: self)
        sidebar.tag = MenuTag.sidebar
        let back = add(viewMenu, String(localized: "返回"), #selector(goBack), "[", target: self)
        back.tag = MenuTag.back
        viewMenu.addItem(.separator())
        add(viewMenu, String(localized: "进入全屏幕"), #selector(NSWindow.toggleFullScreen(_:)),
            "f", [.command, .control]).tag = MenuTag.fullScreen
    }

    @objc private func toggleSidebar() {
        AppDelegate.shared?.mainWindowController?.shell?.toggleSidebar()
    }

    @objc private func goBack() {
        AppDelegate.shared?.mainWindowController?.shell?.goBack()
    }

    @objc private func checkForUpdates() {
        UpdaterManager.shared.checkForUpdates()
    }

    // MARK: 播放

    private func buildPlaybackMenu() {
        playbackMenu.delegate = self
        playbackMenu.autoenablesItems = false
        add(playbackMenu, String(localized: "播放"), #selector(togglePlayPause), target: self)
            .tag = MenuTag.playPause
        shortcutItems[.nextTrack] = add(playbackMenu, String(localized: "下一首"), #selector(nextTrack), target: self)
        shortcutItems[.previousTrack] = add(playbackMenu, String(localized: "上一首"), #selector(previousTrack), target: self)
        playbackMenu.addItem(.separator())
        // One shortcut for the whole queue-order cycle, like the button it
        // mirrors: ⇧⌘S walks 列表 → 随机 → AutoMix → 列表, and the third stop
        // is simply absent where it could do nothing.
        shortcutItems[.cycleQueueOrder] = add(playbackMenu, String(localized: "播放顺序"), #selector(cycleQueueOrder), target: self)
        shortcutItems[.cycleRepeatMode] = add(playbackMenu, String(localized: "循环模式"), #selector(cycleRepeatMode), target: self)
        playbackMenu.addItem(.separator())
        let sleep = NSMenuItem(title: String(localized: "睡眠定时"), action: nil, keyEquivalent: "")
        sleep.submenu = SleepTimerMenuBuilder.shared.menu
        sleep.tag = MenuTag.sleepTimer
        playbackMenu.addItem(sleep)
        playbackMenu.addItem(.separator())
        let like = add(playbackMenu, String(localized: "喜欢"), #selector(toggleLike), target: self)
        like.tag = MenuTag.like
        shortcutItems[.toggleLike] = like
        shortcutItems[.toggleLyrics] = add(playbackMenu, String(localized: "歌词"), #selector(toggleLyrics), target: self)
        shortcutItems[.toggleQueue] = add(playbackMenu, String(localized: "播放队列"), #selector(toggleQueue), target: self)
        updatePlaybackMenu()
    }

    private func applyShortcuts() {
        for (action, item) in shortcutItems {
            let shortcut = ShortcutManager.shared.shortcut(for: action, isGlobal: false)
            item.keyEquivalent = shortcut.key
            item.keyEquivalentModifierMask = shortcut.key.isEmpty ? [] : shortcut.modifiers.nsModifierFlags
        }
    }

    private func updatePlaybackMenu() {
        let hasTrack = player.hasCurrentTrack
        if let item = playbackMenu.item(withTag: MenuTag.playPause) {
            item.title = player.isPlaying ? String(localized: "暂停") : String(localized: "播放")
            item.isEnabled = hasTrack
        }
        if let item = playbackMenu.item(withTag: MenuTag.like) {
            let liked = player.currentTrack.map { AccountStore.shared.isLiked($0.id) } ?? false
            item.title = liked ? String(localized: "取消喜欢") : String(localized: "喜欢")
            item.isEnabled = hasTrack
        }
        if let item = playbackMenu.item(withTag: MenuTag.sleepTimer) {
            SleepTimerMenuBuilder.shared.update(item)
        }
        for item in playbackMenu.items where item.tag == 0 && !item.isSeparatorItem {
            item.isEnabled = true
        }
    }

    @objc private func togglePlayPause() { player.togglePlayPause() }
    @objc private func nextTrack() { player.next() }
    @objc private func previousTrack() { player.previous() }
    @objc private func cycleQueueOrder() { player.cycleQueueOrder() }
    @objc private func cycleRepeatMode() { player.cycleRepeatMode() }
    @objc private func toggleLike() {
        guard let track = player.currentTrack else { return }
        Task { await AccountStore.shared.toggleLike(trackID: track.id) }
    }
    @objc private func toggleLyrics() {
        player.activePanel = player.activePanel == .lyrics ? nil : .lyrics
    }
    @objc private func toggleQueue() {
        player.activePanel = player.activePanel == .queue ? nil : .queue
    }

    // MARK: Debug

    #if DEBUG
    // Developer tooling, DEBUG builds only (`Scripts/build-app.sh` defaults
    // to debug, so the listening machine still gets it). Inert until opened —
    // see `AutoMixDebugModel`.
    private func debugMenu() -> NSMenu {
        let menu = NSMenu(title: AutoMixDebugViewController.menuTitle)
        add(menu, "AutoMix Debug", #selector(AppDelegate.showAutoMixDebug), "d", [.command, .shift])
        return menu
    }
    #endif

    // MARK: Window

    private func buildWindowsMenu() {
        add(windowsMenu, String(localized: "最小化"), #selector(NSWindow.performMiniaturize(_:)), "m")
        add(windowsMenu, String(localized: "缩放"), #selector(NSWindow.performZoom(_:)))
        windowsMenu.addItem(.separator())
        // The main window only ever orders out, which takes it off AppKit's
        // own window list; this entry always brings it back.
        add(windowsMenu, "Kumone", #selector(showMainWindow), "0", target: self)
        windowsMenu.addItem(.separator())
        add(windowsMenu, String(localized: "前置全部窗口"), #selector(NSApplication.arrangeInFront(_:)))
    }

    @objc private func showMainWindow() {
        AppDelegate.shared?.reopenMainWindow()
    }

    // MARK: NSMenuDelegate / validation

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === playbackMenu {
            updatePlaybackMenu()
        } else if menu === viewMenu {
            let shell = AppDelegate.shared?.mainWindowController?.shell
            if let item = menu.item(withTag: MenuTag.sidebar) {
                item.title = shell?.isSidebarOpen ?? true
                    ? String(localized: "隐藏边栏") : String(localized: "显示边栏")
            }
            if let item = menu.item(withTag: MenuTag.fullScreen) {
                let fullScreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) ?? false
                item.title = fullScreen ? String(localized: "退出全屏幕") : String(localized: "进入全屏幕")
            }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.tag {
        case MenuTag.checkForUpdates:
            return UpdaterManager.shared.canCheckForUpdates
        case MenuTag.sidebar:
            return AppDelegate.shared?.mainWindowController?.shell != nil
        case MenuTag.back:
            return AppDelegate.shared?.mainWindowController?.shell?.canGoBack ?? false
        default:
            return menuItem.isEnabled
        }
    }

    private enum MenuTag {
        static let playPause = 1
        static let like = 2
        static let sleepTimer = 3
        static let sidebar = 4
        static let back = 5
        static let fullScreen = 6
        static let checkForUpdates = 7
    }
}

/// The 睡眠定时 submenu (`SleepTimerMenu`), rebuilt each time it opens. The
/// same menu backs the main menu and the now-playing page's native fallback.
@MainActor
final class SleepTimerMenuBuilder: NSObject, NSMenuDelegate {
    static let shared = SleepTimerMenuBuilder()

    let menu = NSMenu(title: String(localized: "睡眠定时"))
    private var player: PlayerService { .shared }
    private var sleepTimer: SleepTimer { player.sleepTimer }

    override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    /// Title, icon and enabled state of the item that opens the submenu.
    func update(_ item: NSMenuItem) {
        item.title = menuTitle
        item.image = NSImage(systemSymbolName: sleepTimer.state.isActive ? "timer.circle.fill" : "timer",
                             accessibilityDescription: nil)
        item.isEnabled = player.hasCurrentTrack || sleepTimer.state.isActive
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let hasTrack = player.hasCurrentTrack
        if let activeStatus {
            let status = NSMenuItem(title: activeStatus, action: nil, keyEquivalent: "")
            status.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
            status.isEnabled = false
            menu.addItem(status)
            menu.addItem(.separator())
        }
        for minutes in [15, 30, 45, 60, 90] {
            let item = NSMenuItem(title: String(localized: "\(minutes) 分钟"),
                                  action: #selector(schedule(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            item.isEnabled = hasTrack
            menu.addItem(item)
        }
        let end = NSMenuItem(title: String(localized: "当前歌曲结束时停止"),
                             action: #selector(scheduleAtEnd), keyEquivalent: "")
        end.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
        end.target = self
        end.isEnabled = hasTrack
        menu.addItem(end)
        if sleepTimer.state.isActive {
            menu.addItem(.separator())
            let cancel = NSMenuItem(title: String(localized: "取消睡眠定时"),
                                    action: #selector(cancelTimer), keyEquivalent: "")
            cancel.target = self
            menu.addItem(cancel)
        }
    }

    @objc private func schedule(_ sender: NSMenuItem) { sleepTimer.schedule(afterMinutes: sender.tag) }
    @objc private func scheduleAtEnd() { sleepTimer.scheduleAtEndOfCurrentTrack() }
    @objc private func cancelTimer() { sleepTimer.cancel() }

    private var menuTitle: String {
        switch sleepTimer.state {
        case .inactive:
            return String(localized: "睡眠定时")
        case .countdown:
            return String.localizedStringWithFormat(String(localized: "睡眠定时（剩余 %@）"), remainingDuration)
        case .endOfCurrentTrack:
            return String(localized: "睡眠定时（本曲结束）")
        }
    }

    private var activeStatus: String? {
        switch sleepTimer.state {
        case .inactive:
            return nil
        case .countdown:
            return String.localizedStringWithFormat(String(localized: "剩余 %@"), remainingDuration)
        case .endOfCurrentTrack:
            return String(localized: "将在当前歌曲结束时停止")
        }
    }

    private var remainingDuration: String {
        guard case .countdown(let deadline) = sleepTimer.state else { return "" }
        return Formatters.duration(max(0, deadline.timeIntervalSinceNow))
    }
}
#endif
