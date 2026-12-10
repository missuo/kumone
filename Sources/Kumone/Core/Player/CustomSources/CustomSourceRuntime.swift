import Foundation

/// Keeps one running `CustomSourceScript` per imported script and is the
/// only way the player reaches them.
///
/// A script is started on first use and kept for later songs. One that
/// fails to start is left alone for `initFailureCooldown` so every gray
/// song does not wait out its init timeout again; one whose queue stops
/// responding (a synchronous endless loop — JavaScriptCore offers no
/// public way to interrupt it) is abandoned until the app restarts or the
/// script changes.
actor CustomSourceRuntime {
    typealias ScriptLoader = @Sendable (CustomSourceRecord) throws -> String

    enum Event: Sendable {
        case ready(id: String, capabilities: CustomSourceScript.Capabilities)
        case initFailed(id: String, message: String)
        case resolved(id: String)
        case requestFailed(id: String, message: String)
        case updateAlert(id: String, CustomSourceScript.UpdateAlert)
    }

    private struct Entry {
        let contentHash: String
        let host: CustomSourceScript
    }

    private struct Cooldown {
        let until: Date
        let contentHash: String
        let message: String
    }

    let configuration: CustomSourceScript.Configuration
    let initFailureCooldown: TimeInterval
    private var loader: ScriptLoader
    private var eventHandler: (@Sendable (Event) -> Void)?
    private var entries: [String: Entry] = [:]
    private var cooldowns: [String: Cooldown] = [:]
    private var unresponsive: [String: String] = [:]
    /// The log of a script that was stopped because it failed to start or
    /// stopped responding, so the diagnostics still explain why (#82).
    private var lastLogs: [String: [CustomSourceScript.LogEntry]] = [:]

    init(
        configuration: CustomSourceScript.Configuration = .standard,
        initFailureCooldown: TimeInterval = 60,
        loader: @escaping ScriptLoader,
        eventHandler: (@Sendable (Event) -> Void)? = nil
    ) {
        self.configuration = configuration
        self.initFailureCooldown = initFailureCooldown
        self.loader = loader
        self.eventHandler = eventHandler
    }

    func setScriptLoader(_ loader: @escaping ScriptLoader) {
        self.loader = loader
    }

    func setEventHandler(_ handler: (@Sendable (Event) -> Void)?) {
        eventHandler = handler
    }

    /// Starts the script if needed and returns what it serves.
    func capabilities(for record: CustomSourceRecord) async throws -> CustomSourceScript.Capabilities {
        let host = try host(for: record)
        do {
            let capabilities = try await host.initialize()
            eventHandler?(.ready(id: record.id, capabilities: capabilities))
            return capabilities
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if entries[record.id]?.host === host {
                entries[record.id] = nil
                lastLogs[record.id] = host.diagnostics
                host.shutdown()
                if case CustomSourceError.scriptUnresponsive = error {
                    unresponsive[record.id] = record.contentHash
                } else {
                    cooldowns[record.id] = Cooldown(
                        until: Date().addingTimeInterval(initFailureCooldown),
                        contentHash: record.contentHash,
                        message: error.localizedDescription
                    )
                }
            }
            eventHandler?(.initFailed(id: record.id, message: error.localizedDescription))
            throw error
        }
    }

    /// The script's answer to `musicUrl` for one LX source.
    func musicURL(
        for record: CustomSourceRecord,
        source: String,
        quality: String,
        musicInfoJSON: String
    ) async throws -> URL {
        let host = try host(for: record)
        do {
            let url = try await host.musicURL(source: source, quality: quality, musicInfoJSON: musicInfoJSON)
            eventHandler?(.resolved(id: record.id))
            return url
        } catch is CancellationError {
            throw CancellationError()
        } catch CustomSourceError.scriptUnresponsive {
            if entries[record.id]?.host === host {
                entries[record.id] = nil
                unresponsive[record.id] = record.contentHash
                lastLogs[record.id] = host.diagnostics
                host.shutdown()
            }
            let error = CustomSourceError.scriptUnresponsive
            eventHandler?(.requestFailed(id: record.id, message: error.localizedDescription))
            throw error
        } catch {
            eventHandler?(.requestFailed(id: record.id, message: error.localizedDescription))
            throw error
        }
    }

    /// Console and error output of the running script — or of the last run
    /// that failed to start or stopped responding.
    func diagnostics(for id: String) -> [CustomSourceScript.LogEntry] {
        entries[id]?.host.diagnostics ?? lastLogs[id] ?? []
    }

    /// Stops a script (removed, disabled or replaced) and forgets its
    /// failures so the next use starts fresh.
    func evict(id: String) {
        entries.removeValue(forKey: id)?.host.shutdown()
        cooldowns[id] = nil
        unresponsive[id] = nil
        lastLogs[id] = nil
    }

    func evictAll() {
        for id in Array(entries.keys) { evict(id: id) }
        cooldowns.removeAll()
        unresponsive.removeAll()
        lastLogs.removeAll()
    }

    private func host(for record: CustomSourceRecord) throws -> CustomSourceScript {
        if unresponsive[record.id] == record.contentHash {
            throw CustomSourceError.scriptUnresponsive
        }
        if let cooldown = cooldowns[record.id] {
            if cooldown.contentHash == record.contentHash, cooldown.until > Date() {
                throw CustomSourceError.coolingDown(cooldown.message)
            }
            cooldowns[record.id] = nil
        }
        if let entry = entries[record.id] {
            if entry.contentHash == record.contentHash { return entry.host }
            entries[record.id] = nil
            entry.host.shutdown()
        }
        let script = try loader(record)
        let id = record.id
        let host = CustomSourceScript(
            id: id,
            script: script,
            metadata: record.metadata,
            configuration: configuration,
            onEvent: { [weak self] event in
                guard case .updateAlert(let alert) = event else { return }
                Task { await self?.forward(.updateAlert(id: id, alert)) }
            }
        )
        entries[id] = Entry(contentHash: record.contentHash, host: host)
        lastLogs[id] = nil
        return host
    }

    private func forward(_ event: Event) {
        eventHandler?(event)
    }
}
