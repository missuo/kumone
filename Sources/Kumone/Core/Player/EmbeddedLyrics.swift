import AVFoundation
import Foundation

/// Lyrics carried in an audio file's own tags (#209).
///
/// Songs a user uploads to their NetEase cloud drive (云盘) often come with
/// words the service never matched: the file has them, the lyric API answers
/// with nothing. These are read from the file the player already has — a
/// cache entry, a download or a temporary playback file — or, when nothing is
/// on disk yet, from the first bytes of the stream.
struct EmbeddedLyrics: Equatable, Sendable {
    /// An LRC body when `isTimed`, plain text otherwise.
    let text: String
    let isTimed: Bool
    /// The translation half of a bilingual LRC (two lines per timestamp),
    /// split off so it shows as a translation rather than as extra lines.
    var translation: String?

    /// Builds from whatever a tag held: timed when the text carries LRC
    /// timestamps with words after them, plain text otherwise. Nil when
    /// there is nothing to show.
    init?(tagText raw: String) {
        let text = Self.normalizedLineBreaks(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let timed = LyricsParser.parseLRC(text).filter { !$0.text.isEmpty }
        if timed.isEmpty {
            self.init(text: text, isTimed: false)
        } else {
            let (main, translation) = Self.splitBilingual(text)
            self.init(text: main, isTimed: true, translation: translation)
        }
    }

    init(text: String, isTimed: Bool, translation: String? = nil) {
        self.text = text
        self.isTimed = isTimed
        self.translation = translation
    }

    /// The same shape the lyric API answers with, so timed words take exactly
    /// the path server lyrics take (parser, cursor, `.lrc` sidecar).
    var response: LyricResponse? {
        guard isTimed else { return nil }
        return LyricResponse(lrc: .init(lyric: text), tlyric: translation.map { .init(lyric: $0) },
                             romalrc: nil, yrc: nil, ytlrc: nil, yromalrc: nil,
                             lyricUser: nil, transUser: nil, nolyric: nil, uncollected: nil)
    }

    /// What the lyrics view shows.
    var parsed: ParsedLyrics {
        if let response { return LyricsParser.parse(response) }
        return LyricsParser.parseUnsynced(text)
    }

    static func normalizedLineBreaks(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// A bilingual LRC repeats each timestamp: the line, then its
    /// translation. When most stamped lines come in such pairs, the second of
    /// each pair is moved to a translation body. Anything else is left as is.
    static func splitBilingual(_ text: String) -> (main: String, translation: String?) {
        let lines = text.components(separatedBy: "\n")
        let stamp = #/^\s*(\[\d+:\d+(?:[.:]\d+)?\])+/#
        var seen: [String: Int] = [:]
        var stamped = 0
        for line in lines {
            guard let match = line.firstMatch(of: stamp) else { continue }
            let content = line[match.range.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !content.isEmpty else { continue }
            stamped += 1
            seen[String(match.output.0).trimmingCharacters(in: .whitespaces), default: 0] += 1
        }
        let pairs = seen.values.filter { $0 == 2 }.count
        guard stamped > 0, pairs * 2 * 10 >= stamped * 6 else { return (text, nil) }
        var main: [String] = []
        var translation: [String] = []
        var counts: [String: Int] = [:]
        for line in lines {
            guard let match = line.firstMatch(of: stamp) else {
                main.append(line)
                continue
            }
            let key = String(match.output.0).trimmingCharacters(in: .whitespaces)
            let content = line[match.range.upperBound...].trimmingCharacters(in: .whitespaces)
            counts[key, default: 0] += 1
            if counts[key] == 2, !content.isEmpty, seen[key] == 2 {
                translation.append(line)
            } else {
                main.append(line)
            }
        }
        return (main.joined(separator: "\n"), translation.joined(separator: "\n"))
    }
}

/// Finds lyrics in an audio file's tags: ID3v2 `USLT`/`SYLT` (MP3, and
/// FLAC files carrying an ID3 block), FLAC/Vorbis comments (`LYRICS`,
/// `UNSYNCEDLYRICS`), and through AVFoundation whatever else it knows —
/// MP4's `©lyr` above all.
///
/// The ID3 and FLAC tags sit at the start of the file, so they are parsed
/// from a prefix: a local file reads only that much, a stream fetches only
/// that much. A timed body wins over an untimed one wherever both exist.
enum EmbeddedLyricsReader {
    /// Cover art lives in the same tags and can run to megabytes; a tag
    /// larger than this is parsed as far as it was read.
    static let maximumPrefixBytes = 16 << 20
    static let initialPrefixBytes = 128 << 10

    enum PrefixResult: Equatable {
        case found(EmbeddedLyrics)
        /// The tags are there but end further in; read this many bytes.
        case needsBytes(Int)
        case none
    }

    // MARK: - Sources

    static func read(fileAt url: URL) async -> EmbeddedLyrics? {
        let found = await read { count in
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            return try handle.read(upToCount: count) ?? Data()
        }
        if let found { return found }
        return await readWithAVFoundation(AVURLAsset(url: url))
    }

    /// The tags at the start of a stream, fetched without the rest of it.
    static func read(remote url: URL, session: URLSession = .shared) async -> EmbeddedLyrics? {
        var sawMP4Header = false
        let found = await read { count in
            let data = try await fetchPrefix(of: url, count: count, session: session)
            if data.count >= 8, data.dropFirst(4).prefix(4).elementsEqual([0x66, 0x74, 0x79, 0x70]) {
                sawMP4Header = true
            }
            return data
        }
        if let found { return found }
        guard !Task.isCancelled else { return nil }
        // MP4 keeps its tags in `moov`, possibly at the far end: let
        // AVFoundation fetch just the boxes it needs.
        let ext = url.pathExtension.lowercased()
        guard sawMP4Header || ["m4a", "mp4", "aac", "alac"].contains(ext) else { return nil }
        return await readWithAVFoundation(AVURLAsset(url: url))
    }

    /// Grows the prefix until the tags at the front of the file are whole.
    static func read(prefix: (Int) async throws -> Data) async -> EmbeddedLyrics? {
        var count = initialPrefixBytes
        var lastCount = -1
        while !Task.isCancelled {
            guard let data = try? await prefix(count) else { return nil }
            let reachedEnd = data.count < count || count >= maximumPrefixBytes || data.count == lastCount
            switch parse(prefix: data, isComplete: reachedEnd) {
            case .found(let lyrics):
                return lyrics
            case .none:
                return nil
            case .needsBytes(let wanted):
                guard !reachedEnd else { return nil }
                lastCount = data.count
                count = min(max(wanted, count * 2), maximumPrefixBytes)
            }
        }
        return nil
    }

    private static func fetchPrefix(of url: URL, count: Int, session: URLSession) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-\(count - 1)", forHTTPHeaderField: "Range")
        // Streamed, so a server that ignores the range cannot make this
        // download the whole song.
        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        data.reserveCapacity(count)
        for try await byte in bytes {
            data.append(byte)
            if data.count >= count { break }
        }
        return data
    }

    private static func readWithAVFoundation(_ asset: AVURLAsset) async -> EmbeddedLyrics? {
        var candidates: [String] = []
        if let items = try? await asset.load(.metadata) {
            for item in items {
                guard let identifier = item.identifier,
                      lyricIdentifiers.contains(identifier) else { continue }
                if let text = try? await item.load(.stringValue) { candidates.append(text) }
            }
        }
        if candidates.isEmpty, let text = try? await asset.load(.lyrics) {
            candidates.append(text)
        }
        return best(candidates.compactMap(EmbeddedLyrics.init(tagText:)))
    }

    private static let lyricIdentifiers: Set<AVMetadataIdentifier> = [
        .iTunesMetadataLyrics,
        .id3MetadataUnsynchronizedLyric,
    ]

    /// Timed beats untimed; among equals the first found (tag order).
    static func best(_ candidates: [EmbeddedLyrics]) -> EmbeddedLyrics? {
        candidates.first(where: \.isTimed) ?? candidates.first
    }

    // MARK: - Prefix parsing

    /// Lyrics from the tags at the start of a file. `isComplete` says no
    /// more bytes will come: parse what is there rather than ask for more.
    static func parse(prefix data: Data, isComplete: Bool) -> PrefixResult {
        let bytes = [UInt8](data)
        var candidates: [EmbeddedLyrics] = []
        var offset = 0
        // An ID3v2 tag may precede anything, FLAC included.
        if bytes.count >= 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 {
            guard let tag = ID3.tagLength(bytes) else { return .none }
            if tag > bytes.count, !isComplete { return .needsBytes(tag) }
            candidates += ID3.lyrics(in: Array(bytes.prefix(tag)))
            offset = tag
        } else if bytes.count < 10, !isComplete {
            return .needsBytes(initialPrefixBytes)
        }
        if bytes.count >= offset + 4,
           bytes[offset] == 0x66, bytes[offset + 1] == 0x4C,
           bytes[offset + 2] == 0x61, bytes[offset + 3] == 0x43 {  // "fLaC"
            switch FLAC.lyrics(in: bytes, from: offset + 4, isComplete: isComplete) {
            case .needsBytes(let wanted): return .needsBytes(wanted)
            case .found(let texts): candidates += texts
            }
        } else if bytes.count < offset + 4, !isComplete, candidates.isEmpty {
            // Only worth more bytes when the ID3 tag had nothing: what
            // follows it may be a FLAC stream with comments of its own.
            return .needsBytes(offset + initialPrefixBytes)
        }
        return best(candidates).map(PrefixResult.found) ?? .none
    }

    // MARK: - ID3v2

    enum ID3 {
        /// The whole tag's length, header and footer included.
        static func tagLength(_ b: [UInt8]) -> Int? {
            guard b.count >= 10, (2...4).contains(b[3]) else { return nil }
            guard let size = syncsafe(b[6], b[7], b[8], b[9]) else { return nil }
            let footer = b[3] == 4 && b[5] & 0x10 != 0 ? 10 : 0
            return 10 + size + footer
        }

        static func lyrics(in tag: [UInt8]) -> [EmbeddedLyrics] {
            guard let length = tagLength(tag) else { return [] }
            let version = tag[3]
            let flags = tag[5]
            var body = Array(tag[10..<min(tag.count, length)])
            // v2.2/2.3: one flag for the whole tag. v2.4 sets it per frame
            // (and in the header when every frame has it).
            let wholeTagUnsync = flags & 0x80 != 0
            if wholeTagUnsync, version < 4 { body = removeUnsynchronisation(body) }
            var offset = 0
            if version >= 3, flags & 0x40 != 0, body.count >= 4 {
                // Extended header: v2.4 counts itself (syncsafe), v2.3 not.
                if version == 4, let size = syncsafe(body[0], body[1], body[2], body[3]) {
                    offset = size
                } else {
                    offset = 4 + Int(bigEndian: body, at: 0)
                }
            }
            var unsynced: [EmbeddedLyrics] = []
            var synced: [EmbeddedLyrics] = []
            let headerSize = version == 2 ? 6 : 10
            while offset + headerSize <= body.count {
                let idBytes = body[offset..<offset + (version == 2 ? 3 : 4)]
                guard idBytes.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) })
                else { break }  // padding, or garbage
                let id = String(decoding: idBytes, as: UTF8.self)
                var size: Int
                var formatFlags: UInt8 = 0
                switch version {
                case 2:
                    size = Int(body[offset + 3]) << 16 | Int(body[offset + 4]) << 8 | Int(body[offset + 5])
                case 3:
                    size = Int(bigEndian: body, at: offset + 4)
                    formatFlags = body[offset + 9]
                default:
                    // Some writers (old iTunes) put plain sizes in v2.4.
                    size = syncsafe(body[offset + 4], body[offset + 5], body[offset + 6], body[offset + 7])
                        ?? Int(bigEndian: body, at: offset + 4)
                    formatFlags = body[offset + 9]
                }
                let start = offset + headerSize
                guard size > 0, start + size <= body.count else { break }
                var frame = Array(body[start..<start + size])
                offset = start + size

                var usable = true
                if version == 3 {
                    // Compressed or encrypted: not worth a zlib dependency.
                    if formatFlags & 0xC0 != 0 { usable = false }
                    if formatFlags & 0x20 != 0, !frame.isEmpty { frame.removeFirst() }  // group id
                } else if version == 4 {
                    if formatFlags & 0x0C != 0 { usable = false }
                    if formatFlags & 0x40 != 0, !frame.isEmpty { frame.removeFirst() }
                    if formatFlags & 0x01 != 0, frame.count >= 4 { frame.removeFirst(4) }
                    if formatFlags & 0x02 != 0 || wholeTagUnsync { frame = removeUnsynchronisation(frame) }
                }
                guard usable else { continue }
                switch id {
                case "USLT", "ULT":
                    if let text = unsynchronisedLyric(frame), let lyrics = EmbeddedLyrics(tagText: text) {
                        unsynced.append(lyrics)
                    }
                case "SYLT", "SLT":
                    if let lrc = synchronisedLyric(frame), let lyrics = EmbeddedLyrics(tagText: lrc) {
                        synced.append(lyrics)
                    }
                case "TXXX", "TXX":
                    if let text = userDefinedLyric(frame), let lyrics = EmbeddedLyrics(tagText: text) {
                        unsynced.append(lyrics)
                    }
                default:
                    continue
                }
            }
            return synced + unsynced
        }

