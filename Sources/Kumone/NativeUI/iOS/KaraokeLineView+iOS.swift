#if os(iOS)
// `NativeKaraokeLineView` (UIKit) — a lyric line with the karaoke wipe, drawn
// without SwiftUI and without redrawing text on a frame tick. The UIKit twin
// of the AppKit view in `NativeUI/Mac/KaraokeLineView+Mac.swift`.
//
// The line (with furigana when its segments carry readings) is rendered once
// with Core Text into a bitmap, text shadow baked in. Two layers show that
// bitmap: a dim copy (the unsung ink, `unsungOpacity`) and a bright one, each
// masked by a handful of rectangles laid over the glyphs. Moving the wipe
// only moves those rectangles — the sung characters show bright, the one
// being sung blends between the two by how far it has faded in, the rest stay
// dim — which composites to exactly the per-character opacities
// `KaraokeWipe.alphas` describes, without rebuilding the line.
//
// Optional secondary lines sit above (romaji) and below (translation) the main
// text, in their own font and colour. `progress` nil draws the main line
// fully lit (no wipe). Set `wipeSource` and `isWipeRunning` to let the view
// pull the progress itself on a `CADisplayLink` (up to 120 Hz on ProMotion)
// while it is in a window; otherwise drive `progress` from outside.
import CoreText
import UIKit

final class NativeKaraokeLineView: UIView {
    struct Shadow: Equatable {
        var color: UIColor
        /// SwiftUI / Core Animation blur radius.
        var radius: CGFloat
        /// Points, y down (SwiftUI's `.shadow(x:y:)`).
        var offset: CGSize = .zero
    }

    struct Style: Equatable {
        var size: CGFloat
        var weight: UIFont.Weight = .regular
        var rounded = false
        var color: UIColor = .white
        var alignment: NSTextAlignment = .left
        /// How bright unsung characters are, relative to `color`.
        var unsungOpacity: CGFloat = KaraokeWipe.unsungLevel
        /// Furigana: size relative to the base text, opacity relative to `color`.
        var rubyScale: CGFloat = 0.5
        var rubyOpacity: CGFloat = 0.72
        var shadow: Shadow?
        /// Main-text line cap when it has to wrap; 0 for none.
        var maximumLines = 0

        var secondarySize: CGFloat = 15
        var secondaryWeight: UIFont.Weight = .regular
        var secondaryColor: UIColor = UIColor.white.withAlphaComponent(0.78)
        var secondaryShadow: Shadow?
        /// The line above (romaji) when it differs from `secondarySize` /
        /// `secondaryColor`.
        var aboveSize: CGFloat?
        var aboveColor: UIColor?
        /// Vertical gap between the main text and the secondary lines.
        var spacing: CGFloat = 5
    }

    struct Content: Equatable {
        /// The main line's runs; a single plain segment when there is no
        /// furigana. The wipe counts the segments' characters in order.
        var segments: [RubySegment]
        /// Drawn above the main text (romaji).
        var above: String?
        /// Drawn below the main text (translation).
        var below: String?

        init(segments: [RubySegment], above: String? = nil, below: String? = nil) {
            self.segments = segments
            self.above = above
            self.below = below
        }

        init(text: String, above: String? = nil, below: String? = nil) {
            self.init(segments: [RubySegment(text)], above: above, below: below)
        }

        var text: String { segments.map(\.text).joined() }
    }

    // MARK: Public state

    var style: Style { didSet { if style != oldValue { invalidateRendering() } } }
    private(set) var content: Content?
    /// Widest the text may lay out; the main line wraps beyond it.
    var maximumWidth: CGFloat = .greatestFiniteMagnitude {
        didSet { if maximumWidth != oldValue { invalidateRendering() } }
    }
    /// 0…1 through the main line's characters; nil draws it fully lit.
    var progress: Double? {
        didSet {
            guard progress != oldValue else { return }
            if (progress == nil) != (oldValue == nil) { applyWipeMode() }
            applyProgress()
        }
    }
    /// Pulled once per display frame while `isWipeRunning`.
    var wipeSource: (() -> Double?)? { didSet { updateDisplayLink() } }
    var isWipeRunning = false { didSet { if isWipeRunning != oldValue { updateDisplayLink() } } }

    /// The size the content needs at `maximumWidth`.
    var contentSize: CGSize { ensureLayout().size }

    /// Where the main text wraps in the current style (each line's first
    /// character).
    var lineBreaks: [Int] { ensureLayout().main?.lines.map(\.characters.lowerBound) ?? [] }

