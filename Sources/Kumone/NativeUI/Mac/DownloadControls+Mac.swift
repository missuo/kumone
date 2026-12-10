#if os(macOS)
// Native download buttons (macOS):
//
// - `DownloadIconView`: `DownloadButtonIcon` — an arrow, a progress ring with
//   a stop square (spinning while the size is unknown), or the saved symbol.
//   A completed transfer keeps the full ring for 0.18s, then the saved icon
//   grows in; a row that is already saved starts there. Layers only.
// - `TrackDownloadControl`: `TrackDownloadButton` — a 24×24 row action shown
//   on hover or whenever the song has download state. Set `track` (cell
//   reuse) and `isHoverVisible`.
// - `CollectionDownloadControl`: `DownloadCollectionButton` — a playlist's
//   or album's 下载全部 circle (34pt, 38pt compact) with its menu.
import AppKit

final class DownloadIconView: NSView {
    var tint: NSColor = NativeTheme.accent { didSet { if tint != oldValue { applyColors() } } }
    private let size: CGFloat
    private let symbolSize: CGFloat
    private let completedSymbol: String
    private let ring = CAShapeLayer()
    private let progressArc = CAShapeLayer()
    private let spinner = CAShapeLayer()
    private let stopView = NSImageView()
    private let arrowView = NSImageView()
    private let doneView = NSImageView()
    private(set) var state: DownloadIconState = .idle
    private var completionWork: DispatchWorkItem?
    private var showsCompletion = false

    init(size: CGFloat, symbolSize: CGFloat, completedSymbol: String) {
        self.size = size
        self.symbolSize = symbolSize
        self.completedSymbol = completedSymbol
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        for shape in [ring, progressArc, spinner] {
            shape.fillColor = nil
            shape.lineWidth = 1.8
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        progressArc.strokeEnd = 0
        spinner.strokeEnd = 0.28
        stopView.image = NSImage.symbol("stop.fill", pointSize: size * 0.4, weight: .semibold)
        arrowView.image = NSImage.symbol("arrow.down", pointSize: symbolSize, weight: .medium)
        doneView.image = NSImage.symbol(completedSymbol, pointSize: symbolSize, weight: .medium)
        for view in [stopView, arrowView, doneView] {
            view.imageScaling = .scaleNone
            view.wantsLayer = true
            addSubview(view)
        }
        apply(.idle, animated: false)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: size, height: size) }

    override func layout() {
        super.layout()
        let box = NSRect(x: (bounds.width - size) / 2, y: (bounds.height - size) / 2, width: size, height: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // From 12 o'clock, clockwise (the layer geometry is flipped: y down).
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: box.midX, y: box.midY), radius: size / 2 - 0.9,
                    startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
        for shape in [ring, progressArc, spinner] {
            shape.frame = bounds
            shape.path = path
        }
        CATransaction.commit()
        for view in [stopView, arrowView, doneView] { view.frame = bounds }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeColor = resolvedCGColor(tint.withAlphaComponent(tint.alphaComponent * 0.2))
        progressArc.strokeColor = resolvedCGColor(tint)
        spinner.strokeColor = resolvedCGColor(tint)
        CATransaction.commit()
        for view in [stopView, arrowView, doneView] { view.contentTintColor = tint }
    }

    func apply(_ next: DownloadIconState, animated: Bool) {
        let previous = state
        state = next
        let reduce = MacMotion.reduceMotion || !animated || window == nil
        switch next {
        case .complete:
            if case .complete = previous, showsCompletion { break }
            if reduce || previous == .idle {
                completionWork?.cancel()
                showCompletion(true, animated: false)
            } else {
                // Keep the full ring on screen briefly, then grow the saved icon.
                showRing(progress: 1, animated: true)
                completionWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.state == .complete else { return }
                    self.showCompletion(true, animated: true)
                }
                completionWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
            }
        case .active(let progress):
            completionWork?.cancel()
            showRing(progress: progress, animated: !reduce && previous != .idle)
            if previous == .idle || previous == .complete { pop(in: [stopView], animated: !reduce) }
        case .idle:
            completionWork?.cancel()
            showsCompletion = false
            setVisible(ring: false, spinner: false, stop: false, arrow: true, done: false)
            if previous != .idle { pop(in: [arrowView], animated: !reduce) }
        }
    }

    private func showRing(progress: Double?, animated: Bool) {
        showsCompletion = false
        setVisible(ring: true, spinner: progress == nil, stop: true, arrow: false, done: false)
        progressArc.isHidden = progress == nil
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        progressArc.strokeEnd = CGFloat(min(1, max(0.025, progress ?? 0)))
        CATransaction.commit()
        if progress == nil { startSpinning() } else { spinner.removeAnimation(forKey: "spin") }
    }

    private func showCompletion(_ show: Bool, animated: Bool) {
        showsCompletion = show
        setVisible(ring: false, spinner: false, stop: false, arrow: false, done: true)
        spinner.removeAnimation(forKey: "spin")
        if animated { pop(in: [doneView], animated: true, spring: true) }
    }

    private func setVisible(ring showRing: Bool, spinner showSpinner: Bool, stop: Bool, arrow: Bool, done: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.isHidden = !showRing
        progressArc.isHidden = !showRing || showSpinner
        spinner.isHidden = !showSpinner
        CATransaction.commit()
        stopView.isHidden = !stop
        arrowView.isHidden = !arrow
        doneView.isHidden = !done
    }

    private func startSpinning() {
        guard spinner.animation(forKey: "spin") == nil, !MacMotion.reduceMotion else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        // Flipped view: positive rotation reads clockwise.
        spin.fromValue = 0
        spin.toValue = -2 * CGFloat.pi
        spin.duration = 1
        spin.repeatCount = .infinity
        spinner.add(spin, forKey: "spin")
    }

    /// `.scale(0.35).combined(with: .opacity)` for the incoming glyph.
    private func pop(in views: [NSView], animated: Bool, spring: Bool = false) {
        guard animated else { return }
        for view in views {
            guard let layer = view.layer else { continue }
            // AppKit anchors view layers at (0, 0): scale about the centre.
            let width = view.bounds.width, height = view.bounds.height
            var small = CATransform3DMakeTranslation(width / 2, height / 2, 0)
            small = CATransform3DScale(small, 0.35, 0.35, 1)
            small = CATransform3DTranslate(small, -width / 2, -height / 2, 0)
            let scale = CABasicAnimation(keyPath: "transform")
            scale.fromValue = small
            scale.toValue = CATransform3DIdentity
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [scale, fade]
            group.duration = spring ? 0.3 : 0.2
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(group, forKey: "pop")
        }
    }
}

