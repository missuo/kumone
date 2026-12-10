import KumoneIOSFeature
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        adoptStaleWindowScenes()
        // Siri / Shortcuts: keep the "播放歌单 <name>" phrases in step with the
        // account's playlists. The provider is compiled into this target from
        // Sources/KumoneLauncher/KumoneAppShortcuts.swift (see project.yml).
        AppShortcutsRegistration.install(KumoneAppShortcuts.self)
        return true
    }

    /// Scene sessions persist across launches with the configuration they
    /// were created with. A window restored from the earlier SwiftUI app
    /// reconnects to SwiftUI's own scene delegate, which — with no SwiftUI
    /// `App` left — shows a black window. Hand such scenes to our delegate.
    private func adoptStaleWindowScenes() {
        NotificationCenter.default.addObserver(forName: UIScene.willConnectNotification, object: nil,
                                               queue: nil) { notification in
            MainActor.assumeIsolated {
                guard let scene = notification.object as? UIWindowScene,
                      scene.session.role == .windowApplication,
                      !(scene.delegate is SceneDelegate) else { return }
                let delegate = SceneDelegate()
                scene.delegate = delegate
                delegate.connect(scene)
            }
        }
    }

    /// New sessions: the app window gets `SceneDelegate`; CarPlay (when the
    /// CarPlay build declares it) resolves from the manifest by name.
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if connectingSceneSession.role == .windowApplication {
            let configuration = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
            configuration.delegateClass = SceneDelegate.self
            return configuration
        }
        return UISceneConfiguration(name: "CarPlay", sessionRole: connectingSceneSession.role)
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        OfflineDownloadEvents.handleBackgroundSession(identifier: identifier, completion: completionHandler)
    }
}

/// The app window. Declared in Info.plist's `UIApplicationSceneManifest`
/// (`UIWindowSceneSessionRoleApplication`); all UI lives in KumoneCore.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var root: KumoneRootViewController?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        connect(windowScene)
        // Launched by opening a kumone:// link (#160).
        for context in connectionOptions.urlContexts { root?.open(url: context.url) }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts { root?.open(url: context.url) }
    }

    func connect(_ windowScene: UIWindowScene) {
        guard window == nil else { return }
        let window = UIWindow(windowScene: windowScene)
        let root = KumoneRootViewController()
        window.rootViewController = root
        self.window = window
        self.root = root
        window.makeKeyAndVisible()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        root?.sceneDidBecomeActive()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        root?.sceneWillResignActive()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        root?.sceneDidEnterBackground()
    }
}

// MARK: - CarPlay

import CarPlay

/// CarPlay template scene delegate — instantiated automatically by UIApplicationSceneManifest in Info.plist.
/// It just forwards the connect/disconnect callbacks into `CarPlayConnector` inside KumoneCore;
/// the app target itself stays as a thin bridge and owns no CarPlay logic of its own.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {}

extension CarPlaySceneDelegate {
    func templateApplicationScene(
        _ scene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        CarPlayConnector.shared.didConnect(
            interfaceController: interfaceController,
            window: scene.carWindow
        )
    }

    func templateApplicationScene(
        _ scene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController
    ) {
        CarPlayConnector.shared.didDisconnect()
    }
}
