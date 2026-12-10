#if canImport(AppIntents)
import AppIntents
import Combine
import Foundation

/// Connects the app's `AppShortcutsProvider` to the account.
///
/// The provider has to live in the app's own module — `KumoneLauncher` on
/// macOS, the `KumoneIOS` app target on iOS (both compile
/// `Sources/KumoneLauncher/KumoneAppShortcuts.swift`) — because the App
/// Intents metadata processor only collects App Shortcuts from the app
/// target; the intents themselves are merged in from this library. So the
/// library cannot name the provider, and the app hands it over at launch.
@MainActor
public enum AppShortcutsRegistration {
    private static var observer: AnyCancellable?

    /// Asks Siri to rebuild the parameterized phrases ("播放歌单 <name>") now
    /// and whenever the set of playlist names changes: sign-in, sign-out, a
    /// new or renamed playlist. Does nothing outside an app bundle, i.e.
    /// under `swift test`.
    public static func install(_ provider: any AppShortcutsProvider.Type) {
        guard observer == nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        observer = AccountStore.shared.$userPlaylists
            .map { $0.map { "\($0.id)\u{1F}\($0.name)" } }
            .removeDuplicates()
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { _ in provider.updateAppShortcutParameters() }
    }
}
#endif
