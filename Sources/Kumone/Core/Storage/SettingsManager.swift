#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine

enum AudioQuality: String, CaseIterable, Identifiable {
    case standard
    case higher
    case exhigh
    case lossless
    case hires

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return String(localized: "标准")
        case .higher: return String(localized: "较高")
        case .exhigh: return String(localized: "极高")
        case .lossless: return String(localized: "无损")
        case .hires: return "Hi-Res"
        }
    }

    var badge: String {
        switch self {
        case .standard: return String(localized: "标准")
        case .higher: return String(localized: "较高")
        case .exhigh: return String(localized: "极高")
        case .lossless: return String(localized: "无损")
        case .hires: return String(localized: "高解析")
        }
    }
}

enum AppLanguage: String, CaseIterable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    var displayName: String {
        switch self {
        case .system: return String(localized: "跟随系统")
        case .simplifiedChinese: return "简体中文"
        case .english: return "English"
        }
    }

    // Bundle chooses its localization at launch. Read only the app domain:
    // the regular defaults lookup also returns the system language list.
    private static let key = "AppleLanguages"

    static func load(from defaults: UserDefaults, domain: String?) -> AppLanguage {
        guard let domain,
              let languages = defaults.persistentDomain(forName: domain)?[key] as? [String],
              let first = languages.first else { return .system }
        let language = Locale.Language(identifier: first)
        switch language.languageCode {
        case .english: return .english
        case .chinese where language.script == .hanSimplified: return .simplifiedChinese
        default: return .system
        }
    }

    func save(to defaults: UserDefaults) {
        if self == .system {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set([rawValue], forKey: Self.key)
        }
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case auto, light, dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return String(localized: "跟随系统")
        case .light: return String(localized: "浅色")
        case .dark: return String(localized: "深色")
        }
    }

    #if os(macOS)
    /// `NSApp.appearance` for the setting; nil follows the system.
    var nsAppearance: NSAppearance? {
        switch self {
        case .auto: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
    #else
    /// The window's `overrideUserInterfaceStyle` for the setting.
    var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .auto: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
    #endif
}

/// What to show above Japanese lyrics.
enum LyricsAnnotation: String, CaseIterable, Identifiable {
    case off
    case romaji
    case furigana

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return String(localized: "关闭")
        case .romaji: return String(localized: "罗马音")
        case .furigana: return String(localized: "汉字读音")
        }
    }
}

public enum NowPlayingMode: String, CaseIterable, Identifiable {
    case vinyl
    case classic
    case immersive
    case minimal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vinyl: return String(localized: "黑胶模式")
        case .classic: return String(localized: "经典模式")
        case .immersive: return String(localized: "沉浸模式")
        case .minimal: return String(localized: "简洁模式")
        }
    }
}

/// Layout used by the full-width now-playing page — iPhone landscape and
/// iPad — where `NowPlayingMode`'s compact layouts no longer apply. Kept
/// separate so a phone in portrait can stay on 黑胶 while landscape opens on
/// a lyrics-first page.
public enum LandscapeNowPlayingStyle: String, CaseIterable, Identifiable {
    /// Artwork and transport on the left, lyrics on the right (the original
    /// full-width page).
    case classic
    /// Lyrics fill the page, with a small header and a floating transport
    /// capsule at the bottom.
    case immersive

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .classic: return String(localized: "经典双栏")
        case .immersive: return String(localized: "沉浸歌词")
        }
    }
}

@MainActor
final class SettingsManager: ObservableObject {
    static let shared = SettingsManager()

