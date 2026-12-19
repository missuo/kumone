#if os(iOS)
import AVKit
import Combine
import UIKit

// Building blocks of the native iOS now-playing page (white on the artwork
// backdrop), ported from `NowPlayingView.swift`'s SwiftUI pieces.

/// Views the card's pull-to-dismiss never starts on (sliders the finger
/// drags vertically, like the volume bar).
protocol NowPlayingDragExclusive: UIView {}

extension UIView {
    /// Whether this view is part of the now-playing page.
    var isInNowPlaying: Bool {
        var responder: UIResponder? = self
        while let next = responder?.next {
            if next is NowPlayingViewController { return true }
            responder = next
        }
        return false
    }

    /// The top of the presentation chain this view lives in — where sheets
    /// raised from it go.
    var presentationAnchor: UIViewController? {
        owningViewController?.topmostPresented
    }
}


// MARK: - Circle button

/// An SF Symbol in a tinted circle (`circleButton`, the collapse chevron,
/// the secondary controls), with the app's press feedback.
final class NowPlayingCircleButton: UIControl {
    private let circle = UIView()
    private let symbolView = UIImageView()
    private let diameter: CGFloat
    private let pointSize: CGFloat
    private let weight: UIImage.SymbolWeight
    /// The glyph's normal colour.
    var tint: UIColor { didSet { applyTint() } }
    /// Accent-tinted while on (shuffle, repeat, the open lyrics…).
    var isActive = false { didSet { applyTint() } }
    var activeTint: UIColor = NativeTheme.accent { didSet { applyTint() } }
    var circleColor: UIColor? { didSet { circle.backgroundColor = circleColor } }

    init(symbol: String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .medium, diameter: CGFloat = 40,
         hitSize: CGFloat? = nil, tint: UIColor = UIColor.white.withAlphaComponent(0.8),
         circle color: UIColor? = UIColor.white.withAlphaComponent(0.1)) {
        self.diameter = diameter
        self.pointSize = pointSize
        self.weight = weight
        self.tint = tint
        circleColor = color
        super.init(frame: .zero)
        circle.backgroundColor = color
        circle.isUserInteractionEnabled = false
        circle.layer.cornerRadius = diameter / 2
        symbolView.contentMode = .center
        symbolView.isUserInteractionEnabled = false
        addSubview(circle)
        addSubview(symbolView)
        setSymbol(symbol)
        applyTint()
        isAccessibilityElement = true
        accessibilityTraits = .button
        translatesAutoresizingMaskIntoConstraints = false
        let side = max(hitSize ?? diameter, diameter)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setSymbol(_ name: String) {
        symbolView.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
    }

    private func applyTint() {
        symbolView.tintColor = isActive ? activeTint : tint
        accessibilityTraits = isActive ? [.button, .selected] : .button
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        circle.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        circle.center = CGPoint(x: bounds.midX, y: bounds.midY)
        symbolView.frame = bounds
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            // The parts, not the control: rows may scale the control itself.
            NowPlayingPress.animate(circle, pressed: isHighlighted)
            NowPlayingPress.animate(symbolView, pressed: isHighlighted)
        }
    }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.35 }
    }
}

/// `PressableButtonStyle`: 0.9 scale and 70% opacity while pressed.
enum NowPlayingPress {
    static func animate(_ view: UIView, pressed: Bool, scale: CGFloat = 0.9) {
        UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            view.transform = pressed ? CGAffineTransform(scaleX: scale, y: scale) : .identity
            view.alpha = pressed ? 0.7 : 1
        }
    }
}

/// A plain glyph (no circle) filling its slot: the transport rows.
final class NowPlayingGlyphButton: UIControl {
    private let symbolView = UIImageView()
    private let pointSize: CGFloat
    private let weight: UIImage.SymbolWeight

    init(symbol: String, pointSize: CGFloat, weight: UIImage.SymbolWeight, tint: UIColor = .white) {
        self.pointSize = pointSize
        self.weight = weight
        super.init(frame: .zero)
        symbolView.contentMode = .center
        symbolView.isUserInteractionEnabled = false
        symbolView.tintColor = tint
        addSubview(symbolView)
        setSymbol(symbol)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var contentAlignment: UIControl.ContentHorizontalAlignment = .center { didSet { setNeedsLayout() } }
    var tint: UIColor {
        get { symbolView.tintColor }
        set { symbolView.tintColor = newValue }
    }

    func setSymbol(_ name: String, animated: Bool = false) {
        let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
        if animated, window != nil, !UIAccessibility.isReduceMotionEnabled {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            symbolView.layer.add(fade, forKey: "symbol")
        }
        symbolView.image = image
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = symbolView.image?.size ?? .zero
        let x: CGFloat
        switch contentAlignment {
        case .leading, .left: x = 0
        case .trailing, .right: x = bounds.width - size.width
        default: x = (bounds.width - size.width) / 2
        }
        symbolView.frame = CGRect(x: x, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.symbolView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
                self.symbolView.alpha = self.isHighlighted ? 0.7 : 1
            }
        }
    }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.35 }
    }
}

