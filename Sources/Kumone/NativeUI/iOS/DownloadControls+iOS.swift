#if os(iOS)
// Native download buttons (iOS):
//
// - `DownloadIconView`: `DownloadButtonIcon` — arrow, progress ring with a
//   stop square (spinning while the size is unknown), or the saved symbol;
//   a finished transfer holds the full ring 0.18s, then the saved icon grows in.
// - `TrackDownloadControl`: `TrackDownloadButton` in a row; on iOS it shows
//   only when the song has download state (no hover). Set `track`.
// - `CollectionDownloadControl`: `DownloadCollectionButton` (34pt, 38pt
//   compact circle) with its long-press menu.
import UIKit

final class DownloadIconView: UIView {
    var tint: UIColor = NativeTheme.accent { didSet { applyColors() } }
    private let size: CGFloat
    private let ring = CAShapeLayer()
    private let progressArc = CAShapeLayer()
    private let spinner = CAShapeLayer()
    private let stopView = UIImageView()
    private let arrowView = UIImageView()
    private let doneView = UIImageView()
    private(set) var state: DownloadIconState = .idle
    private var completionWork: DispatchWorkItem?

    init(size: CGFloat, symbolSize: CGFloat, completedSymbol: String) {
        self.size = size
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        isUserInteractionEnabled = false
        for shape in [ring, progressArc, spinner] {
            shape.fillColor = nil
            shape.lineWidth = 1.8
            shape.lineCap = .round
            layer.addSublayer(shape)
        }
        progressArc.strokeEnd = 0
        spinner.strokeEnd = 0.28
        stopView.image = UIImage(systemName: "stop.fill",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.4, weight: .semibold))
        let symbol = UIImage.SymbolConfiguration(pointSize: symbolSize, weight: .medium)
        arrowView.image = UIImage(systemName: "arrow.down", withConfiguration: symbol)
        doneView.image = UIImage(systemName: completedSymbol, withConfiguration: symbol)
        for view in [stopView, arrowView, doneView] {
            view.contentMode = .center
            addSubview(view)
        }
        apply(.idle, animated: false)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { CGSize(width: size, height: size) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let path = UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: size / 2 - 0.9,
                                startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [ring, progressArc, spinner] {
            shape.frame = bounds
            shape.path = path
        }
        CATransaction.commit()
        for view in [stopView, arrowView, doneView] { view.frame = bounds }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyColors()
    }

    private func applyColors() {
        let resolved = tint.resolvedColor(with: traitCollection)
        ring.strokeColor = resolved.withAlphaComponent(resolved.cgColor.alpha * 0.2).cgColor
        progressArc.strokeColor = resolved.cgColor
        spinner.strokeColor = resolved.cgColor
        for view in [stopView, arrowView, doneView] { view.tintColor = tint }
    }

    func apply(_ next: DownloadIconState, animated: Bool) {
        let previous = state
        state = next
        let animate = animated && window != nil && !UIAccessibility.isReduceMotionEnabled
        switch next {
        case .complete:
            if previous == .complete, !doneView.isHidden { return }
            if !animate || previous == .idle {
                completionWork?.cancel()
                setVisible(ring: false, spinner: false, stop: false, arrow: false, done: true)
                stopSpinning()
            } else {
                showRing(progress: 1, animated: true)
                completionWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.state == .complete else { return }
                    self.setVisible(ring: false, spinner: false, stop: false, arrow: false, done: true)
                    self.stopSpinning()
                    self.pop(self.doneView, duration: 0.3)
                }
                completionWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
            }
        case .active(let progress):
            completionWork?.cancel()
            showRing(progress: progress, animated: animate && previous != .idle)
            if animate, previous == .idle || previous == .complete { pop(stopView, duration: 0.2) }
        case .idle:
            completionWork?.cancel()
            setVisible(ring: false, spinner: false, stop: false, arrow: true, done: false)
            stopSpinning()
            if animate, previous != .idle { pop(arrowView, duration: 0.2) }
        }
    }

    private func showRing(progress: Double?, animated: Bool) {
        setVisible(ring: true, spinner: progress == nil, stop: true, arrow: false, done: false)
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.18)
        progressArc.strokeEnd = CGFloat(min(1, max(0.025, progress ?? 0)))
        CATransaction.commit()
        progress == nil ? startSpinning() : stopSpinning()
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
        guard spinner.animation(forKey: "spin") == nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * CGFloat.pi
        spin.duration = 1
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        spinner.add(spin, forKey: "spin")
    }

    private func stopSpinning() { spinner.removeAnimation(forKey: "spin") }

    private func pop(_ view: UIView, duration: TimeInterval) {
        view.alpha = 0
        view.transform = CGAffineTransform(scaleX: 0.35, y: 0.35)
        UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
                       options: [.allowUserInteraction]) {
            view.alpha = 1
            view.transform = .identity
        }
    }
}