    override var intrinsicContentSize: CGSize { contentSize }

    // MARK: Layers

    private let aboveLayer = CALayer()
    private let belowLayer = CALayer()
    private let dimLayer = CALayer()
    private let litLayer = CALayer()
    private let dimMask = CALayer()
    private let litMask = CALayer()
    /// Per text line: lit, current and unsung rectangles in each mask.
    private var litBands: [(lit: CALayer, current: CALayer)] = []
    private var dimBands: [(unsung: CALayer, current: CALayer)] = []
    private var layoutCache: Layout?
    private var renderedScale: CGFloat = 0
    private var renderedBounds: CGSize = .zero
    private var appliedQuantum = -1
    private var displayLink: CADisplayLink?

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        for sublayer in [aboveLayer, dimLayer, litLayer, belowLayer] {
            sublayer.contentsGravity = .resize
            sublayer.actions = Self.noActions
            layer.addSublayer(sublayer)
        }
        dimMask.actions = Self.noActions
        litMask.actions = Self.noActions
        dimLayer.opacity = Float(style.unsungOpacity)
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { displayLink?.invalidate() }

    func setContent(_ content: Content?) {
        guard content != self.content else { return }
        self.content = content
        accessibilityLabel = content.map { [$0.above, $0.text.isEmpty ? "♪" : $0.text, $0.below].compactMap { $0 }.joined(separator: "\n") }
        invalidateRendering()
    }

    /// The size `content` needs in `style` at `maximumWidth`, without a view.
    static func size(for content: Content, style: Style, maximumWidth: CGFloat) -> CGSize {
        Layout(content: content, style: style, maximumWidth: maximumWidth, measureCharacters: false).size
    }

    // MARK: Layout and rendering

