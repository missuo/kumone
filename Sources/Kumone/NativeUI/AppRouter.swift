import Foundation

/// App-wide navigation requests from native pages. The platform shell
/// (macOS main window controller, iOS scene) installs the handlers; pages
/// only call the methods, so they never need to know which shell hosts them.
@MainActor
final class AppRouter {
    static let shared = AppRouter()

    var openDestinationHandler: ((Destination) -> Void)?
    var openLoginHandler: (() -> Void)?
    var presentSettingsHandler: (() -> Void)?
    var showNowPlayingHandler: ((Bool) -> Void)?

    private init() {}

    func open(_ destination: Destination) { openDestinationHandler?(destination) }
    func openLogin() { openLoginHandler?() }
    func presentSettings() { presentSettingsHandler?() }
}