/// `TrackDownloadButton`: the row's download action.
final class TrackDownloadControl: PressableControl {
    var track: Track? {
        didSet {
            guard track?.id != oldValue?.id else { return }
            rebind(animated: false)
        }
    }
    /// The row is hovered; a saved or downloading song shows regardless.
    var isHoverVisible = false { didSet { if isHoverVisible != oldValue { updateVisibility() } } }

    private let icon = DownloadIconView(size: 16, symbolSize: 12, completedSymbol: "arrow.down.circle.fill")
    private var model: TrackDownloadModel?

    override init(frame frameRect: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        addSubview(icon)
        onPress = { [weak self] in self?.model?.activate() }
        alphaValue = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 24, height: 24) }

    override func layout() {
        super.layout()
        icon.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        alphaValue < 0.5 ? nil : super.hitTest(point)
    }

    private func rebind(animated: Bool) {
        model = track.map(TrackDownloadModel.init)
        model?.onChange = { [weak self] in self?.refresh(animated: true) }
        model?.onProgress = { [weak self] _ in self?.refresh(animated: true) }
        model?.confirm = { [weak self] prompt in self?.presentRemovalPrompt(prompt) }
        refresh(animated: animated)
    }

    private func refresh(animated: Bool) {
        guard let model else { return }
        icon.tint = model.isQuietlyComplete ? .secondaryLabelColor : NativeTheme.accent
        icon.apply(model.icon, animated: animated)
        isEnabled = !model.isBusy
        alphaValue = 1
        toolTip = model.title
        setAccessibilityLabel(model.title)
        setAccessibilityHelp(model.track.name)
        setAccessibilityIdentifier("track-download-\(model.track.id)")
        updateVisibility()
    }

    private func updateVisibility() {
        let visible = model?.showsControl(hovering: isHoverVisible) ?? false
        // Fixed width: hover reveals it without moving the duration or title.
        alphaValue = visible ? (isEnabled ? 1 : disabledOpacity) : 0
        setAccessibilityElement(visible)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let entries = model?.menuEntries(), !entries.isEmpty else { return nil }
        return NSMenu(trackEntries: entries)
    }
}

/// `DownloadCollectionButton`: 下载全部 for a playlist or album.
final class CollectionDownloadControl: PressableControl {
    let model: CollectionDownloadModel
    private let icon: DownloadIconView
    private let side: CGFloat

    init(owner: String, name: String, compact: Bool = false) {
        model = CollectionDownloadModel(owner: owner, name: name)
        side = compact ? 38 : 34
        icon = DownloadIconView(size: compact ? 21 : 19, symbolSize: compact ? 16 : 14, completedSymbol: "checkmark")
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        layer?.cornerRadius = side / 2
        addSubview(icon)
        onPress = { [weak self] in self?.model.activate() }
        model.onChange = { [weak self] in self?.refresh(animated: true) }
        model.confirm = { [weak self] prompt in self?.presentRemovalPrompt(prompt) }
        setAccessibilityIdentifier("collection-download-\(owner)")
        setAccessibilityHelp(String(localized: "等待歌单完整加载后下载全部歌曲"))
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
        ])
        refresh(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }

    override func layout() {
        super.layout()
        icon.frame = bounds
        layer?.backgroundColor = resolvedCGColor(.primary(0.06))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = resolvedCGColor(.primary(0.06))
    }

    private func refresh(animated: Bool) {
        icon.apply(model.icon, animated: animated)
        isEnabled = !model.isDisabled
        toolTip = model.title
        setAccessibilityLabel(model.title)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        NSMenu(trackEntries: model.menuEntries())
    }
}
#endif
