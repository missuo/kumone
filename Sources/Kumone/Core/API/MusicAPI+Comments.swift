import Foundation

/// A page of a thread's comments in the service's own order (`/v2/resource/comments`).
/// Unlike the older listing, each comment carries its reply count.
struct SortedCommentsPage: Decodable {
    let comments: [SongComment]
    let total: Int
    let hasMore: Bool
    /// What to ask for to get the next page.
    let cursor: String?

    init(comments: [SongComment] = [], total: Int = 0, hasMore: Bool = false, cursor: String? = nil) {
        self.comments = comments
        self.total = total
        self.hasMore = hasMore
        self.cursor = cursor
    }

    private enum CodingKeys: String, CodingKey { case data }
    private enum DataKeys: String, CodingKey { case comments, totalCount, hasMore, cursor }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        guard let c = try? root.nestedContainer(keyedBy: DataKeys.self, forKey: .data) else {
            self.init()
            return
        }
        let cursor: String?
        if let text = try? c.decode(String.self, forKey: .cursor) {
            cursor = text
        } else if let number = try? c.decode(Int.self, forKey: .cursor) {
            cursor = String(number)
        } else {
            cursor = nil
        }
        self.init(comments: ((try? c.decode([LossyComment].self, forKey: .comments)) ?? []).compactMap(\.value),
                  total: max(0, (try? c.decode(Int.self, forKey: .totalCount)) ?? 0),
                  hasMore: (try? c.decode(Bool.self, forKey: .hasMore)) ?? false,
                  cursor: cursor)
    }
}

/// The replies under one comment (楼层, `/resource/comment/floor/get`), oldest first.
struct CommentFloorPage: Decodable {
    /// The comment the replies belong to.
    let owner: SongComment?
    let replies: [SongComment]
    let total: Int
    let hasMore: Bool
    /// Where the next page starts (the last reply's time, in milliseconds).
    let nextTime: Int?

    init(owner: SongComment? = nil, replies: [SongComment] = [], total: Int = 0,
         hasMore: Bool = false, nextTime: Int? = nil) {
        self.owner = owner
        self.replies = replies
        self.total = total
        self.hasMore = hasMore
        self.nextTime = nextTime
    }

    private enum CodingKeys: String, CodingKey { case data }
    private enum DataKeys: String, CodingKey { case ownerComment, comments, totalCount, hasMore, time }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        guard let c = try? root.nestedContainer(keyedBy: DataKeys.self, forKey: .data) else {
            self.init()
            return
        }
        self.init(owner: try? c.decode(SongComment.self, forKey: .ownerComment),
                  replies: ((try? c.decode([LossyComment].self, forKey: .comments)) ?? []).compactMap(\.value),
                  total: max(0, (try? c.decode(Int.self, forKey: .totalCount)) ?? 0),
                  hasMore: (try? c.decode(Bool.self, forKey: .hasMore)) ?? false,
                  nextTime: (try? c.decode(Int.self, forKey: .time))
                      ?? (try? c.decode(Double.self, forKey: .time)).map { Int($0) })
    }
}

private struct LossyComment: Decodable {
    let value: SongComment?
    init(from decoder: Decoder) throws { value = try? SongComment(from: decoder) }
}

extension MusicAPI {
    /// The most liked comments of a thread a page at a time, each with its
    /// reply count. `cursor` is the previous page's; nil for the first.
    static func hotComments(threadID: String, page: Int, pageSize: Int = 20, cursor: String? = nil,
                            using client: MusicClient = .shared) async throws -> SortedCommentsPage {
        let data = try await client.eapi("/v2/resource/comments", [
            "threadId": threadID,
            "pageNo": max(1, page),
            "pageSize": pageSize,
            "cursor": cursor ?? "normalHot#\(max(0, page - 1) * pageSize)",
            "sortType": 2,
            "showInner": true,
        ])
        return try client.decoded(SortedCommentsPage.self, from: data)
    }

    /// Replies to one comment, oldest first. `time` is the previous page's
    /// `nextTime`; nil for the first page.
    static func commentFloor(threadID: String, parentCommentID: Int, time: Int? = nil, limit: Int = 20,
                             using client: MusicClient = .shared) async throws -> CommentFloorPage {
        guard parentCommentID > 0 else {
            throw MusicAPIError.business(code: 400, message: String(localized: "无法识别这条评论"))
        }
        let data = try await client.eapi("/resource/comment/floor/get", [
            "parentCommentId": parentCommentID,
            "threadId": threadID,
            "time": time ?? -1,
            "limit": limit,
        ])
        return try client.decoded(CommentFloorPage.self, from: data)
    }

    /// One entry of the 热搜 list.
    struct HotSearch: Decodable, Hashable {
        let word: String
        let score: Int
        /// A short line about why it is trending; often empty.
        let detail: String?
        /// The service's marker: 1 热, 2 新, 5 上升 and so on; 0 for none.
        let iconType: Int

        init(word: String, score: Int = 0, detail: String? = nil, iconType: Int = 0) {
            self.word = word
            self.score = score
            self.detail = detail
            self.iconType = iconType
        }

        private enum CodingKeys: String, CodingKey { case searchWord, score, content, iconType }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            word = ((try? c.decode(String.self, forKey: .searchWord)) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            score = (try? c.decode(Int.self, forKey: .score)) ?? 0
            let content = (try? c.decode(String.self, forKey: .content))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            detail = content?.isEmpty == false ? content : nil
            iconType = (try? c.decode(Int.self, forKey: .iconType)) ?? 0
        }
    }

    private struct HotSearchResponse: Decodable {
        let data: [HotSearch]?
    }

    /// The 热搜 list shown on the search page (#101 can hide it).
    static func hotSearches(using client: MusicClient = .shared) async throws -> [HotSearch] {
        let data = try await client.eapi("/hotsearchlist/get", [:])
        var seen: Set<String> = []
        return (try client.decoded(HotSearchResponse.self, from: data).data ?? [])
            .filter { !$0.word.isEmpty && seen.insert($0.word).inserted }
    }
}
