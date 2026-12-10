import Foundation
import Testing
@testable import KumoneCore

@Suite("Siri intent matching")
struct IntentMediaMatcherTests {

    // MARK: - Search keyword

    @Test(arguments: [
        ("晴天", "晴天"),
        ("  播放晴天。", "晴天"),
        ("我想听晴天", "晴天"),
        ("来一首夜曲这首歌", "夜曲"),
        ("Play Shape of You by Ed Sheeran", "Shape of You Ed Sheeran"),
        ("play the song Yellow", "Yellow"),
        // Single-character fillers begin real titles and must survive.
        ("听妈妈的话", "听妈妈的话"),
        ("放生", "放生"),
        // A title that is only the filler is kept rather than emptied.
        ("播放", "播放"),
    ])
    func searchKeyword(spoken: String, expected: String) {
        #expect(IntentMediaMatcher.searchKeyword(for: spoken) == expected)
    }

    @Test func normalizationFoldsCaseWidthAccentsAndPunctuation() {
        #expect(IntentMediaMatcher.normalized("Café (Live)") == IntentMediaMatcher.normalized("cafe live"))
        #expect(IntentMediaMatcher.normalized("晴天　") == "晴天")
        #expect(IntentMediaMatcher.normalized("ＡＢＣ") == "abc")
    }

    // MARK: - Best song

    @Test func exactTitleBeatsHigherRankedPartialMatches() throws {
        let results = [
            try track(1, "晴天 (Live)", artist: "周杰伦"),
            try track(2, "晴天 (翻自 周杰伦)", artist: "某翻唱"),
            try track(3, "晴天", artist: "周杰伦"),
        ]
        #expect(IntentMediaMatcher.bestSong(for: "晴天", in: results, isPlayable: { _ in true }) == .play(results[2]))
    }

    @Test(arguments: ["周杰伦的晴天", "晴天 周杰伦", "晴天 by 周杰伦", "周杰伦 晴天"])
    func titleWithArtistPicksThatArtist(query: String) throws {
        let results = [
            try track(1, "晴天", artist: "某翻唱"),
            try track(2, "晴天", artist: "周杰伦"),
        ]
        #expect(IntentMediaMatcher.bestSong(for: query, in: results, isPlayable: { _ in true }) == .play(results[1]))
    }

    @Test func searchOrderBreaksTies() throws {
        let results = [try track(1, "Yellow", artist: "Coldplay"), try track(2, "Yellow", artist: "Other")]
        #expect(IntentMediaMatcher.bestSong(for: "yellow", in: results, isPlayable: { _ in true }) == .play(results[0]))
    }

    @Test func aliasAndTranslatedTitlesCount() throws {
        let results = [
            try track(1, "Something Else", artist: "A"),
            try track(2, "Lemon", artist: "米津玄師", alias: ["柠檬"]),
        ]
        #expect(IntentMediaMatcher.bestSong(for: "柠檬", in: results, isPlayable: { _ in true }) == .play(results[1]))
    }

    @Test func unplayableResultsAreSkipped() throws {
        let results = [try track(1, "晴天", artist: "周杰伦"), try track(2, "晴天 (Live)", artist: "周杰伦")]
        let pick = IntentMediaMatcher.bestSong(for: "晴天", in: results, isPlayable: { $0.id != 1 })
        #expect(pick == .play(results[1]))
    }

    @Test func unrelatedPlayableResultDoesNotStandInForAnUnplayableHit() throws {
        let results = [try track(1, "晴天", artist: "周杰伦"), try track(2, "Unrelated", artist: "X")]
        let pick = IntentMediaMatcher.bestSong(for: "晴天", in: results, isPlayable: { $0.id != 1 })
        #expect(pick == .unavailable(results[0]))
    }

    @Test func noTitleMatchFallsBackToTheFirstPlayableResult() throws {
        // The search matched on lyrics or pinyin; trust its ranking.
        let results = [try track(1, "Blocked", artist: "A"), try track(2, "七里香", artist: "周杰伦")]
        let pick = IntentMediaMatcher.bestSong(for: "qilixiang", in: results, isPlayable: { $0.id != 1 })
        #expect(pick == .play(results[1]))
    }

    @Test func emptyResultsAreNotFound() {
        #expect(IntentMediaMatcher.bestSong(for: "晴天", in: [], isPlayable: { _ in true }) == .notFound)
    }

    @Test func everythingUnplayableIsUnavailable() throws {
        let results = [try track(1, "Song", artist: "A")]
        #expect(IntentMediaMatcher.bestSong(for: "Song", in: results, isPlayable: { _ in false }) == .unavailable(results[0]))
    }

