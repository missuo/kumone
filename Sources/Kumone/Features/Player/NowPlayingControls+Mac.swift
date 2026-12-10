#if os(macOS)
// The now-playing page's white-on-dark controls (AppKit):
//
// - `NowPlayingCircleButton`: the page's `circleButton` — an SF Symbol in a
//   40pt white-0.1 circle, accent tint when active, press feedback.
// - `NowPlayingPlayButton`: the 58pt white play / pause disc.
// - `NowPlayingRouteButton`: the output-device circle; opens the native
//   `OutputDevicePanelController` popover.
// - `NowPlayingScrubberView`: `NowPlayingScrubber` — a 4pt white track with a
//   hover / drag thumb over the elapsed and total times; ticks move layers.
// - `TrackLinksView`: `NowPlayingTrackDestinationLinks` — the artists and
//   album as plain links on one centred line.
// - `ColumnSwitchView`: `RegularColumnSwitch` (歌词 | 评论).
import AppKit

extension NSTextField {
    /// The one-line width and height the text needs. `intrinsicContentSize`
    /// reports no width for the truncating labels `NSTextField.label` makes.
    var textSize: NSSize {
        let unbounded = NSRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude,
                               height: CGFloat.greatestFiniteMagnitude)
        let size = cell?.cellSize(forBounds: unbounded) ?? attributedStringValue.size()
        return NSSize(width: ceil(size.width) + 1, height: ceil(size.height))
    }
}

/// A white SF Symbol over a translucent white circle.
class NowPlayingCircleButton: PressableControl {
    var symbolName: String { didSet { if symbolName != oldValue { updateImage() } } }
    var symbolSize: CGFloat { didSet { updateImage() } }
    var tint: NSColor = NSColor.white.withAlphaComponent(0.8) { didSet { updateTint() } }
    var activeTint: NSColor = NativeTheme.accent { didSet { updateTint() } }
    var isActive = false { didSet { if isActive != oldValue { updateTint() } } }
    var fill: NSColor = NSColor.white.withAlphaComponent(0.1) { didSet { needsLayout = true } }
    /// Extra white over the fill while hovered (0 for none).
    var hoverHighlight: CGFloat = 0

    let diameter: CGFloat
    private let circle = CALayer()
    private let highlight = CALayer()
    private let imageView = NSImageView()
    private let weight: NSFont.Weight

    init(symbol: String, size: CGFloat, diameter: CGFloat = 40, weight: NSFont.Weight = .medium) {
        symbolName = symbol
        symbolSize = size
        self.diameter = diameter
        self.weight = weight
        super.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
        layer?.addSublayer(circle)
        circle.addSublayer(highlight)
        highlight.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        highlight.opacity = 0
        imageView.imageScaling = .scaleNone
        addSubview(imageView)
        updateImage()
        updateTint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: diameter, height: diameter) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let rect = CGRect(x: (bounds.width - diameter) / 2, y: (bounds.height - diameter) / 2,
                          width: diameter, height: diameter)
        circle.frame = rect
        circle.cornerRadius = diameter / 2
        circle.backgroundColor = fill.cgColor
        highlight.frame = circle.bounds
        highlight.cornerRadius = diameter / 2
        CATransaction.commit()
        imageView.frame = bounds
    }

    override func hoverDidChange() {
        guard hoverHighlight > 0 else { return }
        setHighlighted(isHovering)
    }

    func setHighlighted(_ on: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(MacMotion.reduceMotion ? 0 : MacMotion.quick.duration)
        highlight.opacity = on ? 1 : 0
        CATransaction.commit()
    }

    private func updateImage() {
        imageView.image = NSImage.symbol(symbolName, pointSize: symbolSize, weight: weight)
    }

    private func updateTint() {
        imageView.contentTintColor = isActive ? activeTint : tint
    }

    /// Swaps the symbol with a short crossfade (`contentTransition(.opacity)`).
    func crossfadeSymbol(to name: String) {
        guard name != symbolName else { return }
        if !MacMotion.reduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            imageView.layer?.add(fade, forKey: "symbol")
        }
        symbolName = name
    }
}

