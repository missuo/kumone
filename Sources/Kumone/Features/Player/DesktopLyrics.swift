#if os(macOS)
import AppKit
import Combine

/// LyricsX-style desktop lyrics: a borderless, transparent, screen-sized
/// window that never becomes key. Only the lyric box is hit-testable
/// (transparent regions pass clicks through); position is stored as two
/// 0…1 factors so display changes and multi-monitor setups just work.
@MainActor
final class DesktopLyricsController {
    static let shared = DesktopLyricsController()

    private var window: NSWindow?
    private var surface: DesktopLyricsSurfaceView?
    private var observers: [NSObjectProtocol] = []

    private init() {}

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let window = KeylessPanel(
                contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: true
            )
            // Panels hide whenever the app deactivates by default, but the
            // lyrics are mostly read while Kumone is in the background.
            window.hidesOnDeactivate = false
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            // Dragging the box moves the box, never the window.
            window.isMovable = false
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            window.sharingType = .none // keep lyrics out of screenshots/recordings
            window.isReleasedWhenClosed = false

            let surface = DesktopLyricsSurfaceView()
            window.contentView = surface
            self.window = window
            self.surface = surface

            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.updateFrame() }
            })
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.updateFrame() }
            })
        }
        updateFrame()
        window?.orderFrontRegardless()
        surface?.setActive(true)
    }

    func hide() {
        window?.orderOut(nil)
        surface?.setActive(false)
    }

    func sync(with enabled: Bool) {
        enabled ? show() : hide()
    }

    private func updateFrame() {
        guard let window else { return }
        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        window.setFrame(screen.visibleFrame, display: true)
    }

    #if DEBUG
    /// Shows `text` as if it were the current line, wiped to `progress`
    /// (nil: no wipe), until `debugClear()`. For snapshots without playback.
    func debugShow(text: String, translation: String?, progress: Double?) {
        show()
        surface?.debugOverride = .init(text: text, translation: translation, progress: progress)
    }

    func debugClear() { surface?.debugOverride = nil }

    /// Renders the box (not the screen-sized window) into a PNG.
    func debugSnapshot(to path: String) {
        surface?.debugSnapshot(to: path)
    }
    #endif
}

/// A borderless panel that never steals focus. Being nonactivating, a click
/// or drag on the lyrics reaches the box without activating Kumone, so moving
/// them can't bring a minimized or hidden main window (and whatever page it
/// was showing) back to the front (#187).
private final class KeylessPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Surface

/// Screen-sized transparent surface positioning the lyric box by two 0…1
/// factors (x from left, y from top), draggable with an 8pt center snap.
/// Nothing but the box is drawn, so every other point passes clicks through
/// to whatever is below the window.
private final class DesktopLyricsSurfaceView: FlippedView {
    private static let xKey = "desktopLyrics.xFactor"
    private static let yKey = "desktopLyrics.yFactor"

    private let box = DesktopLyricsBoxView()
    private var bag = CancellableBag()
    private var isActive = false
    private var updateScheduled = false

    private var xFactor: Double {
        get { UserDefaults.standard.object(forKey: Self.xKey) as? Double ?? 0.5 }
        set { UserDefaults.standard.set(newValue, forKey: Self.xKey) }
    }

    private var yFactor: Double {
        get { UserDefaults.standard.object(forKey: Self.yKey) as? Double ?? 0.9 }
        set { UserDefaults.standard.set(newValue, forKey: Self.yKey) }
    }

    /// Drag translation in screen points (y down), while dragging.
    private var dragOffset: CGSize = .zero

    #if DEBUG
    struct DebugLine {
        var text: String
        var translation: String?
        var progress: Double?
    }

