#if os(macOS)
import AppKit
import Combine

// MARK: - Now Playing

/// Presents the immersive `NowPlayingViewController` over the whole window —
/// the toolbar's band included, so it rises with nothing of the page showing
/// above it — sliding up from the bottom while fading in (0.35s ease in/out)
/// and back down to close. A closed page is kept (detached) for the next
/// opening, so reopening costs no measuring or drawing; it is let go while
/// the window is off screen (miniaturised or ordered out): its vinyl, lyrics
/// and cover add up to megabytes, and rebuilding it when the window comes
/// back is a single frame. The player state is untouched.
@MainActor
final class NowPlayingOverlay {
    var onOpenDestination: ((Destination) -> Void)?
    var chromeWindow: (() -> NSWindow?)?

    private let container = NowPlayingContainerView()
    private var host: NowPlayingViewController?
    /// The last page, detached while closed, for the next opening.
    private var parked: NowPlayingViewController?
    private var isDismissing = false
    private var wantsPresented = false
    private var dismissalHandlers: [() -> Void] = []
    private var bag = CancellableBag()

    init() {
        MainWindowVisibility.shared.$isOnScreen
            .sinkDistinctOnMain { [weak self] onScreen in self?.windowOnScreenChanged(onScreen) }
            .store(in: &bag)
        PlayerService.shared.$currentTrack
            .map { $0 != nil }
            .sinkDistinctOnMain { [weak self] hasTrack in if hasTrack { self?.schedulePrebuild() } }
            .store(in: &bag)
    }

