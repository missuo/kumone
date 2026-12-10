import Foundation
import os.log

/// Resolves gray tracks through the enabled third-party sources, in the
/// user's order (`AudioSourceLineup`): the direct pyncmd source, the built-in
/// search providers and any imported custom source scripts.
///
/// Only consulted once the service itself has refused a song (or offers a
/// trial) — callers own that rule and the cache precedence around it.
enum UnblockService {
    private static let log = Logger(subsystem: "sb.moe.kumone", category: "audio-source")
    private static let httpClient = AudioSourceClient.shared

    struct Resolution {
        let source: ResolvedAudioSource?
        let attemptedSources: Set<AudioSourceID>
    }

    /// Asks `providers` in order, skipping those already attempted, and
    /// returns the first source found. A provider that throws (a custom
    /// script included) is logged and passed over.
    static func resolve(
        _ track: Track,
        providers: [any AudioSourceProvider],
        excluding attemptedSources: Set<AudioSourceID>
    ) async -> Resolution {
        var newlyAttemptedSources = Set<AudioSourceID>()
        guard !Task.isCancelled else { return Resolution(source: nil, attemptedSources: []) }
        for provider in providers where !attemptedSources.contains(provider.id)
            && !newlyAttemptedSources.contains(provider.id) {
            // Every source but the direct one looks a song up by its name
            // and artist. A podcast episode has neither in their catalogs,
            // so whatever they matched would be some other recording (#133).
            if track.isProgram, provider.id != .pyncmd { continue }
            guard !Task.isCancelled else { break }
            newlyAttemptedSources.insert(provider.id)
            do {
                if let resolved = try await provider.resolve(track: track) {
                    return Resolution(source: resolved, attemptedSources: newlyAttemptedSources)
                }
            } catch {
                if Task.isCancelled { break }
                logFailure(source: provider.id, operation: "resolve", error: error)
            }
        }
        return Resolution(source: nil, attemptedSources: newlyAttemptedSources)
    }

    /// The built-in providers in default order.
    static let builtInProviders: [any AudioSourceProvider] = [
        PyncmdAudioSourceProvider(),
        KugouAudioSourceProvider(),
        KuwoAudioSourceProvider(),
    ]

    static func builtInProvider(for id: AudioSourceID) -> (any AudioSourceProvider)? {
        builtInProviders.first { $0.id == id }
    }

    fileprivate static func pyncmd(_ track: Track) async throws -> ResolvedAudioSource {
        let urlString = "https://music-api.gdstudio.xyz/api.php?types=url&source=\(Upstream.tag)&id=\(track.id)&br=320"
        let data = try await httpClient.data(
            from: urlString,
            source: .pyncmd,
            operation: "resolve"
        )
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AudioSourceProviderError.invalidResponse
        }
        guard let bitrate = object["br"] as? Int, bitrate > 0 else {
            throw AudioSourceProviderError.missingBitrate
        }
        guard let urlValue = object["url"] as? String else {
            throw AudioSourceProviderError.missingStreamURL
        }
        guard let url = URL(string: urlValue.replacingOccurrences(of: "http://", with: "https://")) else {
            throw AudioSourceProviderError.invalidURL
        }
        return ResolvedAudioSource(id: .pyncmd, displayName: AudioSourceID.pyncmd.displayName, url: url)
    }

    private static func logFailure(source: AudioSourceID, operation: String, error: Error) {
        log.error(
            "source=\(source.rawValue, privacy: .public) operation=\(operation, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
        )
    }
}

/// The direct source: resolves the service's own song ID, no search.
struct PyncmdAudioSourceProvider: AudioSourceProvider {
    let id: AudioSourceID = .pyncmd
    let displayName = AudioSourceID.pyncmd.displayName

    func resolve(track: Track) async throws -> ResolvedAudioSource? {
        try await UnblockService.pyncmd(track)
    }
}
