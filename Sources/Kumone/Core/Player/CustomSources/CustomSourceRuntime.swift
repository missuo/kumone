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
    /// The console and error log of a script that was dropped — failed to
    /// start or was abandoned — kept so the settings page's 诊断日志 can still
    /// say *why*. The host (and its log with it) is let go of the moment it
    /// fails, which is exactly when somebody opens the page to find out.
    /// Replaced by the next failure, shadowed by a script that runs again,
    /// cleared by `evict`.
    private var retainedLogs: [String: [CustomSourceScript.LogEntry]] = [:]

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
                retainLog(of: host, id: record.id, failure: error)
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
            let error = CustomSourceError.scriptUnresponsive
            if entries[record.id]?.host === host {
                entries[record.id] = nil
                unresponsive[record.id] = record.contentHash
                retainLog(of: host, id: record.id, failure: error)
                host.shutdown()
            }
            eventHandler?(.requestFailed(id: record.id, message: error.localizedDescription))
            throw error
        } catch {
            eventHandler?(.requestFailed(id: record.id, message: error.localizedDescription))
            throw error
        }
    }

    /// Console and error output of the running script — or, when it failed
    /// to start or was abandoned, of the run that failed, ending with why.
    func diagnostics(for id: String) -> [CustomSourceScript.LogEntry] {
        entries[id]?.host.diagnostics ?? retainedLogs[id] ?? []
    }

    /// Stops a script (removed, disabled or replaced) and forgets its
    /// failures so the next use starts fresh.
    func evict(id: String) {
        entries.removeValue(forKey: id)?.host.shutdown()
        cooldowns[id] = nil
        unresponsive[id] = nil
        retainedLogs[id] = nil
    }

    func evictAll() {
        for id in Array(entries.keys) { evict(id: id) }
        cooldowns.removeAll()
        unresponsive.removeAll()
        retainedLogs.removeAll()
    }

    /// Keep a dropped host's log, making sure it ends by saying why it was
    /// dropped. A start that failed inside the script has usually just logged
    /// its error (`CustomSourceScript.finishInit`) and is not repeated; a
    /// request that found the script unresponsive has not, and a script that
    /// was given up on may still have printed something after the reason
    /// (its loop ends, it logs on) — the reason goes last either way.
    private func retainLog(of host: CustomSourceScript, id: String, failure: Error) {
        var log = host.diagnostics
        let message = failure.localizedDescription
        if log.last.map({ $0.level != .error || $0.message != message }) ?? true {
            log.append(.init(date: Date(), level: .error, message: message))
        }
        if log.count > configuration.maxLogEntries {
            log.removeFirst(log.count - configuration.maxLogEntries)
        }
        retainedLogs[id] = log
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
        let script: String
        do {
            script = try loader(record)
        } catch {
            // The script never ran, so there is no console to keep — only the
            // reason, which is the one line the diagnostics page needs.
            retainedLogs[record.id] = [.init(date: Date(), level: .error,
                                             message: error.localizedDescription)]
            throw error
        }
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
        return host
    }

    private func forward(_ event: Event) {
        eventHandler?(event)
    }
}