        /// `USLT`: encoding, language, descriptor, text.
        static func unsynchronisedLyric(_ frame: [UInt8]) -> String? {
            guard frame.count > 4 else { return nil }
            let encoding = frame[0]
            let afterDescriptor = terminatedString(frame, from: 4, encoding: encoding).next
            guard afterDescriptor <= frame.count else { return nil }
            return decode(Array(frame[afterDescriptor...]), encoding: encoding)
        }

        /// `TXXX`: encoding, description, value. Some taggers store lyrics in
        /// user-defined text frames (`LYRICS`, `UNSYNCEDLYRICS`, etc.).
        static func userDefinedLyric(_ frame: [UInt8]) -> String? {
            guard frame.count > 2 else { return nil }
            let encoding = frame[0]
            let (description, valueStart) = terminatedString(frame, from: 1, encoding: encoding)
            guard let description,
                  FLAC.lyricFields.contains(description.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()),
                  valueStart < frame.count else { return nil }
            return decode(Array(frame[valueStart...]), encoding: encoding)
        }

        /// `SYLT`: encoding, language, timestamp format, content type,
        /// descriptor, then (text, 32-bit time) pairs. Only millisecond
        /// stamps can be placed on a clock; MPEG frame stamps cannot.
        static func synchronisedLyric(_ frame: [UInt8]) -> String? {
            guard frame.count > 6 else { return nil }
            let encoding = frame[0]
            guard frame[4] == 2 else { return nil }
            var offset = terminatedString(frame, from: 6, encoding: encoding).next
            var entries: [(text: String, ms: Int)] = []
            while offset < frame.count {
                let (text, next) = terminatedString(frame, from: offset, encoding: encoding)
                guard next + 4 <= frame.count else { break }
                entries.append((text ?? "", Int(bigEndian: frame, at: next)))
                offset = next + 4
            }
            guard !entries.isEmpty else { return nil }
            // Two conventions: one entry per line, or one per syllable with a
            // newline opening each line. The newline says which.
            let perSyllable = entries.contains { $0.text.hasPrefix("\n") || $0.text.hasPrefix("\r") }
            var lines: [(ms: Int, text: String)] = []
            for entry in entries {
                let text = EmbeddedLyrics.normalizedLineBreaks(entry.text)
                if !perSyllable || text.hasPrefix("\n") || lines.isEmpty {
                    lines.append((entry.ms, String(text.drop { $0 == "\n" })))
                } else {
                    lines[lines.count - 1].text += text
                }
            }
            return lines.map { "\(stamp($0.ms))\($0.text.trimmingCharacters(in: .whitespacesAndNewlines))" }
                .joined(separator: "\n")
        }

