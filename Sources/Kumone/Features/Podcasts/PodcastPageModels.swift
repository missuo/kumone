import Combine
import Foundation

// Platform-neutral state for the native podcast pages (#133), shared by the
// AppKit and UIKit controllers:
//
// - `PodcastsPageModel`: the 播客 page — 我的播客 (every subscribed podcast,
//   signed in only), 精选播客 and 热门播客.
// - `PodcastRadioPageModel`: one podcast's page — its detail and episodes
//   (`PodcastRadioModel`), the 订阅 state and the episode rows' texts.
// - `PodcastText`: the copy both platforms show.

extension Notification.Name {
    /// Posted after the listener subscribes to a podcast or stops, so the 播客
    /// page reloads 我的播客.
    static let podcastSubscriptionsChanged = Notification.Name("Kumone.podcastSubscriptionsChanged")
}

/// The 播客 page: the listener's subscriptions (all pages, up to
/// `subscribedLimit`) above the recommended and popular podcasts.
@MainActor
final class PodcastsPageModel: ObservableObject {
    /// 我的播客 loads page after page up to this many.
    static let subscribedLimit = 300

    @Published private(set) var recommended: [PodcastRadio] = []
    @Published private(set) var hot: [PodcastRadio] = []
    /// The shelves are on their way (first load or refresh).
    @Published private(set) var isLoadingShelves = false
    /// Why both shelves failed; one failing alone just hides it.
    @Published private(set) var shelvesError: String?
    /// The signed-in listener's podcasts; empty and idle signed out.
    let subscribed: MyPodcastsModel

    private var subscribedTask: Task<Void, Never>?

    init(subscribed: MyPodcastsModel? = nil) {
        self.subscribed = subscribed ?? MyPodcastsModel()
    }

    deinit { subscribedTask?.cancel() }

    var subscribedRadios: [PodcastRadio] { subscribed.radios }

    /// Loads the shelves and, signed in, 我的播客.
    func load(loggedIn: Bool) async {
        reloadSubscribed(loggedIn: loggedIn)
        await loadShelves()
    }

    func loadShelves() async {
        isLoadingShelves = true
        shelvesError = nil
        async let recommendedTask = Self.attempt { try await MusicAPI.recommendedRadios() }
        async let hotTask = Self.attempt { try await MusicAPI.hotRadios(limit: 30).djRadios }
        let (recommendedResult, hotResult) = await (recommendedTask, hotTask)
        guard !Task.isCancelled else { return }
        isLoadingShelves = false
        if case .success(let radios) = recommendedResult { recommended = radios }
        if case .success(let radios) = hotResult { hot = radios }
        if case .failure(let error) = recommendedResult, case .failure = hotResult,
           recommended.isEmpty, hot.isEmpty {
            shelvesError = error.localizedDescription
        }
    }

    private static func attempt<T>(_ body: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await body()) } catch { return .failure(error) }
    }

    /// Reloads 我的播客 from its first page, then the rest; signed out it
    /// empties the list.
    func reloadSubscribed(loggedIn: Bool) {
        subscribedTask?.cancel()
        guard loggedIn else {
            subscribed.reset()
            return
        }
        let subscribed = subscribed
        subscribedTask = Task {
            await subscribed.load()
            while !Task.isCancelled, subscribed.hasMore, subscribed.errorMessage == nil,
                  subscribed.radios.count < Self.subscribedLimit {
                await subscribed.loadMore()
            }
        }
    }
}

/// One podcast's page: its detail, its episodes a page at a time in either
/// order, and whether the listener subscribes.
@MainActor
final class PodcastRadioPageModel: ObservableObject {
    let content: PodcastRadioModel
    /// The listener's own change, until the detail says otherwise.
    @Published private var subscriptionOverride: Bool?
    @Published private(set) var isChangingSubscription = false

    init(radioID: Int, seed: PodcastRadio? = nil) {
        content = PodcastRadioModel(radioID: radioID, seed: seed)
    }

    var radioID: Int { content.radioID }
    var radio: PodcastRadio? { content.radio }
    var isSubscribed: Bool { subscriptionOverride ?? content.radio?.subscribed ?? false }

    /// 订阅 / 取消订阅; signed out it asks to sign in.
    func toggleSubscription() {
        guard AccountStore.shared.isLoggedIn else {
            AppRouter.shared.openLogin()
            return
        }
        guard !isChangingSubscription else { return }
        let subscribe = !isSubscribed
        let radioID = radioID
        isChangingSubscription = true
        Task {
            defer { isChangingSubscription = false }
            do {
                try await MusicAPI.subscribeRadio(id: radioID, subscribe: subscribe)
                subscriptionOverride = subscribe
                ToastCenter.shared.show(subscribe ? String(localized: "已订阅播客") : String(localized: "已取消订阅"))
                NotificationCenter.default.post(name: .podcastSubscriptionsChanged, object: nil)
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    /// The text under each episode's title, by track id: date and plays.
    var episodeDetails: [Int: String] {
        var details: [Int: String] = [:]
        for program in content.programs {
            guard let id = program.mainSong?.id else { continue }
            details[id] = PodcastText.episodeDetail(program)
        }
        return details
    }
}

enum PodcastText {
    /// The header's kind label: 播客, a podcast (the page title is 播客 as in
    /// "Podcasts").
    static var kind: String { String(localized: "podcast.kind", defaultValue: "播客") }

    /// "创作翻唱 · 24.3万 人订阅 · 33 期" (what is known of it).
    static func stats(_ radio: PodcastRadio) -> String {
        var parts: [String] = []
        if let category = radio.category, !category.isEmpty { parts.append(category) }
        if radio.subCount > 0 { parts.append(String(localized: "\(Formatters.playCount(radio.subCount)) 人订阅")) }
        if radio.programCount > 0 { parts.append(String(localized: "\(radio.programCount) 期")) }
        return parts.joined(separator: " · ")
    }

    /// "2024-05-01 · 2.1万次播放".
    static func episodeDetail(_ program: PodcastProgram) -> String {
        var parts: [String] = []
        let date = Formatters.date(fromMS: program.createTime)
        if !date.isEmpty { parts.append(date) }
        if program.listenerCount > 0 {
            parts.append(String(localized: "\(Formatters.playCount(program.listenerCount)) 次播放"))
        }
        return parts.joined(separator: " · ")
    }

    /// The description on one line, for the header's two-line preview.
    static func descriptionPreview(_ radio: PodcastRadio) -> String? {
        guard let text = radio.description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        return text.replacingOccurrences(of: "\n", with: " ")
    }

    /// The order picker's segments: 正序 (oldest first), 倒序 (newest first).
    static var orderTitles: [String] { [String(localized: "正序"), String(localized: "倒序")] }
}

extension Track {
    /// The line under an episode's title in the player chrome: its podcast,
    /// else the host; a song's artists.
    var playerSubtitle: String {
        if isProgram, !album.name.isEmpty { return album.name }
        return artistNames
    }
}
