import Foundation
import Testing
@testable import KumoneCore

@Suite("Podcasts", .timeLimit(.minutes(1)))
@MainActor
struct PodcastTests {
    init() { TestUpstream.configure() }

    // MARK: - Decoding recorded replies

    @Test func decodesARadioDetail() throws {
        let radio = try APIFixture.decode(MusicAPI.RadioDetailResponse.self, "djradio-detail").data
        #expect(radio.id == 792544462)
        #expect(radio.name == "四只烤翅")
        #expect(radio.description?.isEmpty == false)
        #expect(radio.recommendText == "四合院现场，粗粝而动人")
        #expect(radio.category == "创作翻唱")
        #expect(radio.programCount == 31 && radio.subCount == 243321)
        #expect(radio.dj?.nickname == "四十只烤翅")
        #expect(radio.picUrl != nil)
        #expect(!radio.subscribed && !radio.isPaid)
    }

    @Test(arguments: ["djradio-hot", "djradio-recommend", "djradio-subed"])
    func decodesRadioLists(fixture: String) throws {
        let list = try APIFixture.decode(MusicAPI.RadioListResponse.self, fixture)
        #expect(list.djRadios.count == 2)
        for radio in list.djRadios {
            #expect(radio.id > 0 && !radio.name.isEmpty && radio.picUrl != nil)
            #expect(radio.dj?.nickname.isEmpty == false)
            #expect(radio.recommendText?.isEmpty == false)
            #expect(radio.programCount > 0)
        }
    }

    @Test func decodesAPageOfPrograms() throws {
        let page = try APIFixture.decode(MusicAPI.RadioProgramsResponse.self, "program-byradio")
        #expect(page.count == 77 && page.more)
        #expect(page.programs.count == 2)
        let program = try #require(page.programs.first)
        #expect(program.id == 3733590632)
        #expect(program.name.hasPrefix("老友对谈vol.44"))
        #expect(program.durationMS == 3767057)
        #expect(program.serialNum == 77)
        #expect(program.coverUrl != nil)
        #expect(program.commentThreadId == "A_DJ_1_3733590632")
        #expect(program.mainSong?.id == 3463048462)
        #expect(program.radio?.id == 1230174483)
        #expect(!program.isPaid)
    }

    @Test func decodesAProgramDetail() throws {
        let program = try APIFixture.decode(MusicAPI.ProgramDetailResponse.self, "program-detail").program
        #expect(program.id == 3733590632)
        #expect(program.mainSong?.id == 3463048462)
        #expect(program.track?.programID == 3733590632)
    }

    @Test func decodesPodcastSearch() throws {
        let response = try APIFixture.decode(MusicAPI.SearchResponse.self, "search-djradio")
        let result = try #require(response.result)
        #expect(result.djRadiosCount == 10)
        #expect(result.djRadios?.count == 2)
        #expect(result.djRadios?.first?.dj?.nickname == "三联中读")
    }

    // MARK: - Playing an episode

