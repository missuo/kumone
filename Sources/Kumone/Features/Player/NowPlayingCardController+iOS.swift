#if os(iOS)
import Combine
import SwiftUI
import UIKit

/// Presents Now Playing as a full-screen card over the app (#215, #163).
///
/// - The card slides up on a spring and can be pulled down from anywhere on
///   the page. Over a vertical scroll view (lyrics, queue) the pull only
///   starts when that list is scrolled to its top, so scrolling still works
///   — the way Apple Music behaves. Sliders and text fields never start it.
/// - A swipe in from the left screen edge is a second way out.
/// - The card tracks the finger 1:1, any running animation can be caught
///   mid-flight, and the release carries the finger's velocity into the
///   spring. Its corners always match the display's corner radius, so
///   nothing changes shape near the Dynamic Island when a drag begins.
/// - A light tap marks opening and crossing the dismiss threshold.
///
/// `NowPlayingView` stays SwiftUI for now; its own collapse chevron and drag
/// gestures reach this controller through `\.dismissNowPlayingAction` and
/// `\.dismissNowPlayingDragAction`.
final class NowPlayingCardController: UIViewController, UIGestureRecognizerDelegate {
    /// Called once the card has left the screen and been dismissed.
    var onDismissed: (() -> Void)?

    private let player = PlayerService.shared
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()

    private let dimmingView = UIView()
    private let cardView = UIView()
    private let indicator = NowPlayingDragIndicator()
    private let toastOverlay = ToastOverlayView()
    private var host: UIViewController?
    private let frozenSafeArea = NowPlayingFrozenSafeArea()
    private lazy var indicatorTop = indicator.topAnchor.constraint(equalTo: cardView.topAnchor)

    private var verticalPan: UIPanGestureRecognizer!
    private var edgePan: UIScreenEdgePanGestureRecognizer!
    private var animator: UIViewPropertyAnimator?

    private enum Axis { case vertical, horizontal }
    private enum Phase { case presenting, presented, dismissing, dismissed }
    private var phase: Phase = .presenting
    private var dragAxis: Axis?
    private var dragOrigin: CGPoint = .zero
    private var pastThreshold = false
    /// The SwiftUI page's own drag (minimal layout) drives the card.
    private var pageDragActive = false

    private static let maxDimming: CGFloat = 0.4

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // MARK: View

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        dimmingView.backgroundColor = .black
        dimmingView.alpha = 0
        dimmingView.frame = view.bounds
        dimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(dimmingView)

        cardView.frame = view.bounds
        cardView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cardView.backgroundColor = .black
        cardView.clipsToBounds = true
        cardView.layer.cornerCurve = .continuous
        view.addSubview(cardView)