// MARK: - Play / pause

/// The white disc with the black glyph (`playPauseButton`).
final class NowPlayingPlayButton: UIControl {
    private let disc = UIView()
    private let glyph = UIImageView()
    private let diameter: CGFloat
    private let glyphSize: CGFloat
    var isPlaying = false { didSet { if isPlaying != oldValue { apply(animated: true) } } }

    init(diameter: CGFloat = 58, glyphSize: CGFloat = 21) {
        self.diameter = diameter
        self.glyphSize = glyphSize
        super.init(frame: .zero)
        disc.backgroundColor = .white
        disc.layer.cornerRadius = diameter / 2
        disc.layer.shadowColor = UIColor.black.cgColor
        disc.layer.shadowOpacity = 0.3
        disc.layer.shadowRadius = 6
        disc.layer.shadowOffset = CGSize(width: 0, height: 4)
        disc.isUserInteractionEnabled = false
        glyph.tintColor = UIColor.black.withAlphaComponent(0.85)
        glyph.contentMode = .center
        glyph.isUserInteractionEnabled = false
        addSubview(disc)
        disc.addSubview(glyph)
        isAccessibilityElement = true
        accessibilityTraits = .button
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: max(diameter, 44)),
            heightAnchor.constraint(equalToConstant: max(diameter, 44)),
        ])
        apply(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        disc.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        disc.center = CGPoint(x: bounds.midX, y: bounds.midY)
        disc.layer.shadowPath = UIBezierPath(ovalIn: disc.bounds).cgPath
        glyph.frame = disc.bounds
    }

    private func apply(animated: Bool) {
        if animated, window != nil, !UIAccessibility.isReduceMotionEnabled {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            glyph.layer.add(fade, forKey: "symbol")
        }
        glyph.image = UIImage(systemName: isPlaying ? "pause.fill" : "play.fill",
                              withConfiguration: UIImage.SymbolConfiguration(pointSize: glyphSize, weight: .bold))
        accessibilityLabel = isPlaying ? String(localized: "暂停") : String(localized: "播放")
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            NowPlayingPress.animate(disc, pressed: isHighlighted)
        }
    }
}

// MARK: - Scrubber

/// `NowPlayingScrubber`: the white 4pt track, a thumb while dragging, and
/// elapsed / total time below. Progress ticks only move layers.
final class NowPlayingScrubberView: UIView, NowPlayingDragExclusive {
    private let player = PlayerService.shared
    private var bag = CancellableBag()

    private let trackArea = UIView()
    private let rail = CALayer()
    private let fill = CALayer()
    private let thumb = CALayer()
    private let elapsedLabel = UILabel()
    private let durationLabel = UILabel()
    private var progress: TimeInterval = 0
    private var duration: TimeInterval = 0
    private var isDragging = false
    private var dragProgress: TimeInterval = 0
    private var pressGesture: UILongPressGestureRecognizer!
    private var panGesture: UIPanGestureRecognizer!
    /// Height: 14 track + 5 + label.
    static let height: CGFloat = 14 + 5 + 13

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(trackArea)
        trackArea.layer.addSublayer(rail)
        trackArea.layer.addSublayer(fill)
        trackArea.layer.addSublayer(thumb)
        rail.backgroundColor = UIColor.white.withAlphaComponent(0.25).cgColor
        fill.backgroundColor = UIColor.white.cgColor
        thumb.backgroundColor = UIColor.white.cgColor
        thumb.shadowColor = UIColor.black.cgColor
        thumb.shadowOpacity = 0.3
        thumb.shadowRadius = 1
        thumb.shadowOffset = CGSize(width: 0, height: 1)
        thumb.opacity = 0
        for label in [elapsedLabel, durationLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            label.textColor = UIColor.white.withAlphaComponent(0.55)
            label.text = Formatters.duration(0)
            addSubview(label)
        }
        durationLabel.textAlignment = .right

        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = String(localized: "播放进度")

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
        press.minimumPressDuration = 0
        press.delegate = self
        pan.delegate = self
        pressGesture = press
        panGesture = pan
        trackArea.addGestureRecognizer(press)
        trackArea.addGestureRecognizer(pan)

