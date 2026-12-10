#if os(macOS)
// The regular now-playing page's right column, natively:
//
// - `RegularColumnSwitchView`: 歌词 | 评论 above the column (`RegularColumnSwitch`).
// - The comments themselves are `SongCommentsViewController(track:style:.embedded)`
//   (`RegularCommentsPanel`): add it as a child controller below the switch
//   (the SwiftUI page left 52pt above the list for the switch, and 8pt of
//   horizontal padding), make a new one per song (`.id(track.id)`), and set
//   `isActive = true` when the 评论 page is shown so the first page loads.
import AppKit

final class RegularColumnSwitchView: NSView {
    var selection: RegularColumnPage = .lyrics {
        didSet { if selection != oldValue { update(animated: true) } }
    }
    /// Called when a segment is clicked (after `selection` changes).
    var onChange: ((RegularColumnPage) -> Void)?

    private let thumb = NSView()
    private let lyricsButton = SegmentButton(title: String(localized: "歌词"))
    private let commentsButton = SegmentButton(title: String(localized: "评论"))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.1).cgColor
        thumb.wantsLayer = true
        thumb.layer?.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
        addSubview(thumb)
        for (button, page) in [(lyricsButton, RegularColumnPage.lyrics), (commentsButton, .comments)] {
            button.onPress = { [weak self] in
                guard let self, self.selection != page else { return }
                self.selection = page
                self.onChange?(page)
            }
            addSubview(button)
        }
        setAccessibilityElement(false)
        update(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        let a = lyricsButton.fittingWidth, b = commentsButton.fittingWidth
        return NSSize(width: 3 + a + 2 + b + 3, height: 3 + SegmentButton.height + 3)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        lyricsButton.frame = NSRect(x: 3, y: 3, width: lyricsButton.fittingWidth, height: SegmentButton.height)
        commentsButton.frame = NSRect(x: lyricsButton.frame.maxX + 2, y: 3, width: commentsButton.fittingWidth,
                                      height: SegmentButton.height)
        layoutThumb()
    }

    private func layoutThumb() {
        let target = selection == .lyrics ? lyricsButton.frame : commentsButton.frame
        thumb.frame = target
        thumb.layer?.cornerRadius = target.height / 2
    }

    private func update(animated: Bool) {
        lyricsButton.isSelected = selection == .lyrics
        commentsButton.isSelected = selection == .comments
        if animated, !MacMotion.reduceMotion {
            MacMotion.animate(duration: 0.2, timing: CAMediaTimingFunction(name: .easeInEaseOut)) {
                self.thumb.animator().frame = self.selection == .lyrics ? self.lyricsButton.frame
                                                                        : self.commentsButton.frame
            }
        } else {
            needsLayout = true
        }
    }

    private final class SegmentButton: PressableControl {
        static let height: CGFloat = 16 + 12
        var isSelected = false {
            didSet {
                label.textColor = NSColor(white: 1, alpha: isSelected ? 0.95 : 0.55)
                setAccessibilitySelected(isSelected)
            }
        }
        private let label: NSTextField

        var fittingWidth: CGFloat { ceil(label.intrinsicContentSize.width) + 28 }

        init(title: String) {
            label = NSTextField.label(title, font: .systemFont(ofSize: 13, weight: .semibold),
                                      color: NSColor(white: 1, alpha: 0.55))
            super.init(frame: .zero)
            pressScale = 1
            pressedOpacity = 0.8
            label.translatesAutoresizingMaskIntoConstraints = true
            addSubview(label)
            setAccessibilityLabel(title)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            label.sizeToFit()
            label.frame.origin = NSPoint(x: (bounds.width - label.frame.width) / 2,
                                         y: (bounds.height - label.frame.height) / 2)
        }
    }
}
#endif
