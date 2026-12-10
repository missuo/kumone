import Foundation

/// Paging and like state for one song's comments. In the default order
/// (推荐) the first page brings the hot comments, then the latest come a page
/// at a time; 最热 pages through the most liked ones (with their reply
/// counts) and 最新 through the latest alone.
@MainActor
final class SongCommentsContent: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    enum Sort: Int, CaseIterable {
        /// 热门评论 then 最新评论, as the comments always showed.
        case recommended
        /// The most liked comments, paged.
        case hot
        /// The latest comments, paged.
        case latest

        var title: String {
            switch self {
            case .recommended: return String(localized: "comments.sort.recommended", defaultValue: "推荐")
            case .hot: return String(localized: "最热")
            case .latest: return String(localized: "最新")
            }
        }

        /// The symbol of the sort button that replaces the segment bar where
        /// comments are embedded (Now Playing).
        static let menuSymbol = "arrow.up.arrow.down"
    }

    let songID: Int
    let threadID: String
    let pageSize: Int

    @Published private(set) var phase: Phase = .idle
    /// 最热 by default: the most liked comments, paged.
    @Published private(set) var sort: Sort = .hot
    @Published private(set) var hot: [SongComment] = []
    @Published private(set) var latest: [SongComment] = []
    @Published private(set) var total = 0
    @Published private(set) var hasMore = false
    @Published private(set) var isLoadingMore = false
    /// Set when a later page failed; the comments already shown stay.
    @Published private(set) var loadMoreError: String?
    @Published private(set) var pendingLikes: Set<Int> = []

    private let client: MusicClient
    private var nextOffset = 0
    private var nextPage = 1
    private var nextCursor: String?
    private var hotIDs: Set<Int> = []
    private var latestIDs: Set<Int> = []
    /// Bumped whenever the order changes, so replies for the old one are dropped.
    private var generation = 0

    init(songID: Int, sort: Sort = .hot, pageSize: Int = 20, client: MusicClient = .shared) {
        self.sort = sort
        self.songID = songID
        self.threadID = MusicAPI.songCommentThread(songID: songID)
        self.pageSize = max(1, pageSize)
        self.client = client
    }

    /// A track's comments: a podcast episode's own thread (#133), else its song's.
    init(track: Track, sort: Sort = .hot, pageSize: Int = 20, client: MusicClient = .shared) {
        self.sort = sort
        self.songID = track.id
        self.threadID = MusicAPI.commentThread(for: track)
        self.pageSize = max(1, pageSize)
        self.client = client
    }

    var isEmpty: Bool { hot.isEmpty && latest.isEmpty }

    /// Shows the comments in another order, from its first page.
    func setSort(_ newSort: Sort) async {
        guard newSort != sort else { return }
        sort = newSort
        generation &+= 1
        phase = .idle
        isLoadingMore = false
        hot = []
        latest = []
        hasMore = false
        loadMoreError = nil
        await loadFirstPage()
    }

    /// Loads the first page, replacing whatever is shown. A no-op while it runs.
    func loadFirstPage() async {
        guard phase != .loading else { return }
        let requestGeneration = generation
        phase = .loading
        loadMoreError = nil
        do {
            switch sort {
            case .recommended, .latest:
                let page = try await MusicAPI.comments(threadID: threadID, limit: pageSize, offset: 0, using: client)
                guard requestGeneration == generation else { return }
                hotIDs = []
                hot = sort == .recommended ? page.hot.filter { hotIDs.insert($0.id).inserted } : []
                latestIDs = []
                latest = page.latest.filter { latestIDs.insert($0.id).inserted }
                total = page.total
                nextOffset = pageSize
                hasMore = page.more && !page.latest.isEmpty
            case .hot:
                let page = try await MusicAPI.hotComments(threadID: threadID, page: 1, pageSize: pageSize,
                                                          using: client)
                guard requestGeneration == generation else { return }
                hotIDs = []
                hot = page.comments.filter { hotIDs.insert($0.id).inserted }
                latestIDs = []
                latest = []
                if page.total > 0 { total = page.total }
                nextPage = 2
                nextCursor = page.cursor
                hasMore = page.hasMore && !page.comments.isEmpty
            }
            phase = .loaded
        } catch is CancellationError {
            if requestGeneration == generation { phase = .idle }
        } catch {
            guard requestGeneration == generation else { return }
            phase = .failed(error.localizedDescription)
        }
    }

    /// Appends the next page, skipping comments already shown.
    func loadMore() async {
        guard phase == .loaded, hasMore, !isLoadingMore else { return }
        let requestGeneration = generation
        isLoadingMore = true
        loadMoreError = nil
        defer { if requestGeneration == generation { isLoadingMore = false } }
        do {
            switch sort {
            case .recommended, .latest:
                let page = try await MusicAPI.comments(threadID: threadID, limit: pageSize, offset: nextOffset,
                                                       using: client)
                guard requestGeneration == generation else { return }
                let fresh = page.latest.filter { latestIDs.insert($0.id).inserted }
                latest.append(contentsOf: fresh)
                if page.total > 0 { total = page.total }
                nextOffset += pageSize
                // A page with nothing new would only be asked for again.
                hasMore = page.more && !fresh.isEmpty
            case .hot:
                let page = try await MusicAPI.hotComments(threadID: threadID, page: nextPage, pageSize: pageSize,
                                                          cursor: nextCursor, using: client)
                guard requestGeneration == generation else { return }
                let fresh = page.comments.filter { hotIDs.insert($0.id).inserted }
                hot.append(contentsOf: fresh)
                if page.total > 0 { total = page.total }
                nextPage += 1
                nextCursor = page.cursor
                hasMore = page.hasMore && !fresh.isEmpty
            }
        } catch is CancellationError {
            return
        } catch {
            guard requestGeneration == generation else { return }
            loadMoreError = error.localizedDescription
        }
    }

    /// Retries whatever failed last: the first page, or the next one.
    func retry() async {
        if case .failed = phase {
            await loadFirstPage()
        } else if loadMoreError != nil {
            await loadMore()
        }
    }

    func comment(id: Int) -> SongComment? {
        hot.first(where: { $0.id == id }) ?? latest.first(where: { $0.id == id })
    }

    /// Likes or unlikes a comment at once, and puts it back if the service
    /// refuses. Rethrows that refusal for the caller to report.
    func toggleLike(commentID: Int) async throws {
        guard !pendingLikes.contains(commentID), let current = comment(id: commentID) else { return }
        let like = !current.liked
        pendingLikes.insert(commentID)
        defer { pendingLikes.remove(commentID) }
        apply(commentID: commentID, liked: like)
        do {
            try await MusicAPI.likeComment(threadID: threadID, commentID: commentID, like: like, using: client)
        } catch {
            apply(commentID: commentID, liked: !like)
            throw error
        }
    }

    /// The same comment can be both hot and latest; both rows follow.
    private func apply(commentID: Int, liked: Bool) {
        func update(_ list: inout [SongComment]) {
            for index in list.indices where list[index].id == commentID && list[index].liked != liked {
                list[index].liked = liked
                list[index].likedCount = max(0, list[index].likedCount + (liked ? 1 : -1))
            }
        }
        update(&hot)
        update(&latest)
    }
}