    /// Builds the page ahead of its first opening, once the app has settled:
    /// loading and laying it out takes a few dozen milliseconds the opening
    /// slide would otherwise wait on.
    private func schedulePrebuild() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.host == nil, self.parked == nil, PlayerService.shared.hasCurrentTrack,
                  MainWindowVisibility.shared.isOnScreen, self.container.bounds.width > 0 else { return }
            let controller = NowPlayingViewController()
            controller.view.frame = self.container.bounds
            controller.view.wantsLayer = true
            // Attach it and let it render for real, at an opacity no one can
            // see: a hidden (or fully transparent) page is never drawn, so
            // its first visible frame would still pay for the backdrop blur
            // and the lyric layers' first render — two dropped frames at the
            // start of the first opening slide.
            controller.view.alphaValue = 0.01
            self.container.addSubview(controller.view)
            controller.view.layoutSubtreeIfNeeded()
            controller.view.displayIfNeeded()
            self.parked = controller
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak controller] in
                guard let self, let controller, self.parked === controller else { return }
                controller.view.removeFromSuperview()
                controller.view.alphaValue = 1
            }
        }
    }

    func install(in view: NSView) {
        view.addSubview(container)
        wantsPresented = PlayerService.shared.showNowPlaying
        if wantsPresented, MainWindowVisibility.shared.isOnScreen { present(animated: false) }
    }

    func layout(in bounds: NSRect) {
        let firstLayout = container.bounds.width == 0 && bounds.width > 0
        container.frame = bounds
        if firstLayout { schedulePrebuild() }
        host?.view.frame = container.bounds
    }

    func setPresented(_ presented: Bool, animated: Bool) {
        wantsPresented = presented
        if presented {
            guard MainWindowVisibility.shared.isOnScreen else { return }
            present(animated: animated)
        } else {
            dismiss(animated: animated)
        }
    }

    /// Runs `handler` once the page has left (right away if it is not up).
    func whenDismissed(_ handler: @escaping () -> Void) {
        if host == nil {
            handler()
        } else {
            dismissalHandlers.append(handler)
        }
    }

    private func windowOnScreenChanged(_ onScreen: Bool) {
        if onScreen {
            if wantsPresented { present(animated: false) } else { schedulePrebuild() }
        } else {
            if host != nil { dismiss(animated: false) }
            parked = nil
        }
    }

    private func present(animated: Bool) {
        if let host, isDismissing {
            // Reversed mid-way: bring it back up.
            isDismissing = false
            host.view.layer?.removeAllAnimations()
            animate(host.view, up: true, animated: animated)
            return
        }
        guard host == nil else { return }
        let buildStart = CACurrentMediaTime()
        let reused = parked != nil
        let controller = parked ?? NowPlayingViewController()
        parked = nil
        controller.onOpenDestination = { [weak self] in self?.onOpenDestination?($0) }
        controller.view.frame = container.bounds
        controller.view.autoresizingMask = [.width, .height]
        controller.view.wantsLayer = true
        controller.view.alphaValue = 1
        if controller.view.superview !== container { container.addSubview(controller.view) }
        // Lay the page out now, before the slide starts: the animation then
        // begins from a finished first frame instead of waiting on it.
        controller.view.layoutSubtreeIfNeeded()
        host = controller
        container.isActive = true
        container.window?.invalidateCursorRects(for: container)
        animate(controller.view, up: true, animated: animated)
        controller.view.window?.makeFirstResponder(controller.view)
        #if DEBUG
        FramePacingProbe.shared.report(build: CACurrentMediaTime() - buildStart, reused: reused)
        FramePacingProbe.shared.measure("present", in: container)
        #endif
    }

    private func dismiss(animated: Bool) {
        guard let host, !isDismissing else { return }
        isDismissing = true
        #if DEBUG
        if animated { FramePacingProbe.shared.measure("dismiss", in: container) }
        #endif
        animate(host.view, up: false, animated: animated) { [weak self] in
            guard let self, self.isDismissing, self.host === host else { return }
            host.view.removeFromSuperview()
            self.host = nil
            if MainWindowVisibility.shared.isOnScreen { self.parked = host }
            self.isDismissing = false
            self.container.isActive = false
            self.container.window?.invalidateCursorRects(for: self.container)
            let handlers = self.dismissalHandlers
            self.dismissalHandlers.removeAll()
            handlers.forEach { $0() }
        }
    }

    private func animate(_ view: NSView, up: Bool, animated: Bool, completion: (() -> Void)? = nil) {
        guard let layer = view.layer, animated, !MacMotion.reduceMotion else {
            view.layer?.transform = CATransform3DIdentity
            view.layer?.opacity = 1
            completion?()
            return
        }
        let height = container.bounds.height
        let presentation = layer.presentation()
        let currentY = (presentation?.value(forKeyPath: "transform.translation.y") as? CGFloat) ?? (up ? height : 0)
        let currentOpacity = presentation?.opacity ?? (up ? 0 : 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = layer.animation(forKey: "nowPlaying") == nil ? (up ? height : 0) : currentY
        slide.toValue = up ? 0 : height
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.animation(forKey: "nowPlaying") == nil ? (up ? 0 : 1) : currentOpacity
        fade.toValue = up ? 1 : 0
        let group = CAAnimationGroup()
        group.animations = [slide, fade]
        group.duration = MacMotion.smooth.duration
        group.timingFunction = MacMotion.smooth.timing
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        layer.removeAnimation(forKey: "nowPlaying")
        layer.transform = up ? CATransform3DIdentity : CATransform3DMakeTranslation(0, height, 0)
        layer.opacity = up ? 1 : 0
        layer.add(group, forKey: "nowPlaying")
        CATransaction.commit()
    }
}

/// Holds the now-playing page; transparent to clicks while empty. Claims the
/// arrow cursor over the whole page: AppKit cursor rects ignore hit-testing,
/// so the page's cursor would otherwise leak from views beneath (#6).
private final class NowPlayingContainerView: FlippedView {
    var isActive = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isActive else { return nil }
        return super.hitTest(point)
    }

    override func resetCursorRects() {
        if isActive { addCursorRect(bounds, cursor: .arrow) }
    }
}

// MARK: - Right panels

