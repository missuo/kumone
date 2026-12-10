#if os(macOS)
// `LyricsListView` — the scrolling synced-lyrics list shared by the
// now-playing page (big white lines, karaoke wipe) and the main window's
// lyrics panel (small system-coloured lines): the native `lyricsScroll` /
// `LyricsPanel.content`.
//
// - Lines are `NativeKaraokeLineView`s (furigana, romaji above, translation
//   below), only for the rows in and near the viewport; heights are measured
//   once per style and cached, so long songs scroll and resize cheaply.
// - The active line grows (re-rendered once per line change, then sprung
//   from its old size), the rows around it spring to their new places, and
//   the list springs the line to the middle — unless the reader scrolled by
//   hand in the last 3 s (`LyricsScrollTracking`'s hold).
// - The karaoke wipe runs on the active line's own display link; a click on
//   a line seeks there. Unsynced lyrics (`ParsedLyrics.isSynced == false`)
//   have no active line and do not seek.
// - `SettingsManager.lyricsFontScale` scales every size live (#187).
import AppKit
import Combine

@MainActor
final class LyricsListView: NSView {
    struct Metrics {
        var activeSize: CGFloat
        var inactiveSize: CGFloat
        var activeWeight: NSFont.Weight
        var inactiveWeight: NSFont.Weight
        var aboveActiveSize: CGFloat
        var aboveInactiveSize: CGFloat
        var belowActiveSize: CGFloat
        var belowInactiveSize: CGFloat
        var secondaryWeight: NSFont.Weight = .regular
        var activeColor: NSColor
        var inactiveColor: NSColor
        var secondaryActiveColor: NSColor
        var secondaryInactiveColor: NSColor
        /// Every line of unsynced lyrics, which have no active one.
        var unsyncedColor: NSColor
        /// Whole-row opacity of the lines that are not active.
        var inactiveRowOpacity: CGFloat = 1
        /// The active line's extra scale, about its leading edge.
        var activeScale: CGFloat = 1
        var lineSpacing: CGFloat
        var innerSpacing: CGFloat
        var topInset: CGFloat
        var bottomInset: CGFloat
        var horizontalPadding: CGFloat
        /// The follow-the-song scroll's spring.
        var scrollResponse: Double
        var scrollDamping: Double = 0.85
        /// Fade the list out at its top and bottom edges.
        var fadesEdges = false
        /// Karaoke wipe on the active line (when verbatim lyrics are on).
        var karaoke = false
        /// A new track starts the list from its top (the panel) rather than
        /// straight at the line the song is on.
        var resetsToTopOnTrackChange = false

        /// The now-playing page's right column (`bigLyricLine`).
        static let nowPlaying = Metrics(
            activeSize: 26, inactiveSize: 20, activeWeight: .bold, inactiveWeight: .semibold,
            aboveActiveSize: 15, aboveInactiveSize: 13, belowActiveSize: 16, belowInactiveSize: 14,
            secondaryWeight: .medium,
            activeColor: .white, inactiveColor: NSColor.white.withAlphaComponent(0.45),
            secondaryActiveColor: NSColor.white.withAlphaComponent(0.7),
            secondaryInactiveColor: NSColor.white.withAlphaComponent(0.35),
            unsyncedColor: NSColor.white.withAlphaComponent(0.8),
            activeScale: 1.02, lineSpacing: 26, innerSpacing: 5, topInset: 200, bottomInset: 240,
            horizontalPadding: 24, scrollResponse: 0.8, fadesEdges: true, karaoke: true)

        /// The main window's lyrics panel (`LyricsPanel.lyricLine`).
        static let panel = Metrics(
            activeSize: 16, inactiveSize: 14, activeWeight: .bold, inactiveWeight: .medium,
            aboveActiveSize: 12, aboveInactiveSize: 11, belowActiveSize: 13, belowInactiveSize: 12,
            activeColor: .labelColor, inactiveColor: .secondaryLabelColor,
            secondaryActiveColor: .secondaryLabelColor, secondaryInactiveColor: .tertiaryLabelColor,
            unsyncedColor: .labelColor, inactiveRowOpacity: 0.75,
            lineSpacing: 18, innerSpacing: 3, topInset: 120, bottomInset: 160, horizontalPadding: 20,
            scrollResponse: 0.7, resetsToTopOnTrackChange: true)
    }