    // MARK: - Playlists

    @Test func playlistsRankExactThenPrefixThenContains() throws {
        let playlists = [
            try playlist(1, "我的晨跑歌单"),
            try playlist(2, "晨跑加速"),
            try playlist(3, "晨跑"),
            try playlist(4, "睡前"),
        ]
        #expect(IntentMediaMatcher.playlists(playlists, matching: "晨跑").map(\.id) == [3, 2, 1])
    }

    @Test(arguments: ["歌单晨跑", "晨跑歌单", "晨跑 playlist", "  晨跑！"])
    func playlistFillerIsIgnored(query: String) throws {
        let playlists = [try playlist(1, "睡前"), try playlist(2, "晨跑")]
        #expect(IntentMediaMatcher.playlists(playlists, matching: query).first?.id == 2)
    }

    @Test func spokenNameContainingThePlaylistNameMatches() throws {
        let playlists = [try playlist(1, "Jazz"), try playlist(2, "Rock")]
        #expect(IntentMediaMatcher.playlists(playlists, matching: "my jazz mix").map(\.id) == [1])
    }

    @Test(arguments: ["我喜欢的音乐", "Liked Songs", "喜欢的音乐"])
    func likedSongsMatchesTheAccountsOwnLikedList(query: String) throws {
        let playlists = [try playlist(1, "晨跑"), try playlist(2, "云朵喜欢的音乐", specialType: 5)]
        #expect(IntentMediaMatcher.playlists(playlists, matching: query).first?.id == 2)
    }

    @Test func emptyQueryMatchesEverythingAndNoMatchIsEmpty() throws {
        let playlists = [try playlist(1, "A"), try playlist(2, "B")]
        #expect(IntentMediaMatcher.playlists(playlists, matching: " ").map(\.id) == [1, 2])
        #expect(IntentMediaMatcher.playlists(playlists, matching: "不存在").isEmpty)
    }

    @Test func suggestionsListLikedThenOwnThenSubscribed() throws {
        let playlists = [
            try playlist(1, "收藏的", creator: 99),
            try playlist(2, "自己的", creator: 7),
            try playlist(3, "喜欢的音乐", creator: 7, specialType: 5),
            try playlist(4, "又一个自己的", creator: 7),
        ]
        #expect(IntentMediaMatcher.suggestionOrder(playlists, ownerID: 7).map(\.id) == [3, 2, 4, 1])
        #expect(IntentMediaMatcher.suggestionOrder(playlists, ownerID: nil).map(\.id) == [3, 1, 2, 4])
    }

    // MARK: - Errors

    @Test func errorsMapToSpokenCases() {
        #expect(KumoneIntentError.from(MusicAPIError.needLogin) == .notLoggedIn)
        #expect(KumoneIntentError.from(MusicAPIError.notConfigured) == .setupRequired)
        #expect(KumoneIntentError.from(URLError(.notConnectedToInternet)) == .network)
        #expect(KumoneIntentError.from(URLError(.timedOut)) == .network)
        #expect(KumoneIntentError.from(MusicAPIError.http(502)) == .service)
        #expect(KumoneIntentError.from(KumoneIntentError.playlistNotFound) == .playlistNotFound)
    }

    @Test func spokenMessagesNeverExposeCodes() {
        let cases: [KumoneIntentError] = [.setupRequired, .notLoggedIn, .songNotFound("晴天"), .songUnavailable("晴天"),
                                          .playlistNotFound, .nothingToPlay, .nothingPlaying, .network, .service]
        for error in cases {
            let message = error.errorDescription ?? ""
            #expect(!message.isEmpty)
            #expect(message.rangeOfCharacter(from: .decimalDigits) == nil)
        }
        #expect(KumoneIntentError.songNotFound("晴天").errorDescription?.contains("晴天") == true)
    }

    // MARK: - Fixtures

    private func track(_ id: Int, _ name: String, artist: String, alias: [String] = []) throws -> Track {
        let data = try JSONSerialization.data(withJSONObject: [
            "id": id, "name": name, "alia": alias,
            "ar": [["id": id, "name": artist]],
            "al": ["id": 1, "name": "Album"], "dt": 1,
        ])
        return try JSONDecoder().decode(Track.self, from: data)
    }

    private func playlist(_ id: Int, _ name: String, creator: Int = 1, specialType: Int = 0) throws -> PlaylistSummary {
        let data = try JSONSerialization.data(withJSONObject: [
            "id": id, "name": name, "specialType": specialType,
            "creator": ["userId": creator, "nickname": "n"],
        ] as [String: Any])
        return try JSONDecoder().decode(PlaylistSummary.self, from: data)
    }
}