    var debugOverride: DebugLine? { didSet { scheduleUpdate() } }
    #endif

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = .clear
        addSubview(box)
        box.onDrag = { [weak self] phase, translation in self?.drag(phase, translation) }
        box.onSizeChange = { [weak self] animated in self?.positionBox(animated: animated) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            observe()
            update(animated: false)
        } else {
            bag.removeAll()
            box.setLine(nil, wipe: nil, animated: false)
        }
    }

    // MARK: Observation

    /// Every input funnels into one update per main-queue turn, after all
    /// the `@Published` values involved have been stored.
    private func observe() {
        let player = PlayerService.shared
        let settings = SettingsManager.shared
        let triggers: [AnyPublisher<Void, Never>] = [
            player.lyricsCursor.$activeIndex.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            player.$lyrics.map { _ in () }.eraseToAnyPublisher(),
            player.$isPlaying.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            // Only whether the playhead has left zero matters here.
            player.clock.$progress.map { $0 > 0 }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            settings.$lyricsAnnotation.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            settings.$showLyricsTranslation.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            settings.$verbatimLyrics.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            settings.$desktopLyricsCentered.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(triggers)
            .sinkOnMain { [weak self] in self?.scheduleUpdate() }
            .store(in: &bag)
    }

    private func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateScheduled = false
            self.update(animated: true)
        }
    }

    private func update(animated: Bool) {
        let player = PlayerService.shared
        let settings = SettingsManager.shared
        #if DEBUG
        if let debugOverride {
            let line = LyricLine(id: -1, time: 0, end: 0, text: debugOverride.text,
                                 translation: debugOverride.translation)
            box.setLine(line, wipe: debugOverride.progress.map { progress in { progress } },
                        animated: animated)
            positionBox(animated: false)
            return
        }
        #endif
        guard isActive else { return }
        var line: LyricLine?
        if player.isPlaying || player.progress > 0,
           let lyrics = player.lyrics, !lyrics.isEmpty,
           let index = player.lyricsCursor.activeIndex, lyrics.lines.indices.contains(index),
           !lyrics.lines[index].text.isEmpty {
            line = lyrics.lines[index]
        }
        // The wipe only when the reader has it on and the line carries word
        // timings; it is not tied to the main window's visibility — desktop
        // lyrics are mostly read while that window is away.
        var wipe: (() -> Double?)?
        if let line, settings.verbatimLyrics, let words = line.words, !words.isEmpty {
            wipe = { KaraokeWipe.progress(for: line, words: words, at: PlayerService.shared.livePlaybackTime) }
        }
        box.setLine(line, wipe: wipe, animated: animated)
        box.isWipeRunning = player.isPlaying
        positionBox(animated: false)
    }

    // MARK: Position

    override func layout() {
        super.layout()
        box.maximumTextWidth = max(bounds.width - 120, 200)
        positionBox(animated: false)
    }

    private var centered: Bool { SettingsManager.shared.desktopLyricsCentered }

    /// The box's centre: the stored factors plus any drag in progress.
    private func boxCenter() -> NSPoint {
        let x = bounds.width * (centered ? 0.5 : xFactor) + (centered ? 0 : dragOffset.width)
        let y = bounds.height * yFactor + dragOffset.height
        return NSPoint(x: x, y: y)
    }

    private func positionBox(animated: Bool) {
        let size = box.boxSize
        let center = boxCenter()
        let frame = NSRect(x: (center.x - size.width / 2).rounded(),
                           y: (center.y - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        guard frame != box.frame else { return }
        if animated, !MacMotion.reduceMotion {
            // The box stays put around its centre; only its size eases.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                box.animator().frame = frame
            }
        } else {
            box.frame = frame
        }
    }

    // MARK: Drag

    private func drag(_ phase: DesktopLyricsBoxView.DragPhase, _ translation: CGSize) {
        switch phase {
        case .changed:
            // When centred, only vertical movement matters.
            dragOffset = centered ? CGSize(width: 0, height: translation.height) : translation
            positionBox(animated: false)
        case .ended:
            let width = bounds.width, height = bounds.height
            guard width > 0, height > 0 else { return }
            if !centered {
                var x = (width * xFactor + translation.width) / width
                if abs(x - 0.5) * width < 8 { x = 0.5 }
                xFactor = min(max(x, 0.02), 0.98)
            }
            var y = (height * yFactor + translation.height) / height
            if abs(y - 0.5) * height < 8 { y = 0.5 }
            yFactor = min(max(y, 0.02), 0.98)
            dragOffset = .zero
            positionBox(animated: false)
        }
    }

    #if DEBUG
    func debugSnapshot(to path: String) {
        let bounds = box.bounds
        guard let rep = box.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        box.cacheDisplay(in: bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    #endif
}

// MARK: - Box

/// The lyric capsule: a translucent black rounded rect holding the line. The
/// box itself stays put; on a new line only the text crossfades (0.3s) and
/// the box eases to the new line's size; it fades in and out (0.25s) as a
/// line comes and goes.
private final class DesktopLyricsBoxView: FlippedView {
    enum DragPhase { case changed, ended }

    var onDrag: ((DragPhase, CGSize) -> Void)?
    /// The box wants a new size (animated when a line replaced another).
    var onSizeChange: ((Bool) -> Void)?
    var maximumTextWidth: CGFloat = 1_000 {
        didSet {
            guard maximumTextWidth != oldValue else { return }
            current?.maximumWidth = maximumTextWidth
            relayout()
        }
    }
    var isWipeRunning = false { didSet { current?.isWipeRunning = isWipeRunning } }

    private(set) var boxSize: NSSize = .zero
    private let background = CALayer()
    private var current: NativeKaraokeLineView?
    private var currentLine: LyricLine?
    private var currentContent: NativeKaraokeLineView.Content?
    private var dragStart: NSPoint?

    private static let padding = NSEdgeInsets(top: 10, left: 26, bottom: 10, right: 26)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(background)
        background.cornerRadius = 14
        background.cornerCurve = .continuous
        background.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
        background.borderColor = NSColor.white.withAlphaComponent(0.1).cgColor
        background.borderWidth = 0.5
        alphaValue = 0
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "桌面歌词"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Only while a line is showing: an empty, faded-out box is not there.
        guard current != nil, alphaValue > 0 else { return nil }
        return super.hitTest(point) == nil ? nil : self
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        background.frame = bounds
        CATransaction.commit()
        for case let line as NativeKaraokeLineView in subviews {
            let size = line.contentSize
            line.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(),
                                y: ((bounds.height - size.height) / 2).rounded(),
                                width: size.width, height: size.height)
        }
    }

    // MARK: Content

    func setLine(_ line: LyricLine?, wipe: (() -> Double?)?, animated: Bool) {
        let settings = SettingsManager.shared
        let content = line.map { line -> NativeKaraokeLineView.Content in
            let segments = settings.lyricsAnnotation == .furigana ? line.furigana ?? [RubySegment(line.text)]
                                                                  : [RubySegment(line.text)]
            return NativeKaraokeLineView.Content(
                segments: segments,
                above: settings.lyricsAnnotation == .romaji ? line.romaji : nil,
                below: settings.showLyricsTranslation ? line.translation : nil)
        }
        let animate = animated && !MacMotion.reduceMotion

        guard let content else {
            guard current != nil else { return }
            let outgoing = current
            current = nil
            currentLine = nil
            currentContent = nil
            fade(to: 0, animated: animate) { [weak self] in
                guard self?.current == nil else { return }
                outgoing?.removeFromSuperview()
            }
            return
        }

        if content == currentContent, line?.id == currentLine?.id, let current {
            current.wipeSource = wipe
            current.progress = wipe?()
            current.isWipeRunning = isWipeRunning && wipe != nil
            return
        }

        let incoming = NativeKaraokeLineView(style: Self.style)
        incoming.maximumWidth = maximumTextWidth
        incoming.setContent(content)
        incoming.wipeSource = wipe
        incoming.progress = wipe?()
        incoming.isWipeRunning = isWipeRunning && wipe != nil
        addSubview(incoming)

        let wasShowing = current != nil
        if let outgoing = current {
            outgoing.isWipeRunning = false
            if animate {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.3
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    outgoing.animator().alphaValue = 0
                }, completionHandler: { outgoing.removeFromSuperview() })
            } else {
                outgoing.removeFromSuperview()
            }
        } else {
            // Leftovers of a fade-out that a new line interrupted.
            for case let stale as NativeKaraokeLineView in subviews where stale !== incoming {
                stale.removeFromSuperview()
            }
        }
        current = incoming
        currentLine = line
        currentContent = content
        relayout()
        layoutSubtreeIfNeeded()
        if wasShowing, animate {
            incoming.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                incoming.animator().alphaValue = 1
            }
        }
        onSizeChange?(wasShowing && animate)
        if !wasShowing { fade(to: 1, animated: animate) }
    }

    private func relayout() {
        let text = current?.contentSize ?? .zero
        let padding = Self.padding
        boxSize = NSSize(width: ceil(text.width + padding.left + padding.right),
                         height: ceil(text.height + padding.top + padding.bottom))
        needsLayout = true
    }

    private func fade(to alpha: CGFloat, animated: Bool, completion: (() -> Void)? = nil) {
        guard animated else {
            alphaValue = alpha
            completion?()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().alphaValue = alpha
        }, completionHandler: completion)
    }

    /// 26pt bold rounded white, the romaji (15) and translation (16) in
    /// semibold rounded white at 0.78; text shadows black 0.5, radius 3 / 2,
    /// one point down. At most two lines when the main text has to wrap.
    private static let style: NativeKaraokeLineView.Style = {
        var style = NativeKaraokeLineView.Style(size: 26, weight: .bold, rounded: true)
        style.color = .white
        style.alignment = .center
        style.shadow = .init(color: NSColor.black.withAlphaComponent(0.5), radius: 3, offset: CGSize(width: 0, height: 1))
        style.maximumLines = 2
        style.secondarySize = 15
        style.secondaryWeight = .semibold
        style.secondaryColor = NSColor.white.withAlphaComponent(0.78)
        style.secondaryShadow = .init(color: NSColor.black.withAlphaComponent(0.5), radius: 2,
                                      offset: CGSize(width: 0, height: 1))
        style.spacing = 5
        return style
    }()

    // MARK: Drag

    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        onDrag?(.changed, translation(from: dragStart))
    }

    override func mouseUp(with event: NSEvent) {
        guard let dragStart else { return }
        self.dragStart = nil
        onDrag?(.ended, translation(from: dragStart))
    }

    /// Screen coordinates: measuring the drag in the box's own (moving)
    /// space feedback-loops and flings it off screen. y grows downward.
    private func translation(from start: NSPoint) -> CGSize {
        let now = NSEvent.mouseLocation
        return CGSize(width: now.x - start.x, height: start.y - now.y)
    }
}

#else
import Foundation

@MainActor
final class DesktopLyricsController {
    static let shared = DesktopLyricsController()
    private init() {}
    var isVisible: Bool { false }
    func show() {}
    func hide() {}
    func sync(with enabled: Bool) {}
}
#endif