/// The 58pt white disc: pause / play in near-black, a soft shadow.
final class NowPlayingPlayButton: NowPlayingCircleButton {
    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            crossfadeSymbol(to: isPlaying ? "pause.fill" : "play.fill")
            setAccessibilityLabel(isPlaying ? String(localized: "暂停") : String(localized: "播放"))
        }
    }

    init() {
        super.init(symbol: "play.fill", size: 21, diameter: 58, weight: .bold)
        fill = .white
        tint = NSColor.black.withAlphaComponent(0.85)
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.3
        layer?.shadowRadius = 12
        // Non-flipped shadow space: −4 is 4pt down.
        layer?.shadowOffset = CGSize(width: 0, height: -4)
        setAccessibilityLabel(String(localized: "播放"))
    }

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(ellipseIn: CGRect(x: (bounds.width - diameter) / 2,
                                                     y: (bounds.height - diameter) / 2,
                                                     width: diameter, height: diameter), transform: nil)
    }
}

/// The output-device circle: accent while audio is routed away from the
/// default device; opens the native device popover.
@MainActor
final class NowPlayingRouteButton: NowPlayingCircleButton {
    private var popover: NSPopover?
    private var bag = CancellableBag()

    init(diameter: CGFloat = 40, glyphSize: CGFloat = 15) {
        super.init(symbol: "airplayaudio", size: glyphSize, diameter: diameter)
        hoverHighlight = 1
        setAccessibilityLabel(String(localized: "输出设备"))
        onPress = { [weak self] in self?.toggle() }
        coalescedChanges(of: AudioOutputController.shared) { [weak self] in self?.applyRoute() }
            .store(in: &bag)
        applyRoute()
    }

    private func applyRoute() {
        let controller = AudioOutputController.shared
        isActive = controller.isRoutedAway
        toolTip = String(localized: "输出设备：\(controller.currentDisplayName)")
        setAccessibilityValue(controller.currentDisplayName)
    }

    private func toggle() {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        // Below the button (the SwiftUI popover's arrow on its top edge).
        let popover = OutputDevicePanelController.present(relativeTo: self, preferredEdge: .maxY)
        popover.appearance = NSAppearance(named: .darkAqua)
        self.popover = popover
        setHighlighted(true)
        NotificationCenter.default.addObserver(self, selector: #selector(popoverClosed),
                                               name: NSPopover.didCloseNotification, object: popover)
    }

    @objc private func popoverClosed(_ note: Notification) {
        setHighlighted(isHovering)
        NotificationCenter.default.removeObserver(self, name: NSPopover.didCloseNotification, object: note.object)
    }
}

// MARK: - Scrubber

/// The white scrubber: a 14pt-tall hit strip with a 4pt track, then the two
/// times 5pt below. Hovering grows a thumb; dragging seeks on release.
@MainActor
final class NowPlayingScrubberView: FlippedView {
    static let height: CGFloat = 14 + 5 + 13

    var progress: TimeInterval = 0 { didSet { if !isDragging { update() } } }
    var duration: TimeInterval = 0 {
        didSet {
            durationLabel.stringValue = Formatters.duration(duration)
            update()
        }
    }