        player.clock.$progress
            .sinkOnMain { [weak self] value in
                guard let self else { return }
                self.progress = value
                if !self.isDragging { self.update() }
            }
            .store(in: &bag)
        player.$duration
            .sinkDistinctOnMain { [weak self] value in
                guard let self else { return }
                self.duration = value
                self.durationLabel.text = Formatters.duration(value)
                self.update()
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

    override func layoutSubviews() {
        super.layoutSubviews()
        trackArea.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 14)
        let labelHeight: CGFloat = 13
        elapsedLabel.frame = CGRect(x: 0, y: 19, width: bounds.width / 2, height: labelHeight)
        durationLabel.frame = CGRect(x: bounds.width / 2, y: 19, width: bounds.width / 2, height: labelHeight)
        update()
    }

    private var fraction: CGFloat {
        guard duration > 0 else { return 0 }
        let value = isDragging ? dragProgress : progress
        return CGFloat(min(max(value / duration, 0), 1))
    }

    private func update(animatedThumb: Bool = false) {
        let width = trackArea.bounds.width
        let midY = trackArea.bounds.height / 2
        CATransaction.begin()
        CATransaction.setDisableActions(!animatedThumb)
        CATransaction.setAnimationDuration(0.15)
        rail.frame = CGRect(x: 0, y: midY - 2, width: width, height: 4)
        rail.cornerRadius = 2
        fill.frame = CGRect(x: 0, y: midY - 2, width: max(4, width * fraction), height: 4)
        fill.cornerRadius = 2
        let diameter: CGFloat = isDragging ? 13 : 9
        thumb.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        thumb.cornerRadius = diameter / 2
        thumb.position = CGPoint(x: width * fraction, y: midY)
        thumb.opacity = isDragging ? 1 : 0
        CATransaction.commit()
        let text = Formatters.duration(isDragging ? dragProgress : progress)
        if elapsedLabel.text != text { elapsedLabel.text = text }
        accessibilityValue = "\(text) / \(Formatters.duration(duration))"
    }

    private func drag(to x: CGFloat) {
        let width = max(trackArea.bounds.width, 1)
        dragProgress = Double(min(max(x / width, 0), 1)) * duration
    }

    private func begin(at x: CGFloat) {
        guard duration > 0, !isDragging else { return }
        isDragging = true
        player.isScrubbing = true
        drag(to: x)
        update(animatedThumb: true)
    }

    private func end() {
        guard isDragging else { return }
        player.seek(to: dragProgress)
        isDragging = false
        player.isScrubbing = false
        progress = dragProgress
        update(animatedThumb: true)
    }

    @objc private func handlePress(_ press: UILongPressGestureRecognizer) {
        let x = press.location(in: trackArea).x
        switch press.state {
        case .began: begin(at: x)
        case .changed: if isDragging { drag(to: x); update() }
        case .ended: end()
        case .cancelled, .failed:
            if panGesture.state != .began && panGesture.state != .changed { end() }
        default: break
        }
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        let x = pan.location(in: trackArea).x
        switch pan.state {
        case .began: begin(at: x)
        case .changed: if isDragging { drag(to: x); update() }
        case .ended: end()
        case .cancelled, .failed:
            if pressGesture.state != .began && pressGesture.state != .changed { end() }
        default: break
        }
    }

    override func accessibilityIncrement() { step(by: 10) }
    override func accessibilityDecrement() { step(by: -10) }

    private func step(by seconds: TimeInterval) {
        guard duration > 0 else { return }
        player.seek(to: min(max(progress + seconds, 0), duration))
    }

    /// A taller touch target than the 14pt track.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -4, dy: -10).contains(point)
    }
}

extension NowPlayingScrubberView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer.view === other.view
    }
}

// MARK: - AirPlay

/// `RoutePickerButton` on iOS: the system `AVRoutePickerView` in a circle.
/// Playback is audio-only, so picking a route sends the audio — it does not
/// mirror the screen.
final class NowPlayingRoutePickerButton: UIView {
    private let picker = AVRoutePickerView()
    private let circle = UIView()
    private let diameter: CGFloat

