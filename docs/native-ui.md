# Native UI (AppKit / UIKit) — conventions for the SwiftUI rewrite

Goal: the app ships with **zero SwiftUI**. macOS UI is AppKit, iOS UI is UIKit.
Look and behaviour stay as close as possible to the SwiftUI version they
replace (same metrics, colors, fonts, corner radii, spacing, animations,
copy, accessibility labels). No jank, no overlapping views, no layout loops.

## Migration model

The rewrite is incremental so the app builds and runs at every step:

1. The native shells (macOS window controller, iOS scene/tab bar) replace the
   SwiftUI `App`/`Scene` code first.
2. Pages not yet ported are hosted through `NativeUI/SwiftUIBridge.swift`
   (`SwiftUIBridge.controller(SomeView())`), which injects every environment
   object and environment closure the SwiftUI views expect.
3. Porting a page = write the native controller(s), switch its case in
   `NativeUI/DestinationControllers.swift` (or wherever the shell hosts it),
   delete the SwiftUI file(s) once nothing references them.
4. When the last SwiftUI view is gone, `SwiftUIBridge.swift` is deleted and
   `import SwiftUI` must not appear anywhere in `Sources/` or `ios/`
   (Core files that only borrowed SwiftUI types such as `ColorScheme`,
   `Color`, `KeyboardShortcut` switch to their own or platform types).

## File layout

- Keep each feature in its existing folder (`Features/Home`, `Features/Player`, …).
- Platform UI lives in separate files wrapped entirely in one condition:
  `HomeViewController+Mac.swift` → `#if os(macOS) … #endif`,
  `HomeViewController+iOS.swift` → `#if os(iOS) … #endif`.
- Platform-neutral logic a page needs (loading state, sorting, formatting)
  goes in a plain `…Model.swift` (`@MainActor final class …: ObservableObject`)
  shared by both platforms. Reuse existing models/services; don't fork logic.
- Shared native building blocks go in `Sources/Kumone/NativeUI/`
  (`NativeUI/Mac/…`, `NativeUI/iOS/…` for platform-only ones).

## macOS shell (native)

- Entry: `KumoneApp.main()` → `AppDelegate` (`KumoneApp.swift`); menus in
  `MainMenu+Mac.swift`; menu bar player / Settings window in
  `MenuBarPlayerController+Mac.swift`.
- Window: `MainWindowController` (toolbar: sidebar toggle + search) →
  `MainRootViewController` (first-launch gate) → `MainShellViewController`
  (sidebar panel, page column, now-playing overlay, toasts, alerts).
- Pages live in `PageStackController`; the root comes from the sidebar
  selection, pushes from `AppRouter.shared.open(_:)` via
  `DestinationControllers.make`. Bridged pages go through
  `SwiftUIBridge.page(_:)`, which forwards `NavigationLink(value:)` pushes to
  the router and bridges `navigationTitle` to the window title for the band.
  A native page sets `title` instead.
- Scrollable pages start below the 52pt title band (the stack's frame does
  that) and still need the player-chrome clearance at the bottom.
- Reusable AppKit pieces: `NativeUI/Mac/` (`ArtworkImageView`,
  `GlassBackgroundView`, `PressableControl` / `IconButton`, `BadgeLabel`,
  `CapsuleSearchField`, `MacViewSupport`, `KaraokeLineView` →
  `NativeKaraokeLineView`: a lyric line with furigana, optional romaji above /
  translation below, and the karaoke wipe as mask rectangles over a
  pre-rendered line, driven by `progress` 0…1 or its own display link via
  `wipeSource`; timing in `KaraokeWipe`), plus `ScrubberView` in
  `PlayerBarView+Mac.swift`, `AvatarView` in `SidebarViewController+Mac.swift`,
  `OutputDevicePanelController.present(relativeTo:)` (the output-device
  popover) and `ClosureMenuItem` (`MenuBarPlayerViewController+Mac.swift`).
