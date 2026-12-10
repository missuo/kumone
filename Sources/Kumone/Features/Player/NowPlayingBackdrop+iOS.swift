#if os(iOS)
import CoreImage
import SwiftUI // TRANSITIONAL: `ArtworkColors` still holds SwiftUI colours.
import UIKit

/// The page's artwork-tinted backdrop (`NowPlayingView.backdrop`): a
/// primary → secondary diagonal, a soft white glow from the top-leading
/// corner and a darkening toward the bottom. Colour changes crossfade over
/// 0.8 s.
final class NowPlayingBackdropView: UIView {
    private let base = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let shade = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        base.startPoint = CGPoint(x: 0, y: 0)
        base.endPoint = CGPoint(x: 1, y: 1)
        glow.type = .radial
        glow.colors = [UIColor.white.withAlphaComponent(0.12).cgColor, UIColor.white.withAlphaComponent(0).cgColor]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        shade.colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0.35).cgColor]
        for layer in [base, glow, shade] { self.layer.addSublayer(layer) }
        setColors(.fallback, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.frame = bounds
        glow.frame = CGRect(x: -700, y: -700, width: 1400, height: 1400)
        shade.frame = bounds
        CATransaction.commit()
    }

    func setColors(_ colors: ArtworkColors, animated: Bool) {
        let new = [colors.primaryColor.cgColor, colors.secondaryColor.cgColor]
        if animated, window != nil, !UIAccessibility.isReduceMotionEnabled {
            let animation = CABasicAnimation(keyPath: "colors")
            animation.fromValue = base.presentation()?.colors ?? base.colors
            animation.toValue = new
            animation.duration = 0.8
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            base.add(animation, forKey: "colors")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.colors = new
        CATransaction.commit()
    }
}

/// The landscape karaoke page's moving backdrop (`AnimatedKaraokeBackdrop`):
/// the blurred cover drifts and breathes while two artwork-tinted glows slide
/// across it. Core Animation runs the loops on the render server; pausing
/// freezes the layers in place, Reduce Motion holds the rest pose.
final class NowPlayingKaraokeBackdropView: UIView {
    private static let cycle: CFTimeInterval = 18
    private let base = CAGradientLayer()
    private let imageSway = CALayer()
    private let imageBreathe = CALayer()
    private let glowOneX = CALayer()
    private let glowOne = CAGradientLayer()
    private let glowTwoX = CALayer()
    private let glowTwo = CAGradientLayer()
    private let shade = CAGradientLayer()
    private var colors: ArtworkColors = .fallback
    private var artworkKey: ObjectIdentifier?
    private var blurTask: Task<Void, Never>?
    private var laidOutSize: CGSize = .zero

    var isPaused = false { didSet { if isPaused != oldValue { applyPause() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        isAccessibilityElement = false
        base.startPoint = .zero
        base.endPoint = CGPoint(x: 1, y: 1)
        imageBreathe.contentsGravity = .resizeAspectFill
        imageBreathe.opacity = 0.62
        imageSway.addSublayer(imageBreathe)
        for glow in [glowOne, glowTwo] {
            glow.type = .radial
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1, y: 1)
            glow.compositingFilter = "plusL"
        }
        glowOneX.addSublayer(glowOne)
        glowTwoX.addSublayer(glowTwo)
        glowOneX.compositingFilter = "plusL"
        glowTwoX.compositingFilter = "plusL"
        shade.colors = [UIColor.black.withAlphaComponent(0.16).cgColor, UIColor.black.withAlphaComponent(0.5).cgColor]
        for sublayer in [base, imageSway, glowOneX, glowTwoX, shade] { layer.addSublayer(sublayer) }
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { blurTask?.cancel() }

    func setColors(_ colors: ArtworkColors) {
        guard colors != self.colors else { return }
        self.colors = colors
        applyColors()
    }

    private func applyColors() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.8)
        base.colors = [colors.primaryColor.cgColor, colors.secondaryColor.cgColor]
        glowOne.colors = [colors.primaryColor.withAlphaComponent(0.55).cgColor, colors.primaryColor.withAlphaComponent(0).cgColor]
        glowTwo.colors = [colors.secondaryColor.withAlphaComponent(0.5).cgColor, colors.secondaryColor.withAlphaComponent(0).cgColor]
        CATransaction.commit()
    }

