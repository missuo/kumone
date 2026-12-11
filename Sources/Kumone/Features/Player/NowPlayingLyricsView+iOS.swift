#if os(iOS)
import Combine
import UIKit

/// The scrolling, synced lyrics list of the native iOS now-playing page and
/// the iPad lyrics panel — every variant the SwiftUI page drew:
///
/// - `.immersive` (`IOSImmersiveLyricsColumn`): the iPhone lyrics column.
/// - `.classic` (`bigLyricLine`): the classic page's column.
/// - `.karaoke` (`landscapeKaraokeLine`): centred KTV lines, landscape page.
/// - `.minimal` (`IOSMinimalLyricsColumn`): scroll to pick a line, tap it to
///   seek, with the dashed guide and its time.
/// - `.panel` (`LyricsPanel`): the iPad side panel, following the appearance.
///
/// Lines are `NativeKaraokeLineView`s, laid out by hand and recycled as they
/// scroll in and out (the list measures every line once per width / text
/// settings, then only the two lines whose state changes are re-rendered on
/// a line change). The active line's wipe runs on its own display link and
/// touches mask layers only — nothing relayouts while a line is sung.
///
/// Unsynced lyrics (`ParsedLyrics.isSynced == false`, #209) never have an
/// active line and are not seek targets.
final class NowPlayingLyricsView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    enum Kind {
        case immersive, classic, karaoke, minimal, panel
    }

    let kind: Kind
    /// `.minimal`: a tap with nothing picked closes the lyrics.
    var onClose: (() -> Void)?
    /// A tap between lines (the vinyl page closes its lyrics on one).
    var onTapBackground: (() -> Void)?

    private let player = PlayerService.shared
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()

    private let container = UIView()
    private let scrollView = UIScrollView()
    private let fadeMask = CAGradientLayer()
    private let stateView = LyricsStateView()
    private let guide = MinimalGuideView()

    // Content
    private var lyrics: ParsedLyrics?
    private var lines: [LyricLine] = []
    private var contents: [NativeKaraokeLineView.Content] = []
    private var inactiveHeights: [CGFloat] = []
    private var activeHeights: [Int: CGFloat] = [:]
    private var frames: [CGRect] = []
    private var measuredWidth: CGFloat = -1
    private var measuredHeight: CGFloat = -1

    // State
    private(set) var activeIndex: Int?
    private var isUserScrolling = false
    private var resumeTask: Task<Void, Never>?
    private var needsAdoptCursor = true
    private var cells: [Int: LineCell] = [:]
    private var pool: [LineCell] = []
    private var scrollAnimator: UIViewPropertyAnimator?
    private var isWindowVisible = false

    // `.minimal`
    private var selectedIndex: Int?
    private var nearestIndex: Int?
    private var isDragging = false
    private var isSettling = false
    private var suppressesAutoScroll = false
    private var settleTask: Task<Void, Never>?
    private var selectionTimeoutTask: Task<Void, Never>?

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        clipsToBounds = kind == .panel

        container.frame = bounds
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(container)
        scrollView.frame = container.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.delegate = self
        scrollView.accessibilityIdentifier = kind == .panel ? "lyricsPanelScroll" : "syncedLyricsScroll"
        scrollView.scrollsToTop = false
        container.addSubview(scrollView)
        if kind != .panel {
            fadeMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            fadeMask.locations = [0, 0.12, 0.85, 1]
            container.layer.mask = fadeMask
        }

        stateView.frame = bounds
        stateView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stateView.kind = kind
        addSubview(stateView)

        if kind == .minimal {
            guide.isUserInteractionEnabled = false
            guide.isHidden = true
            addSubview(guide)
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)

        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        resumeTask?.cancel()
        settleTask?.cancel()
        selectionTimeoutTask?.cancel()
    }

    // MARK: Observation

    private func observe() {
        player.$lyrics
            .sinkOnMain { [weak self] lyrics in self?.setLyrics(lyrics) }
            .store(in: &bag)
        player.$currentTrack.map { $0?.id }.removeDuplicates().dropFirst()
            .sinkOnMain { [weak self] _ in self?.trackChanged() }
            .store(in: &bag)
        if kind == .minimal {
            // The minimal column reads the clock (+0.2 s lead), as it did.
            player.clock.$progress
                .sinkOnMain { [weak self] progress in
                    guard let self, let lyrics = self.lyrics else { return }
                    self.setActive(lyrics.activeIndex(at: progress + 0.2), animated: true)
                }
                .store(in: &bag)
        } else {
            player.lyricsCursor.$activeIndex
                .sinkOnMain { [weak self] index in
                    // The cursor publishes before `lyrics` lands on a reload;
                    // apply once both are stored.
                    DispatchQueue.main.async { self?.setActive(index, animated: true) }
                }
                .store(in: &bag)
        }
        player.$isPlaying
            .sinkDistinctOnMain { [weak self] _ in DispatchQueue.main.async { self?.updateWipe() } }
            .store(in: &bag)
        Publishers.Merge4(
            settings.$lyricsAnnotation.map { _ in () },
            settings.$showLyricsTranslation.map { _ in () },
            settings.$verbatimLyrics.map { _ in () },
            settings.$lyricsFontScale.map { _ in () }
        )
        .dropFirst(4)
        .sinkOnMain { [weak self] in DispatchQueue.main.async { self?.textSettingsChanged() } }
        .store(in: &bag)
        player.hasCurrentTrackPublisher
            .sinkDistinctOnMain { [weak self] _ in self?.updateStateView() }
            .store(in: &bag)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        isWindowVisible = window != nil
        if window != nil {
            needsAdoptCursor = true
            setNeedsLayout()
        } else {
            // Leaving the screen ends any hold, as the SwiftUI list did on
            // disappear: the next visit follows the song again.
            resumeTask?.cancel()
            isUserScrolling = false
            clearSelection()
        }
        updateWipe()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard kind == .panel, traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else { return }
        // Dynamic colours are baked into the bitmaps.
        rebuildContents(remeasure: false)
    }

    // MARK: Lyrics

    private func setLyrics(_ lyrics: ParsedLyrics?) {
        // `@Published` emits before the value is stored; finish next turn so
        // the cursor and the lines agree.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let incoming = self.player.lyrics
            guard incoming != self.lyrics else { return }
            self.lyrics = incoming
            self.lines = incoming?.lines ?? []
            self.activeIndex = nil
            self.clearSelection()
            self.needsAdoptCursor = true
            self.rebuildContents(remeasure: true)
            self.updateStateView()
        }
    }

    private func trackChanged() {
        resumeTask?.cancel()
        isUserScrolling = false
        suppressesAutoScroll = false
        clearSelection()
        activeIndex = nil
        needsAdoptCursor = true
        if kind == .panel { scrollView.setContentOffset(.zero, animated: false) }
    }

    private func textSettingsChanged() {
        rebuildContents(remeasure: true)
    }

    private func updateStateView() {
        let state: LyricsStateView.State
        if let lyrics, !lyrics.isEmpty {
            state = .none
        } else if lyrics?.isInstrumental == true {
            state = .instrumental
        } else if lyrics != nil {
            state = .empty
        } else if kind == .panel, !player.hasCurrentTrack {
            state = .empty
        } else {
            state = .loading
        }
        stateView.state = state
        container.isHidden = state != .none
    }

    private func content(for line: LyricLine) -> NativeKaraokeLineView.Content {
        let segments: [RubySegment]
        if settings.lyricsAnnotation == .furigana, let furigana = line.furigana {
            segments = furigana
        } else {
            segments = [RubySegment(line.text)]
        }
        return NativeKaraokeLineView.Content(
            segments: segments,
            above: settings.lyricsAnnotation == .romaji ? line.romaji : nil,
            below: settings.showLyricsTranslation ? line.translation : nil)
    }

    private func rebuildContents(remeasure: Bool) {
        contents = lines.map(content(for:))
        for (_, cell) in cells { recycle(cell) }
        cells.removeAll()
        if remeasure { measuredWidth = -1 }
        activeHeights.removeAll()
        setNeedsLayout()
        layoutIfNeeded()
    }

    // MARK: Metrics

    private var isSynced: Bool { lyrics?.isSynced ?? true }

    private var fontScale: CGFloat { CGFloat(settings.lyricsFontScale) }

    private var spacing: CGFloat {
        switch kind {
        case .immersive: return 22
        case .classic: return 26
        case .karaoke: return 20
        case .minimal: return 4
        case .panel: return 18
        }
    }

    private var horizontalPadding: CGFloat {
        switch kind {
        case .immersive: return 4
        case .classic: return 24
        case .karaoke: return 60
        case .minimal: return 2
        case .panel: return 20
        }
    }

    private var insets: (top: CGFloat, bottom: CGFloat) {
        let height = bounds.height
        switch kind {
        case .immersive: return (72, 96)
        case .classic: return (200, 240)
        case .karaoke: return (max(12, height * 0.06), max(20, height * 0.10))
        case .minimal: return (height / 2, height / 2)
        case .panel: return (120, 160)
        }
    }

    /// Visual scale of a line (layout keeps its unscaled box).
    private func lineScale(active: Bool) -> CGFloat {
        switch kind {
        case .immersive, .classic: return active ? 1.02 : 1
        case .karaoke: return active ? 1 : 0.97
        case .minimal: return active ? 1.02 : 16.0 / 17.0
        case .panel: return 1
        }
    }

    private func lineOpacity(active: Bool) -> CGFloat {
        switch kind {
        case .karaoke: return active ? 1 : 0.6
        case .panel: return active ? 1 : 0.75
        default: return 1
        }
    }

    /// `.minimal` rows carry a 12 / 4 pt padding inside their selection pill.
    private var rowPadding: UIEdgeInsets {
        kind == .minimal ? UIEdgeInsets(top: 4, left: 12, bottom: 4, right: 12) : .zero
    }

    private var lineWidth: CGFloat {
        let width = max(bounds.width - horizontalPadding * 2, 0)
        if kind == .minimal {
            // Room on the trailing side for the 1.02 active scale.
            return max(width - rowPadding.left - rowPadding.right - width * (1 - 1 / 1.02), 0)
        }
        return width
    }

    private func style(active: Bool) -> NativeKaraokeLineView.Style {
        let scale = fontScale
        // Unsynced words read as one block of plain text: no line is dimmed
        // as "not yet sung".
        let inactiveMain: CGFloat = isSynced ? 0.45 : 0.8
        var style: NativeKaraokeLineView.Style
        switch kind {
        case .immersive:
            style = .init(size: (active ? 26 : 21) * scale, weight: active ? .bold : .semibold)
            style.color = UIColor.white.withAlphaComponent(active ? 1 : inactiveMain)
            style.secondarySize = (active ? 16 : 14) * scale
            style.aboveSize = (active ? 15 : 13) * scale
            style.secondaryWeight = .medium
            style.secondaryColor = UIColor.white.withAlphaComponent(active ? 0.75 : 0.4)
            style.spacing = 5
        case .classic:
            style = .init(size: (active ? 26 : 20) * scale, weight: active ? .bold : .semibold)
            style.color = UIColor.white.withAlphaComponent(active ? 1 : inactiveMain)
            style.secondarySize = (active ? 16 : 14) * scale
            style.aboveSize = (active ? 15 : 13) * scale
            style.secondaryWeight = .medium
            style.secondaryColor = UIColor.white.withAlphaComponent(active ? 0.7 : 0.35)
            style.spacing = 5
        case .karaoke:
            style = .init(size: (active ? 32 : 21) * scale, weight: active ? .bold : .medium)
            style.alignment = .center
            style.color = UIColor.white.withAlphaComponent(active ? 1 : inactiveMain)
            style.secondarySize = (active ? 17 : 14) * scale
            style.aboveSize = (active ? 16 : 13) * scale
            style.secondaryWeight = .medium
            style.secondaryColor = UIColor.white.withAlphaComponent(active ? 0.72 : 0.3)
            style.aboveColor = UIColor.white.withAlphaComponent(active ? 0.7 : 0.3)
            style.spacing = 7
            if active {
                style.shadow = .init(color: UIColor.black.withAlphaComponent(0.45), radius: 18, offset: CGSize(width: 0, height: 6))
            }
        case .minimal:
            style = .init(size: 17 * scale, weight: .bold)
            style.color = UIColor.white.withAlphaComponent(active ? 1 : inactiveMain)
            style.secondarySize = 13 * scale
            style.secondaryWeight = .medium
            style.secondaryColor = UIColor.white.withAlphaComponent(active ? 0.7 : 0.35)
            style.spacing = 3
        case .panel:
            let traits = traitCollection
            style = .init(size: (active ? 16 : 14) * scale, weight: active ? .bold : .medium)
            style.color = (active || !isSynced ? UIColor.label : UIColor.secondaryLabel).resolvedColor(with: traits)
            style.secondarySize = (active ? 13 : 12) * scale
            style.aboveSize = (active ? 12 : 11) * scale
            style.secondaryColor = (active ? UIColor.secondaryLabel : UIColor.tertiaryLabel).resolvedColor(with: traits)
            style.spacing = 3
        }
        return style
    }

    private var wipes: Bool { kind != .panel && settings.verbatimLyrics && isSynced }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMask.frame = container.bounds
        CATransaction.commit()
        guide.frame = CGRect(x: horizontalPadding, y: bounds.midY - 10, width: max(bounds.width - horizontalPadding * 2, 0), height: 20)

        guard bounds.width > 0, bounds.height > 0 else { return }
        if measuredWidth != bounds.width {
            measuredWidth = bounds.width
            measuredHeight = bounds.height
            measureAll()
            recomputeFrames()
            for (_, cell) in cells { recycle(cell) }
            cells.removeAll()
        } else if measuredHeight != bounds.height {
            measuredHeight = bounds.height
            recomputeFrames()
        }
        updateVisibleCells()
        if needsAdoptCursor, !lines.isEmpty {
            needsAdoptCursor = false
            adoptCursor()
        }
    }

    private func measureAll() {
        let width = lineWidth
        let inactive = style(active: false)
        let padding = rowPadding
        inactiveHeights = contents.map { content in
            ceil(NativeKaraokeLineView.size(for: content, style: inactive, maximumWidth: width).height) + padding.top + padding.bottom
        }
        activeHeights.removeAll()
    }

    private func height(at index: Int) -> CGFloat {
        guard index == activeIndex else { return inactiveHeights[index] }
        if let cached = activeHeights[index] { return cached }
        let padding = rowPadding
        let height = ceil(NativeKaraokeLineView.size(for: contents[index], style: style(active: true),
                                                     maximumWidth: lineWidth).height) + padding.top + padding.bottom
        activeHeights[index] = height
        return height
    }

    private func recomputeFrames() {
        guard inactiveHeights.count == lines.count else {
            frames = []
            scrollView.contentSize = .zero
            return
        }
        let (top, bottom) = insets
        var y = top
        let x = horizontalPadding
        let width = max(bounds.width - horizontalPadding * 2, 0)
        var result: [CGRect] = []
        result.reserveCapacity(lines.count)
        for index in lines.indices {
            let height = self.height(at: index)
            result.append(CGRect(x: x, y: y, width: width, height: height))
            y += height + spacing
        }
        if !lines.isEmpty { y -= spacing }
        frames = result
        scrollView.contentSize = CGSize(width: bounds.width, height: y + bottom)
    }

    /// Indices of lines intersecting `rect` (content coordinates).
    private func indices(in rect: CGRect) -> Range<Int> {
        guard !frames.isEmpty else { return 0..<0 }
        var low = 0, high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].maxY < rect.minY { low = mid + 1 } else { high = mid }
        }
        var end = low
        while end < frames.count, frames[end].minY <= rect.maxY { end += 1 }
        return low..<end
    }

    private var liveRect: CGRect {
        // A screen of slack each way covers the distance an animated
        // auto-scroll travels before the next pass.
        let visible = CGRect(origin: scrollView.contentOffset, size: scrollView.bounds.size)
        return visible.insetBy(dx: 0, dy: -max(bounds.height, 200))
    }

    private func updateVisibleCells() {
        let wanted = indices(in: liveRect)
        for (index, cell) in cells where !wanted.contains(index) {
            recycle(cell)
            cells[index] = nil
        }
        for index in wanted where cells[index] == nil {
            let cell = dequeue()
            configure(cell, at: index)
            cells[index] = cell
        }
    }

    private func dequeue() -> LineCell {
        let cell = pool.popLast() ?? LineCell()
        cell.isHidden = false
        if cell.superview !== scrollView { scrollView.addSubview(cell) }
        return cell
    }

    private func recycle(_ cell: LineCell) {
        cell.lineView.isWipeRunning = false
        cell.lineView.wipeSource = nil
        cell.isHidden = true
        cell.layer.removeAllAnimations()
        cell.lineView.layer.removeAllAnimations()
        pool.append(cell)
    }

    private func configure(_ cell: LineCell, at index: Int) {
        let active = index == activeIndex
        cell.index = index
        cell.padding = rowPadding
        cell.alignment = kind == .karaoke ? .center : .left
        cell.lineView.maximumWidth = lineWidth
        cell.lineView.style = style(active: active)
        cell.lineView.setContent(contents[index])
        cell.frame = frames[index]
        cell.setSelected(kind == .minimal && index == selectedIndex, animated: false)
        cell.alpha = lineOpacity(active: active)
        cell.applyScale(lineScale(active: active))
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = lines[index].text.isEmpty ? "♪" : lines[index].text
        cell.accessibilityTraits = isSynced ? .button : .staticText
        cell.accessibilityTraits.formUnion(active ? .selected : [])
        configureWipe(cell, active: active, line: lines[index])
        cell.lineView.renderIfNeeded()
    }

    private func configureWipe(_ cell: LineCell, active: Bool, line: LyricLine) {
        guard active, wipes, let words = line.words, !words.isEmpty else {
            cell.lineView.wipeSource = nil
            cell.lineView.isWipeRunning = false
            cell.lineView.progress = nil
            return
        }
        let time = Self.wipeTime
        cell.lineView.wipeSource = { KaraokeWipe.progress(for: line, words: words, at: time()) }
        cell.lineView.progress = KaraokeWipe.progress(for: line, words: words, at: time())
        cell.lineView.isWipeRunning = player.isPlaying && isWindowVisible
    }

    /// The engine's live position (DEBUG: a frozen one for screenshots).
    private static let wipeTime: () -> TimeInterval = {
        #if DEBUG
        if let frozen = NowPlayingDebugHooks.frozenTime { return frozen }
        #endif
        return PlayerService.shared.livePlaybackTime
    }

    private func updateWipe() {
        guard let activeIndex, let cell = cells[activeIndex], activeIndex < lines.count else { return }
        configureWipe(cell, active: true, line: lines[activeIndex])
    }

    // MARK: Active line

    private func setActive(_ index: Int?, animated: Bool) {
        let index = isSynced ? index : nil
        let resolved = index.flatMap { lines.indices.contains($0) ? $0 : nil }
        guard resolved != activeIndex else { return }
        let previous = activeIndex
        activeIndex = resolved
        guard !frames.isEmpty else { return }
        let animate = animated && window != nil && !UIAccessibility.isReduceMotionEnabled
        let oldFrames = frames
        let live = Set(cells.keys)
        recomputeFrames()
        updateVisibleCells()
        if animate, oldFrames.count == frames.count {
            // Lines that just came alive start where the old layout had them
            // and move with the rest; placed at the new layout straight away
            // they overlapped the lines still on their way there.
            for (index, cell) in cells where !live.contains(index) {
                cell.frame = oldFrames[index]
            }
        }
        // Restyle the two lines whose state flipped; move every live line to
        // its new place on one spring.
        var restyled: [(LineCell, CGFloat, Bool)] = []
        for changed in [previous, resolved].compactMap({ $0 }) {
            guard let cell = cells[changed] else { continue }
            let oldSize = cell.lineView.style.size
            let oldBreaks = cell.lineView.lineBreaks
            let active = changed == resolved
            cell.lineView.style = style(active: active)
            configureWipe(cell, active: active, line: lines[changed])
            cell.lineView.renderIfNeeded()
            cell.accessibilityTraits = isSynced ? .button : .staticText
            cell.accessibilityTraits.formUnion(active ? .selected : [])
            restyled.append((cell, oldSize / max(cell.lineView.style.size, 1), cell.lineView.lineBreaks == oldBreaks))
        }
        let place = {
            for (index, cell) in self.cells { cell.frame = self.frames[index] }
            for (cell, _, _) in restyled {
                let active = cell.index == resolved
                cell.alpha = self.lineOpacity(active: active)
                cell.applyScale(self.lineScale(active: active))
            }
        }
        if animate {
            // Start each restyled line at the size it was drawn at, so the
            // re-rendered text grows / shrinks into place instead of jumping.
            for (cell, ratio, sameWrap) in restyled {
                let active = cell.index == resolved
                cell.applyScale(lineScale(active: !active) * ratio)
                // A line that wraps differently in its new size can't
                // cross-fade: the two renderings sit over each other as
                // doubled text. It switches at once and only scales.
                guard sameWrap else { continue }
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.2
                cell.lineView.layer.add(fade, forKey: "restyle")
            }
            let (response, damping): (CGFloat, CGFloat) = {
                switch kind {
                case .immersive, .karaoke: return (0.35, 0.85)
                case .minimal: return (0.28, 0.9)
                default: return (0.4, 0.8)
                }
            }()
            let animator = UIViewPropertyAnimator(duration: 0, timingParameters: SpringTiming.parameters(response: response, damping: damping))
            animator.addAnimations(place)
            animator.startAnimation()
        } else {
            UIView.performWithoutAnimation(place)
        }

        guard let resolved, shouldFollow else { return }
        scroll(to: resolved, animation: animate ? followAnimation : nil)
    }

    private var shouldFollow: Bool {
        if kind == .minimal {
            return !suppressesAutoScroll && !isDragging && !isSettling && selectedIndex == nil
        }
        return !isUserScrolling
    }

    private enum ScrollAnimation {
        case curve(UICubicTimingParameters, TimeInterval)
        case spring(CGFloat, CGFloat)
    }

    private var followAnimation: ScrollAnimation {
        switch kind {
        case .immersive, .minimal:
            return .curve(UICubicTimingParameters(controlPoint1: CGPoint(x: 0.22, y: 1), controlPoint2: CGPoint(x: 0.36, y: 1)), 0.38)
        case .classic, .karaoke:
            return .spring(0.8, 0.85)
        case .panel:
            return .spring(0.7, 0.85)
        }
    }

    /// Centres line `index` (clamped to the content, like `scrollTo(anchor: .center)`).
    private func scroll(to index: Int, animation: ScrollAnimation?) {
        guard frames.indices.contains(index), scrollView.bounds.height > 0 else { return }
        let target = targetOffset(for: index)
        scrollAnimator?.stopAnimation(true)
        scrollAnimator = nil
        guard let animation else {
            scrollView.contentOffset = target
            updateVisibleCells()
            return
        }
        // Lines the scroll passes through must exist before it starts.
        let union = CGRect(origin: scrollView.contentOffset, size: scrollView.bounds.size)
            .union(CGRect(origin: target, size: scrollView.bounds.size))
        for index in indices(in: union.insetBy(dx: 0, dy: -100)) where cells[index] == nil {
            let cell = dequeue()
            configure(cell, at: index)
            cells[index] = cell
        }
        let animator: UIViewPropertyAnimator
        switch animation {
        case let .curve(timing, duration):
            animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
        case let .spring(response, damping):
            animator = UIViewPropertyAnimator(duration: 0, timingParameters: SpringTiming.parameters(response: response, damping: damping))
        }
        animator.isInterruptible = true
        animator.addAnimations { self.scrollView.contentOffset = target }
        animator.addCompletion { [weak self] _ in
            self?.scrollAnimator = nil
            self?.updateVisibleCells()
        }
        scrollAnimator = animator
        animator.startAnimation()
    }

    private func targetOffset(for index: Int) -> CGPoint {
        let frame = frames[index]
        let maxOffset = max(scrollView.contentSize.height - scrollView.bounds.height, 0)
        let y = min(max(frame.midY - scrollView.bounds.height / 2, 0), maxOffset)
        return CGPoint(x: 0, y: y.rounded())
    }

    /// Jumps to the line the song is on (no animation) when the list
    /// appears or reloads — the next line change may be many seconds away.
    private func adoptCursor() {
        let index: Int?
        if kind == .minimal {
            index = lyrics?.activeIndex(at: player.clock.progress + 0.2)
        } else {
            index = player.lyricsCursor.activeIndex
        }
        let resolved = isSynced ? index.flatMap { lines.indices.contains($0) ? $0 : nil } : nil
        if resolved != activeIndex {
            activeIndex = resolved
            recomputeFrames()
            for (_, cell) in cells { recycle(cell) }
            cells.removeAll()
        }
        if let resolved {
            scrollView.contentOffset = targetOffset(for: resolved)
        } else {
            scrollView.contentOffset = .zero
        }
        updateVisibleCells()
    }

    // MARK: Scrolling by hand

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateVisibleCells()
        if kind == .minimal, isDragging || isSettling {
            nearestIndex = nearestLine()
            updateGuide()
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        scrollAnimator?.stopAnimation(true)
        scrollAnimator = nil
        if kind == .minimal {
            settleTask?.cancel()
            settleTask = nil
            isSettling = false
            selectionTimeoutTask?.cancel()
            selectionTimeoutTask = nil
            setSelected(nil)
            isDragging = true
            nearestIndex = nearestLine()
            updateGuide()
            return
        }
        resumeTask?.cancel()
        isUserScrolling = true
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if kind == .minimal {
            isDragging = false
            isSettling = true
            if !decelerate { scheduleSettle() }
            return
        }
        if !decelerate { scheduleResume() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if kind == .minimal {
            scheduleSettle()
            return
        }
        scheduleResume()
    }

    private func scheduleResume() {
        resumeTask?.cancel()
        resumeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            self.isUserScrolling = false
            // The immersive column glides back to the sung line at once;
            // the others wait for the next line change.
            if self.kind == .immersive, let index = self.activeIndex {
                self.scroll(to: index, animation: .spring(0.45, 0.85))
            }
        }
    }

    // MARK: `.minimal` selection

    private func nearestLine() -> Int? {
        let center = scrollView.contentOffset.y + scrollView.bounds.height / 2
        let candidates = indices(in: CGRect(x: 0, y: center - bounds.height, width: 1, height: bounds.height * 2))
        return candidates.min { abs(frames[$0].midY - center) < abs(frames[$1].midY - center) }
    }

    private func scheduleSettle() {
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            self.settleTask = nil
            self.isSettling = false
            guard self.isSynced else {
                self.nearestIndex = nil
                self.updateGuide()
                return
            }
            let selection = self.nearestLine() ?? self.nearestIndex
            self.setSelected(selection)
            self.nearestIndex = selection
            self.updateGuide()
            guard let selection else { return }
            self.scroll(to: selection, animation: .spring(0.32, 0.86))
            self.scheduleSelectionTimeout()
        }
    }

    private func scheduleSelectionTimeout() {
        selectionTimeoutTask?.cancel()
        selectionTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.selectedIndex != nil else { return }
            self.returnToActiveLine()
        }
    }

    private func returnToActiveLine() {
        selectionTimeoutTask?.cancel()
        selectionTimeoutTask = nil
        setSelected(nil)
        nearestIndex = nil
        updateGuide()
        guard let activeIndex else { return }
        scroll(to: activeIndex, animation: .spring(0.32, 0.86))
    }

    private func setSelected(_ index: Int?) {
        guard index != selectedIndex else { return }
        let previous = selectedIndex
        selectedIndex = index
        for changed in [previous, index].compactMap({ $0 }) {
            cells[changed]?.setSelected(changed == index, animated: window != nil)
        }
    }

    private func clearSelection() {
        settleTask?.cancel()
        settleTask = nil
        selectionTimeoutTask?.cancel()
        selectionTimeoutTask = nil
        isSettling = false
        isDragging = false
        setSelected(nil)
        nearestIndex = nil
        updateGuide()
    }

    private func updateGuide() {
        guard kind == .minimal else { return }
        let scrolling = isDragging || isSettling
        let index = scrolling ? nearestIndex : selectedIndex
        guard let index, lines.indices.contains(index), isSynced else {
            guide.isHidden = true
            return
        }
        guide.isHidden = false
        guide.showsLine = scrolling
        guide.time = Formatters.duration(lines[index].time)
    }

    // MARK: Taps

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The state views (spinner, 纯音乐) only close the minimal / vinyl lyrics.
        true
    }

    @objc private func handleTap(_ tap: UITapGestureRecognizer) {
        guard !container.isHidden, !lines.isEmpty else {
            if kind == .minimal { closeLyrics() } else { onTapBackground?() }
            return
        }
        let point = tap.location(in: scrollView)
        let hit = indices(in: CGRect(x: 0, y: point.y, width: 1, height: 1)).first { frames[$0].contains(point) }
        if kind == .minimal {
            handleMinimalTap(on: hit)
            return
        }
        guard let hit else {
            onTapBackground?()
            return
        }
        guard isSynced else { return }
        player.seek(to: lines[hit].time)
    }

    private func handleMinimalTap(on index: Int?) {
        guard let index, let selectedIndex else {
            closeLyrics()
            return
        }
        guard selectedIndex == index else {
            returnToActiveLine()
            return
        }
        selectionTimeoutTask?.cancel()
        selectionTimeoutTask = nil
        suppressesAutoScroll = true
        player.seek(to: lines[index].time) { [weak self] in
            self?.suppressesAutoScroll = false
        }
        setSelected(nil)
        nearestIndex = nil
        updateGuide()
        setActive(index, animated: true)
    }

    private func closeLyrics() {
        clearSelection()
        onClose?()
    }

    /// The scroll view, for the card's pull-to-dismiss coordination.
    var lyricsScrollView: UIScrollView { scrollView }
}