- Now Playing (native): `NowPlayingViewController` (`Features/Player/
  NowPlayingViewController+Mac.swift`), presented by `NowPlayingOverlay`
  (`MainWindowOverlays+Mac.swift`), which prebuilds the page once the app
  settles and keeps a closed page parked for the next opening. Its pieces:
  `LyricsListView` (`LyricsListView+Mac.swift` — the virtualised synced
  lyrics list, `Metrics.nowPlaying` / `.panel`, karaoke wipe, user-scroll
  hold, click-to-seek, `lyricsFontScale`; `LyricsFeed` is the lyrics + cursor
  source it and the panels share), `NowPlayingControls+Mac.swift`
  (`NowPlayingCircleButton`, `NowPlayingPlayButton`, `NowPlayingRouteButton`,
  `NowPlayingScrubberView`, `TrackLinksView`, `ColumnSwitchView`,
  `NSTextField.textSize`), the vinyl `TurntableView`
  (`Vinyl/VinylTurntableView+Mac.swift`, bitmaps from the platform-neutral
  `Vinyl/VinylDrawing.swift`), and the right-hand panels
  `LyricsPanelViewController` / `QueuePanelViewController(style:)`
  (`Panels+Mac.swift`; `.popover` is the page's queue button, #187).
  `np:<command>` debug hooks (`NowPlayingDebugHooks`) drive it — demo
  lyrics, active line, paused playhead, mode, column, queue, size, Esc —
  and every open prints `PACING build …` (main-thread cost before the slide).

- Settings window (⌘,): `SettingsWindowController` (`Features/Pages/
  SettingsWindowController+Mac.swift`) — a fixed 520×620 window whose
  `SettingsNavigationController` pushes sub-pages (存储空间, 快捷键, a custom
  source) with a toolbar back button. Grouped forms are built from
  `NativeUI/Mac/SettingsForm+Mac.swift` (`FormScrollView`, `FormSection`,
  `FormControlRow` / `FormCaptionRow` / `FormValueRow` / `FormNavigationRow`,
  `FormSwitch`, `FormPopUp`, `FormButton`): SwiftUI's `.formStyle(.grouped)`
  metrics; hide a row with `isHidden` and separators/sections follow.
  `ShortcutRecorderButton` is the key recorder the app delegate's key
  monitor feeds while it records. The login sheet is `LoginViewController`
  over the shared `LoginModel`; `SyncedLoginButtonsView` and
  `PlaybackHandoffListView` (`Features/Sync/`) are reusable.
- Native macOS extras: menu bar popover (`MenuBarPlayerViewController`),
  desktop lyrics (`DesktopLyrics.swift`, a nonactivating `KeylessPanel` —
  keep it that way, #187/#234), AutoMix debug window
  (`AutoMixDebugViewController`, DEBUG).
- DEBUG builds launched with `KUMONE_DEBUG_HOOKS=1` accept distributed
  notifications (`app.kumone.debug`, or `app.kumone.debug.<name>` with
  `KUMONE_DEBUG_HOOKS_CHANNEL=<name>` — use your own when several dev
  instances run on one Mac, or they all obey one command) to drive the
  shell and snapshot windows without clicks (including `snapshot-menubar:`,
  `snapshot-lyrics:`, `lyrics-demo:`, `devices-open`, `snapshot-class:`,
  `automix-open`, `front-size:`, the search/comments hooks — see the list on
  `MacShellDebugHooks`; `KUMONE_DEBUG_HOOKS_CHANNEL=<name>` keeps parallel dev
  instances from answering each other's notifications);

  `automix-open`, `front-size:`, `settings-push:storage|shortcuts|source`,
  `settings-scroll:<y>`, `source-import:<path.js>`, `login-mode:` — see the
  list on `MacShellDebugHooks`; `snapshot-class:SettingsWindow:<png>` grabs
  the Settings window);
  `KUMONE_DEBUG_MATERIALS=1`
  swaps Liquid Glass for materials so offscreen snapshots show content.

## Search, links and comments (native)

- Search page: `SearchViewController` (+Mac/+iOS) over `SearchViewModel`
  (`Features/Pages/SearchViewModel.swift`: tabs, loading, `play(_:)`),
  `SearchHistoryStore` (UserDefaults `search.history`, 20 entries) and
  `HotSearchStore` (`MusicAPI.hotSearches()`, hidden live by
  `SettingsManager.showHotSearch`, #101). Submitting goes through
  `SearchSubmission.submit(_:openSearch:)`: a pasted link opens instead (#160),
  other text is remembered and searched. macOS: the 单曲 tab embeds the shared
  `TrackListController`; 综合/grids use the minimal `Search*Item`s in
  `NativeUI/Mac/SearchResultViews+Mac.swift` (to be unified with the browse
  cards).
- Suggestions (#238): macOS `SearchSuggestionsController`
  (`NativeUI/Mac/SearchSuggestionsPanel+Mac.swift`) hangs a never-key child
  panel under `CapsuleSearchField` (↑/↓/Return/Esc through the field's
  `commandHandler`); iOS shows them in the search controller's results.
  Both read `SearchSuggestionsModel`.
- Links (#160): `MusicLinkOpener` (NativeUI) resolves text/URLs with
  `MusicLinkResolver` and opens playlists/albums/artists through `AppRouter`,
  plays songs, and opens a podcast's page (an episode link also plays the
  episode, #133). `kumone://` is registered in `ios/Config/Info.plist` and in the
  Info.plist `Scripts/build-app.sh` writes; `AppDelegate.application(_:open:)`
  / the iOS scene delegate hand URLs to it.
- Comments: `SongCommentsViewController(track:style:content:)` (+Mac/+iOS) over
  `SongCommentsContent` (推荐/最热/最新, paging, likes) and
  `CommentFloorContent` (a comment's replies). `.sheet` is the comments sheet
  (`SongCommentsPresenter.present(track:from:)`); `.embedded` is for the
  now-playing column/pager: add it as a child controller, one per song, set
  `isActive = true` when it is on screen (the first page loads then), and set
  `onShare` if the host must present the share card itself. The column's
  歌词|评论 switch is `RegularColumnSwitchView`. The share card is drawn by
  `CommentShareCard.render(_:scale:)` (Core Graphics, whole-point height so the
  last pixel row is painted); `CommentSharePresenter` shows it.

  `automix-open`, `front-size:`, `scroll:<y>` — see the list on
  `MacShellDebugHooks`). Several dev instances may run at once: launch with
  `KUMONE_DEBUG_HOOKS_ID=<id>` and prefix commands `<id>@` so only yours
  answers;
  `KUMONE_DEBUG_MATERIALS=1`
  swaps Liquid Glass for materials so offscreen snapshots show content.

## Podcasts (native, #133)

- `Destination.podcasts` → `PodcastsViewController` (+Mac/+iOS): 我的播客 (a
  grid of `CoverCardModel.radio` cards, every subscribed page up to 300; a
  sign-in prompt signed out), then 精选播客 / 热门播客 shelves. Sidebar 我的
  (macOS, iPad) and the iPhone 我的 tab link to it. Data: `PodcastsPageModel`
  (`Features/Podcasts/PodcastPageModels.swift`).
- `Destination.radio(id)` → `PodcastRadioViewController`: header (cover, host,
  counts, description → popover/sheet, 播放全部 / 订阅 / ⋯ share), 节目 with
  正序/倒序, episodes as `TrackListController(style: .episode)` with
  `detailTexts` (date · plays), paged by the shared `PagingFooterView`.
  `PodcastRadioPageModel` wraps `PodcastRadioModel` and the subscription.
- Episodes are `Track`s with `programID` and `radioID`: `podcastRadioID`
  opens their podcast, `playerSubtitle` names it in the player chrome, their
  comments use the episode thread (`MusicAPI.commentThread(for:)`), and
  `TrackMenuBuilder` gives them the episode menu (下一首播放, 添加到播放队列
  → `PlayerService.addToQueue`, 查看评论, 查看播客, links). Search has a 播客
  tab. Debug hooks: `select:podcasts`, `push:radio:<id>`, `radio-order:asc`,
  `program-comments:<id>`, `play-radio:<id>`; iOS `KUMONE_DEBUG_START=
  library/podcasts`, `library/radio:<id>`.

## Browse cards, shelves and grids (NativeUI)

Shared by the browse pages (推荐, 精选, 漫游, artist, 我的收藏, 排行榜) and meant
for any page showing playlists, albums or artists (e.g. search results):

- Models (`NativeUI/BrowseCards.swift`): `CoverCardModel` (`.playlist(_:)`,
  `.album(_:subtitle:)`, `.toplist(_:)`), `ArtistCardModel`,
  `FeatureCardModel`; `CardActions.play(_:)` / `.open(_:)` start playback
  or the home feature cards. Models are `Hashable` diffable identifiers.
- macOS (`NativeUI/Mac/`): `CoverCardView` / `CoverCardItem` /
  `CenteredCoverCardItem` (hover play button, ▶︎ badge, caption),
  `ArtistCardView` / `ArtistCardItem`, `FeatureCardView`, `ShelfView`
  (header + sideways `NSCollectionView`; `setCovers` / `setArtists`),
  `SectionHeaderView` (chevron action, trailing accessory link),
  `HorizontalScrollView` (hands vertical wheel gestures to the page),
  `CardGridLayout` (adaptive `CardGrid` columns for `NSCollectionView`),
  `ChipBar`, `PageScrollView` (a vertical stack page with the player
  clearance), `ShimmerView`, `StateMessageView`, `GradientCapsuleButton`,
  `SoftCapsuleButton`.
- iOS (`NativeUI/iOS/`): `CoverCardCell`, `ArtistCardCell`,
  `FeatureCardCell`, `ChipCell`, `SectionHeaderView` (supplementary),
  `BrowseLayout.shelf/grid/single` (compositional sections; orthogonal
  shelves), `IOSPageMetrics` (bottom clearance, safe-area pinning so shelves
  clip at the content edge), `ShimmerView`, `StateMessageView(Cell)`,
  `GradientCapsuleButton`, `SoftCapsuleButton`.
- Song lists on these pages (artist 热门单曲, 全部歌曲) are the shared
  `TrackListController`, with the page chrome as its header / footer.

## Song lists (both platforms)

Every page that lists songs uses `TrackListController` (`NativeUI/Mac/TrackList+Mac.swift`,
`NativeUI/iOS/TrackList+iOS.swift`, same API; the doc comment at the top of
each file is the reference). It is a diffable `NSTableView` / `UICollectionView`
whose first row is the page's header view and last row its footer
(`setHeader(_:insets:)`, `setFooter(_:insets:)`, `headerDidChange()`), with
the player-chrome clearance after the footer. Give it the songs
(`setTracks(_:queue:)`), `source`/`context` for playback, `privileges`
(greyed rows) and the optional `removableFromPlaylistID` / `onRemoved`,
`onRecommendationReplaced`, `trailingTexts`, `isSelecting` (multi-select
mode). Rows, hover/selection, the song context menu (`TrackMenuBuilder`,
data in `NativeUI/TrackListSupport.swift`), download buttons
(`TrackDownloadControl`, `CollectionDownloadControl`, logic in
`NativeUI/DownloadControlModels.swift`), 收藏到歌单 (`AddToPlaylistController`)
and share links (`ShareLinks`, `presentShare`) come with it. Page logic
(loading, play-all, subscribe) for the playlist, album, daily, recents and
downloads pages lives in `Features/Detail/DetailPageModels.swift`.
macOS page pieces: `NativeUI/Mac/PageComponents+Mac.swift` (state views,
skeletons, capsule buttons, `ListSearchField`) and `DetailHeader+Mac.swift`.

DEBUG hooks for lists (macOS): `push:page:<daily|recents|cloud|downloaded|tasks>`,
`push:radar:<id>`, `scroll:<y>`, `tracklist:<select|menu:<row>|play:<row>|hover:<row>|rows:<row>|add:<row>>`.
`KUMONE_DEBUG_CHANNEL=<name>` makes an instance listen on `app.kumone.debug.<name>`
so parallel dev instances don't receive each other's commands.
iOS (DEBUG): launch with `KUMONE_DEBUG_OPEN=playlist:<id>` (or `album:`, `radar:`,
`daily`, `recents`, `cloud`, `downloaded`, `tasks`) to open that page, plus
`KUMONE_DEBUG_SEARCH=<text>` to reveal its in-list search (`IOSDebugLaunch`).

## State and updates

- Services stay as they are (`PlayerService.shared`, `AccountStore.shared`,
  `SettingsManager.shared`, `ToastCenter.shared`, `DownloadManager.shared`,
  `NowPlayingArtworkStore.shared`, …) — `ObservableObject`s with `@Published`.
- Observe with Combine (`NativeUI/Observation.swift`):
  `player.$isPlaying.sinkDistinctOnMain { [weak self] in self?.apply($0) }.store(in: &bag)`.
  `@Published` fires in `willSet`: use the value passed in, don't read the
  property back. For views depending on many properties use
  `coalescedChanges(of: a, b) { … }` which runs once per main-queue turn.
- Never rebuild a whole view hierarchy on every change; update only what
  changed. Lists use diffable data sources (`NSTableViewDiffableDataSource` /
  `NSCollectionViewDiffableDataSource` / `UICollectionViewDiffableDataSource`)
  or `reloadData(forRowIndexes:)`; never reload a full list on a progress tick.
- High-frequency updates (playback progress, lyrics highlight, spectrum,
  vinyl rotation) use `CADisplayLink` / `CVDisplayLink`-free
  `NSView.displayLink(target:selector:)` (macOS 14+) or a `CADisplayLink`
  (iOS), and touch only layer properties or a single label.
- Async loading: `Task { @MainActor in … }` owned by the controller, cancelled
  in `viewDidDisappear`/`deinit` as appropriate, guarded against stale results.
- Navigation from pages: `AppRouter.shared.open(.album(id))`,
  `AppRouter.shared.openLogin()`, `AppRouter.shared.presentSettings()`.

## Layout

- Programmatic Auto Layout (anchors) and stack views; no storyboards/xibs.
- Lists/grids: `NSTableView` (view-based, `usesAutomaticRowHeights` only when
  needed) / `NSCollectionView` with compositional layout on macOS;
  `UICollectionView` compositional layout (list configuration for track
  lists) on iOS. Cells are reused; image loads are cancelled on reuse.
- Images go through `ImageCache.shared` (decode off the main thread; cached
  callback first). Use one reusable `ArtworkImageView` (NativeUI) everywhere.
- Scrollable pages leave room for the floating player chrome exactly as the
  SwiftUI `PlayerClearanceSpacer` did (`Theme.Layout.playerChromeClearance +
  scrollBreathingMargin` on macOS; iOS uses the tab bar/accessory safe area).
- Respect Dynamic Type on iOS where the SwiftUI version used text styles.
- Dark/light: use dynamic system colors or resolve per appearance
  (`viewDidChangeEffectiveAppearance` / `traitCollectionDidChange` or
  `registerForTraitChanges`). `SettingsManager.appearance` drives
  `NSApp.appearance` / `window.overrideUserInterfaceStyle`.

## Materials and glass

- macOS 26+: `NSGlassEffectView` where SwiftUI used `.glassEffect`; earlier:
  `NSVisualEffectView` (`.hudWindow`/`.popover`/`.sidebar` material as the
  SwiftUI `.ultraThinMaterial` looked). Sidebars use `.sidebar` material.
- iOS 26+: `UIVisualEffectView(effect: UIGlassEffect())`; earlier:
  `UIBlurEffect(style: .systemUltraThinMaterial)`.

## Animation

- macOS: `NSAnimationContext.runAnimationGroup` + `animator()`, or Core
  Animation on layer-backed views. iOS: `UIView.animate(springDuration:…)`
  / `UIViewPropertyAnimator`. Map `AppAnimation` tokens: quick 0.15 easeOut,
  standard 0.25 easeInOut, smooth 0.35 easeInOut, spring(response 0.35,
  damping 0.7), bouncy(0.4, 0.6), snappy(0.25, 0.8).
- Honour Reduce Motion (`Platform.isReduceMotionEnabled`).

## Verification (every change)

- macOS: `swift build` (whole package) must succeed; `swift test` must not add
  failures (three engine-smoke tests in `TransitionSegmentTests` /
  `PlaybackEngineSmoke` are timing-sensitive and already fail on main).
- iOS: `xcodebuild -workspace ios/KumoneIOS.xcworkspace -scheme KumoneIOS
  -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
  -derivedDataPath <your scratch dir> CODE_SIGNING_ALLOWED=NO build`.
- Look at what you built: run it and screenshot (macOS: isolated second
  instance — see below; iOS: `xcrun simctl` install/launch + `xcrun simctl io
  booted screenshot`). Compare against the SwiftUI original (build `main` if
  you need a reference) for spacing, clipping, overlap and dark mode.

### Running a macOS dev instance safely

The user's own Kumone keeps playing. Never launch the dev build with the real
HOME. Build the bundle with `Scripts/build-app.sh debug` (if it complains
about a missing `mlx.metallib`, copy `/Applications/Kumone.app/Contents/MacOS/mlx.metallib`
into `.build/debug/`), then run it as a second instance with
`HOME=<scratch dir>` (copy `~/Library/Application Support/Kumone` into it so
the account and playback state restore) plus
`-sync.enabled NO -settings.autoCheckUpdates NO -settings.showDesktopLyrics NO`.
`screencapture -l <windowid>` or `-R x,y,w,h` grabs it.

### Worktrees and the iOS build

`ios/KumoneIOSPackage` refers to the root package by its folder name
(`kumone`), so an iOS build only resolves from a checkout whose directory is
literally named `kumone`. Put extra worktrees at `…/<name>/kumone`
(e.g. `/Users/vincent/Projects/wt/home/kumone`).

### Screen-locked verification (macOS)

DEBUG builds launched with `KUMONE_DEBUG_HOOKS=1` accept distributed
notifications (`MacShellDebugHooks`) to switch pages, open Now Playing and
panels, change appearance, snapshot windows to PNG and hit-test points —
usable when the screen is locked and `screencapture` returns nothing.
`KUMONE_DEBUG_MATERIALS=1` swaps Liquid Glass for the older material so
in-app snapshots show content.

## iOS shell (UIKit)

- Entry: `ios/KumoneIOS/KumoneIOSApp.swift` (`AppDelegate` + `SceneDelegate`,
  declared in `ios/Config/Info.plist`'s scene manifest) creates
  `KumoneRootViewController` (`Features/KumoneRootViewController+iOS.swift`).
  The root owns the upstream gate, sheets (Settings, login, updater — always
  presented from the top of the presentation chain), toasts and the handoff
  banner, the offline/metered alerts, the appearance override, the scene
  lifecycle work and the `AppRouter` handlers.
- iPhone: `IOSPhoneShellController` (system tab bar + bottom accessory on iOS
  26, floating `GlassTabBarView` + mini player before, with
  `additionalSafeAreaInsets` so pages clear it). iPad:
  `IOSSplitShellController` (native `SidebarViewController`, the SwiftUI
  `PlayerBar`/panels hosted over the detail column for now).
- Pages push with `UINavigationController.pushDestination(_:)`; inside hosted
  SwiftUI pages use `DestinationLink(value:)` (not `NavigationLink(value:)`,
  which needs a SwiftUI `NavigationStack`).
- Now Playing: `NowPlayingCardController` — a full-screen card presented over
  everything, pulled down from anywhere (scroll views only when at their top)
  or swiped in from the left edge.
- Shared UIKit pieces in `NativeUI/iOS/`: `ArtworkImageView`,
  `GlassSurfaceView`, `IconButton`, `Haptics`, `ToastOverlayView` /
  `PassthroughView`, and `UIView+Layout` helpers.
- DEBUG launch hook: `SIMCTL_CHILD_KUMONE_DEBUG_START=<tab>[/<page>]`
  (`home/artist:6452`, `home/artistsongs:6452`, `home/toplists`,
  `library/collections`, `explore`, `fm`) opens a page at launch, so
  `xcrun simctl launch` + `io screenshot` work without UI automation. A fresh
  simulator skips the first-launch sums with
  `simctl spawn <udid> defaults write sb.moe.kumone-ios upstream.hosts -data 7b22617069223a3136332c2263646e223a3132367d`.

  `GlassSurfaceView`, `IconButton`, `Haptics` (silent when
  `SettingsManager.hapticsEnabled` is off), `ToastOverlayView` /
  `PassthroughView`, `NativeKaraokeLineView`, and `UIView+Layout` helpers.
- Screenshot tour: `TEST_RUNNER_KUMONE_SHOT_DIR=<dir>
  [TEST_RUNNER_KUMONE_TOUR=tabs,library,settings,push,play,nowplaying,scroll,edge,ipad,browse]
  xcodebuild test … -only-testing:KumoneIOSUITests/KumoneIOSUITests/testShellTour`.
  `TEST_RUNNER_KUMONE_TOUR=np` tours the native Now Playing instead
  (`TEST_RUNNER_KUMONE_NP_MODE=immersive|classic|vinyl|minimal`,
  `…_NP_ROTATE=1` for landscape, `…_NP_LANDSCAPE=classic|immersive`); it opens
  the page through the DEBUG launch hooks in `NowPlayingDebugHooks`
  (`KUMONE_DEBUG_PLAY=album:<id>`, `KUMONE_DEBUG_NOWPLAYING=1`,
  `KUMONE_DEBUG_NP_PAGE=lyrics|queue|cover`, `KUMONE_DEBUG_SEEK=<s>`,
  `KUMONE_DEBUG_PANEL=lyrics|queue`), which also work with
  `SIMCTL_CHILD_…` and `xcrun simctl launch`.
- Native Now Playing (iOS): `NowPlayingViewController` picks a layout
  (`NowPlayingLayouts+iOS.swift`: immersive / vinyl / classic / minimal,
  regular classic, landscape karaoke); lyrics are `NowPlayingLyricsView`
  (hand-laid, recycled `NativeKaraokeLineView`s — the UIKit twin of the Mac
  view in `NativeUI/iOS/KaraokeLineView+iOS.swift`, wipe on a 120 Hz
  `CADisplayLink`). The iPad bar and side panels are `IPadPlayerBarView` /
  `IPadPlayerPanelView`.
