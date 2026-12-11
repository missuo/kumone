#if os(macOS)
import AppKit
import Combine

/// The page column's navigation stack: a root page chosen by the sidebar
/// and the `Destination`s pushed over it (`DestinationControllers`). The top
/// page and the one it covers are in the view hierarchy (the covered one
/// hidden, so going back only unhides it — re-inserting a page with a long
/// list costs tens of milliseconds of window bookkeeping); deeper pages are
/// out of it but keep their state.
///
/// Push slides the new page in from the trailing edge over a fading one, pop
/// reverses it (Core Animation transforms, so the hosted pages are not laid
/// out per frame). The incoming page is laid out before the slide starts,
/// and while a slide runs `PageTransition` holds back heavy content updates
/// (a song list's rows) until it ends, so no frame waits on them. Back: ⌘[ (View menu), the band's chevron, the mouse's back
/// button, and a two-finger swipe to the right that tracks the fingers.
///
/// Titles: the top page names the window (SwiftUI pages bridge their
/// `navigationTitle`; native ones set `title`), and `PageTitleBand` draws it.
@MainActor
final class PageStackController: NSViewController {
    private struct Entry {
        let destination: Destination?
        let controller: NSViewController
    }

    var onTopChange: (() -> Void)?
    private var entries: [Entry] = []
    private var eventMonitor: Any?
    private var titleObservation: NSKeyValueObservation?
    private var isSwiping = false

    var canGoBack: Bool { entries.count > 1 }
    var topController: NSViewController? { entries.last?.controller }

    override func loadView() {
        let view = PageStackView()
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        self.view = view
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        installEventMonitor()
        observeTopTitle()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
    }

    // MARK: Stack operations

    func setRoot(_ controller: NSViewController) {
        for entry in entries {
            entry.controller.view.isHidden = false
            entry.controller.view.removeFromSuperview()
            entry.controller.removeFromParent()
        }
        entries = [Entry(destination: nil, controller: controller)]
        show(controller)
        observeTopTitle()
        onTopChange?()
    }

    func push(_ destination: Destination) {
        guard entries.last?.destination != destination else { return }
        let controller = DestinationControllers.make(destination)
        let previous = entries.last?.controller
        entries.append(Entry(destination: destination, controller: controller))
        show(controller)
        observeTopTitle()
        onTopChange?()
        guard let previous else { return }
        // Only the page right under the top stays in the hierarchy.
        if entries.count >= 3 {
            let deeper = entries[entries.count - 3].controller.view
            if deeper.superview === view, deeper.isHidden { deeper.removeFromSuperview() }
        }
        animateTransition(incoming: controller.view, outgoing: previous.view, forward: true) { [weak self] in
            guard let self, self.topController !== previous else { return }
            previous.view.isHidden = true
        }
    }

    func pop(animated: Bool = true) {
        guard entries.count > 1 else { return }
        let leaving = entries.removeLast().controller
        let revealed = entries[entries.count - 1].controller
        show(revealed, below: leaving.view)
        observeTopTitle()
        onTopChange?()
        let finish = { [weak self] in
            leaving.view.removeFromSuperview()
            leaving.removeFromParent()
            // Bring the next page down back under the top, hidden, once
            // nothing is moving.
            DispatchQueue.main.async { self?.parkCoveredPage() }
        }
        if animated {
            animateTransition(incoming: revealed.view, outgoing: leaving.view, forward: false, completion: finish)
        } else {
            finish()
        }
    }

    /// The page under the top, in the hierarchy but hidden.
    private func parkCoveredPage() {
        guard entries.count >= 2, PageTransition.isIdle, !isSwiping else { return }
        let covered = entries[entries.count - 2].controller
        guard covered.view.superview !== view, let top = topController else { return }
        show(covered, below: top.view)
        covered.view.isHidden = true
    }