    /// Internal rather than private: `AudioCache` reads its own limit straight
    /// from `UserDefaults` before any settings object exists, and must spell
    /// the key the same way.
    enum Keys {
        static let quality = "settings.audioQuality"
        static let downloadQuality = "settings.downloadQuality"
        static let downloadFromSources = "settings.downloadFromSources"
        static let appearance = "settings.appearance"
        static let nowPlayingMode = "settings.nowPlayingMode"
        static let landscapeNowPlayingStyle = "settings.landscapeNowPlayingStyle"
        static let openAlbumOnArtworkClick = "settings.openAlbumOnArtworkClick"
        static let swipeToComments = "settings.swipeToComments"
        static let hapticsEnabled = "settings.hapticsEnabled"
        static let showTranslation = "settings.showLyricsTranslation"
        static let showRomaji = "settings.showLyricsRomaji"  // migrated to `annotation`
        static let annotation = "settings.lyricsAnnotation"
        static let verbatimLyrics = "settings.verbatimLyrics"
        static let volume = "settings.volume"
        static let fmMode = "settings.fmMode"
        static let unblock = "settings.enableUnblock"
        static let unblockSources = "settings.enabledUnblockSources"
        /// Device-local, not synced: it names custom sources only this
        /// device has.
        static let audioSourceOrder = "settings.audioSourceOrder"
        static let autoCheckUpdates = "settings.autoCheckUpdates"
        static let desktopLyrics = "settings.showDesktopLyrics"
        static let showHotSearch = "settings.showHotSearch"
        static let lyricsFontScale = "settings.lyricsFontScale"
        static let automix = "settings.automixEnabled"
        static let automixTransitions = "settings.automixTransitions"
        static let automixOrder = "settings.automixOrder"
        static let loudnessCompensation = "settings.loudnessCompensation"
        static let audioCacheLimit = "settings.audioCacheLimit"
        #if os(macOS)
        static let menuBarPlayer = "settings.showMenuBarPlayer"
        static let spatialAudioPlayback = "settings.spatialAudioPlayback"
        static let automixStems = "settings.automixStems"
        static let outputDevice = "settings.outputDeviceUID"
        #endif
        static let desktopLyricsCentered = "settings.desktopLyricsCentered"
        static let mainWindowAmbientBackground = "settings.showMainWindowAmbientBackground"
        static let mainWindowAmbientBackgroundIntensity = "settings.mainWindowAmbientBackgroundIntensity"
        static let enableAudioCache = "settings.enableAudioCache"
        static let audioCacheSizeMB = "settings.audioCacheSizeMB"
        static let audioCacheAutomatic = "settings.audioCacheAutomatic"
        #if os(iOS)
        static let soundEffectPreset = "settings.soundEffectPreset"
        static let customEqualizerGains = "settings.customEqualizerGains"
        static let showExploreTab = "settings.showExploreTab"
        static let showFMTab = "settings.showFMTab"
        static let showSearchTab = "settings.showSearchTab"
        #endif
    }

    @Published var audioQuality: AudioQuality {
        didSet { UserDefaults.standard.set(audioQuality.rawValue, forKey: Keys.quality) }
    }

    /// The quality downloads ask for; nil follows `audioQuality` (#256).
    @Published var downloadQuality: AudioQuality? {
        didSet { UserDefaults.standard.set(downloadQuality?.rawValue ?? "", forKey: Keys.downloadQuality) }
    }

    var effectiveDownloadQuality: AudioQuality { downloadQuality ?? audioQuality }

    /// A song the service won't let download comes from the enabled audio
    /// sources instead, when unblocking is on (#256).
    @Published var downloadFromSources: Bool {
        didSet { UserDefaults.standard.set(downloadFromSources, forKey: Keys.downloadFromSources) }
    }

    var canDownloadFromSources: Bool { downloadFromSources && canResolveUnblockedTracks }

    static let audioCacheSizeRangeMB = 100...10_000
    static let audioCacheSizeStepMB = 100

    /// Use locally stored audio files before resolving a remote source and
    /// retain completed remote playback for future requests. The 歌曲缓存
    /// switch on both platforms, one key for both. Off, downloads still play
    /// and existing cache is kept (clearing is separate), but nothing is read
    /// from it or added to it. On macOS the engine still needs local files
    /// while it plays; `EngineAudioCache` keeps those as temporary files and
    /// removes them once playback is done with them.
    @Published var enableAudioCache: Bool {
        didSet { UserDefaults.standard.set(enableAudioCache, forKey: Keys.enableAudioCache) }
    }

