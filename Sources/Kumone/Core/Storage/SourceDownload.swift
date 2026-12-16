import AVFoundation
import CryptoKit
import Foundation

/// A download from the enabled third-party audio sources, for a song the
/// service won't let download (#256). Unlike the service, a source gives
/// no MD5 or size up front, so the song is fetched first and described
/// from its bytes; the store's validator then decodes it in full and
/// rejects a recording whose length is not the song's (a wrong match).
enum SourceDownload {
    /// The offline identity's source for audio from source `id`, as the
    /// caches name it.
    static func tag(for id: AudioSourceID) -> String { "unblock:\(id.rawValue)" }

    static func isSourceTag(_ tag: String) -> Bool { tag.hasPrefix("unblock:") }

    static func fetch(track: Track, accountScope: String) async throws -> (file: URL, descriptor: OfflineAudioDescriptor) {
        let providers = await MainActor.run { AudioSourceLineup.current() }
        let resolution = await UnblockService.resolve(track, providers: providers, excluding: [])
        guard let source = resolution.source else { throw OfflineAudioError.unavailable }
        try Task.checkCancellation()

        var request = URLRequest(url: source.url)
        request.timeoutInterval = 60
        let (temporary, response) = try await NetworkProxy.sharedSession.download(for: request)
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("SourceDownloads", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(UUID().uuidString)
        try fileManager.moveItem(at: temporary, to: file)
        do {
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw OfflineAudioError.invalidResponse
            }
            let descriptor = try describe(file: file, track: track, accountScope: accountScope,
                                          source: tag(for: source.id))
            return (file, descriptor)
        } catch {
            try? fileManager.removeItem(at: file)
            throw error
        }
    }

    /// Size, MD5, container and an honest quality label from the bytes.
    static func describe(file: URL, track: Track, accountScope: String, source: String) throws -> OfflineAudioDescriptor {
        let size = Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        guard size > 0 else { throw OfflineAudioError.incomplete }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 16) ?? Data()
        guard let format = format(of: head) else { throw OfflineAudioError.invalidAudio }
        try handle.seek(toOffset: 0)
        var digest = Insecure.MD5()
        while let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty { digest.update(data: data) }
        let md5 = digest.finalize().map { String(format: "%02x", $0) }.joined()

        var duration = track.duration
        if duration <= 0 {
            let audio = try AVAudioFile(forReading: file)
            duration = Double(audio.length) / max(audio.processingFormat.sampleRate, 1)
        }
        guard duration > 0 else { throw OfflineAudioError.invalidAudio }
        let identity = OfflineAudioIdentity(accountScope: accountScope, trackID: track.id, source: source,
                                            quality: quality(format: format, bytes: size, duration: duration).rawValue,
                                            format: format, contentMD5: md5)
        let descriptor = OfflineAudioDescriptor(identity: identity, byteCount: size, duration: duration)
        try descriptor.validate()
        return descriptor
    }

    static func format(of head: Data) -> OfflineAudioFormat? {
        let bytes = [UInt8](head)
        guard bytes.count >= 4 else { return nil }
        if bytes.starts(with: Array("fLaC".utf8)) { return .flac }
        if bytes.count >= 8, Array(bytes[4..<8]) == Array("ftyp".utf8) { return .m4a }
        if bytes.starts(with: Array("ID3".utf8)) { return .mp3 }
        if bytes[0] == 0xFF, bytes[1] & 0xE0 == 0xE0 { return .mp3 }
        return nil
    }

    /// Lossless for FLAC; otherwise by average bit rate.
    static func quality(format: OfflineAudioFormat, bytes: Int64, duration: TimeInterval) -> AudioQuality {
        if format == .flac { return .lossless }
        let kbps = Double(bytes) * 8 / duration / 1000
        if kbps >= 256 { return .exhigh }
        if kbps >= 160 { return .higher }
        return .standard
    }
}
