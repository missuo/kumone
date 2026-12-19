import Foundation
import Testing
@testable import KumoneCore

// Lyrics embedded in cloud-drive uploads (#209). The three `embedded-lyrics.*`
// fixtures are 0.3 s of silence tagged with ffmpeg: an MP3 with an ID3v2.3
// `USLT` (UTF-16) holding a timed body, a FLAC with a plain-text
// `UNSYNCEDLYRICS` Vorbis comment, and an M4A with a timed `©lyr`. Tag shapes
// ffmpeg cannot write (SYLT, unsynchronisation, legacy encodings) are built
// byte by byte below.

private func fixture(_ ext: String) throws -> URL {
    try #require(Bundle.module.url(forResource: "embedded-lyrics", withExtension: ext, subdirectory: "Fixtures"))
}

// MARK: - ID3 builders

private func syncsafe(_ n: Int) -> [UInt8] {
    [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
}

private func bigEndian(_ n: Int) -> [UInt8] {
    [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
}

private func frame(_ id: String, _ body: [UInt8], version: UInt8) -> [UInt8] {
    Array(id.utf8) + (version == 4 ? syncsafe(body.count) : bigEndian(body.count)) + [0, 0] + body
}

private func tag(_ frames: [[UInt8]], version: UInt8, flags: UInt8 = 0, padding: Int = 16) -> [UInt8] {
    let body = frames.flatMap { $0 } + [UInt8](repeating: 0, count: padding)
    return Array("ID3".utf8) + [version, 0, flags] + syncsafe(body.count) + body
}

private func uslt(_ text: String, encoding: UInt8 = 3) -> [UInt8] {
    [encoding] + Array("eng".utf8) + [0] + Array(text.utf8)
}

/// Millisecond-stamped `SYLT` in UTF-8.
private func sylt(_ entries: [(String, Int)]) -> [UInt8] {
    var body: [UInt8] = [3] + Array("eng".utf8) + [2, 1] + [0]
    for (text, ms) in entries { body += Array(text.utf8) + [0] + bigEndian(ms) }
    return body
}

private let fakeAudio: [UInt8] = [0xFF, 0xFB, 0x90, 0x64] + [UInt8](repeating: 0, count: 64)

// MARK: - Reading

@Suite struct EmbeddedLyricsReaderTests {

    @Test func readsTimedUSLTFromAnMP3() async throws {
        let lyrics = try #require(await EmbeddedLyricsReader.read(fileAt: fixture("mp3")))
        #expect(lyrics.isTimed)
        let parsed = lyrics.parsed
        #expect(parsed.isSynced)
        #expect(parsed.lines.map(\.text) == ["第一行歌词", "Second line"])
        #expect(abs(parsed.lines[0].time - 0.5) < 0.001)
        #expect(parsed.activeIndex(at: 1.3) == 1)
        // The same body the lyric API would have answered with.
        #expect(lyrics.response?.lrc?.lyric?.contains("[00:01.20]Second line") == true)
    }

    @Test func readsPlainVorbisCommentFromAFLAC() async throws {
        let lyrics = try #require(await EmbeddedLyricsReader.read(fileAt: fixture("flac")))
        #expect(!lyrics.isTimed)
        #expect(lyrics.response == nil)
        let parsed = lyrics.parsed
        #expect(!parsed.isSynced)
        #expect(parsed.lines.map(\.text) == ["没有时间轴的歌词", "Plain second line"])
        // No clock: nothing is ever the current line.
        #expect(parsed.activeIndex(at: 0) == nil)
        #expect(parsed.activeIndex(at: 120) == nil)
    }

    @Test func readsMP4LyricsThroughAVFoundation() async throws {
        let lyrics = try #require(await EmbeddedLyricsReader.read(fileAt: fixture("m4a")))
        #expect(lyrics.isTimed)
        #expect(lyrics.parsed.lines.map(\.text) == ["第一行歌词", "Second line"])
    }

    @Test func aFileWithoutLyricsReadsAsNone() async throws {
        let plain = try #require(Bundle.module.url(forResource: "offline", withExtension: "mp3",
                                                   subdirectory: "Fixtures"))
        #expect(await EmbeddedLyricsReader.read(fileAt: plain) == nil)
    }

    @Test func readsTheStreamsFirstBytesOverHTTP() async throws {
        let server = try TestHTTPServer(serving: Data(contentsOf: fixture("mp3")))
        defer { server.stop() }
        let lyrics = try #require(await EmbeddedLyricsReader.read(remote: server.url))
        #expect(lyrics.isTimed)
        #expect(lyrics.parsed.lines.first?.text == "第一行歌词")
    }

    // MARK: ID3 shapes

    @Test func syltBecomesTimedLRCAndBeatsAnUntimedUSLT() throws {
        let bytes = tag([frame("USLT", uslt("plain words"), version: 4),
                         frame("SYLT", sylt([("first", 1_500), ("second", 62_250)]), version: 4)],
                        version: 4) + fakeAudio
        guard case .found(let lyrics) = EmbeddedLyricsReader.parse(prefix: Data(bytes), isComplete: true)
        else { Issue.record("no lyrics found"); return }
        #expect(lyrics.isTimed)
        #expect(lyrics.text == "[00:01.50]first\n[01:02.25]second")
    }

    @Test func syllableSYLTJoinsWordsIntoLines() throws {
        let entries = [("Hel", 1_000), ("lo", 1_300), ("\nWorld", 4_000), (" again", 4_400)]
        let bytes = tag([frame("SYLT", sylt(entries), version: 3)], version: 3)
        guard case .found(let lyrics) = EmbeddedLyricsReader.parse(prefix: Data(bytes), isComplete: true)
        else { Issue.record("no lyrics found"); return }
        #expect(lyrics.text == "[00:01.00]Hello\n[00:04.00]World again")
    }

    @Test func undoesWholeTagUnsynchronisation() throws {
        // A UTF-16 body whose BOM (FF FE) must be written as FF 00 FE.
        var body: [UInt8] = [1] + Array("eng".utf8) + [0xFF, 0xFE, 0, 0, 0xFF, 0xFE]
        body += Array("[00:02.00]歌".utf16).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        var raw = frame("USLT", body, version: 3)
        var unsynced: [UInt8] = []
        for byte in raw {
            unsynced.append(byte)
            if byte == 0xFF { unsynced.append(0) }
        }
        raw = unsynced
        let bytes = tag([raw], version: 3, flags: 0x80)
        guard case .found(let lyrics) = EmbeddedLyricsReader.parse(prefix: Data(bytes), isComplete: true)
        else { Issue.record("no lyrics found"); return }
        #expect(lyrics.text == "[00:02.00]歌")
    }

    @Test func legacyEncodingHoldingGBKReadsAsChinese() throws {
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let gbk = try #require("[00:03.00]云盘里的歌".data(using: gb18030))
        let body: [UInt8] = [0] + Array("chi".utf8) + [0] + [UInt8](gbk)
        let bytes = tag([frame("USLT", body, version: 3)], version: 3)
        guard case .found(let lyrics) = EmbeddedLyricsReader.parse(prefix: Data(bytes), isComplete: true)
        else { Issue.record("no lyrics found"); return }
        #expect(lyrics.text == "[00:03.00]云盘里的歌")
        // Genuine Latin-1 stays Latin-1.
        #expect(EmbeddedLyricsReader.ID3.decodeLegacy([0x43, 0x61, 0x66, 0xE9]) == "Café")
    }

    @Test func id3v22FramesAreRead() throws {
        let text = uslt("[00:04.00]old tagger", encoding: 0)
        let frame22 = Array("ULT".utf8) + [UInt8(text.count >> 16), UInt8((text.count >> 8) & 0xFF),
                                           UInt8(text.count & 0xFF)] + text
        let bytes = tag([frame22], version: 2)
        guard case .found(let lyrics) = EmbeddedLyricsReader.parse(prefix: Data(bytes), isComplete: true)
        else { Issue.record("no lyrics found"); return }
        #expect(lyrics.text == "[00:04.00]old tagger")
    }

    @Test func readsTXXXLyricsFrameAndIgnoresUnrelatedTXXXFrames() throws {
        let unrelated: [UInt8] = [3] + Array("COMMENT".utf8) + [0] + Array("[00:01.00]not lyrics".utf8)
        let txxxLyrics: [UInt8] = [3] + Array("LYRICS".utf8) + [0] + Array("[00:02.00]from txxx".utf8)
        let bytes = tag([frame("TXXX", unrelated, version: 4), frame("TXXX", txxxLyrics, version: 4)], version: 4)
        guard case .found(let lyrics) = EmbeddedLyricsReader.parse(prefix: Data(bytes), isComplete: true)
        else { Issue.record("no lyrics found"); return }
        #expect(lyrics.isTimed)
        #expect(lyrics.text == "[00:02.00]from txxx")
    }

    @Test func readsFLACSingularLyricField() async throws {
        func block(_ type: UInt8, _ body: [UInt8], last: Bool = false) -> [UInt8] {
            [type | (last ? 0x80 : 0), UInt8(body.count >> 16), UInt8((body.count >> 8) & 0xFF),
             UInt8(body.count & 0xFF)] + body
        }
        func le(_ n: Int) -> [UInt8] { [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), 0] }
        let comment = Array("LYRIC=[00:07.00]singular flac".utf8)
        let vorbis = le(3) + Array("abc".utf8) + le(1) + le(comment.count) + comment
        let file = Data(Array("fLaC".utf8) + block(0, [UInt8](repeating: 0, count: 34))
                        + block(4, vorbis, last: true))
        let lyrics = await EmbeddedLyricsReader.read { file.prefix($0) }
        #expect(lyrics?.text == "[00:07.00]singular flac")
    }

    // MARK: Prefix growth

    @Test func aTagLongerThanThePrefixAsksForTheRest() throws {
        let art = frame("APIC", [UInt8](repeating: 7, count: 300_000), version: 3)
        let bytes = tag([art, frame("USLT", uslt("[00:05.00]after the art"), version: 3)], version: 3)
        let result = EmbeddedLyricsReader.parse(prefix: Data(bytes.prefix(1024)), isComplete: false)
        #expect(result == .needsBytes(bytes.count))
    }

    @Test func readGrowsThePrefixUntilTheTagIsWhole() async throws {
        let art = frame("APIC", [UInt8](repeating: 7, count: 300_000), version: 3)
        let file = Data(tag([art, frame("USLT", uslt("[00:05.00]after the art"), version: 3)], version: 3) + fakeAudio)
        let requests = RequestLog()
        let lyrics = await EmbeddedLyricsReader.read { count in
            await requests.append(count)
            return file.prefix(count)
        }
        #expect(lyrics?.text == "[00:05.00]after the art")
        let counts = await requests.counts
        #expect(counts.count == 2, "\(counts) of \(file.count)")
        #expect(await requests.counts.last ?? 0 < file.count)
    }

    @Test func flacCommentAfterALargePictureIsFound() async throws {
        func block(_ type: UInt8, _ body: [UInt8], last: Bool = false) -> [UInt8] {
            [type | (last ? 0x80 : 0), UInt8(body.count >> 16), UInt8((body.count >> 8) & 0xFF),
             UInt8(body.count & 0xFF)] + body
        }
        func le(_ n: Int) -> [UInt8] { [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), 0] }
        let comment = Array("LYRICS=[00:06.00]from flac".utf8)
        let vorbis = le(3) + Array("abc".utf8) + le(1) + le(comment.count) + comment
        let file = Data(Array("fLaC".utf8) + block(0, [UInt8](repeating: 0, count: 34))
                        + block(6, [UInt8](repeating: 1, count: 400_000)) + block(4, vorbis, last: true))
        let lyrics = await EmbeddedLyricsReader.read { file.prefix($0) }
        #expect(lyrics?.text == "[00:06.00]from flac")
    }

    // MARK: Bilingual bodies

    @Test func aBilingualLRCSplitsIntoLinesAndTranslations() throws {
        let body = "[00:01.00]こんにちは\n[00:01.00]你好\n[00:03.00]さようなら\n[00:03.00]再见"
        let lyrics = try #require(EmbeddedLyrics(tagText: body))
        #expect(lyrics.isTimed)
        let parsed = lyrics.parsed
        #expect(parsed.lines.map(\.text) == ["こんにちは", "さようなら"])
        #expect(parsed.lines.map(\.translation) == ["你好", "再见"])
    }

    @Test func emptyOrWhitespaceTagsAreNothing() {
        #expect(EmbeddedLyrics(tagText: " \r\n ") == nil)
    }
}

