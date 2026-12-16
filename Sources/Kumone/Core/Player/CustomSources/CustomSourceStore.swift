import Combine
import Foundation

/// One imported custom source as the settings UI shows it.
struct CustomSourceItem: Identifiable, Hashable {
    enum Status: Hashable {
        /// Not started yet this launch.
        case unknown
        /// Started; serves `musicUrl` for these LX sources (`wy`, `kw`, …).
        case ready(sources: [String])
        /// Failed to start.
        case failed(String)
    }

    let id: String
    /// The id unblock and the source order use: `custom:<id>`.
    let sourceID: AudioSourceID
    let metadata: CustomSourceMetadata
    let isEnabled: Bool
    let importedAt: Date
    /// Where it was downloaded from, for an http(s) import.
    let originURL: URL?
    let status: Status
    /// The latest failure (start-up or request), cleared by a success.
    let lastError: String?
    /// What the script announced with `lx.send('updateAlert', …)`.
    let updateAlert: CustomSourceScript.UpdateAlert?
}

/// A row of the combined source list: built-in and custom sources in the
/// order unblock asks them.
struct AudioSourceEntry: Identifiable, Hashable {
    let id: AudioSourceID
    let displayName: String
    let isEnabled: Bool
    var isCustom: Bool { !id.isBuiltIn }
}

/// Where the built-in source switches and the combined order live
/// (`SettingsManager` in the app).
@MainActor
protocol AudioSourcePreferences: AnyObject {
    var enabledAudioSourceIDs: Set<AudioSourceID> { get set }
    var audioSourceOrder: [AudioSourceID] { get set }
}

/// The imported LX Music custom sources: what the settings UI binds to and
/// what unblock draws its custom providers from.
@MainActor
final class CustomSourceStore: ObservableObject {
    static let shared = CustomSourceStore()

    /// Custom sources in unblock order.
    @Published private(set) var items: [CustomSourceItem] = []

    let runtime: CustomSourceRuntime
    private let library: CustomSourceLibrary
    private let preferences: AudioSourcePreferences
    private let downloadSession: URLSession
    private let songLookup: any CustomSourceSongLookup
    private var records: [CustomSourceRecord]
    private var statuses: [String: CustomSourceItem.Status] = [:]
    private var errors: [String: String] = [:]
    private var verifyRuns: [String: Int] = [:]
    private var updateAlerts: [String: CustomSourceScript.UpdateAlert] = [:]
    private var cancellables: Set<AnyCancellable> = []

    /// Download limit for an http(s) import.
    static let downloadTimeout: TimeInterval = 20

    init(
        library: CustomSourceLibrary = .standard,
        preferences: AudioSourcePreferences? = nil,
        configuration: CustomSourceScript.Configuration = .standard,
        initFailureCooldown: TimeInterval = 60,
        downloadSession: URLSession = NetworkProxy.sharedSession,
        songLookup: any CustomSourceSongLookup = BuiltInSongLookup()
    ) {
        let relay = EventRelay()
        self.library = library
        self.preferences = preferences ?? SettingsManager.shared
        self.downloadSession = downloadSession
        self.songLookup = songLookup
        self.runtime = CustomSourceRuntime(
            configuration: configuration,
            initFailureCooldown: initFailureCooldown,
            loader: { record in try library.readScript(id: record.id) },
            eventHandler: { event in
                Task { @MainActor in relay.store?.apply(event) }
            }
        )
        self.records = library.loadRecords()
        relay.store = self
        rebuildItems()

        if let settings = self.preferences as? SettingsManager {
            settings.$enabledAudioSourceIDs.map { _ in () }
                .merge(with: settings.$audioSourceOrder.map { _ in () })
                .receive(on: DispatchQueue.main)
                .sink { [weak self] in
                    self?.objectWillChange.send()
                    self?.rebuildItems()
                }
                .store(in: &cancellables)
        }
    }

    // MARK: - Reading

    func item(id: String) -> CustomSourceItem? {
        items.first { $0.id == id }
    }

    func lastError(for id: String) -> String? {
        errors[id]
    }

    var hasEnabledSources: Bool {
        records.contains(where: \.isEnabled)
    }

    /// Built-in and custom sources together, in unblock order.
    var sources: [AudioSourceEntry] {
        effectiveOrder.compactMap { id in
            if id.isBuiltIn {
                return AudioSourceEntry(
                    id: id,
                    displayName: id.displayName,
                    isEnabled: preferences.enabledAudioSourceIDs.contains(id)
                )
            }
            guard let record = record(for: id) else { return nil }
            return AudioSourceEntry(id: id, displayName: record.metadata.name, isEnabled: record.isEnabled)
        }
    }

