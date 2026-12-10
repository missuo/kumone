#if os(macOS)
import AppKit
import Combine

/// The macOS app entry point: AppKit from here down. `KumoneLauncher` calls
/// `KumoneApp.main()`, which runs `NSApplication` with `AppDelegate`.
public enum KumoneApp {
    public static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.regular)
            withExtendedLifetime(delegate) { app.run() }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?

    private var keyMonitor: Any?
    private var bag = CancellableBag()
    private let hiddenWindows = HiddenAppWindows()
    private let mainMenu = MainMenuController()
    private let menuBar = MenuBarPlayerController()
    private(set) var mainWindowController: MainWindowController?
    private var settingsWindowController: SettingsWindowController?
    #if DEBUG
    private var autoMixDebugWindowController: NSWindowController?
    #endif

    /// The single main window. Its close button / ⌘W order it out instead of
    /// destroying it, so it can always be brought back (#60/#63/#66/#70).
    var mainWindow: NSWindow? { mainWindowController?.window }

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.shared = self
        NSApp.mainMenu = mainMenu.build()
        NSApp.windowsMenu = mainMenu.windowsMenu
        NSApp.helpMenu = mainMenu.helpMenu
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Drive NSApp.appearance from the setting so the native window chrome
        // (main and Settings window titlebars/forms) tracks it, including the
        // switch from a fixed theme back to "follow system" (#94).
        SettingsManager.shared.$appearance
            .sinkDistinctOnMain { appearance in Self.applyAppearance(appearance) }
            .store(in: &bag)
        // App-internal shortcut monitoring (local monitor). Global hotkeys are
        // handled by GlobalHotKeyManager via the Carbon Event Hot Key API.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Local monitors run on the main thread.
            nonisolated(unsafe) let event = event
            let consumed = MainActor.assumeIsolated { Self.interceptKeyEvent(event) == nil }
            return consumed ? nil : event
        }
        // Sparkle starts with the app, as it did behind the SwiftUI menu.
        _ = UpdaterManager.shared
        installRouter()
        menuBar.start()
        PlaybackLifecycleMac.shared.start()

        let controller = MainWindowController()
        mainWindowController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        MacShellDebugHooks.install()
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        PlayerService.shared.checkpointPlayback()
        PlaybackStateStorage.flush()
    }

    func applicationWillHide(_ notification: Notification) {
        hiddenWindows.capture(NSApp.orderedWindows)
    }

    func applicationWillUnhide(_ notification: Notification) {
        hiddenWindows.suppressUnhide(for: NSApp.keyWindow)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        hiddenWindows.restore(keyWindow: NSApp.keyWindow)
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        DockMenu.shared.makeMenu()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// `kumone://playlist/123` and other links handed to the app (#160).
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        reopenMainWindow()
        guard mainWindowController?.shell == nil else {
            MusicLinkOpener.open(url: url)
            return
        }
        // Behind the first-launch gate: open it once the shell is up.
        var observer: NSObjectProtocol?
        observer = NotificationCenter.default.addObserver(forName: Upstream.didChange, object: nil,
                                                          queue: .main) { _ in
            if let observer { NotificationCenter.default.removeObserver(observer) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { MusicLinkOpener.open(url: url) }
            }
        }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        reopenMainWindow()
        // Fully handled above.
        return false
    }

    // MARK: Routing

    private func installRouter() {
        let router = AppRouter.shared
        router.openDestinationHandler = { [weak self] destination in
            self?.mainWindowController?.shell?.openDestination(destination)
        }
        router.openLoginHandler = { [weak self] in
            self?.mainWindowController?.shell?.presentLogin()
        }
        router.presentSettingsHandler = { [weak self] in
            self?.showSettings()
        }
        router.showNowPlayingHandler = { show in
            PlayerService.shared.showNowPlaying = show
        }
    }

    // MARK: Windows

    func reopenMainWindow() {
        // `hasVisibleWindows` is unreliable here: helper windows such as the
        // desktop-lyrics overlay make it `true` even when the main window is
        // hidden, so decide based on the main window itself. Closing only
        // orders it out, so it is always still around — hidden and/or
        // miniaturised, possibly behind other windows. Restore and front it.
        guard let window = mainWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // The window is on screen again: let the page's animations resume
        // even if the occlusion observer lags the fronting, and bring the
        // page itself back.
        let onScreen = window.isVisible && !window.isMiniaturized
        MainWindowVisibility.shared.update(isVisible: onScreen, isOnScreen: onScreen)
    }

    #if DEBUG
    var debugSettingsNavigation: SettingsNavigationController? { settingsWindowController?.navigation }
    #endif

    @objc func showSettings() {
        let controller = settingsWindowController ?? SettingsWindowController()
        settingsWindowController = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    #if DEBUG
    func debugToggleMenuBarPopover() { menuBar.debugToggle() }
    var debugMenuBarPopoverWindow: NSWindow? { menuBar.debugPopoverWindow }

    @objc func showAutoMixDebug() {
        if autoMixDebugWindowController == nil {
            let window = NSWindow(contentViewController: AutoMixDebugViewController())
            window.title = AutoMixDebugViewController.windowTitle
            window.identifier = NSUserInterfaceItemIdentifier(AutoMixDebugViewController.windowID)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.contentMinSize = NSSize(width: 560, height: 460)
            window.setContentSize(NSSize(width: 560, height: 620))
            window.isReleasedWhenClosed = false
            window.center()
            autoMixDebugWindowController = NSWindowController(window: window)
        }
        autoMixDebugWindowController?.showWindow(nil)
        autoMixDebugWindowController?.window?.makeKeyAndOrderFront(nil)
    }
    #endif

    // MARK: Keys and appearance

    /// Deliver recording input before playback shortcuts or menu key
    /// equivalents consume it.
    static func interceptKeyEvent(_ event: NSEvent) -> NSEvent? {
        if let recorder = event.window?.firstResponder as? ShortcutRecorderButton, recorder.isRecording {
            recorder.keyDown(with: event)
            return nil
        }
        // Outside recording, unmodified Esc closes the immersive playback page.
        if event.window === shared?.mainWindow,
           event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           PlayerService.shared.showNowPlaying {
            PlayerService.shared.showNowPlaying = false
            return nil
        }
        return ShortcutManager.shared.handleKeyEvent(event) ? nil : event
    }

    private static func applyAppearance(_ appearance: AppAppearance) {
        switch appearance {
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .auto: NSApp.appearance = nil // follow system
        }
    }
}

/// What `PlaybackLifecycle` did for the SwiftUI scene: start sync, and on
/// every activation change checkpoint playback and tell sync whether the app
/// is in the foreground.
@MainActor
final class PlaybackLifecycleMac {
    static let shared = PlaybackLifecycleMac()
    private var bag = CancellableBag()

    func start() {
        Task { await SyncService.shared.start() }
        let center = NotificationCenter.default
        for (name, active) in [(NSApplication.didBecomeActiveNotification, true),
                               (NSApplication.didResignActiveNotification, false)] {
            center.publisher(for: name)
                .sinkOnMain { _ in
                    PlayerService.shared.checkpointPlayback()
                    Task { await SyncService.shared.setForeground(active) }
                }
                .store(in: &bag)
        }
    }
}
#endif