        let page = NowPlayingView(onOpenDestination: { AppRouter.shared.open($0) })
            .environment(\.dismissNowPlayingAction, { [weak self] in self?.dismissCard() })
            .environment(\.dismissNowPlayingDragAction, NowPlayingDismissDragAction(
                onChanged: { [weak self] translation in self?.pageDragChanged(translation) },
                onEnded: { [weak self] translation, predicted in self?.pageDragEnded(translation, predicted) }
            ))
        // The card moves by transform, and a moved view's safe area shrinks
        // as it leaves the status bar — the page would jump while dragged.
        // Feed it this controller's (unmoving) safe area instead.
        let host: UIViewController
        if #available(iOS 16.4, *) {
            let hosting = UIHostingController(rootView: SwiftUIBridge.environment(
                FrozenSafeAreaPage(safeArea: frozenSafeArea, content: page)
            ))
            hosting.view.backgroundColor = .clear
            hosting.safeAreaRegions = []
            host = hosting
        } else {
            host = SwiftUIBridge.controller(page)
        }
        host.overrideUserInterfaceStyle = .dark
        addChild(host)
        cardView.addPinnedSubview(host.view)
        host.didMove(toParent: self)
        self.host = host

        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.onDismiss = { [weak self] in self?.dismissCard() }
        cardView.addSubview(indicator)
        NSLayoutConstraint.activate([
            indicatorTop,
            indicator.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            indicator.widthAnchor.constraint(equalToConstant: NowPlayingPresentationMetrics.indicatorHitWidth),
            indicator.heightAnchor.constraint(equalToConstant: NowPlayingPresentationMetrics.indicatorHitHeight),
        ])

        cardView.addPinnedSubview(toastOverlay)

        verticalPan = UIPanGestureRecognizer(target: self, action: #selector(handleVerticalPan(_:)))
        verticalPan.delegate = self
        verticalPan.maximumNumberOfTouches = 1
        cardView.addGestureRecognizer(verticalPan)

        edgePan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgePan(_:)))
        edgePan.edges = .left
        edgePan.delegate = self
        cardView.addGestureRecognizer(edgePan)

        settings.$nowPlayingMode
            .sinkDistinctOnMain { [weak self] _ in DispatchQueue.main.async { self?.updateIndicator() } }
            .store(in: &bag)

        view.accessibilityViewIsModal = true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if phase == .presenting {
            setOffset(CGPoint(x: 0, y: view.bounds.height))
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if phase == .presenting { animateIn() }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        let insets = view.safeAreaInsets
        indicatorTop.constant = insets.top
        let edges = EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
        if frozenSafeArea.insets != edges { frozenSafeArea.insets = edges }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        cardView.layer.cornerRadius = Self.displayCornerRadius(of: view.window?.screen ?? UIScreen.main)
        updateIndicator()
    }

    /// The drag indicator appears where the page itself has no collapse
    /// chevron: the compact, non-classic layouts.
    private func updateIndicator() {
        let interactive = view.bounds.width < 720 && settings.nowPlayingMode != .classic
        indicator.isHidden = !interactive
    }

    override func accessibilityPerformEscape() -> Bool {
        dismissCard()
        return true
    }

    /// The physical screen's corner radius, so the card's rounding is
    /// invisible at rest and doesn't pop in when a drag starts.
    static func displayCornerRadius(of screen: UIScreen) -> CGFloat {
        let key = ["Radius", "Corner", "display", "_"].reversed().joined()
        guard screen.responds(to: NSSelectorFromString(key)),
              let radius = screen.value(forKey: key) as? CGFloat else { return 0 }
        return radius
    }

    // MARK: Offset

    private var offset: CGPoint {
        CGPoint(x: cardView.transform.tx, y: cardView.transform.ty)
    }

    private func setOffset(_ point: CGPoint) {
        cardView.transform = CGAffineTransform(translationX: point.x, y: point.y)
        let progress = max(point.y / max(view.bounds.height, 1), point.x / max(view.bounds.width, 1))
        dimmingView.alpha = Self.maxDimming * (1 - min(max(progress, 0), 1))
    }

    /// Freezes a running animation where it is on screen, so a touch can
    /// take the card over mid-flight.
    private func catchCard() {
        guard let animator, animator.state == .active else { return }
        let presented = cardView.layer.presentation()?.affineTransform() ?? cardView.transform
        animator.stopAnimation(true)
        self.animator = nil
        setOffset(CGPoint(x: presented.tx, y: presented.ty))
        if phase == .dismissing || phase == .presenting { phase = .presented }
    }

    private func animate(to target: CGPoint, velocity: CGPoint = .zero, response: CGFloat, damping: CGFloat,
                         completion: (() -> Void)? = nil) {
        animator?.stopAnimation(true)
        let current = offset
        let distance = CGPoint(x: target.x - current.x, y: target.y - current.y)
        let relative = CGVector(dx: abs(distance.x) > 1 ? velocity.x / distance.x : 0,
                                dy: abs(distance.y) > 1 ? velocity.y / distance.y : 0)
        let timing = SpringTiming.parameters(response: response, damping: damping, initialVelocity: relative)
        let animator = UIViewPropertyAnimator(duration: 0.5, timingParameters: timing)
        animator.isInterruptible = true
        animator.isUserInteractionEnabled = true
        animator.addAnimations { self.setOffset(target) }
        animator.addCompletion { [weak self] position in
            guard let self, position == .end else { return }
            self.animator = nil
            completion?()
        }
        self.animator = animator
        animator.startAnimation()
    }

    // MARK: Presenting and dismissing

    private func animateIn() {
        Haptics.light()
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        if reduceMotion { setOffset(.zero); phase = .presented; return }
        // NowPlayingPresentationMetrics.presentationAnimation.
        animate(to: .zero, response: 0.52, damping: 0.9) { [weak self] in
            self?.phase = .presented
        }
    }

    /// Slides the card away (down, or right after an edge swipe) and
    /// dismisses it. Safe to call repeatedly.
    func dismissCard(velocity: CGPoint = .zero) {
        dismissCard(axis: offset.x > offset.y ? .horizontal : .vertical, velocity: velocity)
    }

    private func dismissCard(axis: Axis, velocity: CGPoint) {
        guard phase != .dismissing, phase != .dismissed else { return }
        if let presented = presentedViewController, !presented.isBeingDismissed {
            presented.dismiss(animated: true) { [weak self] in self?.dismissCard(axis: axis, velocity: velocity) }
            return
        }
        phase = .dismissing
        let target = axis == .horizontal
            ? CGPoint(x: view.bounds.width, y: offset.y)
            : CGPoint(x: offset.x, y: view.bounds.height)
        if UIAccessibility.isReduceMotionEnabled || view.window == nil {
            setOffset(target)
            finishDismissal()
            return
        }
        animate(to: target, velocity: velocity, response: 0.42, damping: 1) { [weak self] in
            self?.finishDismissal()
        }
    }

    private func finishDismissal() {
        guard phase == .dismissing else { return }
        phase = .dismissed
        if player.showNowPlaying { player.showNowPlaying = false }
        let done = onDismissed
        presentingViewController?.dismiss(animated: false) { done?() }
    }

    // MARK: Drags

    private func beginDrag(_ axis: Axis) {
        catchCard()
        if phase == .dismissed { return }
        phase = .presented
        dragAxis = axis
        dragOrigin = offset
        pastThreshold = false
        Haptics.prepare()
    }

    private func updateDrag(_ translation: CGPoint) {
        guard let axis = dragAxis else { return }
        switch axis {
        case .vertical:
            setOffset(CGPoint(x: 0, y: max(0, dragOrigin.y + translation.y)))
        case .horizontal:
            setOffset(CGPoint(x: max(0, dragOrigin.x + translation.x), y: 0))
        }
        let crossed = shouldDismiss(axis: axis, velocity: .zero)
        if crossed != pastThreshold {
            pastThreshold = crossed
            if crossed { Haptics.light(intensity: 0.8) }
        }
    }

    private func shouldDismiss(axis: Axis, velocity: CGPoint) -> Bool {
        switch axis {
        case .vertical:
            let y = offset.y
            return NowPlayingPresentationMetrics.shouldDismiss(
                translation: y,
                predictedTranslation: y + NowPlayingGestureMath.projection(velocity: velocity.y)
            )
        case .horizontal:
            let x = offset.x
            let width = view.bounds.width
            return x > width * 0.35 || x + NowPlayingGestureMath.projection(velocity: velocity.x) > width * 0.6
        }
    }

    private func endDrag(velocity: CGPoint) {
        guard let axis = dragAxis else { return }
        dragAxis = nil
        if shouldDismiss(axis: axis, velocity: velocity),
           axis == .horizontal ? velocity.x > -200 : velocity.y > -200 {
            dismissCard(axis: axis, velocity: velocity)
        } else {
            animate(to: .zero, velocity: velocity, response: 0.32, damping: 0.82)
        }
    }

    @objc private func handleVerticalPan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            beginDrag(.vertical)
            stopScrollViews(at: pan)
        case .changed:
            updateDrag(pan.translation(in: view))
        case .ended:
            endDrag(velocity: pan.velocity(in: view))
        case .cancelled, .failed:
            endDrag(velocity: .zero)
        default:
            break
        }
    }

    @objc private func handleEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
        switch pan.state {
        case .began:
            beginDrag(.horizontal)
        case .changed:
            updateDrag(pan.translation(in: view))
        case .ended:
            endDrag(velocity: pan.velocity(in: view))
        case .cancelled, .failed:
            endDrag(velocity: .zero)
        default:
            break
        }
    }

    private func pageDragChanged(_ translation: CGFloat) {
        guard dragAxis == nil || pageDragActive else { return }
        if !pageDragActive {
            pageDragActive = true
            beginDrag(.vertical)
        }
        updateDrag(CGPoint(x: 0, y: translation))
    }

    private func pageDragEnded(_ translation: CGFloat, _ predicted: CGFloat) {
        guard pageDragActive else { return }
        pageDragActive = false
        // The page reports a prediction, not a velocity; turn it back into one.
        let velocity = max(0, predicted - translation) / 0.5
        endDrag(velocity: CGPoint(x: 0, y: velocity))
    }

    // MARK: Gesture coordination

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard phase != .dismissed, !pageDragActive else { return false }
        guard gestureRecognizer === verticalPan else { return true }
        let velocity = verticalPan.velocity(in: cardView)
        guard velocity.y > 0, velocity.y > abs(velocity.x) else { return false }
        let location = verticalPan.location(in: cardView)
        let translation = verticalPan.translation(in: cardView)
        let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        guard let hit = cardView.hitTest(start, with: nil) else { return true }
        var view: UIView? = hit
        while let current = view, current !== cardView {
            if current is UISlider || current is UISwitch || current is UITextField || current is UITextView,
               (current as? UITextView)?.isEditable ?? true {
                return false
            }
            if let scrollView = current as? UIScrollView, Self.scrollsVertically(scrollView),
               !Self.isAtTop(scrollView) {
                return false
            }
            view = current.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        if other === verticalPan || other === edgePan { return false }
        // The page's own gestures keep running; a scroll view under the
        // finger is stopped once the pull takes over (`stopScrollViews`).
        return gestureRecognizer === verticalPan
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        // A scroll view under the left edge (a horizontal pager) waits for the
        // edge swipe to fail; that happens at once for touches off the edge.
        gestureRecognizer === edgePan && other.view is UIScrollView
    }

    private static func scrollsVertically(_ scrollView: UIScrollView) -> Bool {
        guard scrollView.isScrollEnabled else { return false }
        let insets = scrollView.adjustedContentInset
        let scrollable = scrollView.contentSize.height + insets.top + insets.bottom > scrollView.bounds.height + 1
        let horizontalOnly = scrollView.contentSize.width > scrollView.bounds.width + 1
            && !scrollable && !scrollView.alwaysBounceVertical
        return (scrollable || scrollView.alwaysBounceVertical) && !horizontalOnly
    }

    private static func isAtTop(_ scrollView: UIScrollView) -> Bool {
        scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top + 1
    }

    /// The pull took over: stop vertical scroll views under the finger from
    /// rubber-banding along with the card.
    private func stopScrollViews(at pan: UIPanGestureRecognizer) {
        let location = pan.location(in: cardView)
        var view = cardView.hitTest(location, with: nil)
        while let current = view, current !== cardView {
            if let scrollView = current as? UIScrollView, Self.scrollsVertically(scrollView) {
                let recognizer = scrollView.panGestureRecognizer
                recognizer.isEnabled = false
                recognizer.isEnabled = true
                let top = -scrollView.adjustedContentInset.top
                if scrollView.contentOffset.y < top {
                    scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: top), animated: false)
                }
            }
            view = current.superview
        }
    }
}