    init(diameter: CGFloat = 40, glyphSize: CGFloat = 15, tint: UIColor = UIColor.white.withAlphaComponent(0.8),
         background: UIColor? = UIColor.white.withAlphaComponent(0.1)) {
        self.diameter = diameter
        super.init(frame: .zero)
        circle.backgroundColor = background
        circle.layer.cornerRadius = diameter / 2
        circle.isUserInteractionEnabled = false
        addSubview(circle)
        picker.backgroundColor = .clear
        picker.tintColor = tint
        picker.activeTintColor = NativeTheme.accent
        picker.prioritizesVideoDevices = false
        addSubview(picker)
        // AVRoutePickerView draws its glyph at a fixed size; scale it to the
        // requested point size (it was ~22pt at 44).
        let scale = min(max(glyphSize / 17, 0.6), 1.3)
        picker.transform = CGAffineTransform(scaleX: scale, y: scale)
        accessibilityIdentifier = "airPlayButton"
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: max(diameter, 44)),
            heightAnchor.constraint(equalToConstant: max(diameter, 44)),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        circle.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        circle.center = CGPoint(x: bounds.midX, y: bounds.midY)
        let transform = picker.transform
        picker.transform = .identity
        picker.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        picker.center = CGPoint(x: bounds.midX, y: bounds.midY)
        picker.transform = transform
    }

    /// Opens the system route sheet (the 更多 menu's AirPlay item).
    func presentRoutes() {
        picker.subviews.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside)
    }
}

// MARK: - Sound effects

/// `SoundEffectsButton`: a menu of the presets (checkmark on the active one)
/// and 均衡器…, which opens the sheet.
final class NowPlayingSoundEffectsButton: UIButton {
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()
    private let glyphSize: CGFloat
    var onOpenEqualizer: (() -> Void)?

    init(diameter: CGFloat = 44, glyphSize: CGFloat = 17, showsBackground: Bool = true) {
        self.glyphSize = glyphSize
        super.init(frame: .zero)
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        if showsBackground {
            config.background.backgroundColor = UIColor.white.withAlphaComponent(0.08)
            config.background.cornerRadius = diameter / 2
        }
        configuration = config
        showsMenuAsPrimaryAction = true
        accessibilityLabel = String(localized: "音效")
        accessibilityIdentifier = "soundEffectsButton"
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter),
            heightAnchor.constraint(equalToConstant: diameter),
        ])
        menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.menuElements() ?? [])
        }])
        if #available(iOS 16.0, *) { preferredMenuElementOrder = .fixed }
        settings.$soundEffectPreset
            .sinkDistinctOnMain { [weak self] preset in self?.apply(preset) }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply(_ preset: SoundEffectPreset) {
        configuration?.image = UIImage(systemName: "waveform", withConfiguration: UIImage.SymbolConfiguration(pointSize: glyphSize, weight: .medium))
        configuration?.baseForegroundColor = preset == .original ? UIColor.white.withAlphaComponent(0.76) : NativeTheme.accent
        accessibilityValue = preset.displayName
    }

    private func menuElements() -> [UIMenuElement] {
        let current = settings.soundEffectPreset
        let presets = SoundEffectPreset.allCases.filter { $0 != .custom }.map { preset in
            UIAction(title: preset.displayName, image: UIImage(systemName: preset.systemImage),
                     state: preset == current ? .on : .off) { [weak self] _ in
                self?.settings.selectSoundEffect(preset)
            }
        }
        let equalizer = UIAction(title: String(localized: "均衡器…"), image: UIImage(systemName: "slider.vertical.3")) { [weak self] _ in
            self?.onOpenEqualizer?()
        }
        return [UIMenu(title: "", options: .displayInline, children: presets),
                UIMenu(title: "", options: .displayInline, children: [equalizer])]
    }
}

// MARK: - VIP badge

final class NowPlayingVIPBadge: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        text = "VIP"
        font = .systemFont(ofSize: 8.5, weight: .bold)
        textColor = NativeTheme.accent
        textAlignment = .center
        layer.borderColor = NativeTheme.accent.withAlphaComponent(0.8).cgColor
        layer.borderWidth = 1
        layer.cornerRadius = 3
        layer.cornerCurve = .continuous
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        isAccessibilityElement = true
        accessibilityLabel = "VIP"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: ceil(size.width) + 8, height: ceil(size.height) + 2)
    }
}

// MARK: - Artist / album links

/// `NowPlayingTrackDestinationLinks`: "A / B — Album" on one line, each name
/// opening its page. One label (truncating as a whole), hit-tested per name.
final class NowPlayingDestinationLinksLabel: UILabel {
    private enum Link { case artist(Int, String), album(Int, String), radio(Int, String) }
    private var links: [(range: NSRange, link: Link)] = []
    var linkFont: UIFont = .systemFont(ofSize: 13) { didSet { rebuild() } }
    /// When set, the links follow Dynamic Type in this style.
    var textStyle: UIFont.TextStyle? { didSet { applyTextStyle() } }
    var linkColor: UIColor = UIColor.white.withAlphaComponent(0.62) { didSet { rebuild() } }
    private var track: Track?