/// The lyrics / queue panel at the trailing edge of the page column, 12pt
/// below the band and clear of the player bar. It slides in from the
/// trailing edge while fading (0.25s ease in/out) and back out to close;
/// switching between the two swaps the content in place.
@MainActor
final class PlayerPanelHost: FlippedView {
    private var panel: RightPanel?
    private var host: NSViewController?
    private var leaving: [NSView] = []
    private var bag = CancellableBag()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        PlayerService.shared.$activePanel
            .sinkDistinctOnMain { [weak self] panel in self?.show(panel) }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    private func width(for panel: RightPanel) -> CGFloat {
        switch panel {
        case .lyrics: return 320
        case .queue: return 340
        }
    }

    private func panelFrame(_ panel: RightPanel) -> NSRect {
        let width = width(for: panel)
        return NSRect(x: bounds.width - 16 - width, y: 0, width: width, height: bounds.height)
    }

    override func layout() {
        super.layout()
        if let panel, let host { host.view.frame = panelFrame(panel) }
    }

    private func makeController(_ panel: RightPanel) -> NSViewController {
        switch panel {
        case .lyrics: return LyricsPanelViewController()
        case .queue: return QueuePanelViewController(style: .panel)
        }
    }

    private func show(_ next: RightPanel?) {
        let previous = panel
        panel = next
        let oldView = host?.view
        host = next.map(makeController)
        if let host, let next {
            host.view.frame = panelFrame(next)
            host.view.wantsLayer = true
            addSubview(host.view)
            // Laid out before the slide's transaction commits.
            host.view.layoutSubtreeIfNeeded()
            if previous == nil {
                slide(host.view, inward: true, distance: width(for: next) + 16)
            }
        }
        guard let oldView, let previous else { return }
        if next == nil {
            slide(oldView, inward: false, distance: width(for: previous) + 16) {
                oldView.removeFromSuperview()
            }
        } else {
            oldView.removeFromSuperview()
        }
    }

    private func slide(_ view: NSView, inward: Bool, distance: CGFloat, completion: (() -> Void)? = nil) {
        guard let layer = view.layer, !MacMotion.reduceMotion else {
            completion?()
            return
        }
        #if DEBUG
        FramePacingProbe.shared.measure(inward ? "panel-in" : "panel-out", in: view,
                                        duration: MacMotion.standard.duration - 0.02)
        #endif
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let move = CABasicAnimation(keyPath: "transform.translation.x")
        move.fromValue = inward ? distance : 0
        move.toValue = inward ? 0 : distance
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = inward ? 0 : 1
        fade.toValue = inward ? 1 : 0
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = MacMotion.standard.duration
        group.timingFunction = MacMotion.standard.timing
        group.fillMode = .forwards
        group.isRemovedOnCompletion = inward
        layer.add(group, forKey: "panel")
        CATransaction.commit()
    }
}

// MARK: - Ambient tint