        static func stamp(_ ms: Int) -> String {
            let minutes = ms / 60_000
            let seconds = (ms % 60_000) / 1000
            let centiseconds = (ms % 1000) / 10
            return String(format: "[%02d:%02d.%02d]", minutes, seconds, centiseconds)
        }

        /// A string ended by the encoding's terminator (or the frame), and
        /// the offset just past it.
        static func terminatedString(_ b: [UInt8], from start: Int, encoding: UInt8) -> (text: String?, next: Int) {
            guard start < b.count else { return (nil, b.count) }
            let wide = encoding == 1 || encoding == 2
            var end = start
            if wide {
                while end + 1 < b.count, !(b[end] == 0 && b[end + 1] == 0) { end += 2 }
                let next = min(end + 2, b.count)
                return (decode(Array(b[start..<min(end, b.count)]), encoding: encoding), next)
            }
            while end < b.count, b[end] != 0 { end += 1 }
            return (decode(Array(b[start..<end]), encoding: encoding), min(end + 1, b.count))
        }

        static func decode(_ b: [UInt8], encoding: UInt8) -> String? {
            var bytes = b
            switch encoding {
            case 1:
                // UTF-16 with a byte-order mark (big-endian without one).
                while bytes.count >= 2, bytes[bytes.count - 1] == 0, bytes[bytes.count - 2] == 0 {
                    bytes.removeLast(2)
                }
                return String(data: Data(bytes), encoding: .utf16)
            case 2:
                while bytes.count >= 2, bytes[bytes.count - 1] == 0, bytes[bytes.count - 2] == 0 {
                    bytes.removeLast(2)
                }
                return String(data: Data(bytes), encoding: .utf16BigEndian)
            case 3:
                while bytes.last == 0 { bytes.removeLast() }
                return String(data: Data(bytes), encoding: .utf8)
            default:
                while bytes.last == 0 { bytes.removeLast() }
                return decodeLegacy(bytes)
            }
        }

