#if os(iOS)
import Combine
import SwiftUI
import UIKit

/// The iOS app's window root. Hosts the shell (iPhone tabs or iPad split
/// view) behind the first-launch upstream check, and owns everything that
/// sits above a single page: Now Playing, the Settings/login/updater sheets,
/// toasts and the handoff banner, the offline-playback and metered-download
/// alerts, the appearance override and the scene-lifecycle work.
public final class KumoneRootViewController: UIViewController {
    private let player = PlayerService.shared
    private let account = AccountStore.shared
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()

    private var phoneShell: IOSPhoneShellController?
    private var padShell: IOSSplitShellController?
    private var gate: UIViewController?
    private var content: UIViewController? { phoneShell ?? padShell ?? gate }

    private let overlay = ToastOverlayView()
    private let handoffBanner = PlaybackHandoffBannerView()
    private var nowPlaying: NowPlayingCardController?
    private weak var settingsSheet: UIViewController?
    private weak var loginSheet: UIViewController?
    private weak var updaterSheet: UIViewController?
    private weak var offlineAlert: UIAlertController?
    private weak var meteredAlert: UIAlertController?

    /// Returning from the lock screen every few minutes must not rescan every
    /// download and playlist each time.
    private var lastForegroundRefresh: Date?
    private var didStart = false
    /// Links opened before the shell (and so the router) was ready.
    private var pendingURLs: [URL] = []

    public init() {
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.tintColor = NativeTheme.accent

        if Upstream.isConfigured || KumonePaths.isOfflineUITest {
            installShell(animated: false)
        } else {
            let gate = SwiftUIBridge.controller(UpstreamSetupView())
            gate.view.backgroundColor = .systemBackground
            embed(gate)
            self.gate = gate
            NotificationCenter.default.publisher(for: Upstream.didChange)
                .receive(on: RunLoop.main)
                .sinkOnMain { [weak self] _ in
                    guard Upstream.isConfigured else { return }
                    self?.installShell(animated: true)
                }
                .store(in: &bag)
        }

        view.addPinnedSubview(overlay)
        overlay.stack.addArrangedSubview(handoffBanner)
        handoffBanner.isHidden = !handoffBanner.isShowing
        handoffBanner.onVisibilityChange = { [weak self] visible in self?.setBannerVisible(visible) }
        NSLayoutConstraint.activate([
            handoffBanner.widthAnchor.constraint(equalTo: overlay.widthAnchor, constant: -32),
        ])

        installRouter()
        observeState()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyAppearance(settings.appearance)
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // A request made before the window was up (CarPlay, an intent).
        if player.showNowPlaying { setNowPlayingVisible(true) }
        if IOSUpdater.shared.showSheet { presentUpdater() }
        #if DEBUG
        NowPlayingDebugHooks.runIfRequested()
        #endif
    }

    public override var childForStatusBarStyle: UIViewController? { content }
    public override var childForHomeIndicatorAutoHidden: UIViewController? { content }

    // MARK: Shell