    private func invalidateRendering() {
        layoutCache = nil
        renderedScale = 0
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    @discardableResult
    private func ensureLayout() -> Layout {
        if let layoutCache { return layoutCache }
        let layout = content.map { Layout(content: $0, style: style, maximumWidth: maximumWidth, measureCharacters: true) }
            ?? Layout.empty
        layoutCache = layout
        return layout
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        render()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateDisplayLink()
        if window != nil, renderedScale != (window?.screen.scale ?? 0) {
            renderedScale = 0
            setNeedsLayout()
        }
    }

    /// Renders now rather than at the next layout pass (a line about to be
    /// animated into place should not appear blank for a frame).
    func renderIfNeeded() {
        render()
    }

    private func render() {
        let layout = ensureLayout()
        let scale = window?.screen.scale ?? traitCollection.displayScale
        let resolvedScale = scale > 0 ? scale : 3
        // Placement only depends on bounds; images only on layout + scale.
        guard renderedScale != resolvedScale || renderedBounds != bounds.size else { return }
        renderedBounds = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let width = layout.size.width
        let left = Self.alignedOffset(width, in: bounds.width, style.alignment)
        func place(_ layer: CALayer, _ block: Layout.Block?) {
            guard let block else {
                layer.isHidden = true
                return
            }
            layer.isHidden = false
            let blockLeft = left + Self.alignedOffset(block.textSize.width, in: width, style.alignment)
            layer.frame = CGRect(x: blockLeft - block.padding.left, y: block.top - block.padding.top,
                                 width: block.imageSize.width, height: block.imageSize.height)
        }
        place(aboveLayer, layout.above)
        place(dimLayer, layout.main)
        place(litLayer, layout.main)
        place(belowLayer, layout.below)

        if renderedScale != resolvedScale {
            renderedScale = resolvedScale
            aboveLayer.contents = layout.above.flatMap { $0.image(scale: resolvedScale) }
            belowLayer.contents = layout.below.flatMap { $0.image(scale: resolvedScale) }
            let main = layout.main.flatMap { $0.image(scale: resolvedScale) }
            dimLayer.contents = main
            litLayer.contents = main
            for sublayer in [aboveLayer, belowLayer, dimLayer, litLayer] { sublayer.contentsScale = resolvedScale }
            rebuildBands(for: layout)
        }
        applyWipeMode()
        applyProgress(force: true)
    }

    private static func alignedOffset(_ width: CGFloat, in total: CGFloat, _ alignment: NSTextAlignment) -> CGFloat {
        switch alignment {
        case .center: return ((total - width) / 2).rounded()
        case .right: return total - width
        default: return 0
        }
    }

    private func rebuildBands(for layout: Layout) {
        let lines = layout.main?.lines.count ?? 0
        func band() -> CALayer {
            let layer = CALayer()
            layer.backgroundColor = UIColor.black.cgColor
            layer.actions = Self.noActions
            return layer
        }
        if litBands.count != lines {
            litMask.sublayers?.forEach { $0.removeFromSuperlayer() }
            dimMask.sublayers?.forEach { $0.removeFromSuperlayer() }
            litBands = (0..<lines).map { _ in (band(), band()) }
            dimBands = (0..<lines).map { _ in (band(), band()) }
            for pair in litBands { litMask.addSublayer(pair.lit); litMask.addSublayer(pair.current) }
            for pair in dimBands { dimMask.addSublayer(pair.unsung); dimMask.addSublayer(pair.current) }
        }
        appliedQuantum = -1
    }

    private func applyWipeMode() {
        let wiping = progress != nil && layoutCache?.main != nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimLayer.opacity = Float(style.unsungOpacity)
        dimLayer.isHidden = !wiping
        dimLayer.mask = wiping ? dimMask : nil
        litLayer.mask = wiping ? litMask : nil
        CATransaction.commit()
        appliedQuantum = -1
    }

    /// Moves the mask rectangles. Steps finer than 1/1024 of the line are
    /// skipped: nothing on screen would move.
    private func applyProgress(force: Bool = false) {
        guard let progress, let main = layoutCache?.main, !main.spans.isEmpty, renderedScale > 0 else { return }
        let clamped = min(max(progress, 0), 1)
        let quantum = Int((clamped * 1024).rounded())
        guard force || quantum != appliedQuantum else { return }
        appliedQuantum = quantum
        let count = main.spans.count
        let position = clamped * Double(count)
        let full = min(Int(position.rounded(.down)), count)
        let fraction = CGFloat(position - Double(full))
        let width = main.imageSize.width

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimMask.frame = CGRect(origin: .zero, size: main.imageSize)
        litMask.frame = dimMask.frame
        for (index, line) in main.lines.enumerated() where index < litBands.count {
            let lit = litBands[index], dim = dimBands[index]
            let y = line.bandTop, height = line.bandHeight
            let litEnd: CGFloat, currentStart: CGFloat, currentEnd: CGFloat
            if full >= line.characters.upperBound {
                litEnd = width; currentStart = width; currentEnd = width
            } else if full < line.characters.lowerBound {
                litEnd = 0; currentStart = 0; currentEnd = 0
            } else {
                let span = main.spans[full]
                litEnd = span.lowerBound
                currentStart = span.lowerBound
                currentEnd = span.upperBound
            }
            lit.lit.frame = CGRect(x: 0, y: y, width: litEnd, height: height)
            lit.current.frame = CGRect(x: currentStart, y: y, width: currentEnd - currentStart, height: height)
            lit.current.opacity = Float(fraction)
            dim.current.frame = lit.current.frame
            dim.current.opacity = Float(1 - fraction)
            dim.unsung.frame = CGRect(x: currentEnd, y: y, width: max(width - currentEnd, 0), height: height)
        }
        CATransaction.commit()
    }

    // MARK: Display link

    private func updateDisplayLink() {
        let wanted = isWipeRunning && window != nil && wipeSource != nil
        if wanted, displayLink == nil {
            let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.step(_:)))
            // The wipe is the one thing moving on the page: let ProMotion run
            // it at full rate, and let the system drop to 30 under load.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else if !wanted, let link = displayLink {
            link.invalidate()
            displayLink = nil
        }
    }

    fileprivate func step() {
        guard let wipeSource else { return }
        progress = wipeSource()
    }

    /// `CADisplayLink` retains its target; the proxy breaks the cycle.
    private final class DisplayLinkProxy: NSObject {
        weak var view: NativeKaraokeLineView?
        init(_ view: NativeKaraokeLineView) { self.view = view }
        @objc func step(_ link: CADisplayLink) {
            guard let view else { link.invalidate(); return }
            view.step()
        }
    }

    private static let noActions: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(),
        "opacity": NSNull(), "hidden": NSNull(), "sublayers": NSNull(), "mask": NSNull(),
    ]
}

// MARK: - Text layout

private extension NativeKaraokeLineView {
    struct Layout {
        struct Line {
            /// Characters (not UTF-16 units) of the main text on this line.
            var characters: Range<Int>
            /// The mask band, in image coordinates (top-down).
            var bandTop: CGFloat
            var bandHeight: CGFloat
        }