// MARK: - Line cell

private final class LineCell: UIView {
    let lineView = NativeKaraokeLineView(style: .init(size: 17))
    private let selection = UIView()
    var index = 0
    var padding: UIEdgeInsets = .zero { didSet { setNeedsLayout() } }
    var alignment: NSTextAlignment = .left { didSet { setNeedsLayout() } }
    private var scale: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        selection.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        selection.layer.cornerRadius = 12
        selection.layer.cornerCurve = .continuous
        selection.alpha = 0
        selection.isUserInteractionEnabled = false
        addSubview(selection)
        lineView.isAccessibilityElement = false
        addSubview(lineView)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inner = bounds.inset(by: padding)
        let size = lineView.contentSize
        let x: CGFloat
        switch alignment {
        case .center: x = inner.minX + ((inner.width - size.width) / 2).rounded()
        default: x = inner.minX
        }
        let transform = lineView.transform
        lineView.transform = .identity
        lineView.frame = CGRect(x: x, y: inner.minY, width: size.width, height: size.height)
        lineView.transform = transform
        selection.frame = bounds
    }

    /// Scales the text about its leading edge (centre for centred lines),
    /// like SwiftUI's `scaleEffect(anchor: .leading)`.
    func applyScale(_ scale: CGFloat) {
        self.scale = scale
        layoutIfNeeded()
        let width = lineView.bounds.width
        let dx: CGFloat = alignment == .center ? 0 : -width / 2
        lineView.transform = CGAffineTransform(translationX: dx, y: 0)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -dx, y: 0)
    }

    func setSelected(_ selected: Bool, animated: Bool) {
        let change = { self.selection.alpha = selected ? 1 : 0 }
        if animated, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .beginFromCurrentState], animations: change)
        } else {
            change()
        }
    }
}

