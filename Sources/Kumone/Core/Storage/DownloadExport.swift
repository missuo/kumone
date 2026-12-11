import Foundation

/// Copies of downloaded songs under readable names ("Artist - Title.flac"),
/// for the share sheet or a folder the user picks (#256). The store keeps
/// its own files under hashed names; these are throwaway copies.
@MainActor
enum DownloadExport {
    struct Item {
        let track: Track
        let url: URL
    }

    /// Copies the downloaded files of `tracks` into a fresh temporary folder.
    /// Songs without a complete download are skipped.
    static func prepare(_ tracks: [Track]) async -> [Item] {
        guard let scope = DownloadManager.shared.accountScope else { return [] }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Export-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var items: [Item] = []
        var used: Set<String> = []
        for track in tracks {
            guard let file = try? await OfflineStore.shared.exportableFile(accountScope: scope, trackID: track.id) else { continue }
            var name = fileName(for: track)
            var suffix = 2
            while used.contains(name.lowercased()) { name = "\(fileName(for: track)) (\(suffix))"; suffix += 1 }
            used.insert(name.lowercased())
            let target = folder.appendingPathComponent(name).appendingPathExtension(file.format.rawValue)
            let copied: Bool = await Task.detached(priority: .userInitiated) {
                (try? FileManager.default.copyItem(at: file.url, to: target)) != nil
            }.value
            if copied { items.append(Item(track: track, url: target)) }
        }
        return items
    }

    /// "Artist1, Artist2 - Title", without characters file systems refuse.
    static func fileName(for track: Track) -> String {
        let artists = track.artists.map(\.name).filter { !$0.isEmpty }.joined(separator: ", ")
        let raw = artists.isEmpty ? track.name : "\(artists) - \(track.name)"
        let cleaned = raw.map { "/\\:?%*|\"<>".contains($0) || $0.isNewline ? "_" : $0 }
        let name = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return String((name.isEmpty ? "\(track.id)" : name).prefix(180))
    }

    static func cleanUp(_ items: [Item]) {
        guard let folder = items.first?.url.deletingLastPathComponent() else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
