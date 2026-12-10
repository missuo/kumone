#if canImport(AppIntents)
import AppIntents
import KumoneCore

/// The phrases Siri recognises with no setup. Every phrase names the app
/// (`.applicationName`, "Kumone"); free text such as a song title cannot be
/// part of one, so "用 Kumone 播放歌曲" has Siri ask which song. Playlist
/// names can: they come from `PlaylistEntityQuery.suggestedEntities()`.
///
/// The phrases here are the Simplified Chinese source; every one has an
/// entry in `Sources/Kumone/Resources/<lang>.lproj/AppShortcuts.strings`,
/// which is what Siri reads for each language. The system allows ten
/// shortcuts per app, and this uses all ten.
///
/// This file belongs to the app, not to KumoneCore: the App Intents metadata
/// processor only collects an `AppShortcutsProvider` from the app's own
/// module. SwiftPM compiles it into the macOS executable (this target), and
/// `ios/project.yml` adds the same file to the iOS app target. The intents
/// it names are public types in KumoneCore (`Sources/Kumone/Intents`).
struct KumoneAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlaySongIntent(),
            phrases: [
                "用\(.applicationName)播放歌曲",
                "用\(.applicationName)放一首歌",
                "在\(.applicationName)里点歌",
            ],
            shortTitle: "播放歌曲",
            systemImageName: "music.note"
        )
        AppShortcut(
            intent: PlayPlaylistIntent(),
            phrases: [
                "用\(.applicationName)播放歌单\(\.$playlist)",
                "用\(.applicationName)播放\(\.$playlist)",
                "用\(.applicationName)播放歌单",
            ],
            shortTitle: "播放歌单",
            systemImageName: "music.note.list"
        )
        AppShortcut(
            intent: PlayDailyRecommendationsIntent(),
            phrases: [
                "用\(.applicationName)播放每日推荐",
                "用\(.applicationName)听每日推荐",
                "\(.applicationName)每日推荐",
            ],
            shortTitle: "每日推荐",
            systemImageName: "calendar"
        )
        AppShortcut(
            intent: PlayLikedSongsIntent(),
            phrases: [
                "用\(.applicationName)播放我喜欢的音乐",
                "用\(.applicationName)听我喜欢的歌",
                "用\(.applicationName)播放我的红心歌曲",
            ],
            shortTitle: "我喜欢的音乐",
            systemImageName: "heart"
        )
        AppShortcut(
            intent: PlayPersonalFMIntent(),
            phrases: [
                "用\(.applicationName)播放私人漫游",
                "用\(.applicationName)开始漫游",
                "用\(.applicationName)播放私人FM",
            ],
            shortTitle: "私人漫游",
            systemImageName: "radio"
        )
        AppShortcut(
            intent: LikeCurrentSongIntent(),
            phrases: [
                "用\(.applicationName)收藏这首歌",
                "在\(.applicationName)里喜欢这首歌",
            ],
            shortTitle: "喜欢当前歌曲",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: PausePlaybackIntent(),
            phrases: [
                "暂停\(.applicationName)",
                "用\(.applicationName)暂停播放",
            ],
            shortTitle: "暂停播放",
            systemImageName: "pause.fill"
        )
        AppShortcut(
            intent: ResumePlaybackIntent(),
            phrases: [
                "继续播放\(.applicationName)",
                "用\(.applicationName)继续播放",
            ],
            shortTitle: "继续播放",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: [
                "\(.applicationName)下一首",
                "用\(.applicationName)播放下一首",
            ],
            shortTitle: "下一首",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: PreviousTrackIntent(),
            phrases: [
                "\(.applicationName)上一首",
                "用\(.applicationName)播放上一首",
            ],
            shortTitle: "上一首",
            systemImageName: "backward.fill"
        )
    }
}
#endif
