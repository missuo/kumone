import Foundation

/// The imported scripts on disk:
///
/// ```
/// Application Support/Kumone/CustomSources/
///   manifest.json        records, in import order
///   scripts/<id>.js      each script, as imported
/// ```
struct CustomSourceLibrary: Sendable {
    let directory: URL

    static var standard: CustomSourceLibrary {
        CustomSourceLibrary(directory: KumonePaths.applicationSupport
            .appendingPathComponent("CustomSources", isDirectory: true))
    }

    private struct Manifest: Codable {
        var version = 1
        var sources: [CustomSourceRecord]
    }

    var manifestURL: URL { directory.appendingPathComponent("manifest.json") }
    var scriptsDirectory: URL { directory.appendingPathComponent("scripts", isDirectory: true) }

    func scriptURL(id: String) -> URL {
        scriptsDirectory.appendingPathComponent("\(id).js")
    }

    /// The records on disk; none when the manifest is missing or unreadable.
    func loadRecords() -> [CustomSourceRecord] {
        guard let data = try? Data(contentsOf: manifestURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(Manifest.self, from: data) else { return [] }
        // A record whose script went missing cannot run; drop it.
        return manifest.sources.filter { FileManager.default.fileExists(atPath: scriptURL(id: $0.id).path) }
    }

    func saveRecords(_ records: [CustomSourceRecord]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Manifest(sources: records)).write(to: manifestURL, options: .atomic)
    }

    func readScript(id: String) throws -> String {
        let data = try Data(contentsOf: scriptURL(id: id))
        guard let text = String(data: data, encoding: .utf8) else { throw CustomSourceError.notText }
        return text
    }

    func writeScript(_ text: String, id: String) throws {
        try FileManager.default.createDirectory(at: scriptsDirectory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: scriptURL(id: id), options: .atomic)
    }

    func deleteScript(id: String) {
        try? FileManager.default.removeItem(at: scriptURL(id: id))
    }
}