/// The replies under one comment (楼层): the comment itself, then its
/// replies oldest first, a page at a time, with likes.
@MainActor
final class CommentFloorContent: ObservableObject {
    typealias Phase = SongCommentsContent.Phase

    let threadID: String
    let pageSize: Int

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var parent: SongComment
    @Published private(set) var replies: [SongComment] = []
    @Published private(set) var total: Int
    @Published private(set) var hasMore = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var loadMoreError: String?
    @Published private(set) var pendingLikes: Set<Int> = []

    private let client: MusicClient
    private var nextTime: Int?
    private var replyIDs: Set<Int> = []

    init(threadID: String, parent: SongComment, pageSize: Int = 20, client: MusicClient = .shared) {
        self.threadID = threadID
        self.parent = parent
        self.total = parent.replyCount
        self.pageSize = max(1, pageSize)
        self.client = client
    }

    func loadFirstPage() async {
        guard phase != .loading else { return }
        phase = .loading
        loadMoreError = nil
        do {
            let page = try await MusicAPI.commentFloor(threadID: threadID, parentCommentID: parent.id,
                                                       limit: pageSize, using: client)
            replyIDs = []
            replies = page.replies.filter { replyIDs.insert($0.id).inserted }
            if page.total > 0 { total = page.total }
            nextTime = page.nextTime ?? page.replies.last?.time.map { Int($0.timeIntervalSince1970 * 1000) }
            hasMore = page.hasMore && !page.replies.isEmpty && nextTime != nil
            phase = .loaded
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func loadMore() async {
        guard phase == .loaded, hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        loadMoreError = nil
        defer { isLoadingMore = false }
        do {
            let page = try await MusicAPI.commentFloor(threadID: threadID, parentCommentID: parent.id,
                                                       time: nextTime, limit: pageSize, using: client)
            let fresh = page.replies.filter { replyIDs.insert($0.id).inserted }
            replies.append(contentsOf: fresh)
            if page.total > 0 { total = page.total }
            nextTime = page.nextTime ?? fresh.last?.time.map { Int($0.timeIntervalSince1970 * 1000) }
            hasMore = page.hasMore && !fresh.isEmpty && nextTime != nil
        } catch is CancellationError {
            return
        } catch {
            loadMoreError = error.localizedDescription
        }
    }

    func retry() async {
        if case .failed = phase {
            await loadFirstPage()
        } else if loadMoreError != nil {
            await loadMore()
        }
    }

    /// Likes or unlikes the thread's comment or one of its replies.
    func toggleLike(commentID: Int) async throws {
        guard !pendingLikes.contains(commentID) else { return }
        let current = commentID == parent.id ? parent : replies.first(where: { $0.id == commentID })
        guard let current else { return }
        let like = !current.liked
        pendingLikes.insert(commentID)
        defer { pendingLikes.remove(commentID) }
        apply(commentID: commentID, liked: like)
        do {
            try await MusicAPI.likeComment(threadID: threadID, commentID: commentID, like: like, using: client)
        } catch {
            apply(commentID: commentID, liked: !like)
            throw error
        }
    }

    private func apply(commentID: Int, liked: Bool) {
        func adjusted(_ comment: SongComment) -> SongComment {
            guard comment.id == commentID, comment.liked != liked else { return comment }
            var copy = comment
            copy.liked = liked
            copy.likedCount = max(0, copy.likedCount + (liked ? 1 : -1))
            return copy
        }
        if parent.id == commentID { parent = adjusted(parent) }
        if let index = replies.firstIndex(where: { $0.id == commentID }) {
            replies[index] = adjusted(replies[index])
        }
    }
}
