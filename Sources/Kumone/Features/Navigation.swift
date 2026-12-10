import SwiftUI

extension Notification.Name {
    static let showDownloadedMusic = Notification.Name("Kumone.showDownloadedMusic")
}

private struct OpenLoginKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct OpenDestinationKey: EnvironmentKey {
    static let defaultValue: (Destination) -> Void = { _ in }
}

private struct PresentSettingsSheetKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var openLogin: () -> Void {
        get { self[OpenLoginKey.self] }
        set { self[OpenLoginKey.self] = newValue }
    }

    /// iOS: presents the Settings sheet from the app's root view. A sheet
    /// presented from inside a tab is re-hosted when the tab view updates,
    /// which reset its navigation (a pushed page popped back to the root).
    var presentSettingsSheet: () -> Void {
        get { self[PresentSettingsSheetKey.self] }
        set { self[PresentSettingsSheetKey.self] = newValue }
    }

    var openDestination: (Destination) -> Void {
        get { self[OpenDestinationKey.self] }
        set { self[OpenDestinationKey.self] = newValue }
    }
}

struct PlayerChromeModifier: ViewModifier {
    @EnvironmentObject private var player: PlayerService
    let geometry: MainColumnGeometry

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                MainColumnPlayerBar(geometry: geometry)
            }
            .overlay(alignment: .trailing) {
                rightPanel
            }
            .animation(AppAnimation.standard, value: player.activePanel)
    }

    @ViewBuilder
    private var rightPanel: some View {
        if let panel = player.activePanel {
            Group {
                switch panel {
                case .lyrics:
                    LyricsPanel()
                case .queue:
                    QueuePanel()
                }
            }
            .padding(.top, 12)
            .padding(.bottom, Theme.Layout.playerChromeClearance + 10)
            .padding(.trailing, 16)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }
}

private struct MainColumnPlayerBar: View {
    @ObservedObject var geometry: MainColumnGeometry

    var body: some View {
        PlayerBar().frame(width: geometry.layout.width)
    }
}

enum SidebarItem: Hashable {
    case downloaded
    case home
    case explore
    case fm
    case search
    case likedSongs
    case daily
    case recents
    case collections
    case cloud
    case playlist(Int)
}

enum Destination: Hashable {
    case downloaded, downloadTasks
    case playlist(Int)
    case radarPlaylist(Int)
    case album(Int)
    case artist(Int)
    case daily
    case toplists
    case recents
    case collections
    case cloud
    case search(String)
}

/// A link to a navigation destination that works in any host: it routes
/// through `\.openDestination`, so a page hosted outside a SwiftUI
/// `NavigationStack` (the native shells) still pushes. Drop-in for
/// `NavigationLink(value:)`.
struct DestinationLink<Label: View>: View {
    let value: Destination
    @ViewBuilder let label: () -> Label
    @Environment(\.openDestination) private var openDestination

    init(value: Destination, @ViewBuilder label: @escaping () -> Label) {
        self.value = value
        self.label = label
    }

    var body: some View {
        Button { openDestination(value) } label: { label() }
            .buttonStyle(.plain)
    }
}

extension Array where Element == Destination {
    mutating func appendIfNotCurrent(_ destination: Destination) {
        guard last != destination else { return }
        append(destination)
    }
}

/// Registers all shared navigation destinations on a stack.
struct DestinationsModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: Destination.self) { destination in
            Group {
                switch destination {
                case .downloaded:
                    DownloadedMusicView()
                case .downloadTasks:
                    DownloadTasksView()
                case .playlist(let id):
                    PlaylistDetailView(playlistID: id)
                case .radarPlaylist(let id):
                    PlaylistDetailView(playlistID: id, recommendationContext: .radar)
                case .album(let id):
                    AlbumDetailView(albumID: id)
                case .artist(let id):
                    ArtistDetailView(artistID: id)
                case .daily:
                    DailySongsView()
                case .toplists:
                    ToplistsView()
                case .recents:
                    RecentsView()
                case .collections:
                    CollectionsView()
                case .cloud:
                    CloudView()
                case .search:
                    NativeDestinationView(destination: destination)
                }
            }
            .playerContentInset()
            #if os(macOS)
            // The main window draws navigation beside the detail title
            // (`PageNavigationBand`), keeping the sidebar toggle fixed.
            .navigationBarBackButtonHidden(true)
            #endif
        }
    }
}

extension View {
    func playerChrome(geometry: MainColumnGeometry) -> some View {
        modifier(PlayerChromeModifier(geometry: geometry))
    }

    /// Pages clear the floating player bar with an explicit trailing
    /// `PlayerClearanceSpacer` in their scroll content; safeAreaPadding
    /// proved unreliable inside navigation stacks (#12).
    func playerContentInset() -> some View {
        self
    }

    func appDestinations() -> some View {
        modifier(DestinationsModifier())
    }
}

/// Trailing spacer for scrollable pages so the last row clears the
/// floating player bar.
struct PlayerClearanceSpacer: View {
    @EnvironmentObject private var player: PlayerService

    var body: some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            // On iOS 26+, the native tab bar and its bottom accessory expand
            // the content safe area; keep only the breathing margin.
            Color.clear.frame(height: Theme.Layout.scrollBreathingMargin)
        } else {
            // On iOS < 26 the native shell sets `additionalSafeAreaInsets` for
            // the floating tab bar and mini player (and the iPad player bar),
            // so only the margin above the chrome is left to add here.
            Color.clear.frame(height: Theme.Layout.FloatingChrome.extraPadding)
        }
        #else
        Color.clear.frame(
            height: Theme.Layout.playerChromeClearance + Theme.Layout.scrollBreathingMargin
        )
        #endif
    }
}

/// A native page shown inside a SwiftUI navigation stack (the legacy
/// SwiftUI window), for destinations that are no longer SwiftUI views.
struct NativeDestinationView: View {
    let destination: Destination

    var body: some View {
        Host(destination: destination).ignoresSafeArea()
    }

    #if os(macOS)
    private struct Host: NSViewControllerRepresentable {
        let destination: Destination
        func makeNSViewController(context: Context) -> NSViewController { DestinationControllers.make(destination) }
        func updateNSViewController(_ controller: NSViewController, context: Context) {}
    }
    #else
    private struct Host: UIViewControllerRepresentable {
        let destination: Destination
        func makeUIViewController(context: Context) -> UIViewController { DestinationControllers.make(destination) }
        func updateUIViewController(_ controller: UIViewController, context: Context) {}
    }
    #endif
}