        /// "ISO-8859-1" by the spec, but Chinese taggers routinely store GBK
        /// there. UTF-8 first (also common), then GB18030 when it reads as
        /// Chinese, then Latin-1.
        static func decodeLegacy(_ b: [UInt8]) -> String? {
            if b.allSatisfy({ $0 < 0x80 }) { return String(decoding: b, as: UTF8.self) }
            if let utf8 = String(data: Data(b), encoding: .utf8) { return utf8 }
            let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            if let chinese = String(data: Data(b), encoding: gb18030) {
                let nonASCII = chinese.unicodeScalars.filter { !$0.isASCII }
                let han = nonASCII.filter { (0x4E00...0x9FFF).contains($0.value) || (0x3000...0x303F).contains($0.value)
                    || (0xFF00...0xFFEF).contains($0.value) }
                if !nonASCII.isEmpty, han.count * 10 >= nonASCII.count * 8 { return chinese }
            }
            return String(data: Data(b), encoding: .isoLatin1)
        }

        /// Undoes ID3 unsynchronisation: every `FF 00` was `FF`.
        static func removeUnsynchronisation(_ b: [UInt8]) -> [UInt8] {
            var out: [UInt8] = []
            out.reserveCapacity(b.count)
            var index = 0
            while index < b.count {
                out.append(b[index])
                if b[index] == 0xFF, index + 1 < b.count, b[index + 1] == 0 { index += 1 }
                index += 1
            }
            return out
        }

