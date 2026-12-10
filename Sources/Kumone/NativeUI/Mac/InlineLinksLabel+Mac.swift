#if os(macOS)
// `InlineLinksLabel` — one line of text made of clickable segments, as the
// SwiftUI rows drew `Button`s inline: "歌手 A / 歌手 B" where each name opens
// its artist, or an album name. Draws itself (no subviews, cheap to reuse in
// table cells), truncates with an ellipsis, and exposes each linked segment
// to VoiceOver as a button.
import AppKit

final class InlineLinksLabel: NSView {
    struct Segment {
        let text: String
        var accessibilityLabel: String?
        var action: (() -> Void)?
    }

    var font: NSFont = .systemFont(ofSize: 11.5) { didSet { rebuild() } }
    var textColor: NSColor = .secondaryLabelColor { didSet { rebuild() } }
    var separator = " / "
    var segments: [Segment] = [] { didSet { rebuild() } }

    private var attributed = NSAttributedString()
    /// Each segment's horizontal span in the unclipped line.
    private var spans: [(range: Range<CGFloat>, index: Int)] = []
    private var pressedIndex: Int?
    private var naturalWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { false }

    /// The width the whole line needs.
    var intrinsicWidth: CGFloat { naturalWidth }

    var lineHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) }

    private func rebuild() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor,
                                                         .paragraphStyle: paragraph]
        let text = NSMutableAttributedString()
        spans = []
        var x: CGFloat = 0
        for (index, segment) in segments.enumerated() {
            if index > 0 {
                let piece = NSAttributedString(string: separator, attributes: attributes)
                text.append(piece)
                x += piece.size().width
            }
            let piece = NSAttributedString(string: segment.text, attributes: attributes)
            text.append(piece)
            let width = piece.size().width
            if segment.action != nil { spans.append((x..<(x + width), index)) }
            x += width
        }
        naturalWidth = ceil(x)
        attributed = text
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let height = lineHeight
        let rect = NSRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
        attributed.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // MARK: Clicks

    private func segmentIndex(at point: NSPoint) -> Int? {
        // Past the visible width the text is cut off; nothing to click there.
        guard point.x <= min(bounds.width, naturalWidth) else { return nil }
        return spans.first { $0.range.contains(point.x) }?.index
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local), segmentIndex(at: local) != nil else { return nil }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressedIndex = segmentIndex(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedIndex = nil }
        guard let pressed = pressedIndex,
              segmentIndex(at: convert(event.locationInWindow, from: nil)) == pressed else { return }
        segments[pressed].action?()
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { spans.isEmpty }
    override func accessibilityRole() -> NSAccessibility.Role? { spans.isEmpty ? .staticText : .group }
    override func accessibilityLabel() -> String? { attributed.string }

    override func accessibilityChildren() -> [Any]? {
        guard !spans.isEmpty else { return nil }
        return spans.map { span -> NSAccessibilityElement in
            let segment = segments[span.index]
            let element = SegmentElement(action: segment.action)
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(segment.accessibilityLabel ?? segment.text)
            element.setAccessibilityParent(self)
            let frame = NSRect(x: span.range.lowerBound, y: 0, width: span.range.upperBound - span.range.lowerBound,
                               height: bounds.height).intersection(bounds)
            element.setAccessibilityFrameInParentSpace(frame)
            return element
        }
    }
}

private final class SegmentElement: NSAccessibilityElement {
    let action: (() -> Void)?
    init(action: (() -> Void)?) {
        self.action = action
        super.init()
    }
    override func accessibilityPerformPress() -> Bool {
        guard let action else { return false }
        MainActor.assumeIsolated { action() }
        return true
    }
}
#endif
