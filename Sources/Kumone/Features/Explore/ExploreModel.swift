import Foundation

/// 精选 — playlist categories and their paged playlists, shared by the
/// AppKit and UIKit pages.
@MainActor
final class ExploreViewModel: ObservableObject {
    /// Shared so category selection and loaded pages survive sidebar switches.
    static let shared = ExploreViewModel()

    static let categories: [String] = [
        "全部", "推荐歌单", "精品歌单", "排行榜", "官方",
        "华语", "流行", "摇滚", "民谣", "电子", "轻音乐", "说唱", "爵士", "古典",
        "影视原声", "ACG", "古风", "怀旧", "治愈", "放松", "伤感", "快乐",
        "学习", "工作", "运动", "驾车", "夜晚",
    ]

    @Published var selectedCategory = "全部"
    @Published var playlists: [PlaylistSummary] = []
    @Published var toplists: [ToplistItem] = []
    @Published var isLoading = false
    @Published var hasMore = true
    private var offset = 0
    private var highQualityBefore = 0
    private var loadTask: Task<Void, Never>?

    func select(_ category: String) {
        guard category != selectedCategory || playlists.isEmpty else { return }
        selectedCategory = category
        playlists = []
        offset = 0
        highQualityBefore = 0
        hasMore = true
        loadTask?.cancel()
        loadTask = Task { await loadMore() }
    }

    func loadMore() async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        defer { isLoading = false }

        switch selectedCategory {
        case "排行榜":
            if let lists = try? await MusicAPI.toplists() {
                toplists = lists
            }
            hasMore = false
        case "推荐歌单":
            if let result = try? await MusicAPI.personalizedPlaylists(limit: 100) {
                playlists = result
            }
            hasMore = false
        case "精品歌单":
            if let result = try? await MusicAPI.highQualityPlaylists(before: highQualityBefore) {
                let existing = Set(playlists.map(\.id))
                playlists += result.playlists.filter { !existing.contains($0.id) }
                highQualityBefore = result.lasttime ?? 0
                hasMore = result.more ?? false
            } else {
                hasMore = false
            }
        default:
            let cat = selectedCategory == "官方" ? "官方" : selectedCategory
            if let result = try? await MusicAPI.topPlaylists(
                category: cat == "全部" ? "全部" : cat, offset: offset
            ) {
                let existing = Set(playlists.map(\.id))
                playlists += result.playlists.filter { !existing.contains($0.id) }
                offset += 50
                hasMore = (result.more ?? false) && offset < 500
            } else {
                hasMore = false
            }
        }
    }
}