    /// The cover, blurred once off the main thread at a small size (a 70pt
    /// blur over a 1.5× screen-sized image looks the same from 160 pixels).
    func setArtwork(_ image: UIImage?) {
        let key = image.map(ObjectIdentifier.init)
        guard key != artworkKey else { return }
        artworkKey = key
        blurTask?.cancel()
        guard let image, let cgImage = image.cgImage else {
            imageBreathe.contents = nil
            return
        }
        blurTask = Task.detached(priority: .utility) { [weak self] in
            let blurred = Self.blur(cgImage)
            await MainActor.run {
                guard let self, !Task.isCancelled, self.artworkKey == key else { return }
                let fade = CATransition()
                fade.duration = 0.4
                self.imageBreathe.add(fade, forKey: "contents")
                self.imageBreathe.contents = blurred
            }
        }
    }

    private nonisolated static func blur(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let scale = 160 / max(input.extent.width, 1)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = small.clampedToExtent().applyingGaussianBlur(sigma: 7).cropped(to: small.extent)
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(blurred, from: small.extent)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        let width = bounds.width, height = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.frame = bounds
        shade.frame = bounds
        imageSway.bounds = CGRect(x: 0, y: 0, width: width * 1.5, height: height * 1.5)
        imageSway.position = CGPoint(x: width / 2, y: height / 2)
        imageBreathe.frame = imageSway.bounds
        glowOneX.bounds = CGRect(x: 0, y: 0, width: width * 1.2, height: width * 1.2)
        glowOneX.position = CGPoint(x: width / 2 - width * 0.28, y: height / 2 - height * 0.22)
        glowOne.frame = glowOneX.bounds
        // endRadius 0.75w over a 1.2w square.
        glowOne.endPoint = CGPoint(x: 0.5 + 0.75 / 1.2, y: 0.5 + 0.75 / 1.2)
        glowTwoX.bounds = CGRect(x: 0, y: 0, width: width, height: width)
        glowTwoX.position = CGPoint(x: width / 2 + width * 0.3, y: height / 2 + height * 0.25)
        glowTwo.frame = glowTwoX.bounds
        glowTwo.endPoint = CGPoint(x: 0.5 + 0.7, y: 0.5 + 0.7)
        CATransaction.commit()
        installAnimations()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { installAnimations() }
    }

    private func installAnimations() {
        for layer in [imageSway, imageBreathe, glowOneX, glowOne, glowTwoX, glowTwo] { layer.removeAllAnimations() }
        guard window != nil, !UIAccessibility.isReduceMotionEnabled, bounds.width > 0 else { return }
        let width = bounds.width, height = bounds.height
        let swayPeriod = Self.cycle
        let breathePeriod = Self.cycle * 0.78
        func loop(_ keyPath: String, period: CFTimeInterval, cosine: Bool = false, _ value: @escaping (Double) -> Double) -> CAKeyframeAnimation {
            let steps = 48
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = (0...steps).map { step in
                let phase = Double(step) / Double(steps) * 2 * .pi
                return value(cosine ? cos(phase) : sin(phase))
            }
            animation.duration = period
            animation.repeatCount = .infinity
            animation.calculationMode = .linear
            animation.isRemovedOnCompletion = false
            return animation
        }
        imageSway.add(loop("transform.rotation.z", period: swayPeriod) { $0 * 2.5 * .pi / 180 }, forKey: "rotate")
        imageSway.add(loop("transform.translation.x", period: swayPeriod) { $0 * width * 0.06 }, forKey: "x")
        imageBreathe.add(loop("transform.scale", period: breathePeriod, cosine: true) { 1.02 + 0.08 * $0 }, forKey: "scale")
        imageBreathe.add(loop("transform.translation.y", period: breathePeriod, cosine: true) { $0 * height * 0.05 }, forKey: "y")
        glowOneX.add(loop("transform.translation.x", period: swayPeriod) { 60 * $0 }, forKey: "x")
        glowOne.add(loop("transform.translation.y", period: breathePeriod, cosine: true) { 40 * $0 }, forKey: "y")
        glowTwoX.add(loop("transform.translation.x", period: breathePeriod, cosine: true) { -50 * $0 }, forKey: "x")
        glowTwo.add(loop("transform.translation.y", period: swayPeriod) { -30 * $0 }, forKey: "y")
        // Share one clock so the loops stay in phase with each other.
        applyPause()
    }

    private func applyPause() {
        let paused = isPaused
        if paused, layer.speed != 0 {
            let time = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = time
        } else if !paused, layer.speed == 0 {
            let pausedTime = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
        }
    }
}

extension ArtworkColors {
    var primaryColor: UIColor { UIColor(primary) }
    var secondaryColor: UIColor { UIColor(secondary) }
}
#endif