    private let rail = CALayer()
    private let fill = CALayer()
    private let thumb = CALayer()
    private let elapsedLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                                                 color: NSColor.white.withAlphaComponent(0.55))
    private let durationLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                                                  color: NSColor.white.withAlphaComponent(0.55))
    private var isHovering = false
    private var isDragging = false
    private var dragProgress: TimeInterval = 0
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        for sublayer in [rail, fill, thumb] { layer?.addSublayer(sublayer) }
        rail.backgroundColor = NSColor.white.withAlphaComponent(0.25).cgColor
        fill.backgroundColor = NSColor.white.cgColor
        thumb.backgroundColor = NSColor.white.cgColor
        thumb.shadowColor = NSColor.black.cgColor
        thumb.shadowOpacity = 0.3
        thumb.shadowRadius = 2
        thumb.shadowOffset = CGSize(width: 0, height: 1)
        thumb.opacity = 0
        for label in [elapsedLabel, durationLabel] {
            label.translatesAutoresizingMaskIntoConstraints = true
            addSubview(label)
        }
        durationLabel.alignment = .right
        elapsedLabel.stringValue = Formatters.duration(0)
        durationLabel.stringValue = Formatters.duration(0)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(String(localized: "播放进度"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        elapsedLabel.frame = NSRect(x: 0, y: 19, width: bounds.width / 2, height: 13)
        durationLabel.frame = NSRect(x: bounds.width / 2, y: 19, width: bounds.width / 2, height: 13)
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: NSRect(x: 0, y: 0, width: bounds.width, height: 14),
                                  options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
        update()
    }

    private var fraction: CGFloat {
        guard duration > 0 else { return 0 }
        let value = isDragging ? dragProgress : progress
        return CGFloat(min(max(value / duration, 0), 1))
    }

    private var thumbDiameter: CGFloat { isDragging ? 13 : (isHovering ? 11 : 9) }

    private func update(animated: Bool = false) {
        let width = bounds.width
        let midY: CGFloat = 7
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || MacMotion.reduceMotion)
        CATransaction.setAnimationDuration(MacMotion.quick.duration)
        CATransaction.setAnimationTimingFunction(MacMotion.quick.timing)
        rail.frame = CGRect(x: 0, y: midY - 2, width: width, height: 4)
        rail.cornerRadius = 2
        fill.frame = CGRect(x: 0, y: midY - 2, width: max(4, width * fraction), height: 4)
        fill.cornerRadius = 2
        let diameter = thumbDiameter
        thumb.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        thumb.cornerRadius = diameter / 2
        thumb.position = CGPoint(x: width * fraction, y: midY)
        thumb.opacity = isHovering || isDragging ? 1 : 0
        CATransaction.commit()
        let text = Formatters.duration(isDragging ? dragProgress : progress)
        if elapsedLabel.stringValue != text { elapsedLabel.stringValue = text }
        setAccessibilityValue(text)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        update(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        update(animated: true)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return local.y >= 0 && local.y <= 14 && local.x >= 0 && local.x <= bounds.width ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let player = PlayerService.shared
        guard player.duration > 0 else { return }
        isDragging = true
        player.isScrubbing = true
        drag(to: event)
        update(animated: true)
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            drag(to: next)
            update()
            if next.type == .leftMouseUp { break }
        }
        player.seek(to: dragProgress)
        isDragging = false
        player.isScrubbing = false
        progress = dragProgress
        update(animated: true)
    }

    private func drag(to event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        dragProgress = Double(min(max(x / max(bounds.width, 1), 0), 1)) * PlayerService.shared.duration
    }
}

// MARK: - Track links

/// Artists (each a link) and the album, one line, centred; the album
/// truncates first, then the artists.
@MainActor
final class TrackLinksView: FlippedView {
    var onOpenDestination: ((Destination) -> Void)?
    private var pieces: [NSView] = []
    private let font: NSFont
    private let color: NSColor

    init(font: NSFont, color: NSColor) {
        self.font = font
        self.color = color
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var lineHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) + 6 }

    func update(track: Track?) {
        pieces.forEach { $0.removeFromSuperview() }
        pieces = []
        guard let track else { return }
        if track.isProgram {
            // A podcast episode (#133): the host, then its podcast, which opens.
            if !track.artistNames.isEmpty, track.artistNames != track.album.name {
                pieces.append(text(track.artistNames))
            }
            if !track.album.name.isEmpty {
                if !pieces.isEmpty { pieces.append(text(" — ")) }
                if let radioID = track.podcastRadioID {
                    pieces.append(link(track.album.name, label: String(localized: "打开播客：\(track.album.name)")) {
                        [weak self] in self?.onOpenDestination?(.radio(radioID))
                    })
                } else {
                    pieces.append(text(track.album.name))
                }
            }
            pieces.forEach(addSubview)
            needsLayout = true
            return
        }
        let artists = track.artists.filter { $0.id > 0 && !$0.name.isEmpty }
        if artists.isEmpty {
            if !track.artistNames.isEmpty { pieces.append(text(track.artistNames)) }
        } else {
            for (index, artist) in artists.enumerated() {
                if index > 0 { pieces.append(text(" / ")) }
                pieces.append(link(artist.name, label: String(localized: "打开歌手：\(artist.name)")) { [weak self] in
                    self?.onOpenDestination?(.artist(artist.id))
                })
            }
        }
        if track.album.id > 0, !track.album.name.isEmpty {
            if !track.artistNames.isEmpty { pieces.append(text(" — ")) }
            let albumID = track.album.id
            pieces.append(link(track.album.name, label: String(localized: "打开专辑：\(track.album.name)")) { [weak self] in
                self?.onOpenDestination?(.album(albumID))
            })
        }
        pieces.forEach(addSubview)
        needsLayout = true
    }

    private func label(_ string: String) -> NSTextField {
        let field = NSTextField.label(string, font: font, color: color)
        field.translatesAutoresizingMaskIntoConstraints = true
        return field
    }

    private func text(_ string: String) -> NSView { label(string) }

    private func link(_ string: String, label accessibility: String, action: @escaping () -> Void) -> NSView {
        let control = LinkControl(label: label(string))
        control.onPress = action
        control.setAccessibilityLabel(accessibility)
        return control
    }

    private func naturalWidth(_ view: NSView) -> CGFloat {
        let field = (view as? LinkControl)?.label ?? (view as? NSTextField)
        return field?.textSize.width ?? 0
    }

    override func layout() {
        super.layout()
        var widths = pieces.map(naturalWidth)
        var overflow = widths.reduce(0, +) - bounds.width
        // Shrink links from the last (the album) backwards.
        for index in pieces.indices.reversed() where overflow > 0 && pieces[index] is LinkControl {
            let cut = min(overflow, max(0, widths[index] - 24))
            widths[index] -= cut
            overflow -= cut
        }
        let total = widths.reduce(0, +)
        var x = max(0, ((bounds.width - total) / 2).rounded())
        let height = lineHeight
        for (piece, width) in zip(pieces, widths) {
            piece.frame = NSRect(x: x, y: (bounds.height - height) / 2, width: width, height: height)
            x += width
        }
    }
}

