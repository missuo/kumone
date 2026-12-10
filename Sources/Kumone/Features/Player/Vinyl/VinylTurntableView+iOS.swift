#if os(iOS)
// `TurntableView` (iOS) — the UIKit twin of the macOS vinyl stage: the
// record spinning under its tonearm, tap to act, swipe sideways to change
// track. Every part is a `CALayer` holding a bitmap from `VinylDrawing`
// (rendered off the main thread, once per size and cover): spinning is a
// repeating rotation animation, the arm a spring plus an additive wobble, so
// nothing is drawn or laid out while the record plays. UIKit layers are
// y-down like the SwiftUI stage it replaces, so its angles and offsets carry
// over unchanged.
import UIKit

@MainActor
final class TurntableView: UIView {
    var onTap: (() -> Void)?
    var onNextTrack: (() -> Void)?
    var onPreviousTrack: (() -> Void)?

    /// The disc's diameter; the stage is `stageSize(for:)`, centred in the view.
    var discSize: CGFloat = 280 { didSet { if discSize != oldValue { invalidateArtwork(geometry: true) } } }
    var artwork: UIImage? { didSet { if artwork !== oldValue { invalidateArtwork(geometry: false) } } }
    var isPlaying = false { didSet { if isPlaying != oldValue { updateMotion(animated: true) } } }
    /// A new track lifts the arm and stops the record for a moment.
    var trackID: Int? {
        didSet {
            guard trackID != oldValue, oldValue != nil else { return }
            isTransitioningTrack = true
            transitionTask?.cancel()
            transitionTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 320_000_000)
                guard !Task.isCancelled else { return }
                self?.isTransitioningTrack = false
            }
        }
    }

    nonisolated static func stageSize(for disc: CGFloat) -> CGSize {
        let arm = disc * 0.68
        return CGSize(width: disc + 48, height: disc + arm * 0.38)
    }

    private let discGroup = CALayer()
    private let platter = CALayer()
    private let record = CALayer()
    private let arm = CALayer()
    private let pivot = CALayer()
    private var rotation = RecordRotationState()
    private var armEngaged = false
    private var armWobbling = false
    private var isDragging = false { didSet { if isDragging != oldValue { updateMotion(animated: true) } } }
    private var isTransitioningTrack = false { didSet { if isTransitioningTrack != oldValue { updateMotion(animated: true) } } }
    private var transitionTask: Task<Void, Never>?
    private var isRendering = false
    private var renderedKey: String?
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.masksToBounds = false
        for sublayer in [platter, record, arm, pivot, discGroup] {
            sublayer.actions = Self.noActions
            sublayer.contentsGravity = .resize
        }
        discGroup.addSublayer(platter)
        discGroup.addSublayer(record)
        layer.addSublayer(discGroup)
        layer.addSublayer(arm)
        layer.addSublayer(pivot)
        // Parked until the record plays.
        arm.setValue(Self.armRotation(engaged: false), forKeyPath: "transform.rotation.z")
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "vinylTurntable"

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        addGestureRecognizer(pan)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { Self.stageSize(for: discSize) }

    override func accessibilityActivate() -> Bool {
        onTap?()
        return true
    }

    // MARK: Geometry

    /// The stage, y-down, centred in the bounds.
    private struct Geometry {
        let discCenter: CGPoint
        let pivotPoint: CGPoint

        init(disc: CGFloat, bounds: CGRect) {
            let stage = TurntableView.stageSize(for: disc)
            let armHeight = disc * 0.68
            let armGeometry = VinylDrawing.ArmGeometry(height: armHeight)
            let originX = bounds.midX - stage.width / 2
            let top = bounds.midY - stage.height / 2
            let discTop = armHeight * 0.36
            discCenter = CGPoint(x: originX + stage.width / 2, y: top + discTop + (disc + 6) / 2)
            let armFrameX = originX + stage.width / 2 - armGeometry.width / 2 + disc * 0.12
            let armFrameTop = -armHeight * 0.08
            pivotPoint = CGPoint(x: armFrameX + armGeometry.pivot.x, y: top + armFrameTop + armGeometry.pivot.y)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let geometry = Geometry(disc: discSize, bounds: bounds)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let platterSide = discSize + 6
        discGroup.bounds = CGRect(x: 0, y: 0, width: platterSide, height: platterSide)
        discGroup.position = geometry.discCenter
        record.bounds = discGroup.bounds
        record.position = CGPoint(x: platterSide / 2, y: platterSide / 2)
        let armImage = VinylDrawing.ArmGeometry(height: discSize * 0.68)
        let armSize = CGSize(width: armImage.width + armImage.margin * 2,
                             height: armImage.height + armImage.pivot.y + armImage.margin * 2)
        arm.bounds = CGRect(origin: .zero, size: armSize)
        arm.anchorPoint = CGPoint(x: (armImage.margin + armImage.pivot.x) / armSize.width,
                                  y: (armImage.margin + armImage.pivot.y) / armSize.height)
        arm.position = geometry.pivotPoint
        pivot.position = geometry.pivotPoint
        CATransaction.commit()
        renderIfNeeded()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateMotion(animated: false)
        renderIfNeeded()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.displayScale != previousTraitCollection?.displayScale {
            invalidateArtwork(geometry: false)
        }
    }

    // MARK: Artwork

    private func invalidateArtwork(geometry: Bool) {
        if geometry { invalidateIntrinsicContentSize() }
        renderedKey = nil
        setNeedsLayout()
    }

    /// Draws the bitmaps off the main thread; the layers keep what they show
    /// until the new ones land, so a cover change never blinks.
    private func renderIfNeeded() {
        guard window != nil, discSize > 0, !isRendering else { return }
        let scale = window?.screen.scale ?? traitCollection.displayScale
        let disc = discSize
        let key = "\(disc)-\(scale)-\(artwork.map { ObjectIdentifier($0).hashValue } ?? 0)"
        guard key != renderedKey else { return }
        renderedKey = key
        isRendering = true
        let image = artwork
        let glyph = image == nil ? Self.placeholderGlyph(height: disc * 0.64 * 0.35, scale: scale) : nil
        let armGeometry = VinylDrawing.ArmGeometry(height: disc * 0.68)
        DispatchQueue.global(qos: .userInitiated).async {
            // Decoding the cover into a bitmap is the costly part: keep it
            // off the main thread too.
            let cover = image?.cgImageRef
            let recordImage = VinylDrawing.record(diameter: disc, artwork: cover, placeholderGlyph: glyph, scale: scale)
            let platter = VinylDrawing.platter(diameter: disc, scale: scale)
            let armImage = VinylDrawing.arm(armGeometry, scale: scale)
            let pivot = VinylDrawing.pivotBase(armGeometry, scale: scale)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isRendering = false
                self.apply(record: recordImage, platter: platter, arm: armImage, pivot: pivot,
                           armGeometry: armGeometry, scale: scale)
                // Whatever changed meanwhile (a rotation) gets the next pass.
                self.renderIfNeeded()
            }
        }
    }

    private func apply(record recordImage: CGImage?, platter platterImage: (image: CGImage?, margin: CGFloat),
                       arm armImage: CGImage?, pivot pivotImage: (image: CGImage?, margin: CGFloat),
                       armGeometry: VinylDrawing.ArmGeometry, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let platterSide = discSize + 6
        platter.frame = CGRect(x: -platterImage.margin, y: -platterImage.margin,
                               width: platterSide + platterImage.margin * 2,
                               height: platterSide + platterImage.margin * 2)
        for (layer, image) in [(platter, platterImage.image), (record, recordImage), (arm, armImage),
                               (pivot, pivotImage.image)] {
            layer.contents = image
            layer.contentsScale = scale
        }
        let geometry = Geometry(disc: discSize, bounds: bounds)
        let side = armGeometry.pivotSize + pivotImage.margin * 2
        pivot.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        pivot.position = geometry.pivotPoint
        CATransaction.commit()
    }

    private static func placeholderGlyph(height: CGFloat, scale: CGFloat) -> CGImage? {
        let configuration = UIImage.SymbolConfiguration(pointSize: height, weight: .light)
        guard let symbol = UIImage(systemName: "music.note", withConfiguration: configuration)?
            .withTintColor(UIColor.white.withAlphaComponent(0.45), renderingMode: .alwaysOriginal) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: symbol.size, format: format).image { _ in
            symbol.draw(at: .zero)
        }.cgImage
    }

    // MARK: Motion

    private func updateMotion(animated: Bool) {
        let inWindow = window != nil
        setSpinning(isPlaying && !isDragging && !isTransitioningTrack && inWindow)
        let engaged = isPlaying && !isDragging && !isTransitioningTrack
        setArmEngaged(engaged, animated: animated && !reduceMotion && inWindow)
        setArmWobbling(engaged && inWindow && !reduceMotion)
    }

    /// Continuous clockwise spin; stopping freezes the record where it is on
    /// screen and the next start resumes from there (no jump).
    private func setSpinning(_ spinning: Bool) {
        if spinning {
            guard !rotation.isAnimating else { return }
            rotation.start(at: Date())
            let from = rotation.currentAngle(at: Date()) * .pi / 180
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            record.setValue(from, forKeyPath: "transform.rotation.z")
            CATransaction.commit()
            let animation = CABasicAnimation(keyPath: "transform.rotation.z")
            animation.fromValue = from
            animation.toValue = from + 2 * .pi
            animation.duration = 360 / rotation.degreesPerSecond
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            animation.isRemovedOnCompletion = false
            record.add(animation, forKey: "spin")
        } else {
            guard rotation.isAnimating else { return }
            rotation.stop(at: Date())
            if let onScreen = record.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                record.setValue(onScreen, forKeyPath: "transform.rotation.z")
                CATransaction.commit()
                rotation.reset(to: onScreen * 180 / .pi)
            }
            record.removeAnimation(forKey: "spin")
        }
    }

    /// The arm rests −32° off the record until it plays.
    private static func armRotation(engaged: Bool) -> Double {
        (engaged ? 0 : -32) * .pi / 180
    }

    private func setArmEngaged(_ engaged: Bool, animated: Bool) {
        guard engaged != armEngaged else { return }
        armEngaged = engaged
        let target = Self.armRotation(engaged: engaged)
        let from = arm.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double
            ?? arm.value(forKeyPath: "transform.rotation.z") as? Double ?? 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arm.setValue(target, forKeyPath: "transform.rotation.z")
        CATransaction.commit()
        guard animated else {
            arm.removeAnimation(forKey: "engage")
            return
        }
        // SwiftUI spring(response 0.48, dampingFraction 0.74).
        let spring = CASpringAnimation(keyPath: "transform.rotation.z")
        spring.mass = 1
        spring.stiffness = 171.5
        spring.damping = 19.4
        spring.fromValue = from
        spring.toValue = target
        spring.duration = spring.settlingDuration
        arm.add(spring, forKey: "engage")
    }

    private func setArmWobbling(_ wobbling: Bool) {
        guard wobbling != armWobbling else { return }
        armWobbling = wobbling
        guard wobbling else {
            arm.removeAnimation(forKey: "wobble")
            return
        }
        let period = VinylDrawing.wobblePeriod
        let step = 0.1
        let samples = Int(period / step) + 1
        let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        animation.values = (0..<samples).map { VinylDrawing.wobbleDegrees(at: Double($0) * step) * .pi / 180 }
        animation.duration = period
        animation.repeatCount = .infinity
        animation.isAdditive = true
        animation.calculationMode = .linear
        animation.isRemovedOnCompletion = false
        arm.add(animation, forKey: "wobble")
    }

    // MARK: Interaction

    /// Only the record (a circle) takes touches.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let center = Geometry(disc: discSize, bounds: bounds).discCenter
        let radius = (discSize + 6) / 2
        return hypot(point.x - center.x, point.y - center.y) <= radius
    }

    @objc private func tapped() { onTap?() }

    /// Sideways drags only: a vertical one belongs to the page (pull down to close).
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: self)
        return abs(velocity.x) > abs(velocity.y) * 0.6
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: self).x
        switch pan.state {
        case .began:
            isDragging = true
            discGroup.removeAnimation(forKey: "offset")
            setOffset(translation)
        case .changed:
            setOffset(translation)
        case .ended:
            // Where a flick would carry the record, as SwiftUI's predicted end.
            finishSwipe(translation: translation, predicted: translation + pan.velocity(in: self).x * 0.25)
        default:
            finishSwipe(translation: 0, predicted: 0)
        }
    }

    private func finishSwipe(translation: CGFloat, predicted: CGFloat) {
        let threshold: CGFloat = 45
        let travel = discSize * 1.25
        let direction: CGFloat
        if translation < -threshold || predicted < -100 {
            direction = -1
        } else if translation > threshold || predicted > 100 {
            direction = 1
        } else {
            animateOffset(to: 0, stiffness: 385.5, damping: 29.84) { [weak self] in self?.isDragging = false }
            return
        }
        // Off one side (0.2s ease-out), change track, back in from the other.
        animateOffset(to: direction * travel, duration: 0.2)
        if direction < 0 { onNextTrack?() } else { onPreviousTrack?() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            guard let self else { return }
            self.setOffset(-direction * travel)
            self.isDragging = false
            self.animateOffset(to: 0, stiffness: 273.4, damping: 26.45)
        }
    }

    private func setOffset(_ x: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        discGroup.setValue(x, forKeyPath: "transform.translation.x")
        CATransaction.commit()
    }

    private func animateOffset(to x: CGFloat, duration: TimeInterval? = nil, stiffness: CGFloat = 0, damping: CGFloat = 0,
                               completion: (() -> Void)? = nil) {
        let from = discGroup.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat
            ?? discGroup.value(forKeyPath: "transform.translation.x") as? CGFloat ?? 0
        setOffset(x)
        guard !reduceMotion else {
            completion?()
            return
        }
        let animation: CABasicAnimation
        if let duration {
            animation = CABasicAnimation(keyPath: "transform.translation.x")
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        } else {
            let spring = CASpringAnimation(keyPath: "transform.translation.x")
            spring.stiffness = stiffness
            spring.damping = damping
            spring.duration = spring.settlingDuration
            animation = spring
        }
        animation.fromValue = from
        animation.toValue = x
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        discGroup.add(animation, forKey: "offset")
        CATransaction.commit()
    }

    private static let noActions: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(),
        "transform": NSNull(), "anchorPoint": NSNull(), "contentsScale": NSNull(), "hidden": NSNull(),
    ]
}
#endif