    override init(frame: CGRect) {
        super.init(frame: frame)
        numberOfLines = 1
        lineBreakMode = .byTruncatingTail
        isUserInteractionEnabled = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
        accessibilityIdentifier = "nowPlayingDestinationLinks"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ track: Track?) {
        self.track = track
        rebuild()
    }

    private func applyTextStyle() {
        guard let textStyle else { return }
        linkFont = .preferredFont(forTextStyle: textStyle, compatibleWith: traitCollection)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory {
            applyTextStyle()
        }
    }

    private func rebuild() {
        links = []
        guard let track else {
            attributedText = nil
            accessibilityElements = nil
            return
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: linkFont, .foregroundColor: linkColor]
        let text = NSMutableAttributedString()
        let artists = track.artists.filter { $0.id > 0 && !$0.name.isEmpty }
        if track.isProgram {
            // A podcast episode (#133): the host, then its podcast, which opens.
            if !track.artistNames.isEmpty, track.artistNames != track.album.name {
                text.append(NSAttributedString(string: track.artistNames, attributes: attributes))
            }
            if !track.album.name.isEmpty {
                if text.length > 0 { text.append(NSAttributedString(string: " — ", attributes: attributes)) }
                let start = text.length
                text.append(NSAttributedString(string: track.album.name, attributes: attributes))
                if let radioID = track.podcastRadioID {
                    links.append((NSRange(location: start, length: text.length - start), .radio(radioID, track.album.name)))
                }
            }
        } else if artists.isEmpty {
            text.append(NSAttributedString(string: track.artistNames, attributes: attributes))
        } else {
            for (index, artist) in artists.enumerated() {
                if index > 0 { text.append(NSAttributedString(string: " / ", attributes: attributes)) }
                let start = text.length
                text.append(NSAttributedString(string: artist.name, attributes: attributes))
                links.append((NSRange(location: start, length: text.length - start), .artist(artist.id, artist.name)))
            }
        }
        if !track.isProgram, track.album.id > 0, !track.album.name.isEmpty {
            if !track.artistNames.isEmpty { text.append(NSAttributedString(string: " — ", attributes: attributes)) }
            let start = text.length
            text.append(NSAttributedString(string: track.album.name, attributes: attributes))
            links.append((NSRange(location: start, length: text.length - start), .album(track.album.id, track.album.name)))
        }
        attributedText = text
        isAccessibilityElement = links.isEmpty
        accessibilityLabel = text.string
        accessibilityCustomActions = links.map { entry in
            let name: String
            switch entry.link {
            case .artist(_, let artist): name = String(localized: "打开歌手：\(artist)")
            case .album(_, let album): name = String(localized: "打开专辑：\(album)")
            case .radio(_, let radio): name = String(localized: "打开播客：\(radio)")
            }
            return UIAccessibilityCustomAction(name: name) { [weak self] _ in
                self?.open(entry.link)
                return true
            }
        }
        if !links.isEmpty { isAccessibilityElement = true }
    }

    private func open(_ link: Link) {
        switch link {
        case .artist(let id, _): AppRouter.shared.open(.artist(id))
        case .album(let id, _): AppRouter.shared.open(.album(id))
        case .radio(let id, _): AppRouter.shared.open(.radio(id))
        }
    }

    @objc private func handleTap(_ tap: UITapGestureRecognizer) {
        guard let attributedText, !links.isEmpty else { return }
        let storage = NSTextStorage(attributedString: attributedText)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 1
        container.lineBreakMode = .byTruncatingTail
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        let used = manager.usedRect(for: container)
        var point = tap.location(in: self)
        switch textAlignment {
        case .center: point.x -= (bounds.width - used.width) / 2
        case .right: point.x -= bounds.width - used.width
        default: break
        }
        point.y = used.midY
        // A few points of slop so the short " / " gaps still land on a name.
        let index = manager.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        guard let entry = links.first(where: { NSLocationInRange(index, $0.range) }) else { return }
        open(entry.link)
    }
}

// MARK: - Title + links

/// Track title (+ VIP) over the artist / album links.
final class NowPlayingTrackMetaView: UIView {
    let titleLabel = UILabel()
    let links = NowPlayingDestinationLinksLabel()
    private let vip = NowPlayingVIPBadge()
    private let titleRow = UIStackView()
    private let stack = UIStackView()