        static func syncsafe(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Int? {
            guard (a | b | c | d) & 0x80 == 0 else { return nil }
            return Int(a) << 21 | Int(b) << 14 | Int(c) << 7 | Int(d)
        }
    }

    // MARK: - FLAC

    enum FLAC {
        enum Result { case found([EmbeddedLyrics]), needsBytes(Int) }

        /// Walks the metadata blocks after `fLaC` to the Vorbis comment.
        static func lyrics(in b: [UInt8], from start: Int, isComplete: Bool) -> Result {
            var offset = start
            while true {
                guard offset + 4 <= b.count else {
                    return isComplete ? .found([]) : .needsBytes(offset + 4 + initialPrefixBytes)
                }
                let isLast = b[offset] & 0x80 != 0
                let type = b[offset] & 0x7F
                let length = Int(b[offset + 1]) << 16 | Int(b[offset + 2]) << 8 | Int(b[offset + 3])
                let body = offset + 4
                if type == 4 {
                    guard body + length <= b.count else {
                        return isComplete ? .found([]) : .needsBytes(body + length)
                    }
                    return .found(vorbisLyrics(Array(b[body..<body + length])))
                }
                if isLast || type == 0x7F { return .found([]) }
                offset = body + length
            }
        }

        static let lyricFields: [String] = ["LYRICS", "LYRIC", "UNSYNCEDLYRICS", "UNSYNCED LYRICS",
                                            "UNSYNCED_LYRICS", "SYNCEDLYRICS"]