// MARK: - Loading / instrumental / empty

private final class LyricsStateView: UIView {
    enum State { case none, loading, instrumental, empty }

    var kind: NowPlayingLyricsView.Kind = .immersive { didSet { apply() } }
    var state: State = .loading { didSet { if state != oldValue { apply() } } }

    private let spinner = UIActivityIndicatorView(style: .medium)
    private let icon = UIImageView()
    private let title = UILabel()
    private let subtitle = UILabel()
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        for view in [spinner, icon, title, subtitle] as [UIView] { stack.addArrangedSubview(view) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
        ])
        title.textAlignment = .center
        subtitle.textAlignment = .center
        isUserInteractionEnabled = false
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        isHidden = state == .none
        let panel = kind == .panel
        spinner.color = panel ? .secondaryLabel : .white
        icon.isHidden = true
        subtitle.isHidden = true
        title.isHidden = false
        spinner.stopAnimating()
        spinner.isHidden = true
        switch state {
        case .none:
            break
        case .loading:
            spinner.isHidden = false
            spinner.startAnimating()
            title.isHidden = !panel
            title.text = String(localized: "歌词加载中…")
            title.font = .systemFont(ofSize: 12)
            title.textColor = .secondaryLabel
        case .instrumental:
            icon.isHidden = false
            icon.image = UIImage(systemName: "music.quarternote.3",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 36, weight: .light))
            icon.tintColor = panel ? .tertiaryLabel : UIColor.white.withAlphaComponent(0.4)
            if panel {
                title.text = String(localized: "纯音乐")
                title.font = .preferredFont(forTextStyle: .headline)
                title.textColor = .secondaryLabel
                subtitle.isHidden = false
                subtitle.text = String(localized: "请欣赏")
                subtitle.font = .preferredFont(forTextStyle: .subheadline)
                subtitle.textColor = .tertiaryLabel
            } else {
                title.text = String(localized: "纯音乐，请欣赏")
                title.font = .systemFont(ofSize: 15)
                title.textColor = UIColor.white.withAlphaComponent(0.6)
            }
        case .empty:
            if panel {
                icon.isHidden = false
                icon.image = UIImage(systemName: "quote.bubble",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 36, weight: .light))
                icon.tintColor = .tertiaryLabel
                title.font = .preferredFont(forTextStyle: .headline)
                title.textColor = .secondaryLabel
            } else {
                title.font = .systemFont(ofSize: 15)
                title.textColor = UIColor.white.withAlphaComponent(0.5)
            }
            title.text = String(localized: "暂无歌词")
        }
    }
}