    init(titleFont: UIFont, linksFont: UIFont, alignment: UIStackView.Alignment, spacing: CGFloat,
         linksColor: UIColor = UIColor.white.withAlphaComponent(0.62)) {
        super.init(frame: .zero)
        titleLabel.font = titleFont
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        links.linkFont = linksFont
        links.linkColor = linksColor
        // Text-style fonts (headers) keep following Dynamic Type.
        if let style = linksFont.fontDescriptor.object(forKey: .textStyle) as? String,
           style.hasPrefix("UICTFontTextStyle") {
            links.textStyle = UIFont.TextStyle(rawValue: style)
        }
        links.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleRow.axis = .horizontal
        titleRow.spacing = 6
        titleRow.alignment = .center
        titleRow.addArrangedSubview(titleLabel)
        titleRow.addArrangedSubview(vip)
        stack.axis = .vertical
        stack.alignment = alignment
        stack.spacing = spacing
        stack.addArrangedSubview(titleRow)
        stack.addArrangedSubview(links)
        addPinnedSubview(stack)
        if alignment == .center {
            links.textAlignment = .center
            titleLabel.textAlignment = .center
        }
        accessibilityIdentifier = "immersiveTrackMetadata"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ track: Track?) {
        titleLabel.text = track?.name ?? ""
        vip.isHidden = track?.fee != 1
        links.show(track)
        links.isHidden = track == nil
    }
}

// MARK: - Artwork

/// The big cover (`artworkView`): rounded, shadowed, a touch smaller while
/// paused; tapping opens the album when the setting asks for it.
final class NowPlayingArtworkView: UIControl {
    private let shadowView = UIView()
    private let clip = UIView()
    private let placeholder = UIImageView()
    private let imageView = UIImageView()
    var cornerRadius: CGFloat = 18 { didSet { setNeedsLayout() } }
    var shadowRadius: CGFloat = 36 { didSet { applyShadow() } }
    var shadowOpacity: Float = 0.45 { didSet { applyShadow() } }
    /// Shrinks to 0.95 while paused (`AppAnimation.bouncy`).
    var scalesWhenPaused = true
    private var albumID: Int?
    private var radioID: Int?
    /// When set, taps go here instead of opening the album.
    var onTap: (() -> Void)?

    /// Whether tapping this cover performs an action (custom tap, album, or podcast).
    var canOpenDestination: Bool { onTap != nil || albumID != nil || radioID != nil }

    override init(frame: CGRect) {
        super.init(frame: frame)
        shadowView.isUserInteractionEnabled = false
        shadowView.layer.shadowColor = UIColor.black.cgColor
        clip.isUserInteractionEnabled = false
        clip.clipsToBounds = true
        clip.layer.cornerCurve = .continuous
        clip.backgroundColor = UIColor.white.withAlphaComponent(0.06)
        placeholder.image = UIImage(systemName: "music.note", withConfiguration: UIImage.SymbolConfiguration(pointSize: 48, weight: .light))
        placeholder.tintColor = UIColor.white.withAlphaComponent(0.3)
        placeholder.contentMode = .center
        imageView.contentMode = .scaleAspectFill
        addSubview(shadowView)
        addSubview(clip)
        clip.addSubview(placeholder)
        clip.addSubview(imageView)
        applyShadow()
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        accessibilityIdentifier = "immersiveArtwork"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func applyShadow() {
        shadowView.layer.shadowOpacity = shadowOpacity
        shadowView.layer.shadowRadius = shadowRadius / 2
        shadowView.layer.shadowOffset = CGSize(width: 0, height: shadowRadius * 0.5)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        shadowView.frame = bounds
        shadowView.layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
        clip.frame = bounds
        clip.layer.cornerRadius = cornerRadius
        placeholder.frame = clip.bounds
        imageView.frame = clip.bounds
    }

    func setImage(_ image: UIImage?, animated: Bool) {
        guard image !== imageView.image else { return }
        let reveal = image != nil && imageView.image == nil
        imageView.image = image
        placeholder.isHidden = image != nil
        if reveal, animated, window != nil, !UIAccessibility.isReduceMotionEnabled {
            imageView.alpha = 0
            UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseIn, .allowUserInteraction]) { self.imageView.alpha = 1 }
        }
    }

    func setPlaying(_ playing: Bool, animated: Bool) {
        guard scalesWhenPaused else { return }
        let transform: CGAffineTransform = playing ? .identity : CGAffineTransform(scaleX: 0.95, y: 0.95)
        guard animated, window != nil, !UIAccessibility.isReduceMotionEnabled else {
            self.transform = transform
            return
        }
        let animator = UIViewPropertyAnimator(duration: 0, timingParameters: SpringTiming.parameters(response: 0.4, damping: 0.6))
        animator.addAnimations { self.transform = transform }
        animator.startAnimation()
    }

    /// The album (or podcast, for episodes) this cover opens when
    /// `openAlbumOnArtworkClick` is on.
    func setAlbum(of track: Track?, opensAlbum: Bool) {
        if opensAlbum, let radio = track?.podcastRadioID {
            albumID = nil
            radioID = radio
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = track.map { String(localized: "打开播客：\($0.album.name)") }
        } else if opensAlbum, let album = track?.album, album.id > 0, !album.name.isEmpty {
            albumID = album.id
            radioID = nil
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = String(localized: "打开专辑：\(album.name)")
        } else {
            albumID = nil
            radioID = nil
            isAccessibilityElement = onTap != nil
            accessibilityLabel = nil
        }
    }

    @objc func tapped() {
        if let onTap {
            onTap()
        } else if let radioID {
            AppRouter.shared.open(.radio(radioID))
        } else if let albumID {
            AppRouter.shared.open(.album(albumID))
        }
    }
}