    private enum LineState: Hashable { case active, inactive, unsynced }

    let metrics: Metrics

    private let scrollView = LyricsScrollView()
    private let document = LyricsDocumentView()
    private let fade = CAGradientLayer()

    private var lines: [LyricLine] = []
    private var isSynced = true
    private var trackID: Int?
    private var activeIndex: Int?
    /// Heights for each line in its current state, and their tops.
    private var heights: [CGFloat] = []
    private var tops: [CGFloat] = []
    private var contentHeight: CGFloat = 0
    private var measuredWidth: CGFloat = -1
    /// Height per line per state at `measuredWidth`; cleared when a style
    /// input changes.
    private var heightCache: [LineState: [Int: CGFloat]] = [:]
    /// Unwrapped size per line per state: width-independent, so a resize
    /// only re-measures the lines that wrap.
    private var naturalCache: [LineState: [Int: CGSize]] = [:]
    private var styleCache: [LineState: NativeKaraokeLineView.Style] = [:]
    private var rows: [Int: LyricsRowView] = [:]
    private var spareRows: [LyricsRowView] = []
    private var isUserScrolling = false
    private var resumeTask: Task<Void, Never>?
    private var scrollAnimation: ScrollSpring?
    private var scrollTicks = 0
    private var displayLink: CADisplayLink?
    private var isPlaying = false
    private var isWindowVisible = true
    private var bag = CancellableBag()

    private var player: PlayerService { .shared }
    private var settings: SettingsManager { .shared }

    /// How long a manual scroll holds off following the song.
    private static let holdDuration: Duration = .seconds(3)