/// The row's download button: visible only with download state on iOS.
final class TrackDownloadControl: UIControl {
    var track: Track? {
        didSet {
            guard track?.id != oldValue?.id else { return }
            rebind()
        }
    }
    var isHoverVisible = false { didSet { updateVisibility() } }
    /// Called with the removal prompt; the row's controller presents it.
    var presentPrompt: ((DownloadRemovalPrompt) -> Void)?

    private let icon = DownloadIconView(size: 16, symbolSize: 12, completedSymbol: "arrow.down.circle.fill")
    private var model: TrackDownloadModel?

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        addSubview(icon)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        isContextMenuInteractionEnabled = true
        alpha = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        icon.frame = bounds
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // A 44pt touch target around the 24pt glyph.
        alpha > 0.5 && bounds.insetBy(dx: -10, dy: -10).contains(point)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.icon.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
                self.icon.alpha = self.isHighlighted ? 0.7 : 1
            }
        }
    }

    @objc private func tapped() { model?.activate() }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let entries = model?.menuEntries(), !entries.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(trackEntries: entries) }
    }

    private func rebind() {
        model = track.map(TrackDownloadModel.init)
        model?.onChange = { [weak self] in self?.refresh(animated: true) }
        model?.onProgress = { [weak self] _ in self?.refresh(animated: true) }
        model?.confirm = { [weak self] prompt in
            if let presentPrompt = self?.presentPrompt { presentPrompt(prompt) }
            else { self?.owningViewController?.presentRemovalPrompt(prompt) }
        }
        refresh(animated: false)
    }

    private func refresh(animated: Bool) {
        guard let model else { return }
        icon.tint = model.isQuietlyComplete ? .secondaryLabel : NativeTheme.accent
        icon.apply(model.icon, animated: animated)
        isEnabled = !model.isBusy
        accessibilityLabel = model.title
        accessibilityHint = model.track.name
        accessibilityIdentifier = "track-download-\(model.track.id)"
        updateVisibility()
    }

    private func updateVisibility() {
        let visible = model?.showsControl(hovering: isHoverVisible) ?? false
        alpha = visible ? (isEnabled ? 1 : 0.35) : 0
        isAccessibilityElement = visible
    }
}


/// 下载全部 for a playlist or album page.
final class CollectionDownloadControl: UIControl {
    let model: CollectionDownloadModel
    private let icon: DownloadIconView
    private let side: CGFloat
    private let fill = UIView()

    init(owner: String, name: String, compact: Bool = false) {
        model = CollectionDownloadModel(owner: owner, name: name)
        side = compact ? 38 : 34
        icon = DownloadIconView(size: compact ? 21 : 19, symbolSize: compact ? 16 : 14, completedSymbol: "checkmark")
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        fill.isUserInteractionEnabled = false
        fill.backgroundColor = .dynamic(light: UIColor(white: 0, alpha: 0.85 * 0.06),
                                        dark: UIColor(white: 1, alpha: 0.85 * 0.06))
        fill.layer.cornerRadius = side / 2
        addSubview(fill)
        addSubview(icon)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
        ])
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        isContextMenuInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "collection-download-\(owner)"
        accessibilityHint = String(localized: "等待歌单完整加载后下载全部歌曲")
        model.onChange = { [weak self] in self?.refresh(animated: true) }
        model.confirm = { [weak self] prompt in self?.owningViewController?.presentRemovalPrompt(prompt) }
        refresh(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { CGSize(width: side, height: side) }

    override func layoutSubviews() {
        super.layoutSubviews()
        fill.frame = bounds
        icon.frame = bounds
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
                self.alpha = self.isHighlighted ? 0.7 : (self.isEnabled ? 1 : 0.35)
            }
        }
    }

    @objc private func tapped() { model.activate() }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        let entries = model.menuEntries()
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(trackEntries: entries) }
    }

    private func refresh(animated: Bool) {
        icon.apply(model.icon, animated: animated)
        isEnabled = !model.isDisabled
        alpha = isEnabled ? 1 : 0.35
        accessibilityLabel = model.title
    }
}

#endif
