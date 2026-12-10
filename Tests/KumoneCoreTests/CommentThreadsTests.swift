import Foundation
import Testing
@testable import KumoneCore

/// 最热 paging, a comment's replies (楼层), the 热搜 list, search history and
/// link detection in the search field.
@Suite("Comment threads and search extras", .timeLimit(.minutes(1)))
@MainActor
struct CommentThreadsTests {
    init() { TestUpstream.configure() }

    // MARK: - Hot comments

    @Test func decodesHotCommentsWithReplyCounts() throws {
        let page = try APIFixture.decode(SortedCommentsPage.self, "comments-v2-hot")
        #expect(page.comments.count == 3)
        #expect(page.comments.first?.replyCount == 14)
        #expect(page.comments.first?.likedCount ?? 0 > 0)
        #expect(page.hasMore && page.cursor == "normalHot#5" && page.total > 0)
    }

    @Test func hotSortPagesWithTheServiceCursor() async throws {
        let reply = try APIFixture.string("comments-v2-hot")
        let stub = APIStub { _ in (200, reply) }
        let content = SongCommentsContent(songID: 186016, pageSize: 5, client: stub.client())
        // 最热 is the default order.
        #expect(content.sort == .hot)
        await content.loadFirstPage()
        #expect(content.sort == .hot && content.phase == .loaded)
        #expect(content.hot.count == 3 && content.latest.isEmpty && content.hasMore)
        await content.loadMore()
        // The same comments again add nothing, and paging stops.
        #expect(content.hot.count == 3 && !content.hasMore)

        let requests = stub.requests
        #expect(requests.map(\.path) == ["/eapi/v2/resource/comments", "/eapi/v2/resource/comments"])
        #expect(requests[0].payload["sortType"] as? Int == 2)
        #expect(requests[0].payload["cursor"] as? String == "normalHot#0")
        #expect(requests[0].payload["threadId"] as? String == "R_SO_4_186016")
        #expect(requests[1].payload["cursor"] as? String == "normalHot#5")
        #expect(requests[1].payload["pageNo"] as? Int == 2)
    }

    @Test func latestSortDropsTheHotSection() async throws {
        let page = #"{"code":200,"hotComments":[{"commentId":1,"content":"hot"}],"comments":[{"commentId":2,"content":"new"}],"total":2,"more":false}"#
        let stub = APIStub { _ in (200, page) }
        let content = SongCommentsContent(songID: 1, client: stub.client())
        await content.setSort(.recommended)
        #expect(content.hot.map(\.id) == [1] && content.latest.map(\.id) == [2])
        await content.setSort(.latest)
        #expect(content.hot.isEmpty && content.latest.map(\.id) == [2])
    }

    @Test func commentTextDropsSurroundingBlankLines() throws {
        let json = #"{"commentId":1,"content":"\n我以为周杰伦出新歌了呢\n\n\n","user":{"userId":2,"nickname":"a"}}"#
        let comment = try JSONDecoder().decode(SongComment.self, from: Data(json.utf8))
        #expect(comment.content == "我以为周杰伦出新歌了呢")
    }

    // MARK: - Floor

    @Test func decodesAFloor() throws {
        let page = try APIFixture.decode(CommentFloorPage.self, "comment-floor")
        let owner = try #require(page.owner)
        #expect(owner.id == 4956438)
        #expect(page.replies.count == 3 && page.total == 14 && page.hasMore)
        #expect(page.replies.allSatisfy { $0.reply?.commentID == owner.id })
        #expect(page.nextTime == page.replies.last?.time.map { Int($0.timeIntervalSince1970 * 1000) })
    }

    @Test func floorPagesFromTheLastReplyTime() async throws {
        let reply = try APIFixture.string("comment-floor")
        let stub = APIStub { _ in (200, reply) }
        let parent = SongComment(id: 4956438, content: "parent", likedCount: 3, replyCount: 14)
        let floor = CommentFloorContent(threadID: "R_SO_4_186016", parent: parent, pageSize: 3,
                                        client: stub.client(signedIn: true))
        #expect(floor.total == 14)
        await floor.loadFirstPage()
        #expect(floor.phase == .loaded && floor.replies.count == 3 && floor.hasMore)
        await floor.loadMore()
        #expect(floor.replies.count == 3 && !floor.hasMore)
        let requests = stub.requests
        #expect(requests.first?.path == "/eapi/resource/comment/floor/get")
        #expect(requests.first?.payload["time"] as? Int == -1)
        #expect(requests.first?.payload["parentCommentId"] as? Int == 4956438)
        #expect(requests.last?.payload["time"] as? Int != -1)

        stub.setHandler { _ in (200, #"{"code":200}"#) }
        try await floor.toggleLike(commentID: parent.id)
        #expect(floor.parent.liked && floor.parent.likedCount == 4)
    }

    // MARK: - 热搜 and history

    @Test func decodesTheHotSearchList() async throws {
        let reply = try APIFixture.string("hotsearch-list")
        let stub = APIStub { _ in (200, reply) }
        let list = try await MusicAPI.hotSearches(using: stub.client())
        #expect(list.count == 6)
        #expect(list.first?.word == "我不难过")
        #expect(list.first?.score ?? 0 > 0)
        #expect(stub.requests.first?.path == "/eapi/hotsearchlist/get")
    }

    @Test func historyKeepsRecentUniqueQueries() {
        let suite = "kumone.tests.search-history.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("周杰伦")
        store.record(" Jay ")
        store.record("jay")
        store.record("")
        #expect(store.queries == ["jay", "周杰伦"])
        for index in 0..<30 { store.record("q\(index)") }
        #expect(store.queries.count == SearchHistoryStore.limit && store.queries.first == "q29")
        store.remove("q29")
        #expect(store.queries.first == "q28")
        #expect(SearchHistoryStore(defaults: defaults).queries == store.queries)
        store.clear()
        #expect(store.queries.isEmpty)
    }

    @Test func recognisesLinksInTheSearchField() throws {
        let web = try #require(Upstream.webHost)
        let short = try #require(Upstream.shortLinkHost)
        #expect(MusicLinkOpener.containsLink("https://\(web)/playlist?id=3778678"))
        #expect(MusicLinkOpener.containsLink("分享周杰伦的歌单《晴天》: https://\(short)/AbCd (@歌单)"))
        #expect(MusicLinkOpener.containsLink("kumone://album/32311"))
        #expect(!MusicLinkOpener.containsLink("周杰伦 晴天"))
        #expect(!MusicLinkOpener.containsLink("https://example.com/playlist?id=1"))
        #expect(MusicLinkOpener.immediateLink(in: "kumone://artist/6452") == .artist(6452))
    }
}