    init(metrics: Metrics) {
        self.metrics = metrics
        super.init(frame: .zero)
        wantsLayer = true
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets()
        scrollView.verticalScrollElasticity = .allowed
        scrollView.horizontalScrollElasticity = .none
        scrollView.contentView.drawsBackground = false
        scrollView.documentView = document
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.wantsLayer = true
        addSubview(scrollView)
        if metrics.fadesEdges {
            fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            // Non-flipped layer: location 0 is the bottom edge.
            fade.locations = [0, 0.15, 0.88, 1]
            scrollView.layer?.mask = fade
        }
        scrollView.onUserScroll = { [weak self] event in self?.userScrolled(event) }
        document.onClick = { [weak self] point in self?.clicked(at: point) }
        document.setAccessibilityRole(.list)
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Observation

    private func observe() {
        let settings = settings
        // Anything that changes how lines are drawn or measured.
        Publishers.MergeMany([
            settings.$lyricsAnnotation.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            settings.$showLyricsTranslation.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            settings.$verbatimLyrics.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            settings.$lyricsFontScale.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
        ])
        .dropFirst(4)
        .sinkOnMain { [weak self] in
            DispatchQueue.main.async { self?.stylesChanged() }
        }
        .store(in: &bag)
        LyricsFeed.shared.$lyrics
            .sinkOnMain { [weak self] lyrics in
                // `@Published` fires before the value is stored: let the
                // track id settle first.
                DispatchQueue.main.async { self?.reload(lyrics) }
            }
            .store(in: &bag)
        LyricsFeed.shared.$activeIndex
            .sinkDistinctOnMain { [weak self] index in self?.setActive(index, animated: true) }
            .store(in: &bag)
        player.$isPlaying
            .sinkDistinctOnMain { [weak self] playing in
                self?.isPlaying = playing
                self?.updateWipeRunning()
            }
            .store(in: &bag)
        MainWindowVisibility.shared.$isVisible
            .sinkDistinctOnMain { [weak self] visible in
                self?.isWindowVisible = visible
                self?.updateWipeRunning()
            }
            .store(in: &bag)
        // A paused wipe still follows a seek (read once the new position is
        // stored: `@Published` announces it first).
        player.clock.$progress
            .sinkOnMain { [weak self] _ in
                DispatchQueue.main.async { self?.refreshPausedWipe() }
            }
            .store(in: &bag)
    }

    // MARK: Content

    private func reload(_ lyrics: ParsedLyrics?) {
        let newTrack = player.currentTrack?.id
        let newLines = lyrics?.lines ?? []
        let sameList = newTrack == trackID && newLines == lines && (lyrics?.isSynced ?? true) == isSynced
        guard !sameList else { return }
        let trackChanged = newTrack != trackID
        trackID = newTrack
        lines = newLines
        isSynced = lyrics?.isSynced ?? true
        for row in rows.values { recycle(row) }
        rows.removeAll()
        heightCache.removeAll()
        naturalCache.removeAll()
        heights = []
        tops = []
        activeIndex = isSynced ? LyricsFeed.shared.activeIndex.flatMap { lines.indices.contains($0) ? $0 : nil } : nil
        cancelScrollAnimation()
        if trackChanged { endUserScrolling() }
        relayout()
        if (trackChanged && metrics.resetsToTopOnTrackChange) || activeIndex == nil {
            scroll(to: 0)
        } else {
            adoptActive()
        }
    }

    private func stylesChanged() {
        styleCache.removeAll()
        heightCache.removeAll()
        naturalCache.removeAll()
        for (index, row) in rows { configure(row, index: index) }
        relayout()
        if !isUserScrolling { adoptActive() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // The panel's system colours are resolved into the bitmaps.
        styleCache.removeAll()
        for (index, row) in rows { configure(row, index: index) }
    }

    /// Jump straight to the line the song is on (no animation): on
    /// appearing, the cursor may not move again for many seconds.
    func adoptActive() {
        guard let index = activeIndex, index < tops.count, tops.count == lines.count else { return }
        scroll(to: centeredOffset(for: index))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            cancelScrollAnimation()
            endUserScrolling()
        } else {
            reload(LyricsFeed.shared.lyrics)
            needsLayout = true
            layoutSubtreeIfNeeded()
            adoptActive()
        }
        updateWipeRunning()
    }

    // MARK: Styles and measuring

    private var fontScale: CGFloat {
        CGFloat(SettingsManager.normalizedLyricsFontScale(settings.lyricsFontScale))
    }

    private func style(_ state: LineState) -> NativeKaraokeLineView.Style {
        if let cached = styleCache[state] { return cached }
        let scale = fontScale
        let active = state == .active
        var style = NativeKaraokeLineView.Style(size: (active ? metrics.activeSize : metrics.inactiveSize) * scale,
                                                weight: active ? metrics.activeWeight : metrics.inactiveWeight)
        var color = active ? metrics.activeColor : metrics.inactiveColor
        var secondary = active ? metrics.secondaryActiveColor : metrics.secondaryInactiveColor
        if state == .unsynced {
            color = metrics.unsyncedColor
            secondary = metrics.secondaryActiveColor
        }
        // Static colours for the bitmap, resolved for this appearance.
        effectiveAppearance.performAsCurrentDrawingAppearance {
            style.color = color.usingColorSpace(.sRGB) ?? color
            style.secondaryColor = secondary.usingColorSpace(.sRGB) ?? secondary
        }
        style.secondarySize = (active ? metrics.belowActiveSize : metrics.belowInactiveSize) * scale
        style.aboveSize = (active ? metrics.aboveActiveSize : metrics.aboveInactiveSize) * scale
        style.secondaryWeight = metrics.secondaryWeight
        style.spacing = metrics.innerSpacing
        style.unsungOpacity = KaraokeWipe.unsungLevel
        styleCache[state] = style
        return style
    }

    private func content(for line: LyricLine) -> NativeKaraokeLineView.Content {
        let annotation = settings.lyricsAnnotation
        let segments = annotation == .furigana ? line.furigana ?? [RubySegment(line.text)] : [RubySegment(line.text)]
        return NativeKaraokeLineView.Content(
            segments: segments,
            above: annotation == .romaji ? line.romaji : nil,
            below: settings.showLyricsTranslation ? line.translation : nil)
    }

    private func state(of index: Int) -> LineState {
        guard isSynced else { return .unsynced }
        return index == activeIndex ? .active : .inactive
    }

    private var textWidth: CGFloat { max(1, bounds.width - metrics.horizontalPadding * 2) }

    private func height(of index: Int, _ state: LineState) -> CGFloat {
        if let cached = heightCache[state]?[index] { return cached }
        let style = self.style(state)
        let content = content(for: lines[index])
        let natural = naturalCache[state]?[index]
            ?? NativeKaraokeLineView.size(for: content, style: style, maximumWidth: .greatestFiniteMagnitude)
        naturalCache[state, default: [:]][index] = natural
        let height = natural.width <= textWidth
            ? natural.height
            : NativeKaraokeLineView.size(for: content, style: style, maximumWidth: textWidth).height
        heightCache[state, default: [:]][index] = height
        return height
    }

    /// Heights and tops for every line, and the document's size.
    private func relayout() {
        // Not laid out yet: measuring at no width would wrap every line.
        guard bounds.width > metrics.horizontalPadding * 2 + 20 else { return }
        let width = textWidth
        if width != measuredWidth {
            measuredWidth = width
            heightCache.removeAll()
        }
        heights = lines.indices.map { height(of: $0, state(of: $0)) }
        tops = []
        tops.reserveCapacity(lines.count)
        // The lines sit between two spacers, with the stack's spacing
        // between every two children (spacers included).
        var y = metrics.topInset + metrics.lineSpacing
        for height in heights {
            tops.append(y)
            y += height + metrics.lineSpacing
        }
        contentHeight = lines.isEmpty ? 0 : y + metrics.bottomInset
        let viewport = scrollView.contentView.bounds.size
        document.frame = NSRect(x: 0, y: 0, width: viewport.width, height: max(contentHeight, viewport.height))
        updateVisibleRows(animatedFrom: nil)
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = scrollView.bounds
        CATransaction.commit()
        if textWidth != measuredWidth || document.frame.width != scrollView.contentView.bounds.width
            || heights.count != lines.count {
            relayout()
            if !isUserScrolling, scrollAnimation == nil { adoptActive() }
        }
    }

    // MARK: Rows

    private func visibleRange() -> Range<Int> {
        guard !lines.isEmpty, tops.count == lines.count, heights.count == lines.count else { return 0..<0 }
        let visible = scrollView.contentView.bounds
        let minY = visible.minY - 240, maxY = visible.maxY + 240
        // First line whose bottom reaches minY.
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if tops[mid] + heights[mid] < minY { low = mid + 1 } else { high = mid }
        }
        var end = low
        while end < lines.count, tops[end] <= maxY { end += 1 }
        return low..<end
    }

