import Foundation

/// Downloads that would run on cellular, a hotspot or Low Data Mode ask once
/// before they start. Menus cannot host an alert, so the request is published
/// here and the window roots present it, the way offline playback issues are.
struct MeteredDownloadPrompt: Identifiable {
    let id = UUID()
    let count: Int
    let constrained: Bool
    let run: (Bool) -> Void
}

@MainActor
final class MeteredDownloadCenter: ObservableObject {
    static let shared = MeteredDownloadCenter()

    @Published var prompt: MeteredDownloadPrompt?

    private init() {}

    /// Starts the download right away, or asks first on a metered path. A bulk
    /// download that did not ask was never approved for cellular, so it waits
    /// for Wi-Fi if the device later leaves it; one song never needs approval.
    func request(bulk: Bool, count: Int, network: DownloadNetworkState, run: @escaping (Bool) -> Void) {
        guard network.needsMeteredConfirmation(bulk: bulk) else { run(!bulk); return }
        prompt = MeteredDownloadPrompt(count: count, constrained: network.constrained, run: run)
    }
}
