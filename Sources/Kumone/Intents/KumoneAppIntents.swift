#if canImport(AppIntents)
import AppIntents

// The App Intents behind "用 Kumone 播放…" / "Play … in Kumone". Each one is a
// thin declaration over `IntentPlayback`, which holds the behaviour.
//
// None of them opens the app: on iOS the system runs them in a background
// launch (the app has the `audio` background mode), and on macOS in the
// running — or freshly launched — app. The playback intents also adopt
// `AudioPlaybackIntent` where it exists (iOS 17, macOS 14), which is what
// lets a backgrounded app start audio. On iOS 16 there is no such promise
// (its predecessor, `AudioStartingIntent`, is deprecated outright), so a
// request there may need the app opened first.

extension KumoneIntentError: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { spokenMessage }
}

// MARK: - Playing something

public struct PlaySongIntent: AppIntent {
    public static let title: LocalizedStringResource = "播放歌曲"
    public static let description = IntentDescription("在 Kumone 中搜索一首歌并播放最匹配的结果。")
    public static let openAppWhenRun = false

    @Parameter(title: "歌名", requestValueDialog: IntentDialog("你想听哪首歌？"))
    public var query: String

    public static var parameterSummary: some ParameterSummary {
        Summary("播放 \(\.$query)")
    }

    public init() {}

    public init(query: String) {
        self.query = query
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let track = try await IntentPlayback.playSong(query: query)
        return .result(dialog: IntentDialog("正在播放\(track.name)，\(track.artistNames)"))
    }
}

public struct PlayDailyRecommendationsIntent: AppIntent {
    public static let title: LocalizedStringResource = "播放每日推荐"
    public static let description = IntentDescription("在 Kumone 中播放今天的每日推荐。")
    public static let openAppWhenRun = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        try await IntentPlayback.playDailyRecommendations()
        return .result(dialog: IntentDialog("正在播放每日推荐"))
    }
}

public struct PlayLikedSongsIntent: AppIntent {
    public static let title: LocalizedStringResource = "播放我喜欢的音乐"
    public static let description = IntentDescription("在 Kumone 中播放「我喜欢的音乐」歌单。")
    public static let openAppWhenRun = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        try await IntentPlayback.playLikedSongs()
        return .result(dialog: IntentDialog("正在播放我喜欢的音乐"))
    }
}

public struct PlayPersonalFMIntent: AppIntent {
    public static let title: LocalizedStringResource = "播放私人漫游"
    public static let description = IntentDescription("在 Kumone 中开始私人漫游（私人 FM）。")
    public static let openAppWhenRun = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        try await IntentPlayback.startPersonalFM()
        return .result(dialog: IntentDialog("开始私人漫游"))
    }
}

public struct PlayPlaylistIntent: AppIntent {
    public static let title: LocalizedStringResource = "播放歌单"
    public static let description = IntentDescription("在 Kumone 中播放你创建或收藏的歌单。")
    public static let openAppWhenRun = false

    @Parameter(title: "歌单", requestValueDialog: IntentDialog("你想听哪个歌单？"))
    public var playlist: PlaylistEntity

    public static var parameterSummary: some ParameterSummary {
        Summary("播放歌单 \(\.$playlist)")
    }

    public init() {}

    public init(playlist: PlaylistEntity) {
        self.playlist = playlist
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        try await IntentPlayback.playPlaylist(id: playlist.id, name: playlist.name)
        return .result(dialog: IntentDialog("正在播放歌单「\(playlist.name)」"))
    }
}

@available(iOS 17.0, macOS 14.0, *)
extension PlaySongIntent: AudioPlaybackIntent {}
@available(iOS 17.0, macOS 14.0, *)
extension PlayDailyRecommendationsIntent: AudioPlaybackIntent {}
@available(iOS 17.0, macOS 14.0, *)
extension PlayLikedSongsIntent: AudioPlaybackIntent {}
@available(iOS 17.0, macOS 14.0, *)
extension PlayPersonalFMIntent: AudioPlaybackIntent {}
@available(iOS 17.0, macOS 14.0, *)
extension PlayPlaylistIntent: AudioPlaybackIntent {}

// MARK: - Transport

public struct PausePlaybackIntent: AppIntent {
    public static let title: LocalizedStringResource = "暂停播放"
    public static let description = IntentDescription("暂停 Kumone 正在播放的音乐。")
    public static let openAppWhenRun = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        try await IntentPlayback.pause()
        return .result()
    }
}

public struct ResumePlaybackIntent: AppIntent {
    public static let title: LocalizedStringResource = "继续播放"
    public static let description = IntentDescription("从暂停的地方继续播放。")
    public static let openAppWhenRun = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        try await IntentPlayback.resume()
        return .result()
    }
}

public struct NextTrackIntent: AppIntent {
    public static let title: LocalizedStringResource = "下一首"
    public static let description = IntentDescription("跳到下一首歌。")
    public static let openAppWhenRun = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        try await IntentPlayback.next()
        return .result()
    }
}

public struct PreviousTrackIntent: AppIntent {
    public static let title: LocalizedStringResource = "上一首"
    public static let description = IntentDescription("回到上一首歌。")
    public static let openAppWhenRun = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        try await IntentPlayback.previous()
        return .result()
    }
}

@available(iOS 17.0, macOS 14.0, *)
extension ResumePlaybackIntent: AudioPlaybackIntent {}
@available(iOS 17.0, macOS 14.0, *)
extension NextTrackIntent: AudioPlaybackIntent {}
@available(iOS 17.0, macOS 14.0, *)
extension PreviousTrackIntent: AudioPlaybackIntent {}

// MARK: - Library

public struct LikeCurrentSongIntent: AppIntent {
    public static let title: LocalizedStringResource = "喜欢当前歌曲"
    public static let description = IntentDescription("把正在播放的歌加入「我喜欢的音乐」。")
    public static let openAppWhenRun = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        switch try await IntentPlayback.likeCurrentSong() {
        case .liked(let track):
            return .result(dialog: IntentDialog("已把\(track.name)加入我喜欢的音乐"))
        case .alreadyLiked(let track):
            return .result(dialog: IntentDialog("\(track.name)已经在我喜欢的音乐里了"))
        }
    }
}
#endif