/// A non-interactive artwork tint over the page column (band included): a
/// linear wash of the artwork's two colours and a glow from the top-trailing
/// corner, faint enough to keep materials and controls readable. Colours and
/// intensity crossfade over 0.6s.
@MainActor
final class AmbientTintView: NSView {
    private let wash = CAGradientLayer()
    private let glow = CAGradientLayer()
    private var colors: ArtworkColors = .fallback
    private var intensity: Double = 1
    private var bag = CancellableBag()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(wash)
        layer?.addSublayer(glow)
        // Non-flipped: (0, 1) is the top-leading corner.
        wash.startPoint = CGPoint(x: 0, y: 1)
        wash.endPoint = CGPoint(x: 1, y: 0)
        glow.type = .radial
        setAccessibilityElement(false)
        let settings = SettingsManager.shared
        settings.$showMainWindowAmbientBackground
            .sinkDistinctOnMain { [weak self] on in self?.isHidden = !on }
            .store(in: &bag)
        settings.$mainWindowAmbientBackgroundIntensity
            .sinkDistinctOnMain { [weak self] value in
                self?.intensity = value
                self?.apply(animated: true)
            }
            .store(in: &bag)
        NowPlayingArtworkStore.shared.$colors
            .sinkDistinctOnMain { [weak self] colors in
                self?.colors = colors
                self?.apply(animated: true)
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wash.frame = bounds
        glow.frame = bounds
        glow.startPoint = CGPoint(x: 1, y: 1)
        let width = max(bounds.width, 1), height = max(bounds.height, 1)
        glow.endPoint = CGPoint(x: 1 + 680 / width, y: 1 + 680 / height)
        CATransaction.commit()
        apply(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        apply(animated: false)
    }

    private func apply(animated: Bool) {
        let isDark = effectiveAppearance.isDark
        let primary = colors.primaryColor
        let secondary = colors.secondaryColor
        let glowOpacity = MainWindowAmbientOpacity.glow(isDark: isDark, intensity: intensity)
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && !MacMotion.reduceMotion ? 0.6 : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setDisableActions(!animated || MacMotion.reduceMotion)
        wash.colors = [primary.cgColor, secondary.cgColor]
        wash.opacity = Float(MainWindowAmbientOpacity.gradient(isDark: isDark, intensity: intensity))
        glow.colors = [primary.withAlphaComponent(glowOpacity).cgColor, primary.withAlphaComponent(0).cgColor]
        CATransaction.commit()
    }
}

// MARK: - Toasts

/// `ToastCenter`'s current message, centred 12pt below the band: a glass
/// rounded rect with a soft shadow, dropping in from the top and fading.
@MainActor
final class ToastOverlayView: PassthroughView {
    private var bubble: ToastBubble?
    private var top: CGFloat = 64
    private var bag = CancellableBag()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        ToastCenter.shared.$current
            .sinkOnMain { [weak self] toast in self?.show(toast) }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func layout(in bounds: NSRect, top: CGFloat) {
        frame = bounds
        self.top = top
        if let bubble { bubble.frame = bubbleFrame(bubble) }
    }

    private func bubbleFrame(_ bubble: ToastBubble) -> NSRect {
        let size = bubble.fittingSize
        let width = min(size.width, bounds.width - 40)
        return NSRect(x: ((bounds.width - width) / 2).rounded(), y: top, width: width, height: size.height)
    }

    private func show(_ toast: Toast?) {
        if let old = bubble {
            bubble = nil
            animate(old, appearing: false) { old.removeFromSuperview() }
        }
        guard let toast else { return }
        let bubble = ToastBubble(message: toast.message)
        bubble.frame = bubbleFrame(bubble)
        addSubview(bubble)
        self.bubble = bubble
        animate(bubble, appearing: true)
    }

    private func animate(_ view: NSView, appearing: Bool, completion: (() -> Void)? = nil) {
        guard let layer = view.layer, !MacMotion.reduceMotion else {
            completion?()
            return
        }
        let distance = view.frame.maxY
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = appearing ? -distance : 0
        move.toValue = appearing ? 0 : -distance
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = appearing ? 0 : 1
        fade.toValue = appearing ? 1 : 0
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = 0.3
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = appearing
        layer.add(group, forKey: "toast")
        CATransaction.commit()
    }
}

private final class ToastBubble: NSView {
    private let glass = GlassBackgroundView(shape: .rounded(10))
    private let label: NSTextField

    init(message: String) {
        label = NSTextField.label(message, font: .systemFont(ofSize: 12.5, weight: .medium), lines: 3)
        label.alignment = .center
        super.init(frame: .zero)
        setDropShadow(opacity: 0.15, radius: 8, y: 4)
        addSubview(glass)
        glass.contentView.addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(message)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override var fittingSize: NSSize {
        label.preferredMaxLayoutWidth = 560
        let size = label.intrinsicContentSize
        return NSSize(width: ceil(size.width) - 4 + 32, height: ceil(size.height) + 18)
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
        let size = label.intrinsicContentSize
        label.frame = NSRect(x: 14, y: (bounds.height - size.height) / 2, width: bounds.width - 28, height: size.height)
    }
}

// MARK: - Alerts

/// The window-level alerts: offline playback problems and downloads that
/// would run on a metered connection. They are published by the services and
/// presented here as sheets on the main window.
@MainActor
final class MainWindowAlerts {
    weak var window: NSWindow?
    private var offlineAlert: NSAlert?
    private var meteredAlert: NSAlert?
    private var bag = CancellableBag()