    /// Adds rows that came into view and recycles those that left. With
    /// `animatedFrom` (old tops by line), rows already on screen spring
    /// from where they were.
    private func updateVisibleRows(animatedFrom oldTops: [Int: CGFloat]?) {
        let range = visibleRange()
        for (index, row) in rows where !range.contains(index) {
            recycle(row)
            rows[index] = nil
        }
        for index in range {
            let frame = rowFrame(index)
            if let row = rows[index] {
                let oldY = row.frame.minY
                guard row.frame != frame else { continue }
                row.frame = frame
                if let oldTops, oldTops[index] != nil, abs(oldY - frame.minY) > 0.5 {
                    row.springY(from: oldY, to: frame.minY)
                }
            } else {
                let row = dequeueRow()
                row.frame = frame
                configure(row, index: index)
                rows[index] = row
                if let oldTops, let oldTop = oldTops[index], abs(oldTop - frame.minY) > 0.5 {
                    row.springY(from: oldTop, to: frame.minY)
                }
            }
        }
    }

    private func rowFrame(_ index: Int) -> NSRect {
        NSRect(x: metrics.horizontalPadding, y: tops[index], width: textWidth, height: heights[index])
    }

    private func dequeueRow() -> LyricsRowView {
        let row = spareRows.popLast() ?? LyricsRowView()
        row.isHidden = false
        if row.superview == nil { document.addSubview(row) }
        return row
    }