/// A plain link (`buttonStyle(.plain)`): dims while pressed, nothing else.
private final class LinkControl: PressableControl {
    let label: NSTextField

    init(label: NSTextField) {
        self.label = label
        super.init(frame: .zero)
        pressScale = 1
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let height = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
    }
}

// MARK: - Column switch

/// 歌词 | 评论: two capsule options in a translucent capsule.
@MainActor
final class ColumnSwitchView: FlippedView {
    enum Page { case lyrics, comments }

    var selection: Page = .lyrics { didSet { if selection != oldValue { update(animated: true) } } }
    var onSelect: ((Page) -> Void)?

    private let options: [(Page, PressableControl, NSTextField)]
    private let pill = CALayer()

    override init(frame frameRect: NSRect) {
        options = [(Page.lyrics, String(localized: "歌词")), (Page.comments, String(localized: "评论"))].map { page, title in
            let label = NSTextField.label(title, font: .systemFont(ofSize: 13, weight: .semibold), color: .white)
            label.translatesAutoresizingMaskIntoConstraints = true
            let control = PressableControl()
            control.pressScale = 1
            control.addSubview(label)
            control.setAccessibilityLabel(title)
            return (page, control, label)
        }
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        pill.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        layer?.addSublayer(pill)
        for (page, control, _) in options {
            control.onPress = { [weak self] in
                self?.selection = page
                self?.onSelect?(page)
            }
            addSubview(control)
        }
        update(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func optionSize(_ label: NSTextField) -> NSSize {
        let size = label.textSize
        return NSSize(width: size.width - 4 + 28, height: size.height + 12)
    }

    override var intrinsicContentSize: NSSize {
        let sizes = options.map { optionSize($0.2) }
        return NSSize(width: sizes.reduce(0) { $0 + $1.width } + 2 + 6,
                      height: (sizes.map(\.height).max() ?? 28) + 6)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        var x: CGFloat = 3
        for (_, control, label) in options {
            let size = optionSize(label)
            control.frame = NSRect(x: x, y: 3, width: size.width, height: bounds.height - 6)
            let labelSize = label.textSize
            label.frame = NSRect(x: 14 - 2, y: ((control.bounds.height - labelSize.height) / 2).rounded(),
                                 width: labelSize.width, height: labelSize.height)
            x += size.width + 2
        }
        update(animated: false)
    }

    private func update(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || MacMotion.reduceMotion)
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        for (page, control, label) in options {
            let selected = page == selection
            label.textColor = NSColor.white.withAlphaComponent(selected ? 0.95 : 0.55)
            control.setAccessibilitySelected(selected)
            if selected {
                let frame = control.frame
                pill.frame = frame
                pill.cornerRadius = frame.height / 2
            }
        }
        CATransaction.commit()
    }
}
#endif