    init() {
        PlayerService.shared.$offlineIssue
            .sinkOnMain { [weak self] issue in
                DispatchQueue.main.async { self?.showOffline(issue) }
            }
            .store(in: &bag)
        MeteredDownloadCenter.shared.$prompt
            .sinkOnMain { [weak self] prompt in
                DispatchQueue.main.async { self?.showMetered(prompt) }
            }
            .store(in: &bag)
    }

    private func showOffline(_ issue: OfflinePlaybackIssue?) {
        let player = PlayerService.shared
        if let alert = offlineAlert, issue == nil || player.offlineIssue == nil {
            offlineAlert = nil
            window?.endSheet(alert.window)
            return
        }
        guard let issue, offlineAlert == nil, let window else { return }
        let alert = NSAlert()
        alert.messageText = issue.kind == .emptyQueue
            ? String(localized: "暂无离线歌曲") : String(localized: "歌曲暂不可离线播放")
        if let name = issue.trackName {
            alert.informativeText = String(localized: "《\(name)》尚未下载。连接网络后可重试，或播放队列里已下载的歌曲。")
        } else {
            alert.informativeText = String(localized: "当前队列没有可离线播放的歌曲。连接网络后可继续，或前往已下载查看其他歌曲。")
        }
        var actions: [() -> Void] = []
        if issue.kind == .missingTrack {
            alert.addButton(withTitle: String(localized: "播放下一首离线歌曲"))
            actions.append { player.playNextAvailableOffline() }
        }
        alert.addButton(withTitle: String(localized: "查看已下载"))
        actions.append { AppRouter.shared.open(.downloaded) }
        alert.addButton(withTitle: String(localized: "取消"))
        actions.append {}
        offlineAlert = alert
        present(alert, in: window) { [weak self] index in
            self?.offlineAlert = nil
            guard index >= 0 else { return }
            player.offlineIssue = nil
            if actions.indices.contains(index) { actions[index]() }
        }
    }

    private func showMetered(_ prompt: MeteredDownloadPrompt?) {
        let center = MeteredDownloadCenter.shared
        if let alert = meteredAlert, prompt == nil || center.prompt == nil {
            meteredAlert = nil
            window?.endSheet(alert.window)
            return
        }
        guard let prompt, meteredAlert == nil, let window else { return }
        let alert = NSAlert()
        alert.messageText = prompt.constrained
            ? String(localized: "当前已开启低数据模式")
            : String(localized: "当前正在使用蜂窝网络或个人热点")
        alert.informativeText = String(localized: "下载 \(prompt.count) 首歌曲可能消耗较多流量")
        alert.addButton(withTitle: String(localized: "继续下载"))
        alert.addButton(withTitle: String(localized: "等待 Wi-Fi"))
        alert.addButton(withTitle: String(localized: "取消"))
        meteredAlert = alert
        present(alert, in: window) { [weak self] index in
            self?.meteredAlert = nil
            guard index >= 0 else { return }
            center.prompt = nil
            switch index {
            case 0: prompt.run(true)
            case 1: prompt.run(false)
            default: break
            }
        }
    }

    /// Index of the button pressed, or -1 when the sheet was ended for us.
    private func present(_ alert: NSAlert, in window: NSWindow, completion: @escaping (Int) -> Void) {
        let show = {
            alert.beginSheetModal(for: window) { response in
                let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                completion(response == .abort || response == .stop ? -1 : index)
            }
        }
        if window.attachedSheet == nil {
            show()
        } else {
            // Wait for whatever sheet is up (login, add to playlist) to go.
            var observer: NSObjectProtocol?
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification,
                                                              object: window, queue: .main) { _ in
                if let observer { NotificationCenter.default.removeObserver(observer) }
                MainActor.assumeIsolated { show() }
            }
        }
    }
}

// MARK: - Upstream setup

/// First launch: two random arithmetic questions, both required, before the
/// app can be used (`UpstreamSetupView`).
@MainActor
final class UpstreamSetupViewController: NSViewController, NSTextFieldDelegate {
    private let questions = Upstream.drawQuestions()
    private let apiField = NSTextField()
    private let cdnField = NSTextField()
    private let apiMark = NSImageView()
    private let cdnMark = NSImageView()
    private let startButton = NSButton()

