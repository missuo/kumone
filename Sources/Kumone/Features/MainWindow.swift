// iPad's SwiftUI main window. The macOS window is native AppKit
// (`MainWindowController`, `MainShellViewController`).
#if os(iOS)
import SwiftUI

struct MainWindow: View {
    private let externalPath: Binding<[Destination]>?
#if os(macOS)
    @Environment(\.openWindow) private var openWindow
#endif
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var toasts: ToastCenter

    /// Whether the main window is on screen at all — the page is put away
    /// while it is not (miniaturised or hidden), see the overlay below.
    @ObservedObject private var windowVisibility = MainWindowVisibility.shared

    #if os(macOS)
    @StateObject private var artworkStore = NowPlayingArtworkStore()
    #else
    @EnvironmentObject private var artworkStore: NowPlayingArtworkStore
    #endif
    @State private var selection: SidebarItem = .home
    @State private var localPath: [Destination] = []
    @State private var showLogin = false
    @State private var mainColumnGeometry = MainColumnGeometry()
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var nowPlayingChromeHidden = false
    @State private var nowPlayingChromeTask: Task<Void, Never>?

    init(path: Binding<[Destination]>? = nil) {
        externalPath = path
    }

    private var path: [Destination] {
        get { externalPath?.wrappedValue ?? localPath }
        nonmutating set {
            if let externalPath {
                externalPath.wrappedValue = newValue
            } else {
                localPath = newValue
            }
        }
    }

    private var pathBinding: Binding<[Destination]> {
        externalPath ?? $localPath
    }