        final class Block {
            let string: NSAttributedString
            /// The box Core Text lays the whole string out in.
            let frameSize: CGSize
            /// What is shown of it: `frameSize` cut to `maximumLines`.
            private(set) var textSize: CGSize
            let padding: UIEdgeInsets
            let shadow: Shadow?
            let maximumLines: Int
            /// Top of the text box within the view.
            var top: CGFloat = 0
            /// Main text only: per character, its x span in image coordinates.
            var spans: [ClosedRange<CGFloat>] = []
            var lines: [Line] = []

            var imageSize: CGSize {
                CGSize(width: ceil(textSize.width + padding.left + padding.right),
                       height: ceil(textSize.height + padding.top + padding.bottom))
            }

            init(string: NSAttributedString, maximumWidth: CGFloat, shadow: Shadow?, maximumLines: Int) {
                self.string = string
                self.shadow = shadow
                self.maximumLines = maximumLines
                let natural = RubyAttributedString.fittedSize(string, width: .greatestFiniteMagnitude)
                var size = CGSize(width: ceil(natural.width), height: ceil(natural.height))
                if size.width > maximumWidth, maximumWidth > 0 {
                    let wrapped = RubyAttributedString.fittedSize(string, width: maximumWidth)
                    size = CGSize(width: ceil(min(wrapped.width, maximumWidth)), height: ceil(wrapped.height))
                }
                // Room for the baked shadow (and glyph overhang) on every side.
                let blur = (shadow?.radius ?? 0) * 2 + 2
                padding = UIEdgeInsets(
                    top: blur + max(0, -(shadow?.offset.height ?? 0)),
                    left: blur + max(0, -(shadow?.offset.width ?? 0)),
                    bottom: blur + max(0, shadow?.offset.height ?? 0),
                    right: blur + max(0, shadow?.offset.width ?? 0))
                frameSize = size
                textSize = size
                if maximumLines > 0 { capLines() }
            }

            /// The text's frame, laid out in a box `frameSize` big.
            func frame() -> CTFrame {
                let framesetter = CTFramesetterCreateWithAttributedString(string)
                // A hair of extra width: Core Text wraps a line whose fitted
                // width was rounded to the point it needed exactly.
                let path = CGPath(rect: CGRect(x: 0, y: 0, width: frameSize.width + 0.5,
                                               height: frameSize.height), transform: nil)
                return CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, nil)
            }

            /// Trims the shown box to the first `maximumLines` lines.
            private func capLines() {
                let ctFrame = frame()
                let lines = CTFrameGetLines(ctFrame) as? [CTLine] ?? []
                guard lines.count > maximumLines else { return }
                var origins = [CGPoint](repeating: .zero, count: lines.count)
                CTFrameGetLineOrigins(ctFrame, CFRangeMake(0, 0), &origins)
                var descent: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[maximumLines - 1], nil, &descent, nil)
                let bottom = origins[maximumLines - 1].y - descent
                textSize = CGSize(width: frameSize.width, height: ceil(frameSize.height - bottom))
            }

            /// Character spans and line bands for the wipe.
            func measureCharacters() {
                let ctFrame = frame()
                let ctLines = CTFrameGetLines(ctFrame) as? [CTLine] ?? []
                var origins = [CGPoint](repeating: .zero, count: ctLines.count)
                CTFrameGetLineOrigins(ctFrame, CFRangeMake(0, 0), &origins)
                let visible = maximumLines > 0 ? min(maximumLines, ctLines.count) : ctLines.count

                // UTF-16 offset of each character of the base text.
                let text = string.string
                var offsets: [Int] = []
                var utf16 = 0
                for character in text {
                    offsets.append(utf16)
                    utf16 += character.utf16.count
                }
                offsets.append(utf16)

                let height = textSize.height
                var bands: [(top: CGFloat, bottom: CGFloat)] = []
                var spans = [ClosedRange<CGFloat>](repeating: 0...0, count: max(offsets.count - 1, 0))
                var lines: [Line] = []
                var characterCursor = 0
                for index in 0..<ctLines.count {
                    let line = ctLines[index]
                    let range = CTLineGetStringRange(line)
                    let end = range.location + range.length
                    var ascent: CGFloat = 0, descent: CGFloat = 0
                    let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
                    // Core Text is bottom-up within a `frameSize.height` box.
                    let top = frameSize.height - (origins[index].y + ascent)
                    let bottom = frameSize.height - (origins[index].y - descent)
                    let first = characterCursor
                    while characterCursor < offsets.count - 1, offsets[characterCursor] < end {
                        let start = offsets[characterCursor]
                        let next = offsets[characterCursor + 1]
                        let x0 = origins[index].x + CTLineGetOffsetForStringIndex(line, start, nil)
                        let x1 = next >= end
                            ? origins[index].x + lineWidth
                            : origins[index].x + CTLineGetOffsetForStringIndex(line, next, nil)
                        spans[characterCursor] = (padding.left + min(x0, x1))...(padding.left + max(x0, x1))
                        characterCursor += 1
                    }
                    if index < visible {
                        bands.append((top, bottom))
                        lines.append(Line(characters: first..<characterCursor, bandTop: 0, bandHeight: 0))
                    }
                }
                // Bands tile the image top to bottom, split halfway between lines.
                let imageHeight = ceil(height + padding.top + padding.bottom)
                for index in lines.indices {
                    let top = index == 0 ? 0
                        : padding.top + (bands[index - 1].bottom + bands[index].top) / 2
                    let bottom = index == lines.count - 1 ? imageHeight
                        : padding.top + (bands[index].bottom + bands[index + 1].top) / 2
                    lines[index].bandTop = top
                    lines[index].bandHeight = max(bottom - top, 0)
                }
                self.spans = spans
                self.lines = lines
            }