// MARK: - Mini lyrics

/// `MiniLyricsView`: the previous, current and next line, filling the gap
/// between the cover and the transport; a tap opens the full lyrics.
final class NowPlayingMiniLyricsView: UIControl {
    private let player = PlayerService.shared
    private var bag = CancellableBag()
    private let labels = (0..<3).map { _ in UILabel() }
    private var shownIndex: Int??
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        stack.isUserInteractionEnabled = false
        for (index, label) in labels.enumerated() {
            label.textAlignment = .center
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.textColor = UIColor.white.withAlphaComponent(index == 1 ? 1 : 0.45)
            stack.addArrangedSubview(label)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
        ])
        // The slot is sized from `preferredHeight`, so the three lines fit.
        applyFonts()
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = String(localized: "显示歌词")

        player.lyricsCursor.$activeIndex
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.refresh(animated: true) } }
            .store(in: &bag)
        player.$lyrics
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.refresh(animated: false) } }
            .store(in: &bag)
        SettingsManager.shared.$lyricsFontScale.dropFirst()
            .sinkOnMain { [weak self] _ in
                DispatchQueue.main.async {
                    self?.applyFonts()
                    self?.onPreferredHeightChange?()
                }
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Called when the lyric size changes, so the host re-measures the slot.
    var onPreferredHeightChange: (() -> Void)?

    /// The height the three lines need at the current lyric size.
    var preferredHeight: CGFloat {
        labels.reduce(0) { $0 + ceil($1.font.lineHeight) } + stack.spacing * CGFloat(labels.count - 1)
    }

    private func applyFonts() {
        let scale = CGFloat(SettingsManager.shared.lyricsFontScale)
        for (index, label) in labels.enumerated() {
            label.font = .systemFont(ofSize: (index == 1 ? 17 : 14) * scale, weight: index == 1 ? .bold : .medium)
        }
    }

    private func refresh(animated: Bool) {
        let lyrics = player.lyrics
        let index = player.lyricsCursor.activeIndex
        guard let lyrics, !lyrics.isEmpty else {
            labels.forEach { $0.text = " " }
            stack.isHidden = true
            isAccessibilityElement = false
            shownIndex = .some(nil)
            return
        }
        stack.isHidden = false
        isAccessibilityElement = true
        let all = lyrics.lines
        let lines: [LyricLine?]
        if let index, all.indices.contains(index) {
            lines = [index > 0 ? all[index - 1] : nil, all[index], index + 1 < all.count ? all[index + 1] : nil]
        } else {
            lines = [nil, nil, all.first]
        }
        let changed = shownIndex != .some(index)
        shownIndex = .some(index)
        if changed, animated, window != nil, !UIAccessibility.isReduceMotionEnabled {
            // As the SwiftUI lines did: each line cross-fades and the three
            // rise a little from below. (A push transition slid the old
            // lines out past the view's edges, over the record and the
            // scrubber.)
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.3
            labels.forEach { $0.layer.add(fade, forKey: "fade") }
            stack.transform = CGAffineTransform(translationX: 0, y: 10)
            UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.stack.transform = .identity
            }
        }
        for (label, line) in zip(labels, lines) {
            let text = line?.text ?? ""
            label.text = text.isEmpty ? " " : text
        }
        accessibilityLabel = lines[1]?.text ?? lines[2]?.text
    }

    override var isHighlighted: Bool {
        didSet { stack.alpha = isHighlighted ? 0.7 : 1 }
    }
}