    override func loadView() {
        let title = NSTextField.label(String(localized: "开始之前"),
                                      font: .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .largeTitle).pointSize, weight: .bold))
        let subtitle = NSTextField.label(String(localized: "先做两道算术题，答对才能开始使用。"),
                                         font: .preferredFont(forTextStyle: .callout), color: .secondaryLabelColor, lines: 0)
        subtitle.alignment = .center
        let header = NSStackView(views: [title, subtitle])
        header.orientation = .vertical
        header.spacing = 8

        let rows = NSStackView(views: [row(questions.api, apiField, apiMark), row(questions.cdn, cdnField, cdnMark)])
        rows.orientation = .vertical
        rows.spacing = 16

        startButton.title = String(localized: "开始使用")
        startButton.bezelStyle = .push
        startButton.controlSize = .large
        startButton.font = .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .semibold)
        startButton.bezelColor = NativeTheme.accent
        startButton.keyEquivalent = "\r"
        startButton.target = self
        startButton.action = #selector(finish)
        startButton.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [header, rows, startButton])
        stack.orientation = .vertical
        stack.spacing = 28
        stack.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(equalToConstant: 420 - 64),
            rows.widthAnchor.constraint(equalTo: stack.widthAnchor),
            startButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        self.view = view
        update()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(apiField)
    }

    private func row(_ question: Upstream.Question, _ field: NSTextField, _ mark: NSImageView) -> NSView {
        let prompt = NSTextField.label(question.prompt,
                                       font: .monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize,
                                                                         weight: .semibold))
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .title3).pointSize, weight: .regular)
        field.alignment = .center
        field.bezelStyle = .roundedBezel
        field.delegate = self
        field.setAccessibilityLabel(question.prompt)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 96).isActive = true
        mark.setAccessibilityElement(false)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [prompt, spacer, field, mark])
        row.spacing = 12
        return row
    }

    private var apiCorrect: Bool { questions.api.accepts(apiField.stringValue) }
    private var cdnCorrect: Bool { questions.cdn.accepts(cdnField.stringValue) }

    private func update() {
        for (mark, correct) in [(apiMark, apiCorrect), (cdnMark, cdnCorrect)] {
            mark.image = NSImage.symbol(correct ? "checkmark.circle.fill" : "circle",
                                        pointSize: NSFont.preferredFont(forTextStyle: .title3).pointSize)
            mark.contentTintColor = correct ? .systemGreen : .secondaryLabelColor
        }
        startButton.isEnabled = apiCorrect && cdnCorrect
    }

    func controlTextDidChange(_ obj: Notification) { update() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if control === apiField {
            view.window?.makeFirstResponder(cdnField)
        } else if apiCorrect, cdnCorrect {
            finish()
        } else {
            view.window?.makeFirstResponder(nil)
        }
        return true
    }

    #if DEBUG
    func debugAnswer() {
        apiField.stringValue = "\(questions.api.answer)"
        cdnField.stringValue = "\(questions.cdn.answer)"
        update()
        finish()
    }
    #endif

    @objc private func finish() {
        guard apiCorrect, cdnCorrect,
              let api = Int(apiField.stringValue.trimmingCharacters(in: .whitespaces)),
              let cdn = Int(cdnField.stringValue.trimmingCharacters(in: .whitespaces)) else { return }
        Upstream.configure(.init(api: api, cdn: cdn))
    }
}
#endif