    @Test func anEpisodePlaysAsItsMainSongUnderItsOwnName() throws {
        let program = try #require(
            try APIFixture.decode(MusicAPI.RadioProgramsResponse.self, "program-byradio").programs.first)
        let track = try #require(program.track)
        // The song URL endpoint plays the main song's id.
        #expect(track.id == 3463048462)
        #expect(track.programID == program.id && track.isProgram)
        #expect(track.name == program.name)
        #expect(track.durationMS == 3767057)
        #expect(track.album.picUrl == program.coverUrl)
        #expect(track.album.name == program.radio?.name)
        #expect(track.album.id == 0)
        #expect(track.artists.map(\.name) == [program.dj?.nickname ?? ""])
        #expect(track.artists.allSatisfy { $0.id == 0 })
        #expect(track.trackNo == 77)
    }

    @Test func anEpisodeWithoutAMainSongCannotPlay() throws {
        let json: [String: Any] = ["id": 5, "name": "Gone", "duration": 1000]
        let program = try JSONDecoder().decode(PodcastProgram.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(program.track == nil)
        #expect([program].tracks.isEmpty)
    }

    @Test func anEpisodeKeepsItsMarkInASavedQueue() throws {
        let program = try #require(
            try APIFixture.decode(MusicAPI.ProgramDetailResponse.self, "program-detail").program as PodcastProgram?)
        let track = try #require(program.track)
        let restored = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(track))
        #expect(restored == track)
        #expect(restored.programID == program.id)

        // An ordinary song stays unmarked.
        let song = try JSONDecoder().decode(Track.self, from: Data(#"{"id":1,"name":"Song"}"#.utf8))
        #expect(!song.isProgram)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(song)) as? [String: Any]
        #expect(encoded?["kumoneProgramId"] == nil)
    }

    @Test func theSongURLEndpointServesAnEpisodesMainSong() async throws {
        let program = try #require(
            try APIFixture.decode(MusicAPI.RadioProgramsResponse.self, "program-byradio").programs.first)
        let track = try #require(program.track)
        let reply = try APIFixture.string("program-song-url")
        let stub = APIStub { _ in (200, reply) }
        let data = try #require(try await MusicAPI.songURL(ids: [track.id], level: "exhigh", using: stub.client()).first)
        #expect(data.id == track.id)
        #expect(data.url != nil && data.code == 200 && data.freeTrialInfo == nil)
        #expect(stub.requests.first?.path == "/eapi/song/enhance/player/url/v1")
        #expect(stub.requests.first?.payload["ids"] as? String == "[\(track.id)]")
    }

    @Test func thirdPartySourcesAreNotSearchedForAnEpisode() async throws {
        let program = try #require(
            try APIFixture.decode(MusicAPI.RadioProgramsResponse.self, "program-byradio").programs.first)
        let track = try #require(program.track)
        let providers: [any AudioSourceProvider] = [KugouAudioSourceProvider(), KuwoAudioSourceProvider()]
        let resolution = await UnblockService.resolve(track, providers: providers, excluding: [])
        #expect(resolution.source == nil)
        #expect(resolution.attemptedSources.isEmpty)
    }

    // MARK: - Requests

    @Test func requestsAPageOfProgramsInTheChosenOrder() async throws {
        let reply = try APIFixture.string("program-byradio")
        let stub = APIStub { _ in (200, reply) }
        _ = try await MusicAPI.radioPrograms(radioID: 9, ascending: true, limit: 20, offset: 40, using: stub.client())
        let request = try #require(stub.requests.first)
        #expect(request.path == "/eapi/dj/program/byradio")
        #expect(request.payload["radioId"] as? Int == 9)
        #expect(request.payload["asc"] as? Bool == true)
        #expect(request.payload["limit"] as? Int == 20)
        #expect(request.payload["offset"] as? Int == 40)
    }

    @Test func requestsTheOtherPodcastEndpoints() async throws {
        let replies = try [
            "/eapi/djradio/v2/get": APIFixture.string("djradio-detail"),
            "/eapi/dj/program/detail": APIFixture.string("program-detail"),
            "/eapi/djradio/hot/v1": APIFixture.string("djradio-hot"),
            "/eapi/djradio/recommend/v1": APIFixture.string("djradio-recommend"),
            "/eapi/djradio/get/subed": APIFixture.string("djradio-subed"),
            "/eapi/cloudsearch/pc": APIFixture.string("search-djradio"),
            "/eapi/djradio/sub": #"{"code":200}"#,
        ]
        let stub = APIStub { request in (200, replies[request.path] ?? #"{"code":404}"#) }
        let client = stub.client(signedIn: true)

        #expect(try await MusicAPI.radioDetail(id: 792544462, using: client).id == 792544462)
        #expect(try await MusicAPI.programDetail(id: 3733590632, using: client).id == 3733590632)
        #expect(try await MusicAPI.hotRadios(limit: 2, using: client).djRadios.count == 2)
        #expect(try await MusicAPI.recommendedRadios(using: client).count == 2)
        let subscribed = try await MusicAPI.subscribedRadios(using: client)
        #expect(subscribed.djRadios.count == 2 && subscribed.hasMore && subscribed.count == 3)
        let search = try await MusicAPI.searchRadios("三联", limit: 2, using: client)
        #expect(search.radios.count == 2 && search.total == 10)
        try await MusicAPI.subscribeRadio(id: 1, subscribe: true, using: client)

        let requests = stub.requests
        #expect(requests.map(\.path) == [
            "/eapi/djradio/v2/get", "/eapi/dj/program/detail", "/eapi/djradio/hot/v1",
            "/eapi/djradio/recommend/v1", "/eapi/djradio/get/subed", "/eapi/cloudsearch/pc", "/eapi/djradio/sub",
        ])
        #expect(requests[0].payload["id"] as? Int == 792544462)
        #expect(requests[1].payload["id"] as? Int == 3733590632)
        #expect(requests[5].payload["type"] as? Int == 1009)
        #expect(requests[5].payload["s"] as? String == "三联")
    }

    @Test func subscriptionsNeedASignedInListener() async throws {
        let stub = APIStub { _ in (200, #"{"djRadios":[],"code":200}"#) }
        await #expect(throws: MusicAPIError.self) {
            _ = try await MusicAPI.subscribedRadios(using: stub.client(signedIn: false))
        }
        await #expect(throws: MusicAPIError.self) {
            try await MusicAPI.subscribeRadio(id: 1, subscribe: false, using: stub.client(signedIn: false))
        }
        #expect(stub.requests.isEmpty)
    }

    // MARK: - Models

    @Test func myPodcastsPagesThroughSubscriptions() async throws {
        let radios = try APIFixture.decode(MusicAPI.RadioListResponse.self, "djradio-subed").djRadios
        var offsets: [Int] = []
        let model = MyPodcastsModel(pageSize: 1) { limit, offset in
            offsets.append(offset)
            let page = Array(radios.dropFirst(offset).prefix(limit))
            return .init(djRadios: page, hasMore: offset + page.count < radios.count, count: radios.count)
        }
        await model.load()
        await model.loadMore()
        #expect(model.radios.map(\.id) == radios.map(\.id))
        #expect(!model.hasMore && model.total == 2 && offsets == [0, 1])
    }

    @Test func myPodcastsSignedOutSaysSo() async {
        let model = MyPodcastsModel { _, _ in throw MusicAPIError.needLogin }
        await model.load()
        #expect(model.errorMessage == MusicAPIError.needLogin.errorDescription)
    }

    @Test func aPodcastPageLoadsDetailAndEpisodesTogether() async throws {
        let detail = try APIFixture.decode(MusicAPI.RadioDetailResponse.self, "djradio-detail").data
        let programs = try APIFixture.decode(MusicAPI.RadioProgramsResponse.self, "program-byradio").programs
        var requested: [(Bool, Int)] = []
        let model = PodcastRadioModel(radioID: 7, pageSize: 1,
                                      detailLoader: { id in
                                          #expect(id == 7)
                                          return detail
                                      },
                                      programsLoader: { id, ascending, limit, offset in
                                          #expect(id == 7 && limit == 1)
                                          requested.append((ascending, offset))
                                          let source = ascending ? Array(programs.reversed()) : programs
                                          let page = Array(source.dropFirst(offset).prefix(limit))
                                          return .init(programs: page, more: offset + page.count < source.count,
                                                       count: source.count)
                                      })
        await model.load()
        #expect(model.radio?.id == detail.id)
        #expect(model.programs.map(\.id) == [programs[0].id])
        #expect(model.tracks.map(\.programID) == [programs[0].id])

        await model.loadMore()
        #expect(model.programs.map(\.id) == programs.map(\.id) && !model.hasMore)

        await model.setAscending(true)
        #expect(model.ascending)
        #expect(model.programs.map(\.id) == [programs[1].id])
        #expect(requested.map(\.0) == [false, false, true])
        #expect(requested.map(\.1) == [0, 1, 0])
        #expect(model.radio?.id == detail.id)
    }

    @Test func aFailedDetailIsReportedOnlyWithoutAPodcastToShow() async throws {
        let seed = try APIFixture.decode(MusicAPI.RadioListResponse.self, "djradio-hot").djRadios[0]
        let empty: PodcastRadioModel.ProgramsLoader = { _, _, _, _ in .init(programs: [], more: false, count: 0) }

        let seeded = PodcastRadioModel(radioID: seed.id, seed: seed,
                                       detailLoader: { _ in throw URLError(.timedOut) }, programsLoader: empty)
        await seeded.load()
        #expect(seeded.radio == seed && seeded.errorMessage == nil)

        let unseeded = PodcastRadioModel(radioID: seed.id,
                                         detailLoader: { _ in throw URLError(.timedOut) }, programsLoader: empty)
        await unseeded.load()
        #expect(unseeded.radio == nil && unseeded.errorMessage != nil)
    }

    // MARK: - Native pages (#133)

    @Test func anEpisodeNamesItsPodcastAndKeepsItInASavedQueue() throws {
        let program = try #require(APIFixture.decode(MusicAPI.RadioProgramsResponse.self, "program-byradio")
            .programs.first)
        let track = try #require(program.track)
        #expect(track.radioID == 1230174483 && track.podcastRadioID == 1230174483)
        #expect(track.playerSubtitle == program.radio?.name)

        let restored = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(track))
        #expect(restored.programID == program.id && restored.radioID == track.radioID)

        let song = Track(id: 1, name: "Song", artists: [ArtistRef(id: 2, name: "Artist")],
                         album: AlbumRef(id: 3, name: "Album", picUrl: nil), durationMS: 1000)
        #expect(song.podcastRadioID == nil && song.playerSubtitle == "Artist")
    }

    @Test func anEpisodesCommentsAreItsOwnThread() throws {
        let program = try #require(APIFixture.decode(MusicAPI.RadioProgramsResponse.self, "program-byradio")
            .programs.first)
        let track = try #require(program.track)
        #expect(MusicAPI.commentThread(for: track) == program.commentThreadId)
        #expect(SongCommentsContent(track: track).threadID == "A_DJ_1_3733590632")
        let song = Track(id: 186016, name: "晴天", artists: [], album: AlbumRef(id: 0, name: "", picUrl: nil),
                         durationMS: 0)
        #expect(SongCommentsContent(track: song).threadID == "R_SO_4_186016")
    }

    @Test func anEpisodesMenuQueuesAndOpensItsPodcast() throws {
        let program = try #require(APIFixture.decode(MusicAPI.RadioProgramsResponse.self, "program-byradio")
            .programs.first)
        let track = try #require(program.track)
        let context = TrackMenuContext(play: { _ in }, presentAddToPlaylist: { _ in }, presentComments: { _ in })
        let titles = TrackMenuBuilder.entries(for: [track], context: context).compactMap { entry -> String? in
            if case .action(let action) = entry { return action.title }
            return nil
        }
        #expect(titles.contains("下一首播放") && titles.contains("添加到播放队列"))
        #expect(titles.contains("查看评论") && titles.contains("查看播客") && titles.contains("复制链接"))
        #expect(!titles.contains("收藏到歌单…"))
        #expect(!titles.contains { $0.hasPrefix("查看歌手") || $0 == "查看专辑" })
    }

    @Test func episodeRowsShowTheirDateAndPlays() throws {
        let program = try #require(APIFixture.decode(MusicAPI.RadioProgramsResponse.self, "program-byradio")
            .programs.first)
        let detail = PodcastText.episodeDetail(program)
        #expect(detail.hasPrefix(Formatters.date(fromMS: program.createTime)))
        #expect(detail.contains(Formatters.playCount(program.listenerCount)))
        let radio = try APIFixture.decode(MusicAPI.RadioDetailResponse.self, "djradio-detail").data
        #expect(PodcastText.stats(radio).hasPrefix("创作翻唱 · "))
    }

    @Test func aPodcastCardOpensItsPageAndPlaysItsEpisodes() throws {
        let radio = try APIFixture.decode(MusicAPI.RadioListResponse.self, "djradio-hot").djRadios[0]
        let card = CoverCardModel.radio(radio)
        #expect(card.destination == .radio(radio.id) && card.play == .radio(radio.id))
        #expect(card.subtitle == radio.dj?.nickname)
    }

    @Test func podcastLinksOpenThePodcastPage() throws {
        #expect(MusicLink(url: URL(string: "kumone://djradio/1230174483")!) == .radio(1230174483))
    }
}