    private func show(_ controller: NSViewController, below sibling: NSView? = nil) {
        if controller.parent !== self { addChild(controller) }
        let pageView = controller.view
        // A page coming back from hidden gets no viewWillAppear.
        if pageView.isHidden, pageView.superview === view {
            (controller as? StackPageRevealing)?.pageWillReveal()
        }
        pageView.isHidden = false
        pageView.frame = view.bounds
        pageView.autoresizingMask = [.width, .height]
        pageView.wantsLayer = true
        if pageView.superview !== view {
            if let sibling, sibling.superview === view {
                view.addSubview(pageView, positioned: .below, relativeTo: sibling)
            } else {
                view.addSubview(pageView)
            }
        }
        pageView.layer?.transform = CATransform3DIdentity
        pageView.layer?.opacity = 1
        // Laid out now, inside this transaction, so the slide's first frame
        // does not wait on it (the animation's clock starts at the commit).
        pageView.layoutSubtreeIfNeeded()
    }

    private func animateTransition(incoming: NSView, outgoing: NSView, forward: Bool,
                                   completion: @escaping () -> Void) {
        guard !MacMotion.reduceMotion, let inLayer = incoming.layer, let outLayer = outgoing.layer else {
            completion()
            return
        }
        let width = view.bounds.width
        let duration = 0.3
        let timing = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.3, 1)
        PageTransition.begin()
        #if DEBUG
        FramePacingProbe.shared.measure(forward ? "push" : "pop", in: view, duration: duration - 0.02)
        #endif
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            completion()
            PageTransition.end()
        }
        // Forward: the new page enters from the trailing edge over the old,
        // which drifts back. Back: the mirror image. Pages have no
        // background of their own, so the fades take turns rather than
        // cross: the page going away is gone before the other one shows,
        // and the two never sit half-visible over each other (#255).
        let movingLayer = forward ? inLayer : outLayer
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = forward ? width * 0.35 : 0
        slide.toValue = forward ? 0 : width * 0.35
        slide.duration = duration
        slide.timingFunction = timing
        slide.fillMode = .both
        movingLayer.add(slide, forKey: "pageTransition")

        let settledLayer = forward ? outLayer : inLayer
        let drift = CABasicAnimation(keyPath: "transform.translation.x")
        drift.fromValue = forward ? 0 : -width * 0.08
        drift.toValue = forward ? -width * 0.08 : 0
        drift.duration = duration
        drift.timingFunction = timing
        drift.fillMode = .both
        settledLayer.add(drift, forKey: "pageTransition")

        // Linear in time: out over the first 35%, in from 30% to 80%.
        let fadeOut = CAKeyframeAnimation(keyPath: "opacity")
        fadeOut.values = [1, 0, 0]
        fadeOut.keyTimes = [0, 0.35, 1]
        fadeOut.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear)]
        fadeOut.duration = duration
        fadeOut.fillMode = .both
        outLayer.add(fadeOut, forKey: "pageFade")
        let fadeIn = CAKeyframeAnimation(keyPath: "opacity")
        fadeIn.values = [0, 0, 1, 1]
        fadeIn.keyTimes = [0, 0.3, 0.8, 1]
        fadeIn.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeOut),
                                  CAMediaTimingFunction(name: .linear)]
        fadeIn.duration = duration
        fadeIn.fillMode = .both
        inLayer.add(fadeIn, forKey: "pageFade")
        CATransaction.commit()
    }

    // MARK: Titles

    private func observeTopTitle() {
        titleObservation = nil
        guard let top = topController else { return }
        titleObservation = top.observe(\.title, options: [.initial, .new]) { [weak self] controller, _ in
            MainActor.assumeIsolated {
                self?.view.window?.title = controller.title ?? ""
            }
        }
    }

    // MARK: Back gestures

    private func installEventMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseUp, .scrollWheel, .swipe]) { [weak self] event in
            nonisolated(unsafe) let event = event
            let consumed = MainActor.assumeIsolated { self.map { $0.handle(event) == nil } ?? false }
            return consumed ? nil : event
        }
    }

    private func isInsidePages(_ event: NSEvent) -> Bool {
        guard let window = view.window, event.window === window, window.attachedSheet == nil,
              !PlayerService.shared.showNowPlaying else { return false }
        let point = view.convert(event.locationInWindow, from: nil)
        return view.bounds.contains(point)
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .otherMouseUp:
            // The mouse's back button.
            guard event.buttonNumber == 3, canGoBack, isInsidePages(event) else { return event }
            pop()
            return nil
        case .swipe:
            // Three-finger (legacy) swipes.
            guard event.deltaX > 0, canGoBack, isInsidePages(event) else { return event }
            pop()
            return nil
        case .scrollWheel:
            return trackSwipe(event) ? nil : event
        default:
            return event
        }
    }

    /// Two-finger swipe right pops, following the fingers. Horizontal
    /// scrollers that can still scroll back keep the gesture.
    private func trackSwipe(_ event: NSEvent) -> Bool {
        guard event.phase == .began, !isSwiping, canGoBack,
              NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY),
              event.scrollingDeltaX > 0, isInsidePages(event) else { return false }
        if let superview = view.superview,
           let hit = view.hitTest(superview.convert(event.locationInWindow, from: nil)),
           let scroller = hit.enclosingScrollView, scroller.documentVisibleRect.minX > 0.5 {
            return false
        }
        guard let top = topController, entries.count > 1 else { return false }
        let below = entries[entries.count - 2].controller
        let width = view.bounds.width
        isSwiping = true
        var revealed = false
        event.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount],
                              dampenAmountThresholdMin: 0, max: 1) { [weak self] amount, phase, isComplete, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !revealed {
                    revealed = true
                    self.show(below, below: top.view)
                }
                let progress = max(0, min(1, amount))
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                top.view.layer?.transform = CATransform3DMakeTranslation(progress * width, 0, 0)
                below.view.layer?.transform = CATransform3DMakeTranslation(-(1 - progress) * width * 0.08, 0, 0)
                below.view.layer?.opacity = Float(0.4 + 0.6 * progress)
                CATransaction.commit()
                guard isComplete else { return }
                self.isSwiping = false
                if phase == .ended, self.topController === top {
                    self.pop(animated: false)
                } else {
                    top.view.layer?.transform = CATransform3DIdentity
                    below.view.isHidden = true
                }
                below.view.layer?.transform = CATransform3DIdentity
                below.view.layer?.opacity = 1
            }
        }
        return true
    }
}