private actor RequestLog {
    private(set) var counts: [Int] = []
    func append(_ count: Int) { counts.append(count) }
}

// MARK: - When the player reads them

@MainActor
@Suite struct EmbeddedLyricsLoaderTests {

    /// Records reads, answering from a table keyed by URL.
    private final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var log: [URL] = []
        let answers: [URL: EmbeddedLyrics]
        init(_ answers: [URL: EmbeddedLyrics]) { self.answers = answers }
        func read(_ url: URL) -> EmbeddedLyrics? {
            lock.lock(); defer { lock.unlock() }
            log.append(url)
            return answers[url]
        }
        var urls: [URL] { lock.lock(); defer { lock.unlock() }; return log }
    }

    private let local = URL(fileURLWithPath: "/tmp/song.flac")
    private let remote = URL(string: "https://m.example.invalid/song.flac")!
    private let words = EmbeddedLyrics(text: "[00:01.00]hi", isTimed: true)

    private func settle(_ loader: EmbeddedLyricsLoader) async {
        for _ in 0..<200 where loader.isReading { await Task.yield() }
        for _ in 0..<5 { await Task.yield() }
    }

    @Test func readsNothingUntilTheServiceHasNoLyrics() async {
        let reads = Reads([local: words])
        let loader = EmbeddedLyricsLoader(readFile: { reads.read($0) }, readRemote: { reads.read($0) })
        var found: [(Int, EmbeddedLyrics)] = []
        loader.onFound = { found.append(($0, $1)) }
        loader.offer(localFile: local, trackID: 1)
        loader.offer(remoteURL: remote, trackID: 1)
        await settle(loader)
        #expect(reads.urls.isEmpty)
        loader.serviceHadNoLyrics(trackID: 1)
        await settle(loader)
        #expect(reads.urls == [local])
        #expect(found.map(\.0) == [1])
        #expect(found.first?.1 == words)
    }

    @Test func readsTheStreamFirstAndTheLocalCopyWhenTheStreamHadNothing() async {
        let reads = Reads([local: words])
        let loader = EmbeddedLyricsLoader(readFile: { reads.read($0) }, readRemote: { reads.read($0) })
        var found = 0
        loader.onFound = { _, _ in found += 1 }
        loader.serviceHadNoLyrics(trackID: 2)
        loader.offer(remoteURL: remote, trackID: 2)
        await settle(loader)
        #expect(reads.urls == [remote])
        #expect(found == 0)
        loader.offer(localFile: local, trackID: 2)
        await settle(loader)
        #expect(reads.urls == [remote, local])
        #expect(found == 1)
        // Found once; later offers read nothing more.
        loader.offer(localFile: URL(fileURLWithPath: "/tmp/other.flac"), trackID: 2)
        await settle(loader)
        #expect(reads.urls.count == 2)
    }

    @Test func aTrackChangeDropsEverything() async {
        let reads = Reads([local: words])
        let loader = EmbeddedLyricsLoader(readFile: { reads.read($0) }, readRemote: { reads.read($0) })
        var found = 0
        loader.onFound = { _, _ in found += 1 }
        loader.serviceHadNoLyrics(trackID: 3)
        loader.reset(trackID: 4)
        loader.offer(localFile: local, trackID: 4)
        await settle(loader)
        #expect(reads.urls.isEmpty)
        // Words wanted for one track are not read off another's file.
        loader.serviceHadNoLyrics(trackID: 5)
        loader.offer(localFile: local, trackID: 6)
        await settle(loader)
        #expect(reads.urls.isEmpty)
        #expect(found == 0)
    }
}