    private func recycle(_ row: LyricsRowView) {
        row.prepareForReuse()
        row.isHidden = true
        spareRows.append(row)
    }

    private func configure(_ row: LyricsRowView, index: Int) {
        guard lines.indices.contains(index) else { return }
        let line = lines[index]
        let state = state(of: index)
        row.configure(content: content(for: line), style: style(state), width: textWidth,
                      accessibilityText: line.text.isEmpty ? "♪" : line.text, seekable: isSynced)
        row.setResting(scale: state == .active ? metrics.activeScale : 1,
                       opacity: state == .inactive ? metrics.inactiveRowOpacity : 1)
        configureWipe(row, index: index)
    }

    private func configureWipe(_ row: LyricsRowView, index: Int) {
        var wipe: (() -> Double?)?
        if metrics.karaoke, isSynced, index == activeIndex, settings.verbatimLyrics,
           let words = lines[index].words, !words.isEmpty {
            let line = lines[index]
            wipe = { KaraokeWipe.progress(for: line, words: words, at: PlayerService.shared.livePlaybackTime) }
        }
        row.setWipe(wipe, running: isPlaying && isWindowVisible)
    }

    private func updateWipeRunning() {
        guard let index = activeIndex, let row = rows[index] else { return }
        row.setWipeRunning(isPlaying && isWindowVisible && window != nil)
    }

    private func refreshPausedWipe() {
        guard !isPlaying, let index = activeIndex, let row = rows[index] else { return }
        row.refreshWipe()
    }

    // MARK: Active line

    private func setActive(_ index: Int?, animated: Bool) {
        let index = isSynced ? index.flatMap { lines.indices.contains($0) ? $0 : nil } : nil
        guard index != activeIndex else { return }
        let previous = activeIndex
        activeIndex = index
        guard !lines.isEmpty else { return }
        guard tops.count == lines.count else {
            // Not measured yet (no width): the next layout places it.
            relayout()
            return
        }
        let animate = animated && window != nil && !MacMotion.reduceMotion
        var oldTops: [Int: CGFloat] = [:]
        for (line, row) in rows { oldTops[line] = row.frame.minY }
        // Restyle the two lines that changed state, then move everything.
        heights = lines.indices.map { height(of: $0, state(of: $0)) }
        var y = metrics.topInset + metrics.lineSpacing
        for line in lines.indices {
            tops[line] = y
            y += heights[line] + metrics.lineSpacing
        }
        contentHeight = y + metrics.bottomInset
        let viewport = scrollView.contentView.bounds.size
        document.frame.size = NSSize(width: viewport.width, height: max(contentHeight, viewport.height))
        updateVisibleRows(animatedFrom: animate ? oldTops : nil)
        for changed in [previous, index].compactMap({ $0 }) {
            guard let row = rows[changed] else { continue }
            let oldSize = changed == previous ? metrics.activeSize : metrics.inactiveSize
            let newSize = changed == previous ? metrics.inactiveSize : metrics.activeSize
            configure(row, index: changed)
            if animate {
                // Grow (or shrink) from the size it was drawn at.
                let fromScale = (oldSize / newSize) * (changed == previous ? metrics.activeScale : 1)
                row.springScale(from: fromScale)
            }
        }
        guard let index, !isUserScrolling else { return }
        let target = centeredOffset(for: index)
        if animate {
            animateScroll(to: target)
        } else {
            scroll(to: target)
        }
    }