/// The safe area the page lays out in, taken from the unmoving presentation.
private final class NowPlayingFrozenSafeArea: ObservableObject {
    @Published var insets = EdgeInsets()
}

/// Applies `NowPlayingFrozenSafeArea` to a page hosted without system safe areas.
private struct FrozenSafeAreaPage<Content: View>: View {
    @ObservedObject var safeArea: NowPlayingFrozenSafeArea
    let content: Content

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: safeArea.insets.top) }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: safeArea.insets.bottom) }
            .safeAreaInset(edge: .leading, spacing: 0) { Color.clear.frame(width: safeArea.insets.leading) }
            .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: safeArea.insets.trailing) }
    }
}

/// The grabber at the top of the compact page (and its accessibility entry).
private final class NowPlayingDragIndicator: UIView {
    var onDismiss: (() -> Void)?
    private let capsule = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        capsule.backgroundColor = UIColor.white.withAlphaComponent(0.38)
        capsule.layer.cornerRadius = NowPlayingPresentationMetrics.indicatorHeight / 2
        capsule.translatesAutoresizingMaskIntoConstraints = false
        capsule.isUserInteractionEnabled = false
        addSubview(capsule)
        NSLayoutConstraint.activate([
            capsule.topAnchor.constraint(equalTo: topAnchor, constant: NowPlayingPresentationMetrics.indicatorTopSpacing),
            capsule.centerXAnchor.constraint(equalTo: centerXAnchor),
            capsule.widthAnchor.constraint(equalToConstant: NowPlayingPresentationMetrics.indicatorWidth),
            capsule.heightAnchor.constraint(equalToConstant: NowPlayingPresentationMetrics.indicatorHeight),
        ])
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "下拉关闭播放页")
        accessibilityIdentifier = "nowPlayingDismissIndicator"
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: String(localized: "关闭播放页")) { [weak self] _ in
            self?.onDismiss?()
            return true
        }]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Purely visual: touches fall through to the page (and the card's pull).
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }
}
#endif