// MARK: - Volume popover

/// `CompactVolumePopover`: a vertical bar above the volume button.
final class NowPlayingVolumePopover: UIView {
    private let surface = GlassSurfaceView(shape: .rounded(20), material: .blur(.systemUltraThinMaterialDark))
    private let topIcon = UIImageView()
    private let bottomIcon = UIImageView()
    private let bar = VolumeBar()
    private let arrow = CAShapeLayer()
    private var bag = CancellableBag()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(surface)
        topIcon.image = UIImage(systemName: "speaker.wave.3.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        for icon in [topIcon, bottomIcon] {
            icon.tintColor = UIColor.white.withAlphaComponent(0.85)
            icon.contentMode = .center
            surface.contentView.addSubview(icon)
        }
        surface.contentView.addSubview(bar)
        arrow.fillColor = UIColor.white.withAlphaComponent(0.18).cgColor
        layer.addSublayer(arrow)
        PlayerService.shared.$volume
            .sinkOnMain { [weak self] volume in
                self?.bottomIcon.image = UIImage(systemName: volume == 0 ? "speaker.slash.fill" : "speaker.fill",
                                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium))
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 16 + 32 + 16 wide; 14 + 16 + 12 + 132 + 12 + 14 + 14 tall.
    static let size = CGSize(width: 64, height: 14 + 18 + 12 + 132 + 12 + 16 + 14)

    override func layoutSubviews() {
        super.layoutSubviews()
        surface.frame = bounds
        var y: CGFloat = 14
        topIcon.frame = CGRect(x: 0, y: y, width: bounds.width, height: 18)
        y += 18 + 12
        bar.frame = CGRect(x: (bounds.width - 32) / 2, y: y, width: 32, height: 132)
        y += 132 + 12
        bottomIcon.frame = CGRect(x: 0, y: y, width: bounds.width, height: 16)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.midX - 8, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.midX + 8, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.midX, y: bounds.maxY + 8))
        path.close()
        arrow.path = path.cgPath
    }

    private final class VolumeBar: UIView, NowPlayingDragExclusive {
        private let rail = CALayer()
        private let fill = CALayer()
        private var dragging = false
        private var bag = CancellableBag()

        override init(frame: CGRect) {
            super.init(frame: frame)
            rail.backgroundColor = UIColor.white.withAlphaComponent(0.22).cgColor
            fill.backgroundColor = UIColor.white.withAlphaComponent(0.82).cgColor
            layer.addSublayer(rail)
            layer.addSublayer(fill)
            isAccessibilityElement = true
            accessibilityTraits = .adjustable
            accessibilityLabel = String(localized: "音量")
            let pan = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
            pan.minimumPressDuration = 0
            addGestureRecognizer(pan)
            PlayerService.shared.$volume
                .sinkOnMain { [weak self] volume in self?.apply(volume) }
                .store(in: &bag)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            apply(PlayerService.shared.volume)
        }

        private func apply(_ volume: Float) {
            let width: CGFloat = dragging ? 12 : 8
            let x = (bounds.width - width) / 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rail.frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
            rail.cornerRadius = width / 2
            let height = bounds.height * CGFloat(min(max(volume, 0), 1))
            fill.frame = CGRect(x: x, y: bounds.height - height, width: width, height: height)
            fill.cornerRadius = width / 2
            CATransaction.commit()
            accessibilityValue = "\(Int((volume * 100).rounded()))%"
        }

        @objc private func handle(_ press: UILongPressGestureRecognizer) {
            switch press.state {
            case .began:
                dragging = true
            case .ended, .cancelled, .failed:
                dragging = false
            default:
                break
            }
            let y = press.location(in: self).y
            guard bounds.height > 0 else { return }
            PlayerService.shared.volume = Float(min(max(1 - y / bounds.height, 0), 1))
            apply(PlayerService.shared.volume)
        }

        override func accessibilityIncrement() {
            PlayerService.shared.volume = min(PlayerService.shared.volume + 0.05, 1)
        }

        override func accessibilityDecrement() {
            PlayerService.shared.volume = max(PlayerService.shared.volume - 0.05, 0)
        }
    }
}

// MARK: - Haptics

/// Light taps for the page's primary actions, as the card does (#215).
enum NowPlayingFeedback {
    @MainActor static func tap() { Haptics.light(intensity: 0.7) }
}
#endif