    /// The split between sidebar and page. On macOS the sidebar is a fixed
    /// panel and the page slides over it (see `MacSidebarShell`); iPad keeps
    /// the system split view.
    @ViewBuilder
    private var splitLayout: some View {
        #if os(macOS)
        MacSidebarShell(goBack: path.isEmpty ? nil : {
            guard !path.isEmpty else { return }
            path.removeLast()
        }) {
            SidebarView(selection: $selection, showLogin: $showLogin)
        } detail: {
            measuredDetail
        } tint: {
            if settings.showMainWindowAmbientBackground {
                MainWindowAmbientBackground(
                    colors: artworkStore.colors,
                    intensity: settings.mainWindowAmbientBackgroundIntensity
                )
            }
        }
        #else
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(selection: $selection, showLogin: $showLogin)
                .navigationSplitViewColumnWidth(min: 200, ideal: Theme.Layout.sidebarWidth, max: 280)
        } detail: {
            measuredDetail
        }
        .navigationSplitViewStyle(.balanced)
        .overlay(alignment: .trailing) {
            if settings.showMainWindowAmbientBackground {
                MainColumnAmbientOverlay(
                    geometry: mainColumnGeometry,
                    colors: artworkStore.colors,
                    intensity: settings.mainWindowAmbientBackgroundIntensity
                )
            }
        }
        #endif
    }

    private var measuredDetail: some View {
        detailStack
            .onGeometryChange(for: MainColumnGeometry.Layout.self) { proxy in
                MainColumnGeometry.Layout(frame: proxy.frame(in: .named("mainWindow")))
            } action: { layout in
                mainColumnGeometry.update(layout)
            }
    }

    var body: some View {
        splitLayout
        .coordinateSpace(name: "mainWindow")
        .toolbar {
            if nowPlayingChromeHidden {
                // Immersive now-playing page: the real items step aside (the
                // sidebar toggle is hidden by the coordinator; `.toolbar(
                // removing:)` is a no-op for the toggle the split view
                // injects), but a 1pt clear placeholder keeps the NSToolbar
                // alive. SwiftUI tears the whole toolbar — and with it the
                // taller titlebar that parks the window buttons at their home
                // position — down when its last item leaves (#128).
                #if os(macOS)
                if #available(macOS 26.0, *) {
                    ToolbarItem(placement: .automatic) {
                        Color.clear.frame(width: 1, height: 1)
                    }
                    // Without this, macOS 26 wraps the 1pt item in a Liquid
                    // Glass capsule: a thin white bar beside the window
                    // buttons, over the page.
                    .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .automatic) {
                        Color.clear.frame(width: 1, height: 1)
                    }
                }
                #else
                ToolbarItem(placement: .automatic) {
                    Color.clear.frame(width: 1, height: 1)
                }
                #endif
            } else {
                #if os(macOS)
                // The first item, beside the window buttons: it stays put
                // whether the sidebar is open or not.
                // Page navigation lives at the detail's leading edge, leaving
                // the sidebar toggle fixed beside the window buttons.
                if #available(macOS 26.0, *) {
                    ToolbarItem(placement: .navigation) {
                        SidebarToggleButton()
                    }
                    // Plain icons over the page, as the split view drew them.
                    .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .navigation) {
                        SidebarToggleButton()
                    }
                }
                #endif
                #if os(macOS)
                if #available(macOS 26.0, *) {
                    // The window title is hidden (the page draws its own), and
                    // with it went the flexible space that kept the search
                    // field at the trailing end.
                    ToolbarSpacer(.flexible)
                } else {
                    // ToolbarSpacer is macOS 26+. On Sequoia the same title
                    // removal packs the search field next to the sidebar
                    // toggle, so it overflows the sidebar and covers the
                    // page title (#188). A Spacer toolbar item is the
                    // system flexible space.
                    ToolbarItem(id: "kumone.flexibleSpace") {
                        Spacer()
                    }
                }
                #endif
                if #available(macOS 26.0, iOS 26.0, *) {
                    ToolbarItem(placement: .primaryAction) {
                        SearchFieldView { query in
                            path.append(Destination.search(query))
                        }
                    }
                    // Hide the Liquid Glass shared toolbar background behind the
                    // custom capsule search field, else it double-backgrounds on
                    // macOS 26 (dropped by #86's toolbar rewrite, restored here).
                    .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .primaryAction) {
                        SearchFieldView { query in
                            path.append(Destination.search(query))
                        }
                    }
                }
            }
        }
        #if os(macOS)
        // Immersive now-playing page: its real toolbar items (sidebar toggle,
        // title, search field) step aside, and a placeholder keeps the
        // NSToolbar — and the titlebar height that positions the window
        // buttons at the home position — alive (#128). Only full screen drops
        // the toolbar itself, where the system would otherwise pin it over the
        // page. Keep the single main window alive on Cmd+W / red button so the
        // Dock icon can always bring it back (#60/#63/#66/#70).
        .background(
            MainWindowConfigurator(
                chromeConfiguration: MainWindowChromeConfiguration(
                    toolbarItemsHidden: nowPlayingChromeHidden
                ),
                toolbarHidden: nowPlayingChromeHidden,
                toolbarItemsFaded: player.showNowPlaying
            )
        )
        #endif
        .playerChrome(geometry: mainColumnGeometry)
        #if os(macOS)
        .modifier(OfflinePlaybackAlert(player: player, onDownloads: { openDestination(.downloaded) }))
        .modifier(MeteredDownloadAlert())
        #endif
        .environment(\.openLogin, { showLogin = true })
        .environment(\.openDestination, openDestination)
        #if os(macOS)
        .modifier(PlaybackLifecycle())
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .showDownloadedMusic)) { _ in
            player.showNowPlaying = false
            selection = .downloaded
            path = []
        }
        #if os(macOS)
        .environmentObject(artworkStore)
        #endif
        .task {
#if os(macOS)
            // Keep this action in the app delegate: when the user closes the
            // last WindowGroup window, there is no view left to receive a
            // Dock reopen event directly.
            AppDelegate.shared?.openMainWindow = { openWindow(id: "main") }
            artworkStore.setArtworkNeeded(needsCurrentArtwork)
            // The page can be up from the start (restored with the player
            // state), and then `onChange` never sees it open: its toolbar
            // items must step aside all the same, or the sidebar toggle sits
            // over the page's collapse chevron and takes its clicks.
            if player.showNowPlaying { nowPlayingChromeHidden = true }
#endif
            DesktopLyricsController.shared.sync(with: settings.showDesktopLyrics)
            await DownloadManager.shared.start()
            if KumonePaths.isOfflineUITest { selection = .downloaded }
            await account.bootstrap()
        }
        .onChange(of: settings.showDesktopLyrics) { _ in
            DesktopLyricsController.shared.sync(with: settings.showDesktopLyrics)
        }
        #if os(macOS)
        .onChange(of: settings.showMainWindowAmbientBackground) { _ in
            artworkStore.setArtworkNeeded(needsCurrentArtwork)
        }
        // Warm the cover as soon as a track loads: the now-playing page only
        // slides in smoothly when the artwork is already in memory.
        .onChange(of: player.hasCurrentTrack) { _ in
            artworkStore.setArtworkNeeded(needsCurrentArtwork)
        }
        #endif
        .onChange(of: player.showNowPlaying) { _ in
            #if os(macOS)
            artworkStore.setArtworkNeeded(needsCurrentArtwork)
            nowPlayingChromeTask?.cancel()
            if player.showNowPlaying {
                // Swap the toolbar's items (search field, sidebar toggle) for
                // a placeholder once the rising page covers them — snapping
                // them away at once reads as a glitch above the page. The
                // page's title is part of the page and is simply covered.
                // The window buttons stay: this page is the whole window, so
                // they are its only way to close, dock or zoom it (#128).
                nowPlayingChromeTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    nowPlayingChromeHidden = true
                }
            } else {
                nowPlayingChromeHidden = false
            }
            #endif
        }
        .sheet(isPresented: $showLogin) {
            LoginSheet()
        }
        .overlay {
            // The page is put away while the window is off screen
            // (miniaturised or ordered out): the vinyl, lyrics and cover it
            // holds together add up to tens of megabytes, and rebuilding the
            // page takes a single frame when the window comes back. The
            // player state — and the page on restore — is untouched.
            #if os(macOS)
            // The container spans the whole window, the toolbar's band
            // included. The page's own `ignoresSafeArea` does not reach the
            // band while its transition runs, so it rose with the band above
            // it still showing the page underneath (title, tint) and snapped
            // over it only when the slide ended.
            ZStack {
                if player.showNowPlaying, windowVisibility.isOnScreen {
                    NowPlayingView(onOpenDestination: openDestination)
                        .environmentObject(artworkStore)
                        .background(ArrowCursorOverride())
                        // Resolve the slide at the page boundary, including artwork
                        // inserted asynchronously while the transition is running.
                        .geometryGroup()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .ignoresSafeArea()
            #else
            if player.showNowPlaying, windowVisibility.isOnScreen {
                NowPlayingView(onOpenDestination: openDestination)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            #endif
        }
        .overlay(alignment: .top) {
            if let toast = toasts.current {
                ToastView(toast: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 12)
            }
        }
        .animation(AppAnimation.smooth, value: player.showNowPlaying)
        .animation(.spring(duration: 0.3), value: toasts.current)
    }

    private var detailStack: some View {
        NavigationStack(path: pathBinding) {
            rootView
                .playerContentInset()
                .appDestinations()
        }
        .onChange(of: selection) { _ in
            path = []
        }
    }

    private func openDestination(_ destination: Destination) {
        #if os(macOS)
        guard player.showNowPlaying else {
            path.appendIfNotCurrent(destination)
            return
        }

        withAnimation(AppAnimation.smooth, completionCriteria: .removed) {
            player.showNowPlaying = false
        } completion: {
            path.appendIfNotCurrent(destination)
        }
        #else
        player.showNowPlaying = false
        path.appendIfNotCurrent(destination)
        #endif
    }

    @ViewBuilder
    private var rootView: some View {
        switch selection {
        case .downloaded:
            DownloadedMusicView()
        case .home:
            HomeView()
        case .explore:
            ExploreView()
        case .fm:
            FMView()
        case .search:
            // iPad search entry: SearchView's `.searchable` bar surfaces in the
            // detail nav bar (the desktop toolbar search field doesn't render on
            // iPad). (#59)
            NativeDestinationView(destination: .search(""))
        case .likedSongs:
            if let playlist = account.likedSongsPlaylist {
                PlaylistDetailView(playlistID: playlist.id, isLikedList: true)
                    .id(playlist.id)
            } else {
                loginPrompt
            }
        case .daily:
            DailySongsView()
        case .recents:
            RecentsView()
        case .collections:
            CollectionsView()
        case .cloud:
            CloudView()
        case .playlist(let id):
            PlaylistDetailView(playlistID: id)
                .id(id)
        }
    }

    private var loginPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: "heart.circle")
                .font(.system(size: 48))
                .foregroundStyle(.tertiary)
            Text("登录后查看你喜欢的音乐")
                .font(.headline)
            Button("登录") { showLogin = true }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    #if os(macOS)
    private var needsCurrentArtwork: Bool {
        settings.showMainWindowAmbientBackground || player.hasCurrentTrack
    }
    #endif
}

// MARK: - Search field

struct SearchFieldView: View {
    let onSubmit: (String) -> Void

    @State private var text = ""
    @State private var placeholder = String(localized: "搜索音乐、歌手、专辑")
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($focused)
                .frame(width: 168)
                .onSubmit {
                    let query = text.trimmingCharacters(in: .whitespaces)
                    let effective = query.isEmpty ? placeholderQuery : query
                    guard !effective.isEmpty else { return }
                    onSubmit(effective)
                    focused = false
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.primary.opacity(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(focused ? 0.18 : 0.08), lineWidth: 1))
        #if os(macOS)
        // Keep the capsule off the window's rounded top-right corner (#88).
        .padding(.trailing, 8)
        #endif
        .animation(AppAnimation.quick, value: focused)
        .task {
            if let keyword = try? await MusicAPI.searchDefaultKeyword(), !keyword.isEmpty {
                placeholder = keyword
                placeholderQuery = keyword
            }
        }
    }

    @State private var placeholderQuery = ""
}
#endif