        /// The comment block: vendor string, then `KEY=value` comments, all
        /// lengths little-endian.
        static func vorbisLyrics(_ b: [UInt8]) -> [EmbeddedLyrics] {
            var offset = 0
            func u32() -> Int? {
                guard offset + 4 <= b.count else { return nil }
                defer { offset += 4 }
                return Int(b[offset]) | Int(b[offset + 1]) << 8 | Int(b[offset + 2]) << 16 | Int(b[offset + 3]) << 24
            }
            guard let vendor = u32(), offset + vendor <= b.count else { return [] }
            offset += vendor
            guard let count = u32() else { return [] }
            var byField: [String: [String]] = [:]
            for _ in 0..<count {
                guard let length = u32(), offset + length <= b.count else { break }
                let comment = String(decoding: b[offset..<offset + length], as: UTF8.self)
                offset += length
                guard let equals = comment.firstIndex(of: "=") else { continue }
                let field = comment[..<equals].uppercased()
                byField[field, default: []].append(String(comment[comment.index(after: equals)...]))
            }
            return lyricFields.flatMap { byField[$0] ?? [] }.compactMap(EmbeddedLyrics.init(tagText:))
        }
    }
}

private extension Int {
    /// A 32-bit big-endian integer at `offset`.
    init(bigEndian b: [UInt8], at offset: Int) {
        guard offset + 4 <= b.count else { self = 0; return }
        self = Int(b[offset]) << 24 | Int(b[offset + 1]) << 16 | Int(b[offset + 2]) << 8 | Int(b[offset + 3])
    }
}

/// Decides when the current track's embedded lyrics are read, for both
/// players. Nothing happens until the service has answered with no words for
/// a cloud-drive upload (`serviceHadNoLyrics`); from then on the first local
/// copy offered is read, or — while none exists — the stream's first bytes.
/// A remote read that finds nothing still leaves the local file to try when
/// it lands. One read at a time, all of it dropped on a track change.
@MainActor
final class EmbeddedLyricsLoader {
    typealias Reader = @Sendable (URL) async -> EmbeddedLyrics?

    private let readFile: Reader
    private let readRemote: Reader
    /// Called with the track the words belong to; the caller still checks it
    /// is the one playing.
    var onFound: ((Int, EmbeddedLyrics) -> Void)?

    private var trackID: Int?
    private var wanted = false
    private var localFile: URL?
    private var remoteURL: URL?
    private var triedLocal: URL?
    private var triedRemote: URL?
    private var task: Task<Void, Never>?

    init(readFile: @escaping Reader = { await EmbeddedLyricsReader.read(fileAt: $0) },
         readRemote: @escaping Reader = { await EmbeddedLyricsReader.read(remote: $0) }) {
        self.readFile = readFile
        self.readRemote = readRemote
    }

    /// A new track: everything known about the previous one is dropped.
    func reset(trackID: Int? = nil) {
        task?.cancel()
        task = nil
        self.trackID = trackID
        wanted = false
        localFile = nil
        remoteURL = nil
        triedLocal = nil
        triedRemote = nil
    }

    /// The lyric service had nothing (or could not be asked) for this track.
    func serviceHadNoLyrics(trackID: Int) {
        adopt(trackID)
        wanted = true
        attempt()
    }

    /// A complete copy of the track is on this device.
    func offer(localFile url: URL, trackID: Int) {
        adopt(trackID)
        guard url != localFile else { return }
        localFile = url
        attempt()
    }

    /// Where the track streams from, for a header read before any local copy.
    func offer(remoteURL url: URL, trackID: Int) {
        adopt(trackID)
        guard url.scheme == "https" || url.scheme == "http" else { return }
        remoteURL = url
        attempt()
    }

    /// Whether a read is running, for tests.
    var isReading: Bool { task != nil }

    private func adopt(_ trackID: Int) {
        if self.trackID != trackID { reset(trackID: trackID) }
    }

    private func attempt() {
        guard wanted, task == nil, let trackID else { return }
        let read: (URL, Reader)
        if let localFile, localFile != triedLocal {
            triedLocal = localFile
            read = (localFile, readFile)
        } else if localFile == nil, let remoteURL, remoteURL != triedRemote {
            triedRemote = remoteURL
            read = (remoteURL, readRemote)
        } else {
            return
        }
        task = Task { [weak self] in
            let found = await read.1(read.0)
            guard let self, !Task.isCancelled, self.trackID == trackID else { return }
            self.task = nil
            if let found, self.wanted {
                self.wanted = false
                self.onFound?(trackID, found)
            } else {
                self.attempt()
            }
        }
    }
}