    /// The enabled sources, built-in and custom, as unblock providers in the
    /// user's order.
    func unblockProviders(quality: AudioQuality) -> [any AudioSourceProvider] {
        effectiveOrder.compactMap { id -> (any AudioSourceProvider)? in
            if id.isBuiltIn {
                return preferences.enabledAudioSourceIDs.contains(id) ? UnblockService.builtInProvider(for: id) : nil
            }
            guard let record = record(for: id), record.isEnabled else { return nil }
            return CustomAudioSourceProvider(
                record: record,
                preferredQuality: quality,
                runtime: runtime,
                songLookup: songLookup
            )
        }
    }

    /// The script's console and error output this launch.
    func diagnostics(for id: String) async -> [CustomSourceScript.LogEntry] {
        await runtime.diagnostics(for: id)
    }

    // MARK: - Importing

    /// Imports a script from a file URL (a document picker's, security
    /// scoped or not) or downloads it from an http(s) URL. The new source
    /// is enabled and ordered last.
    @discardableResult
    func `import`(from url: URL) async throws -> CustomSourceItem {
        let data: Data
        var origin: URL?
        if url.isFileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= CustomSourceLimits.maxScriptBytes else {
                throw CustomSourceError.scriptTooLarge(limit: CustomSourceLimits.maxScriptBytes)
            }
            data = try Data(contentsOf: url)
        } else if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            data = try await download(url)
            origin = url
        } else {
            throw CustomSourceError.unsupportedURL
        }
        guard let text = String(data: data, encoding: .utf8) else { throw CustomSourceError.notText }
        let fallbackName = url.deletingPathExtension().lastPathComponent
        return try importScript(text, originURL: origin, fallbackName: fallbackName.isEmpty ? nil : fallbackName)
    }

    /// Imports script text (pasted, or already read).
    @discardableResult
    func importScript(_ text: String, originURL: URL? = nil, fallbackName: String? = nil) throws -> CustomSourceItem {
        let script = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CustomSourceError.emptyScript
        }
        guard script.utf8.count <= CustomSourceLimits.maxScriptBytes else {
            throw CustomSourceError.scriptTooLarge(limit: CustomSourceLimits.maxScriptBytes)
        }
        let metadata = try CustomSourceMetadata.parse(script, fallbackName: fallbackName)
        let hash = script.customSourceContentHash
        if let existing = records.first(where: { $0.contentHash == hash }) {
            throw CustomSourceError.duplicate(name: existing.metadata.name)
        }

        let record = CustomSourceRecord(
            id: UUID().uuidString.lowercased(),
            metadata: metadata,
            isEnabled: true,
            importedAt: Date(),
            originURL: originURL,
            contentHash: hash
        )
        try library.writeScript(script, id: record.id)
        var updated = records
        updated.append(record)
        do {
            try library.saveRecords(updated)
        } catch {
            library.deleteScript(id: record.id)
            throw error
        }
        records = updated
        preferences.audioSourceOrder = AudioSourceOrdering.effectiveOrder(
            stored: preferences.audioSourceOrder,
            customIDs: records.map(\.sourceID)
        )
        rebuildItems()
        return item(id: record.id)!
    }

    // MARK: - Editing

    func remove(id: String) {
        guard records.contains(where: { $0.id == id }) else { return }
        records.removeAll { $0.id == id }
        try? library.saveRecords(records)
        library.deleteScript(id: id)
        statuses[id] = nil
        errors[id] = nil
        updateAlerts[id] = nil
        preferences.audioSourceOrder.removeAll { $0 == .custom(id) }
        let runtime = runtime
        Task { await runtime.evict(id: id) }
        rebuildItems()
    }

    func remove(atOffsets offsets: IndexSet) {
        let ids = offsets.compactMap { items.indices.contains($0) ? items[$0].id : nil }
        ids.forEach(remove(id:))
    }

    /// Reorders the custom sources among themselves (`items` offsets);
    /// built-in sources keep their places in the combined order.
    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var customOrder = items.map(\.sourceID)
        customOrder.moveElements(fromOffsets: source, toOffset: destination)
        preferences.audioSourceOrder = AudioSourceOrdering.reorderingCustom(effectiveOrder, to: customOrder)
        records.sort { lhs, rhs in
            (customOrder.firstIndex(of: lhs.sourceID) ?? .max) < (customOrder.firstIndex(of: rhs.sourceID) ?? .max)
        }
        try? library.saveRecords(records)
        rebuildItems()
    }

    func setEnabled(_ enabled: Bool, id: String) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].isEnabled != enabled else { return }
        records[index].isEnabled = enabled
        try? library.saveRecords(records)
        if !enabled {
            let runtime = runtime
            Task { await runtime.evict(id: id) }
            statuses[id] = nil
        }
        errors[id] = nil
        rebuildItems()
    }

    func clearLastError(id: String) {
        errors[id] = nil
        rebuildItems()
    }

    /// Starts the script now (a "test" button) and reports how it went.
    @discardableResult
    func verify(id: String) async -> CustomSourceItem.Status {
        guard let record = records.first(where: { $0.id == id }) else { return .failed(CustomSourceError.notFound.localizedDescription) }
        // A newer 测试 (the one after import, then a tap) restarts the script
        // and cancels this one: only the latest run reports.
        let run = (verifyRuns[id] ?? 0) + 1
        verifyRuns[id] = run
        await runtime.evict(id: id)
        let result: Result<CustomSourceScript.Capabilities, Error>
        do {
            result = .success(try await runtime.capabilities(for: record))
        } catch {
            result = .failure(error)
        }
        guard verifyRuns[id] == run else { return statuses[id] ?? .unknown }
        switch result {
        case .success(let capabilities):
            statuses[id] = .ready(sources: capabilities.musicURLSources)
            errors[id] = nil
        case .failure(let error) where error is CancellationError:
            break
        case .failure(let error):
            statuses[id] = .failed(error.localizedDescription)
            errors[id] = error.localizedDescription
        }
        rebuildItems()
        return statuses[id] ?? .unknown
    }

    // MARK: - Combined order

    /// Reorders the combined list (`sources` offsets).
    func moveSources(fromOffsets source: IndexSet, toOffset destination: Int) {
        var order = sources.map(\.id)
        order.moveElements(fromOffsets: source, toOffset: destination)
        preferences.audioSourceOrder = order
        rebuildItems()
    }

    /// Turns any source, built-in or custom, on or off.
    func setSourceEnabled(_ enabled: Bool, for id: AudioSourceID) {
        if let scriptID = id.customScriptID {
            setEnabled(enabled, id: scriptID)
        } else if enabled {
            preferences.enabledAudioSourceIDs.insert(id)
        } else {
            preferences.enabledAudioSourceIDs.remove(id)
        }
        objectWillChange.send()
    }

    // MARK: - Internals

    private var effectiveOrder: [AudioSourceID] {
        AudioSourceOrdering.effectiveOrder(stored: preferences.audioSourceOrder, customIDs: records.map(\.sourceID))
    }

    private func record(for id: AudioSourceID) -> CustomSourceRecord? {
        guard let scriptID = id.customScriptID else { return nil }
        return records.first { $0.id == scriptID }
    }

    private func rebuildItems() {
        items = effectiveOrder.compactMap { id in
            guard let record = record(for: id) else { return nil }
            return CustomSourceItem(
                id: record.id,
                sourceID: record.sourceID,
                metadata: record.metadata,
                isEnabled: record.isEnabled,
                importedAt: record.importedAt,
                originURL: record.originURL,
                status: statuses[record.id] ?? .unknown,
                lastError: errors[record.id],
                updateAlert: updateAlerts[record.id]
            )
        }
    }

    fileprivate func apply(_ event: CustomSourceRuntime.Event) {
        switch event {
        case .ready(let id, let capabilities):
            statuses[id] = .ready(sources: capabilities.musicURLSources)
        case .initFailed(let id, let message):
            statuses[id] = .failed(message)
            errors[id] = message
        case .resolved(let id):
            errors[id] = nil
        case .requestFailed(let id, let message):
            errors[id] = message
        case .updateAlert(let id, let alert):
            updateAlerts[id] = alert
        }
        guard records.contains(where: { $0.id == event.scriptID }) else { return }
        rebuildItems()
    }

    private func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: Self.downloadTimeout)
        request.setValue(CustomSourceHTTPClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await downloadSession.data(for: request)
        } catch {
            throw CustomSourceError.downloadFailed(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CustomSourceError.downloadFailed("HTTP \(http.statusCode)")
        }
        guard data.count <= CustomSourceLimits.maxScriptBytes else {
            throw CustomSourceError.scriptTooLarge(limit: CustomSourceLimits.maxScriptBytes)
        }
        return data
    }

    private final class EventRelay: @unchecked Sendable {
        weak var store: CustomSourceStore?
    }
}

private extension CustomSourceRuntime.Event {
    var scriptID: String {
        switch self {
        case .ready(let id, _), .initFailed(let id, _), .resolved(let id),
             .requestFailed(let id, _), .updateAlert(let id, _):
            return id
        }
    }
}

extension Array {
    /// `move(fromOffsets:toOffset:)` with List's semantics, without SwiftUI.
    mutating func moveElements(fromOffsets source: IndexSet, toOffset destination: Int) {
        let offsets = source.filter { indices.contains($0) }.sorted()
        guard !offsets.isEmpty else { return }
        let moving = offsets.map { self[$0] }
        let shift = offsets.filter { $0 < destination }.count
        for offset in offsets.reversed() { remove(at: offset) }
        insert(contentsOf: moving, at: Swift.min(Swift.max(destination - shift, 0), count))
    }
}

/// The unblock lineup the player uses.
@MainActor
enum AudioSourceLineup {
    /// Enabled sources, built-in and custom, in the user's order.
    static func current() -> [any AudioSourceProvider] {
        CustomSourceStore.shared.unblockProviders(quality: SettingsManager.shared.audioQuality)
    }
}

extension SettingsManager: AudioSourcePreferences {}
