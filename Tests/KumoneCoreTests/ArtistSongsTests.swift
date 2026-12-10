import Foundation
import Testing
@testable import KumoneCore

@Suite("Artist songs", .timeLimit(.minutes(1)))
@MainActor
struct ArtistSongsTests {
    init() { TestUpstream.configure() }

    // MARK: - API

    @Test func decodesTheRecordedPageWithPrivileges() throws {
        let page = try APIFixture.decode(MusicAPI.ArtistSongsResponse.self, "artist-songs-hot")
        #expect(page.songs.count == 3)
        #expect(page.more)
        #expect(page.total == 589)
        let first = try #require(page.songs.first)
        #expect(first.id > 0 && !first.name.isEmpty)
        #expect(first.artists.contains { $0.id == 6452 })
        #expect(first.album.picUrl != nil)
        #expect(first.durationMS > 0)
        #expect(page.songs.allSatisfy { $0.embeddedPrivilege != nil })
    }

    @Test func requestsTheChosenOrderAndPage() async throws {
        let fixture = try APIFixture.string("artist-songs-time")
        let stub = APIStub { _ in (200, fixture) }
        let page = try await MusicAPI.artistSongs(id: 6452, order: .time, limit: 3, offset: 3, using: stub.client())

        #expect(page.songs.count == 3)
        let request = try #require(stub.requests.first)
        #expect(request.path == "/eapi/v1/artist/songs")
        #expect(request.payload["id"] as? Int == 6452)
        #expect(request.payload["order"] as? String == "time")
        #expect(request.payload["offset"] as? Int == 3)
        #expect(request.payload["limit"] as? Int == 3)
        #expect(request.payload["private_cloud"] as? String == "true")
        #expect(request.payload["work_type"] as? Int == 1)
    }

    @Test func aBusinessErrorSurfaces() async throws {
        let stub = APIStub { _ in (200, #"{"code":404,"message":"歌手不存在"}"#) }
        await #expect(throws: MusicAPIError.self) {
            _ = try await MusicAPI.artistSongs(id: 1, using: stub.client())
        }
    }

    // MARK: - Model

    @Test func pagesUntilTheServiceSaysThereIsNoMore() async throws {
        let all = try (1...5).map { try track($0) }
        var offsets: [Int] = []
        let model = ArtistSongsModel(artistID: 7, pageSize: 2) { id, order, limit, offset in
            #expect(id == 7 && order == .hot && limit == 2)
            offsets.append(offset)
            let songs = Array(all.dropFirst(offset).prefix(limit))
            return .init(songs: songs, more: offset + songs.count < all.count, total: all.count)
        }
        #expect(!model.hasLoaded && model.tracks.isEmpty)

        await model.load()
        #expect(model.tracks.map(\.id) == [1, 2])
        #expect(model.hasMore && model.total == 5 && model.hasLoaded)

        await model.loadMore()
        await model.loadMore()
        #expect(model.tracks.map(\.id) == [1, 2, 3, 4, 5])
        #expect(!model.hasMore)

        await model.loadMore()  // nothing left: no request
        #expect(offsets == [0, 2, 4])
        #expect(!model.isLoading && !model.isLoadingMore && model.errorMessage == nil)
    }

    @Test func switchingOrderStartsOverInTheNewOrder() async throws {
        var requested: [(MusicAPI.ArtistSongOrder, Int)] = []
        let model = ArtistSongsModel(artistID: 7, pageSize: 2) { _, order, _, offset in
            requested.append((order, offset))
            let base = order == .hot ? 100 : 200
            return .init(songs: [try track(base + offset), try track(base + offset + 1)], more: true, total: 10)
        }
        await model.load()
        await model.loadMore()
        #expect(model.tracks.map(\.id) == [100, 101, 102, 103])

        await model.setOrder(.time)
        #expect(model.order == .time)
        #expect(model.tracks.map(\.id) == [200, 201])
        await model.setOrder(.time)  // already shown: no request
        #expect(requested.map(\.0) == [.hot, .hot, .time])
        #expect(requested.map(\.1) == [0, 2, 0])
    }

    @Test func aFailedPageKeepsWhatLoadedAndCanBeRetried() async throws {
        var failNext = false
        let model = ArtistSongsModel(artistID: 7, pageSize: 1) { _, _, _, offset in
            if failNext { throw URLError(.networkConnectionLost) }
            return .init(songs: [try track(offset + 1)], more: offset < 1, total: 2)
        }
        await model.load()
        failNext = true
        await model.loadMore()
        #expect(model.tracks.map(\.id) == [1])
        #expect(model.errorMessage != nil && model.hasMore)

        failNext = false
        await model.loadMore()
        #expect(model.tracks.map(\.id) == [1, 2])
        #expect(model.errorMessage == nil && !model.hasMore)
    }

    @Test func aFailedFirstPageReportsTheError() async throws {
        let model = ArtistSongsModel(artistID: 7) { _, _, _, _ in throw MusicAPIError.http(502) }
        await model.load()
        #expect(model.errorMessage == MusicAPIError.http(502).errorDescription)
        #expect(!model.hasLoaded && !model.isLoading && model.tracks.isEmpty)
    }

    @Test func stopsWhenThePagerRepeatsItself() async throws {
        var calls = 0
        let model = ArtistSongsModel(artistID: 7, pageSize: 2) { _, _, _, _ in
            calls += 1
            return .init(songs: [try track(1), try track(2)], more: true, total: nil)
        }
        await model.load()
        await model.loadMore()
        await model.loadMore()
        #expect(calls == 2)
        #expect(model.tracks.map(\.id) == [1, 2] && !model.hasMore)
    }

    @Test func aReplyFromBeforeAnOrderSwitchIsDropped() async throws {
        let gate = AsyncGate()
        var hotRequested = false
        let model = ArtistSongsModel(artistID: 7, pageSize: 1) { _, order, _, _ in
            if order == .hot {
                hotRequested = true
                await gate.wait()
            }
            return .init(songs: [try track(order == .hot ? 1 : 2)], more: false, total: 1)
        }
        let first = Task { await model.load() }
        while !hotRequested { await Task.yield() }
        await model.setOrder(.time)
        await gate.open()
        await first.value
        #expect(model.tracks.map(\.id) == [2])
        #expect(model.order == .time)
    }

    private func track(_ id: Int) throws -> Track {
        let json: [String: Any] = ["id": id, "name": "Song \(id)", "ar": [["id": 7, "name": "Artist"]],
                                   "al": ["id": 1, "name": "Album"], "dt": 200_000]
        return try JSONDecoder().decode(Track.self, from: JSONSerialization.data(withJSONObject: json))
    }
}

/// Holds callers until `open`.
actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