    /// Size the song cache from the device's free space instead of
    /// `audioCacheSizeMB`; see `AutomaticCacheLimit`.
    @Published var audioCacheAutomatic: Bool {
        didSet { UserDefaults.standard.set(audioCacheAutomatic, forKey: Keys.audioCacheAutomatic) }
    }

    static func normalizedAudioCacheSizeMB(_ value: Int) -> Int {
        let boundedValue = min(
            max(value, audioCacheSizeRangeMB.lowerBound),
            audioCacheSizeRangeMB.upperBound
        )
        let distanceFromLowerBound = boundedValue - audioCacheSizeRangeMB.lowerBound
        return audioCacheSizeRangeMB.lowerBound
            + Int((Double(distanceFromLowerBound) / Double(audioCacheSizeStepMB)).rounded())
                * audioCacheSizeStepMB
    }

    @Published var audioCacheSizeMB: Int {
        didSet {
            let normalizedValue = Self.normalizedAudioCacheSizeMB(audioCacheSizeMB)
            guard normalizedValue == audioCacheSizeMB else {
                audioCacheSizeMB = normalizedValue
                return
            }
            UserDefaults.standard.set(audioCacheSizeMB, forKey: Keys.audioCacheSizeMB)
        }
    }

    @Published var appearance: AppAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    @Published var language: AppLanguage {
        didSet { language.save(to: .standard) }
    }

    @Published var nowPlayingMode: NowPlayingMode {
        didSet { UserDefaults.standard.set(nowPlayingMode.rawValue, forKey: Keys.nowPlayingMode) }
    }

    @Published var landscapeNowPlayingStyle: LandscapeNowPlayingStyle {
        didSet {
            UserDefaults.standard.set(
                landscapeNowPlayingStyle.rawValue, forKey: Keys.landscapeNowPlayingStyle
            )
        }
    }

    @Published var openAlbumOnArtworkClick: Bool {
        didSet { UserDefaults.standard.set(openAlbumOnArtworkClick, forKey: Keys.openAlbumOnArtworkClick) }
    }

    /// On iPhone, swipe left from the now-playing lyrics to the song's
    /// comments. Off keeps the lyrics alone; 查看评论 in the menu still
    /// opens them (#225).
    @Published var swipeToComments: Bool {
        didSet { UserDefaults.standard.set(swipeToComments, forKey: Keys.swipeToComments) }
    }