    private func centeredOffset(for index: Int) -> CGFloat {
        guard tops.indices.contains(index), heights.indices.contains(index) else { return 0 }
        let viewport = scrollView.contentView.bounds.height
        let center = tops[index] + heights[index] / 2
        return clampOffset(center - viewport / 2)
    }

    private func clampOffset(_ y: CGFloat) -> CGFloat {
        let viewport = scrollView.contentView.bounds.height
        return min(max(y, 0), max(0, document.frame.height - viewport))
    }

    // MARK: Scrolling

    private func scroll(to y: CGFloat) {
        cancelScrollAnimation()
        setOffset(clampOffset(y))
    }

    private func setOffset(_ y: CGFloat) {
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    @objc private func boundsChanged(_ note: Notification) {
        updateVisibleRows(animatedFrom: nil)
    }

    /// The follow-the-song scroll: a critically-damped-ish spring integrated
    /// on the display link, so a new target mid-flight bends the motion
    /// instead of restarting it.
    private func animateScroll(to target: CGFloat) {
        let current = scrollView.contentView.bounds.minY
        if var spring = scrollAnimation {
            spring.target = target
            scrollAnimation = spring
        } else {
            scrollAnimation = ScrollSpring(position: current, velocity: 0, target: target,
                                           response: metrics.scrollResponse, damping: metrics.scrollDamping)
        }
        startDisplayLink()
        // A display link only ticks for a window on a display that draws
        // (not one fully occluded, or with the screen locked): if no frame
        // came, land on the line instead of waiting.
        scrollTicks = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.scrollTicks == 0, let spring = self.scrollAnimation else { return }
            self.scroll(to: spring.target)
        }
    }

    private func cancelScrollAnimation() {
        scrollAnimation = nil
        displayLink?.invalidate()
        displayLink = nil
    }

    private func startDisplayLink() {
        guard displayLink == nil, window != nil else {
            if window == nil, let spring = scrollAnimation { scroll(to: spring.target) }
            return
        }
        let link = displayLink(target: self, selector: #selector(stepScroll(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func stepScroll(_ link: CADisplayLink) {
        guard var spring = scrollAnimation else {
            cancelScrollAnimation()
            return
        }
        scrollTicks += 1
        let dt = min(max(link.targetTimestamp - link.timestamp, 1.0 / 240), 1.0 / 30)
        spring.target = clampOffset(spring.target)
        spring.step(dt)
        if spring.isSettled {
            setOffset(spring.target)
            cancelScrollAnimation()
            return
        }
        scrollAnimation = spring
        setOffset(spring.position)
    }

    private func userScrolled(_ event: NSEvent) {
        cancelScrollAnimation()
        isUserScrolling = true
        let ended = event.phase.contains(.ended) || event.phase.contains(.cancelled)
            || event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled)
        let wheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        if ended || wheel {
            scheduleResume()
        } else {
            resumeTask?.cancel()
        }
    }

    private func scheduleResume() {
        resumeTask?.cancel()
        resumeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.holdDuration)
            guard !Task.isCancelled else { return }
            self?.isUserScrolling = false
        }
    }

    private func endUserScrolling() {
        resumeTask?.cancel()
        resumeTask = nil
        isUserScrolling = false
    }

    // MARK: Seeking

    private func clicked(at point: NSPoint) {
        guard isSynced else { return }
        let slack = metrics.lineSpacing / 2
        guard let index = rows.keys.first(where: { index in
            let frame = rowFrame(index)
            return point.y >= frame.minY - slack && point.y <= frame.maxY + slack
        }), lines.indices.contains(index) else { return }
        player.seek(to: lines[index].time)
    }

    #if DEBUG
    var debugState: String {
        "lines=\(lines.count) active=\(activeIndex.map(String.init) ?? "nil") rows=\(rows.count) spare=\(spareRows.count) offset=\(Int(scrollView.contentView.bounds.minY)) wipe=\(activeIndex.flatMap { rows[$0]?.debugProgress }.map { String(format: "%.2f", $0) } ?? "-") content=\(Int(contentHeight)) userScrolling=\(isUserScrolling)"
    }
    #endif
}