            func image(scale: CGFloat) -> CGImage? {
                let size = imageSize
                let pixelWidth = Int(ceil(size.width * scale)), pixelHeight = Int(ceil(size.height * scale))
                guard pixelWidth > 0, pixelHeight > 0,
                      let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                                              bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return nil }
                context.scaleBy(x: scale, y: scale)
                context.textMatrix = .identity
                if let shadow {
                    // Shadow geometry is in device space: scale it by hand, and
                    // flip the offset (Core Graphics is y-up).
                    context.setShadow(offset: CGSize(width: shadow.offset.width * scale,
                                                     height: -shadow.offset.height * scale),
                                      blur: shadow.radius * 2 * scale,
                                      color: shadow.color.cgColor)
                }
                // Text box anchored to the image's top (bottom-up context):
                // lines past `maximumLines` fall below the image and are cut.
                context.translateBy(x: padding.left, y: size.height - padding.top - frameSize.height)
                CTFrameDraw(frame(), context)
                return context.makeImage()
            }
        }

        var above: Block?
        var main: Block?
        var below: Block?
        var size: CGSize

        static let empty = Layout()

        private init() { size = .zero }

        init(content: Content, style: Style, maximumWidth: CGFloat, measureCharacters: Bool) {
            func secondary(_ text: String?, size: CGFloat, color: UIColor) -> Block? {
                guard let text, !text.isEmpty else { return nil }
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = style.alignment
                let font = NativeKaraokeLineView.font(size, style.secondaryWeight, style.rounded)
                let string = NSAttributedString(string: text, attributes: [
                    .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
                ])
                return Block(string: string, maximumWidth: maximumWidth, shadow: style.secondaryShadow,
                             maximumLines: style.maximumLines)
            }
            var alpha: CGFloat = 1
            style.color.getRed(nil, green: nil, blue: nil, alpha: &alpha)
            let ruby = RubyAttributedString.Style(
                size: style.size, weight: style.weight, color: style.color,
                rubyColor: style.color.withAlphaComponent(alpha * style.rubyOpacity),
                rubyScale: style.rubyScale, alignment: style.alignment, rounded: style.rounded)
            let segments = content.text.isEmpty ? [RubySegment("♪")] : content.segments
            let main = Block(string: RubyAttributedString.make(segments, style: ruby),
                             maximumWidth: maximumWidth, shadow: style.shadow,
                             maximumLines: style.maximumLines)
            if measureCharacters { main.measureCharacters() }
            above = secondary(content.above, size: style.aboveSize ?? style.secondarySize,
                              color: style.aboveColor ?? style.secondaryColor)
            self.main = main
            below = secondary(content.below, size: style.secondarySize, color: style.secondaryColor)

            var top: CGFloat = 0
            var width: CGFloat = 0
            for block in [above, main, below].compactMap({ $0 }) {
                if top > 0 { top += style.spacing }
                block.top = top
                top += block.textSize.height
                width = max(width, block.textSize.width)
            }
            size = CGSize(width: ceil(width), height: ceil(top))
        }
    }

    static func font(_ size: CGFloat, _ weight: UIFont.Weight, _ rounded: Bool) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard rounded, let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}
#endif