/// A page that refreshes when it comes back on top of the stack (it may
/// only have been hidden, so `viewWillAppear` does not run).
@MainActor
protocol StackPageRevealing: AnyObject {
    func pageWillReveal()
}

/// Holds back work that would cost a frame while a page slides in or out:
/// `afterTransition` runs it right away when nothing moves, else once the
/// slide ends.
@MainActor
enum PageTransition {
    private static var running = 0
    private static var pending: [() -> Void] = []

    static var isIdle: Bool { running == 0 }

    static func begin() { running += 1 }

    static func end() {
        running = max(0, running - 1)
        guard running == 0 else { return }
        let work = pending
        pending = []
        work.forEach { $0() }
    }

    static func afterTransition(_ work: @escaping () -> Void) {
        if running == 0 { work() } else { pending.append(work) }
    }

    private static var waiting: Set<ObjectIdentifier> = []

    /// A page's content update (its model changed): now when nothing
    /// slides, else once, after the slide — several changes meanwhile make
    /// one update.
    static func whenIdle(_ owner: AnyObject?, _ work: @escaping () -> Void) {
        guard let owner else { return }
        guard running > 0 else { return work() }
        let key = ObjectIdentifier(owner)
        guard waiting.insert(key).inserted else { return }
        pending.append { [weak owner] in
            waiting.remove(key)
            guard owner != nil else { return }
            work()
        }
    }
}

/// The stack's container (named so debug hooks can find the top page).
final class PageStackView: FlippedView {}

/// The toolbar band over the page column: the back chevron (when the stack
/// can go back) and the page title, at the page's leading edge or after the
/// sidebar toggle when the page runs under it. The page scrolls only up to
/// the band; the band shows the window background (and ambient tint) above.
@MainActor
final class PageTitleBand: FlippedView {
    var onBack: (() -> Void)?
    var canGoBack = false { didSet { if canGoBack != oldValue { backButton.isHidden = !canGoBack; needsLayout = true } } }
    var leadingInset: CGFloat = SidebarMetrics.titleInset { didSet { if leadingInset != oldValue { needsLayout = true } } }

