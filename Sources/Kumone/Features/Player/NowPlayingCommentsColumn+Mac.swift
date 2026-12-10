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

/// 歌词 | 评论: the shared `GlassSegmentedControl` (large), always on the
/// dark now-playing backdrop.
final class RegularColumnSwitchView: NSView {
    var selection: RegularColumnPage = .lyrics {
        didSet { control.selectedSegment = selection == .lyrics ? 0 : 1 }
    }
    /// Called when a segment is clicked (after `selection` changes).
    var onChange: ((RegularColumnPage) -> Void)?

    private let control = GlassSegmentedControl(titles: [String(localized: "歌词"), String(localized: "评论")],
                                                controlSize: .large)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .darkAqua)
        control.onChange = { [weak self] index in
            guard let self else { return }
            let page: RegularColumnPage = index == 0 ? .lyrics : .comments
            guard page != self.selection else { return }
            self.selection = page
            self.onChange?(page)
        }
        control.setAccessibilityLabel(String(localized: "歌词或评论"))
        control.setAccessibilityIdentifier("nowPlayingColumnSwitch")
        addSubview(control)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { control.intrinsicContentSize }

    override func layout() {
        super.layout()
        control.frame = bounds
    }
}
#endif