// MARK: - Scroll spring

private struct ScrollSpring {
    var position: CGFloat
    var velocity: CGFloat
    var target: CGFloat
    let stiffness: CGFloat
    let damping: CGFloat

    /// SwiftUI's `spring(response:dampingFraction:)` with unit mass.
    init(position: CGFloat, velocity: CGFloat, target: CGFloat, response: Double, damping fraction: Double) {
        self.position = position
        self.velocity = velocity
        self.target = target
        stiffness = CGFloat(pow(2 * .pi / response, 2))
        damping = CGFloat(4 * .pi * fraction / response)
    }

    mutating func step(_ dt: Double) {
        // Semi-implicit Euler in small slices: stable at any frame rate.
        let slices = max(1, Int(ceil(dt / (1.0 / 480))))
        let h = CGFloat(dt) / CGFloat(slices)
        for _ in 0..<slices {
            let acceleration = -stiffness * (position - target) - damping * velocity
            velocity += acceleration * h
            position += velocity * h
        }
    }

    var isSettled: Bool { abs(position - target) < 0.25 && abs(velocity) < 2 }
}

// MARK: - Feed

/// The lyrics the lists show and which line is current: the player's, or in
/// DEBUG a demo set (`lyrics-np-demo` hook) whose cursor follows the clock.
@MainActor
final class LyricsFeed: ObservableObject {
    static let shared = LyricsFeed()

    @Published private(set) var lyrics: ParsedLyrics?
    @Published private(set) var activeIndex: Int?
    private var bag = CancellableBag()
    #if DEBUG
    private var demo: ParsedLyrics?
    #endif

    private init() {
        let player = PlayerService.shared
        lyrics = player.lyrics
        activeIndex = player.lyricsCursor.activeIndex
        player.$lyrics
            .sinkOnMain { [weak self] lyrics in
                #if DEBUG
                if self?.demo != nil { return }
                #endif
                self?.lyrics = lyrics
            }
            .store(in: &bag)
        player.lyricsCursor.$activeIndex
            .sinkOnMain { [weak self] index in
                #if DEBUG
                if self?.demo != nil { return }
                #endif
                self?.activeIndex = index
            }
            .store(in: &bag)
        #if DEBUG
        player.clock.$progress
            .sinkOnMain { [weak self] progress in
                guard let self, let demo = self.demo else { return }
                let index = demo.activeIndex(at: progress)
                if index != self.activeIndex { self.activeIndex = index }
            }
            .store(in: &bag)
        #endif
    }

    #if DEBUG
    /// Shows `lyrics` instead of the player's until called with nil.
    func debugOverride(_ lyrics: ParsedLyrics?) {
        demo = lyrics
        self.lyrics = lyrics ?? PlayerService.shared.lyrics
        activeIndex = lyrics.map { $0.activeIndex(at: PlayerService.shared.progress) }
            ?? PlayerService.shared.lyricsCursor.activeIndex
    }

    func debugSetActive(_ index: Int?) { activeIndex = index }
    #endif
}

// MARK: - Scroll view and document

/// Reports wheel and trackpad scrolling before handling it.
private final class LyricsScrollView: NSScrollView {
    var onUserScroll: ((NSEvent) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        onUserScroll?(event)
        super.scrollWheel(with: event)
    }
}

/// The lines' container: a click (no drag) on a line seeks to it.
private final class LyricsDocumentView: FlippedView {
    var onClick: ((NSPoint) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        let start = convert(event.locationInWindow, from: nil)
        var moved = false
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = convert(next.locationInWindow, from: nil)
            if hypot(point.x - start.x, point.y - start.y) > 4 { moved = true }
            if next.type == .leftMouseUp { break }
        }
        if !moved { onClick?(start) }
    }
}