    private let backButton = BandBackButton()
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 15, weight: .bold))
    private var titleObservation: NSKeyValueObservation?
    private var keyObservers = CancellableBag()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backButton.isHidden = true
        backButton.onPress = { [weak self] in self?.onBack?() }
        addSubview(backButton)
        titleLabel.translatesAutoresizingMaskIntoConstraints = true
        titleLabel.setAccessibilityElement(false)
        addSubview(titleLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Clicks in the band fall through to the toolbar on Sequoia; only the
    /// back button takes them.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self || hit === titleLabel ? nil : hit
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowDidChange()
    }

    func windowDidChange() {
        guard let window else { return }
        if titleObservation == nil {
            titleObservation = window.observe(\.title, options: [.initial, .new]) { [weak self] window, _ in
                let title = window.title
                MainActor.assumeIsolated { self?.setTitle(title) }
            }
        }
        titleLabel.textColor = window.isKeyWindow || window.isMainWindow ? .labelColor : .tertiaryLabelColor
    }

    private func setTitle(_ title: String) {
        // The window's own title is "Kumone" until a page names it.
        let text = title == "Kumone" ? "" : title
        guard titleLabel.stringValue != text else { return }
        titleLabel.stringValue = text
        titleLabel.invalidateIntrinsicContentSize()
        layoutTitle()
    }

    override func layout() {
        super.layout()
        layoutTitle()
    }

    private func layoutTitle() {
        var x = leadingInset
        if canGoBack {
            backButton.frame = NSRect(x: x, y: (bounds.height - 28) / 2, width: 24, height: 28)
            x += 24 + 12
        }
        let font = titleLabel.font ?? .systemFont(ofSize: 15, weight: .bold)
        let textWidth = ceil((titleLabel.stringValue as NSString).size(withAttributes: [.font: font]).width) + 4
        let height = ceil(font.ascender - font.descender + font.leading) + 1
        // Clear of the search field at the trailing end.
        let maxWidth = max(0, bounds.width - x - 240)
        titleLabel.frame = NSRect(x: x - 2, y: ((bounds.height - height) / 2).rounded(),
                                  width: min(textWidth, maxWidth), height: height)
    }
}

/// The band's back chevron. macOS 26's window toolbar claims every click in
/// its band, so a button the page draws there sees the pointer hover but
/// never a click (Sequoia lets the click through). This one catches the
/// clicks over its own frame before the toolbar does — only when nothing
/// else (a sheet, the now-playing page) lies over it; hover, VoiceOver and
/// ⌘[ stay ordinary.
private final class BandBackButton: PressableControl {
    private let icon = NSImageView()
    private var monitor: Any?
    private var isTracking = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 1
        pressedOpacity = 0.8
        icon.image = NSImage.symbol("chevron.backward", pointSize: 14, weight: .regular)
        icon.contentTintColor = .labelColor
        icon.imageScaling = .scaleNone
        addSubview(icon)
        layer?.cornerRadius = Theme.Radius.standard
        layer?.cornerCurve = .continuous
        toolTip = String(localized: "返回")
        setAccessibilityLabel(String(localized: "返回"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        icon.frame = bounds
    }

    override func hoverDidChange() { updateFill(animated: true) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill(animated: false)
    }

    private func updateFill(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(MacMotion.quick.duration)
        layer?.backgroundColor = resolvedCGColor(isHovering || isTracking ? .primary(0.06) : .clear)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard window != nil else { return }
        if #available(macOS 26.0, *) {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                nonisolated(unsafe) let event = event
                let consumed = MainActor.assumeIsolated { self.map { $0.handle(event) == nil } ?? false }
            return consumed ? nil : event
            }
        }
    }

    private func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isTracking = false
    }

    private func isInside(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, !isHiddenOrHasHiddenAncestor,
              let content = window.contentView, let frameView = content.superview else { return false }
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
        // Only when this button is what the content would hit there.
        let hit = content.hitTest(frameView.convert(event.locationInWindow, from: nil))
        return hit === self || hit?.isDescendant(of: self) == true
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            // A sheet over the window owns its clicks.
            guard window?.attachedSheet == nil, isEnabled, isInside(event) else { return event }
            isTracking = true
            layer?.opacity = 0.8
            return nil
        case .leftMouseDragged:
            guard isTracking else { return event }
            layer?.opacity = bounds.contains(convert(event.locationInWindow, from: nil)) ? 0.8 : 1
            return nil
        case .leftMouseUp:
            guard isTracking else { return event }
            isTracking = false
            layer?.opacity = 1
            // Released outside, like any button: nothing happens.
            if bounds.contains(convert(event.locationInWindow, from: nil)) { performPress() }
            return nil
        default:
            return event
        }
    }
}
#endif