// MARK: - `.minimal` guide

/// The dashed centre line and the picked line's time.
private final class MinimalGuideView: UIView {
    var showsLine = false { didSet { dash.isHidden = !showsLine } }
    var time = "" { didSet { label.text = time; setNeedsLayout() } }

    private let dash = CAShapeLayer()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        dash.strokeColor = UIColor.white.withAlphaComponent(0.45).cgColor
        dash.lineWidth = 1
        dash.lineDashPattern = [5, 4]
        dash.fillColor = nil
        layer.addSublayer(dash)
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        label.textColor = UIColor.white.withAlphaComponent(0.72)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = label.intrinsicContentSize
        // `.offset(x: 25)`: the time hangs into the page margin.
        label.frame = CGRect(x: bounds.width - size.width + 25, y: (bounds.height - size.height) / 2,
                             width: size.width, height: size.height)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 0, y: bounds.midY))
        path.addLine(to: CGPoint(x: max(label.frame.minX - 8, 0), y: bounds.midY))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dash.path = path.cgPath
        CATransaction.commit()
    }
}

private extension PlayerService {
    /// Whether a track is loaded, as a publisher.
    var hasCurrentTrackPublisher: AnyPublisher<Bool, Never> {
        $currentTrack.map { $0 != nil }.eraseToAnyPublisher()
    }
}
#endif