/// One line: a `NativeKaraokeLineView` filling the row, with the row's
/// resting scale / opacity and the springs that move it between states.
private final class LyricsRowView: NSView {
    private let line: NativeKaraokeLineView
    private var restingScale: CGFloat = 1
    private var restingOpacity: CGFloat = 1
    private var seekable = true

    override init(frame frameRect: NSRect) {
        line = NativeKaraokeLineView(style: NativeKaraokeLineView.Style(size: 20))
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        line.setAccessibilityElement(false)
        addSubview(line)
        setAccessibilityElement(true)
    }

    convenience init() { self.init(frame: .zero) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        line.frame = bounds
        applyRestingTransform()
    }

    func configure(content: NativeKaraokeLineView.Content, style: NativeKaraokeLineView.Style, width: CGFloat,
                   accessibilityText: String, seekable: Bool) {
        line.style = style
        line.maximumWidth = width
        line.setContent(content)
        line.frame = bounds
        self.seekable = seekable
        setAccessibilityRole(seekable ? .button : .staticText)
        setAccessibilityLabel(accessibilityText)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        line.isWipeRunning = false
        line.wipeSource = nil
        line.progress = nil
        layer?.removeAllAnimations()
    }

    func setWipe(_ wipe: (() -> Double?)?, running: Bool) {
        line.wipeSource = wipe
        line.progress = wipe?()
        line.isWipeRunning = running && wipe != nil
    }

    func setWipeRunning(_ running: Bool) {
        line.isWipeRunning = running && line.wipeSource != nil
        if !running { refreshWipe() }
    }

    #if DEBUG
    var debugProgress: Double? { line.progress }
    #endif

    func refreshWipe() {
        guard let wipe = line.wipeSource else { return }
        line.progress = wipe()
    }

    override func accessibilityPerformPress() -> Bool {
        guard seekable, let document = superview as? LyricsDocumentView else { return false }
        document.onClick?(NSPoint(x: frame.midX, y: frame.midY))
        return true
    }

    // MARK: Resting state and springs

    func setResting(scale: CGFloat, opacity: CGFloat) {
        restingScale = scale
        restingOpacity = opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.opacity = Float(opacity)
        applyRestingTransform()
        CATransaction.commit()
    }

    private func applyRestingTransform() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.transform = transform(scale: restingScale)
        CATransaction.commit()
    }

    /// Scale about the leading edge's midpoint. AppKit anchors the layer at
    /// its origin; that midpoint is (0, h/2) whichever way y runs.
    private func transform(scale: CGFloat) -> CATransform3D {
        let mid = bounds.height / 2
        var transform = CATransform3DMakeTranslation(0, mid, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return CATransform3DTranslate(transform, 0, -mid, 0)
    }

    /// From `scale` (×the resting one) back to rest, with the line's
    /// spring(response 0.4, damping 0.8).
    func springScale(from scale: CGFloat) {
        guard let layer else { return }
        let spring = CASpringAnimation(keyPath: "transform")
        spring.stiffness = 246.7
        spring.damping = 25.13
        spring.fromValue = NSValue(caTransform3D: layer.presentation()?.animation(forKey: "scale") == nil
                                    ? transform(scale: scale) : layer.presentation()!.transform)
        spring.toValue = NSValue(caTransform3D: transform(scale: restingScale))
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "scale")
    }

    /// Springs the row from `oldY` to where its frame now is (additive, so
    /// a second move mid-flight blends in).
    func springY(from oldY: CGFloat, to newY: CGFloat) {
        guard let layer else { return }
        // Which way the layer's y runs relative to the (flipped) frame.
        let sign: CGFloat = abs(layer.position.y - frame.minY) < 0.5 ? 1 : -1
        let spring = CASpringAnimation(keyPath: "position.y")
        spring.stiffness = 246.7
        spring.damping = 25.13
        spring.isAdditive = true
        spring.fromValue = (oldY - newY) * sign
        spring.toValue = 0
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: nil)
    }
}
#endif