    private func installShell(animated: Bool) {
        guard phoneShell == nil, padShell == nil else { return }
        let shell: UIViewController
        if isPad {
            let pad = IOSSplitShellController()
            padShell = pad
            shell = pad
        } else {
            let phone = IOSPhoneShellController()
            phoneShell = phone
            shell = phone
        }
        addChild(shell)
        view.insertSubview(shell.view, at: 0)
        shell.view.frame = view.bounds
        shell.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shell.didMove(toParent: self)

        if let gate {
            self.gate = nil
            let removeGate = { self.unembed(gate) }
            if animated, !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseInOut) {
                    gate.view.alpha = 0
                } completion: { _ in removeGate() }
            } else {
                removeGate()
            }
        }
        setNeedsStatusBarAppearanceUpdate()
        startServices()
        openPendingURLs()
    }

    // MARK: Links (#160)

    /// Opens a link handed to the app (`kumone://playlist/123`, …): the page
    /// it names, or the song it names playing. Waits for the shell when the
    /// app is still behind its first-launch check.
    public func open(url: URL) {
        pendingURLs.append(url)
        openPendingURLs()
    }

    private func openPendingURLs() {
        guard phoneShell != nil || padShell != nil, isViewLoaded else { return }
        let urls = pendingURLs
        pendingURLs = []
        // Let a launch's first layout settle so the push lands on the shown tab.
        DispatchQueue.main.async {
            for url in urls { MusicLinkOpener.open(url: url) }
        }
    }

    // MARK: Router

    /// Called again whenever this scene becomes active, so with several iPad
    /// windows the router targets the one in front.
    func installRouter() {
        let router = AppRouter.shared
        router.openDestinationHandler = { [weak self] destination in self?.open(destination) }
        router.openLoginHandler = { [weak self] in self?.presentLogin() }
        router.presentSettingsHandler = { [weak self] in self?.presentSettings() }
        router.showNowPlayingHandler = { [weak self] show in self?.player.showNowPlaying = show }
    }

    private func open(_ destination: Destination) {
        player.showNowPlaying = false
        // A page opened from a sheet (e.g. Settings ▸ storage ▸ downloads)
        // shows once the sheet is gone; the sheet dismisses itself.
        if let phoneShell {
            phoneShell.open(destination)
        } else {
            padShell?.open(destination)
        }
    }

    // MARK: Sheets

    private func presentSettings() {
        guard settingsSheet == nil else { return }
        // Presented from the root rather than from a tab: a sheet hosted in a
        // tab is re-hosted when the tabs update, which reset its navigation.
        let sheet = BridgedSheetController(SettingsSheet(titleDisplayMode: isPad ? .inline : .automatic))
        settingsSheet = sheet
        topmostPresented.present(sheet, animated: true)
    }

    private func presentLogin() {
        guard loginSheet == nil else { return }
        let sheet = BridgedSheetController(LoginSheet())
        loginSheet = sheet
        topmostPresented.present(sheet, animated: true)
    }

    private func presentUpdater() {
        guard updaterSheet == nil, view.window != nil else { return }
        let sheet = BridgedSheetController(IOSUpdaterSheet())
        sheet.onDismiss = { IOSUpdater.shared.showSheet = false }
        if let presentation = sheet.sheetPresentationController {
            presentation.detents = [.custom { _ in 360 }]
        }
        updaterSheet = sheet
        topmostPresented.present(sheet, animated: true)
    }

    // MARK: Now Playing

    private func setNowPlayingVisible(_ visible: Bool) {
        if visible {
            guard nowPlaying == nil, view.window != nil else { return }
            let card = NowPlayingCardController()
            card.onDismissed = { [weak self, weak card] in
                if self?.nowPlaying === card { self?.nowPlaying = nil }
            }
            nowPlaying = card
            topmostPresented.present(card, animated: false)
        } else {
            nowPlaying?.dismissCard()
        }
    }

    // MARK: Banner

    private func setBannerVisible(_ visible: Bool) {
        guard handoffBanner.isHidden == visible else { return }
        let changes = {
            self.handoffBanner.isHidden = !visible
            self.handoffBanner.alpha = visible ? 1 : 0
            self.overlay.layoutIfNeeded()
        }
        guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else { changes(); return }
        let animator = UIViewPropertyAnimator(duration: 0, timingParameters: SpringTiming.parameters(response: 0.35, damping: 1))
        animator.addAnimations(changes)
        animator.startAnimation()
    }

    // MARK: State

    private func observeState() {
        settings.$appearance
            .sinkDistinctOnMain { [weak self] appearance in self?.applyAppearance(appearance) }
            .store(in: &bag)

        player.$showNowPlaying
            .sinkDistinctOnMain { [weak self] show in
                // Let the @Published value land before presenting.
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.setNowPlayingVisible(show)
                    // The page showed these itself while it was up; one still
                    // pending moves back to the root.
                    if !show {
                        self.showOfflineIssue(self.player.offlineIssue)
                        self.showMeteredPrompt(MeteredDownloadCenter.shared.prompt)
                    }
                }
            }
            .store(in: &bag)

        IOSUpdater.shared.$showSheet
            .sinkDistinctOnMain { [weak self] show in
                guard let self else { return }
                if show {
                    DispatchQueue.main.async { self.presentUpdater() }
                } else if let sheet = updaterSheet, !sheet.isBeingDismissed {
                    sheet.dismiss(animated: true)
                }
            }
            .store(in: &bag)

        player.$offlineIssue
            .sinkOnMain { [weak self] issue in DispatchQueue.main.async { self?.showOfflineIssue(issue) } }
            .store(in: &bag)
        MeteredDownloadCenter.shared.$prompt
            .sinkOnMain { [weak self] prompt in DispatchQueue.main.async { self?.showMeteredPrompt(prompt) } }
            .store(in: &bag)
    }

    private func applyAppearance(_ appearance: AppAppearance) {
        let style: UIUserInterfaceStyle
        switch appearance {
        case .auto: style = .unspecified
        case .light: style = .light
        case .dark: style = .dark
        }
        view.window?.overrideUserInterfaceStyle = style
    }

    // MARK: Alerts

    /// While Now Playing is up, the page presents these alerts itself.
    private var alertsEnabled: Bool { !player.showNowPlaying }

    private func showOfflineIssue(_ issue: OfflinePlaybackIssue?) {
        guard let issue, alertsEnabled else {
            if issue == nil, let alert = offlineAlert, !alert.isBeingDismissed { alert.dismiss(animated: true) }
            return
        }
        guard offlineAlert == nil else { return }
        let alert = OfflinePlaybackAlertController.make(issue: issue) { [weak self] in
            self?.open(.downloaded)
        }
        offlineAlert = alert
        topmostPresented.present(alert, animated: true)
    }

    private func showMeteredPrompt(_ prompt: MeteredDownloadPrompt?) {
        guard let prompt, alertsEnabled else {
            if prompt == nil, let alert = meteredAlert, !alert.isBeingDismissed { alert.dismiss(animated: true) }
            return
        }
        guard meteredAlert == nil else { return }
        let alert = MeteredDownloadAlertController.make(prompt: prompt)
        meteredAlert = alert
        topmostPresented.present(alert, animated: true)
    }

    // MARK: Lifecycle

    private func startServices() {
        guard !didStart else { return }
        didStart = true
        Task {
            await SyncService.shared.start()
        }
        Task {
            await DownloadManager.shared.start()
            await account.bootstrap()
            if settings.autoCheckUpdates, DistributionChannel.current.allowsSelfUpdate {
                IOSUpdater.shared.check(interactive: false)
            }
        }
    }

    /// Forwarded by the scene delegate (`scenePhase == .active`).
    public func sceneDidBecomeActive() {
        installRouter()
        sceneActivityChanged(active: true)
        guard didStart else { return }
        if let last = lastForegroundRefresh, Date().timeIntervalSince(last) < 300 { return }
        lastForegroundRefresh = Date()
        Task {
            await DownloadManager.shared.refreshLibrary()
            if DownloadManager.shared.network.connected { await account.refreshLibrary() }
        }
    }

    /// Forwarded by the scene delegate (`.inactive`).
    public func sceneWillResignActive() {
        sceneActivityChanged(active: false)
    }

    /// Forwarded by the scene delegate (`.background`).
    public func sceneDidEnterBackground() {
        sceneActivityChanged(active: false)
    }

    private func sceneActivityChanged(active: Bool) {
        player.checkpointPlayback()
        Task { await SyncService.shared.setForeground(active) }
    }
}

/// Hosts a SwiftUI sheet (via the bridge) and reports when it goes away,
/// whether swiped down or closed by its own `dismiss`.
final class BridgedSheetController: UIViewController {
    var onDismiss: (() -> Void)?
    private let content: UIViewController

    init<V: View>(_ view: V) {
        content = SwiftUIBridge.controller(view)
        super.init(nibName: nil, bundle: nil)
        // SwiftUI's `.sheet`: a page sheet on iPhone, a centred form sheet on iPad.
        modalPresentationStyle = UIDevice.current.userInterfaceIdiom == .pad ? .formSheet : .pageSheet
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        content.view.backgroundColor = .systemBackground
        embed(content)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            onDismiss?()
            onDismiss = nil
        }
    }
}
#endif
