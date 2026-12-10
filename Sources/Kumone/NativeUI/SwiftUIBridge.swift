// TRANSITIONAL — delete with the last SwiftUI page. Hosts a not-yet-ported
// SwiftUI view inside the native shell with the environment it expects.
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
enum SwiftUIBridge {
    static func environment<V: View>(_ view: V) -> some View {
        view
            .environmentObject(PlayerService.shared)
            .environmentObject(AccountStore.shared)
            .environmentObject(SettingsManager.shared)
            .environmentObject(ToastCenter.shared)
            .environmentObject(NowPlayingArtworkStore.shared)
            .environment(\.openDestination, { AppRouter.shared.open($0) })
            .environment(\.openLogin, { AppRouter.shared.openLogin() })
            .environment(\.presentSettingsSheet, { AppRouter.shared.presentSettings() })
            .tint(Theme.accent)
    }

    #if os(macOS)
    static func controller<V: View>(_ view: V) -> NSViewController {
        let host = NSHostingController(rootView: environment(view))
        host.sizingOptions = []
        return host
    }
    #else
    static func controller<V: View>(_ view: V) -> UIViewController {
        // Shelves clip to the window's horizontal safe area (landscape).
        let host = UIHostingController(rootView: environment(view).publishesWindowHorizontalInsets())
        host.view.backgroundColor = .clear
        return host
    }
    #endif
}