    /// Light taps on iPhone: opening now playing, the dismiss threshold,
    /// play / pause, skip and like (#215). On by default.
    @Published var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: Keys.hapticsEnabled) }
    }

    @Published var showLyricsTranslation: Bool {
        didSet { UserDefaults.standard.set(showLyricsTranslation, forKey: Keys.showTranslation) }
    }

    /// Check for updates on launch. When off, no update sheet appears
    /// automatically; the user can still check manually (#42).
    @Published var autoCheckUpdates: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckUpdates, forKey: Keys.autoCheckUpdates)
            #if os(macOS)
            UpdaterManager.shared.setAutomaticChecks(autoCheckUpdates)
            #endif
        }
    }

    /// Reading shown for Japanese lyrics: a romaji line above, furigana over
    /// the kanji, or nothing.
    @Published var lyricsAnnotation: LyricsAnnotation {
        didSet { UserDefaults.standard.set(lyricsAnnotation.rawValue, forKey: Keys.annotation) }
    }

    /// Karaoke-style word-by-word highlighting: the service's own timing when the
    /// song has verbatim (yrc) lyrics, else the line's time spread across its
    /// characters.
    @Published var verbatimLyrics: Bool {
        didSet { UserDefaults.standard.set(verbatimLyrics, forKey: Keys.verbatimLyrics) }
    }

    /// Resolve gray tracks from third-party sources (unblock-style).
    @Published var enableUnblock: Bool {
        didSet { UserDefaults.standard.set(enableUnblock, forKey: Keys.unblock) }
    }

    /// Built-in third-party sources eligible for gray-track resolution.
    /// Custom sources keep their own switch (`CustomSourceStore`), since
    /// this set syncs to devices that do not have them.
    @Published var enabledAudioSourceIDs: Set<AudioSourceID> {
        didSet {
            UserDefaults.standard.set(
                enabledAudioSourceIDs.map(\.rawValue).sorted(),
                forKey: Keys.unblockSources
            )
        }
    }

    /// The order unblock asks sources in, built-in and custom
    /// (`custom:<id>`) alike. Sources missing from it follow in default
    /// order; see `AudioSourceOrdering.effectiveOrder`.
    @Published var audioSourceOrder: [AudioSourceID] {
        didSet {
            UserDefaults.standard.set(audioSourceOrder.map(\.rawValue), forKey: Keys.audioSourceOrder)
        }
    }

    var canResolveUnblockedTracks: Bool {
        enableUnblock && (!enabledAudioSourceIDs.isEmpty || CustomSourceStore.shared.hasEnabledSources)
    }

    /// The 热搜 list on the search page; off hides it (#101).
    @Published var showHotSearch: Bool {
        didSet { UserDefaults.standard.set(showHotSearch, forKey: Keys.showHotSearch) }
    }

    nonisolated static let lyricsFontScaleRange = 0.8...1.6

    /// `value` within `lyricsFontScaleRange`; 1 for a value that is no number.
    nonisolated static func normalizedLyricsFontScale(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, lyricsFontScaleRange.lowerBound), lyricsFontScaleRange.upperBound)
    }

    /// Multiplier on the now-playing lyrics' text size, 1 as designed (#187).
    @Published var lyricsFontScale: Double {
        didSet {
            let normalized = Self.normalizedLyricsFontScale(lyricsFontScale)
            guard normalized == lyricsFontScale else {
                lyricsFontScale = normalized
                return
            }
            UserDefaults.standard.set(lyricsFontScale, forKey: Keys.lyricsFontScale)
        }
    }

    /// Floating desktop lyrics window (LyricsX-style).
    @Published var showDesktopLyrics: Bool {
        didSet { UserDefaults.standard.set(showDesktopLyrics, forKey: Keys.desktopLyrics) }
    }

    /// The AutoMix master switch. Off means no per-track analysis at all, and
    /// every sub-setting below is inert. Opt-in: AutoMix costs CPU (analysis),
    /// sometimes network (the order's candidates) and sometimes GPU (stems),
    /// so it does not turn itself on.
    ///
    /// On iOS it also picks the player: on, playback moves from `AVPlayer` to
    /// the dual-deck engine (`AutoMixPlaybackBackend`); off, iOS keeps its
    /// `AVPlayer` path exactly as it was (#222).
    @Published var automixEnabled: Bool {
        didSet { UserDefaults.standard.set(automixEnabled, forKey: Keys.automix) }
    }

    /// Beat-matched / crossfaded hand-overs between queue tracks. Off still
    /// gives gapless playback, and off is *only* a statement about the seam:
    /// analysis still runs when another sub-setting below wants it.
    @Published var automixTransitionsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(automixTransitionsEnabled,
                                      forKey: Keys.automixTransitions)
        }
    }

    /// The `.autoMix` queue order — reorder the queue by how well the seams
    /// come out. It scores candidates, which means downloading tracks the
    /// listener has not asked for yet, so it is off by default even under an
    /// AutoMix that is on.
    @Published var automixOrderEnabled: Bool {
        didSet { UserDefaults.standard.set(automixOrderEnabled, forKey: Keys.automixOrder) }
    }

    /// Even out mastering loudness differences between songs, so the next
    /// track does not arrive several dB louder. Needs AutoMix's per-track
    /// analysis, so it is inert while AutoMix is off.
    @Published var loudnessCompensationEnabled: Bool {
        didSet {
            UserDefaults.standard.set(loudnessCompensationEnabled,
                                      forKey: Keys.loudnessCompensation)
        }
    }
    #if os(macOS)

    /// Play through the system `AVPlayer` instead of the AutoMix engine while
    /// AutoMix is off, so macOS can attach AirPods Spatial Audio (#179). Opt-in:
    /// the engine path keeps gapless hand-overs and is what everyone gets by
    /// default. Ignored while AutoMix is on, which needs the engine.
    @Published var spatialAudioPlaybackEnabled: Bool {
        didSet {
            UserDefaults.standard.set(spatialAudioPlaybackEnabled,
                                      forKey: Keys.spatialAudioPlayback)
        }
    }

    /// Let a hand-over separate stems on the GPU. Real money in heat and
    /// battery, and it needs a model on disk, so it is opt-in on top of
    /// opt-in; without it every gesture plays its whole-mix form.
    @Published var automixStemsEnabled: Bool {
        didSet { UserDefaults.standard.set(automixStemsEnabled, forKey: Keys.automixStems) }
    }

    /// Audio cache LRU limit in bytes; 0 = unlimited. AudioCache reads the
    /// same defaults key at startup and receives changes from here.
    @Published var audioCacheLimit: Int64 {
        didSet {
            UserDefaults.standard.set(audioCacheLimit, forKey: Keys.audioCacheLimit)
            Task { await EngineAudioCache.shared.setLimitBytes(audioCacheLimit) }
        }
    }

    /// CoreAudio UID of the chosen output device; "" follows the system
    /// default. UID rather than the numeric AudioDeviceID, which is not
    /// stable across launches. Written by `AudioOutputController`.
    @Published var outputDeviceUID: String {
        didSet { UserDefaults.standard.set(outputDeviceUID, forKey: Keys.outputDevice) }
    }
    #endif

    /// Lock the desktop-lyrics capsule to the horizontal centre of the screen
    /// instead of the free-drag position (#48).
    @Published var desktopLyricsCentered: Bool {
        didSet { UserDefaults.standard.set(desktopLyricsCentered, forKey: Keys.desktopLyricsCentered) }
    }

    static let mainWindowAmbientBackgroundIntensityRange = 0.5...1.5

    /// Default song-cache ceiling, shared with `AudioCache` so the two cannot
    /// disagree about what "unset" means. iOS sizes `EngineAudioCache` from its
    /// own cache settings instead (see `AutoMixPlaybackBackend`), and only
    /// reads this as the value before that first sizing.
    nonisolated static let defaultAudioCacheLimit: Int64 = 2_147_483_648  // 2 GB

    /// Artwork-tinted overlay on the main app interface.
    @Published var showMainWindowAmbientBackground: Bool {
        didSet {
            UserDefaults.standard.set(
                showMainWindowAmbientBackground,
                forKey: Keys.mainWindowAmbientBackground
            )
        }
    }

    /// Multiplier applied to the main interface's artwork tint.
    @Published var mainWindowAmbientBackgroundIntensity: Double {
        didSet {
            UserDefaults.standard.set(
                mainWindowAmbientBackgroundIntensity,
                forKey: Keys.mainWindowAmbientBackgroundIntensity
            )
        }
    }

    #if os(iOS)
    /// Tab bar (#110): the 精选 tab. 推荐 and 我的 always show.
    @Published var showExploreTab: Bool {
        didSet { UserDefaults.standard.set(showExploreTab, forKey: Keys.showExploreTab) }
    }

    /// Tab bar (#110): the 漫游 (personal FM) tab.
    @Published var showFMTab: Bool {
        didSet { UserDefaults.standard.set(showFMTab, forKey: Keys.showFMTab) }
    }

    /// Tab bar (#110): search as a tab of its own, as before. Off leaves
    /// search to be reached from within the other tabs.
    @Published var showSearchTab: Bool {
        didSet { UserDefaults.standard.set(showSearchTab, forKey: Keys.showSearchTab) }
    }

    @Published var soundEffectPreset: SoundEffectPreset {
        didSet {
            UserDefaults.standard.set(soundEffectPreset.rawValue, forKey: Keys.soundEffectPreset)
            publishSoundEffectParameters()
        }
    }

    @Published private(set) var customEqualizerGains: [Float] {
        didSet {
            let normalized = EqualizerConfiguration(gains: customEqualizerGains).gains
            guard normalized == customEqualizerGains else {
                customEqualizerGains = normalized
                return
            }
            UserDefaults.standard.set(
                normalized.map(Double.init), forKey: Keys.customEqualizerGains)
            if soundEffectPreset == .custom { publishSoundEffectParameters() }
        }
    }

    var customEqualizerConfiguration: EqualizerConfiguration {
        EqualizerConfiguration(gains: customEqualizerGains)
    }

    var isCustomEqualizerEnabled: Bool {
        soundEffectPreset == .custom
    }

    func selectSoundEffect(_ preset: SoundEffectPreset) {
        soundEffectPreset = preset
    }

    func setCustomEqualizerEnabled(_ isEnabled: Bool) {
        if isEnabled {
            soundEffectPreset = .custom
        } else if soundEffectPreset == .custom {
            soundEffectPreset = .original
        }
    }

    func updateCustomEqualizerGain(at index: Int, to value: Float) {
        guard customEqualizerGains.indices.contains(index) else { return }
        var gains = customEqualizerGains
        gains[index] = min(
            max(value, EqualizerConfiguration.gainRange.lowerBound),
            EqualizerConfiguration.gainRange.upperBound)
        customEqualizerGains = gains
        if soundEffectPreset != .custom { soundEffectPreset = .custom }
    }

    func resetCustomEqualizer() {
        customEqualizerGains = EqualizerConfiguration.flat.gains
        if soundEffectPreset != .custom { soundEffectPreset = .custom }
    }

    private func publishSoundEffectParameters() {
        SoundEffectParameterStore.publish(SoundEffectParameters(
            preset: soundEffectPreset,
            custom: customEqualizerConfiguration))
    }
    #endif

    private init() {
        let defaults = UserDefaults.standard
        audioQuality = defaults.string(forKey: Keys.quality).flatMap(AudioQuality.init) ?? .exhigh
        downloadQuality = defaults.string(forKey: Keys.downloadQuality).flatMap(AudioQuality.init)
        downloadFromSources = defaults.flag(Keys.downloadFromSources, default: true)
        enableAudioCache = defaults.flag(Keys.enableAudioCache, default: true)
        // A size somebody chose stays chosen; the untouched default becomes automatic.
        audioCacheAutomatic = defaults.object(forKey: Keys.audioCacheAutomatic) as? Bool
            ?? (defaults.object(forKey: Keys.audioCacheSizeMB) as? Int).map { $0 == AudioCache.defaultMaximumSizeMB } ?? true
        let storedAudioCacheSizeMB = defaults.object(forKey: Keys.audioCacheSizeMB) as? Int
            ?? AudioCache.defaultMaximumSizeMB
        let normalizedAudioCacheSizeMB = Self.normalizedAudioCacheSizeMB(storedAudioCacheSizeMB)
        audioCacheSizeMB = normalizedAudioCacheSizeMB
        defaults.set(normalizedAudioCacheSizeMB, forKey: Keys.audioCacheSizeMB)
        appearance = defaults.string(forKey: Keys.appearance).flatMap(AppAppearance.init) ?? .auto
        language = AppLanguage.load(from: defaults, domain: Bundle.main.bundleIdentifier)
        nowPlayingMode = defaults.string(forKey: Keys.nowPlayingMode).flatMap(NowPlayingMode.init) ?? .immersive
        landscapeNowPlayingStyle = defaults.string(forKey: Keys.landscapeNowPlayingStyle)
            .flatMap(LandscapeNowPlayingStyle.init) ?? .classic
        openAlbumOnArtworkClick = defaults.flag(Keys.openAlbumOnArtworkClick, default: true)
        swipeToComments = defaults.flag(Keys.swipeToComments, default: true)
        hapticsEnabled = defaults.flag(Keys.hapticsEnabled, default: true)
        showLyricsTranslation = defaults.flag(Keys.showTranslation, default: true)
        // Carry over the old on/off romaji toggle for anyone who had it on.
        lyricsAnnotation = defaults.string(forKey: Keys.annotation).flatMap(LyricsAnnotation.init)
            ?? (defaults.bool(forKey: Keys.showRomaji) ? .romaji : .off)
        verbatimLyrics = defaults.flag(Keys.verbatimLyrics, default: true)
        enableUnblock = defaults.flag(Keys.unblock, default: true)
        if let rawSourceIDs = defaults.stringArray(forKey: Keys.unblockSources) {
            enabledAudioSourceIDs = Set(rawSourceIDs.compactMap(AudioSourceID.init).filter(\.isBuiltIn))
        } else {
            enabledAudioSourceIDs = Set(AudioSourceID.builtIns)
        }
        audioSourceOrder = (defaults.stringArray(forKey: Keys.audioSourceOrder) ?? [])
            .compactMap(AudioSourceID.init(rawValue:))
        autoCheckUpdates = defaults.flag(Keys.autoCheckUpdates, default: true)
        showDesktopLyrics = defaults.flag(Keys.desktopLyrics, default: false)
        showHotSearch = defaults.flag(Keys.showHotSearch, default: true)
        lyricsFontScale = Self.normalizedLyricsFontScale(
            defaults.object(forKey: Keys.lyricsFontScale) as? Double ?? 1)
        automixEnabled = defaults.flag(Keys.automix, default: false)
        automixTransitionsEnabled =
            defaults.flag(Keys.automixTransitions, default: true)
        automixOrderEnabled = defaults.flag(Keys.automixOrder, default: false)
        loudnessCompensationEnabled =
            defaults.flag(Keys.loudnessCompensation, default: true)
        #if os(macOS)
        spatialAudioPlaybackEnabled =
            defaults.flag(Keys.spatialAudioPlayback, default: false)
        automixStemsEnabled = defaults.flag(Keys.automixStems, default: false)
        audioCacheLimit = (defaults.object(forKey: Keys.audioCacheLimit) as? Int64)
            ?? Self.defaultAudioCacheLimit
        outputDeviceUID = defaults.string(forKey: Keys.outputDevice) ?? ""
        #endif
        desktopLyricsCentered = defaults.flag(Keys.desktopLyricsCentered, default: false)
        showMainWindowAmbientBackground = defaults.object(
            forKey: Keys.mainWindowAmbientBackground
        ) as? Bool ?? true
        let storedAmbientBackgroundIntensity = defaults.object(
            forKey: Keys.mainWindowAmbientBackgroundIntensity
        ) as? Double ?? 1
        mainWindowAmbientBackgroundIntensity = min(
            max(storedAmbientBackgroundIntensity, Self.mainWindowAmbientBackgroundIntensityRange.lowerBound),
            Self.mainWindowAmbientBackgroundIntensityRange.upperBound
        )
        #if os(iOS)
        showExploreTab = defaults.flag(Keys.showExploreTab, default: true)
        showFMTab = defaults.flag(Keys.showFMTab, default: true)
        showSearchTab = defaults.flag(Keys.showSearchTab, default: true)
        soundEffectPreset = SoundEffectPreferences.preset(
            from: defaults, key: Keys.soundEffectPreset)
        customEqualizerGains = SoundEffectPreferences.customConfiguration(
            from: defaults, key: Keys.customEqualizerGains).gains
        publishSoundEffectParameters()
        #endif
    }
}

private extension UserDefaults {
    /// A stored Bool, or `fallback` when unset. Unlike `object(forKey:) as? Bool`
    /// it also reads launch-argument values (`-settings.x NO` arrives as a
    /// string), which `bool(forKey:)` parses.
    func flag(_ key: String, default fallback: Bool) -> Bool {
        object(forKey: key) == nil ? fallback : bool(forKey: key)
    }
}
