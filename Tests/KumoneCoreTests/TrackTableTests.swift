#if os(macOS)
import AppKit
import Testing
@testable import KumoneCore

/// The native song list (`TrackListController`): the page header scrolls as
/// the first row and its footer as the last, song rows keep a fixed height,
/// and content updates leave the chrome and the scroll position alone.
@Suite("Native song-list geometry")
@MainActor
struct TrackTableTests {
    private let songHeight = TrackRowStyle.full.desktopRowHeight + 1

    @Test func offscreenHeaderRetainsItsHeightAcrossContentUpdates() throws {
        let list = makeList(header: 246)
        list.setTracks(tracks(1_200))
        let table = try #require(list.scrollView.documentView as? NSTableView)
        table.scrollRowToVisible(1_200)
        table.layoutSubtreeIfNeeded()
        let lastSong = table.rect(ofRow: 1_200)
        #expect(lastSong.height == songHeight)
        #expect(table.rect(ofRow: 0).height == 246)

        list.scrollView.contentView.scroll(to: NSPoint(x: 0, y: lastSong.minY - 500))
        let offset = list.scrollView.contentView.bounds.origin
        list.setTracks(tracks(1_200))
        table.layoutSubtreeIfNeeded()
        #expect(table.rect(ofRow: 1_200) == lastSong)
        #expect(list.scrollView.contentView.bounds.origin == offset)
    }

    @Test func filteringKeepsHeaderAndFooterHeightsIncludingEmptyResults() throws {
        let list = makeList(header: 246, footer: 100)
        let table = try #require(list.scrollView.documentView as? NSTableView)
        let footerHeight = table.rect(ofRow: 1).height
        for count in [1_200, 2, 0, 90] {
            list.setTracks(tracks(count))
            #expect(table.numberOfRows == count + 2)
            #expect(table.rect(ofRow: 0).height == 246)
            if count > 0 { #expect(table.rect(ofRow: count).height == songHeight) }
            let footer = table.rect(ofRow: count + 1)
            if count == 0 { #expect(footer.minY == 246) }
            #expect(footer.height == footerHeight)
        }
        // The footer row carries the player clearance after its content.
        #expect(footerHeight == 100 + list.bottomClearance)
    }

    @Test func filteringKeepsTheHeaderSearchFieldEditing() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let header = FixedHeightView(height: 246)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 22))
        header.addSubview(field)
        let list = makeList(footer: 40, headerView: header)
        window.contentView = list.view
        list.setTracks(tracks(1_200))
        let table = try #require(list.scrollView.documentView as? NSTableView)
        table.layoutSubtreeIfNeeded()
        #expect(window.makeFirstResponder(field))
        field.stringValue = "abc"
        field.currentEditor()?.selectedRange = NSRange(location: 3, length: 0)

        for count in [2, 0, 90, 1_200] {
            list.setTracks(tracks(count))
            table.layoutSubtreeIfNeeded()
            #expect(field.currentEditor() != nil)
            #expect(window.firstResponder === field.currentEditor())
            // Still typing at the end, not with the text selected.
            #expect(field.currentEditor()?.selectedRange == NSRange(location: 3, length: 0))
            // The footer moved to a row that may have shown a song before.
            if count < 10 {
                let footer = table.view(atColumn: 0, row: count + 1, makeIfNecessary: false)
                #expect(footer != nil)
                #expect(!(footer is TrackRowView))
            }
        }
    }

    @Test func contentSizedChromeUpdatesWithoutChangingSongHeights() throws {
        let header = FixedHeightView(height: 220)
        let footer = FixedHeightView(height: 80)
        let list = makeList(headerView: header, footerView: footer)
        list.setTracks(tracks(30))
        let table = try #require(list.scrollView.documentView as? NSTableView)
        #expect(table.rect(ofRow: 0).height == 220)
        #expect(table.rect(ofRow: 31).height == 80 + list.bottomClearance)
        header.height = 60
        footer.height = 320
        list.headerDidChange()
        list.footerDidChange()
        #expect(table.rect(ofRow: 0).height == 60)
        #expect(table.rect(ofRow: 31).height == 320 + list.bottomClearance)
        #expect(table.rect(ofRow: 1).height == songHeight)
    }

    @Test func wrappedHeaderAdaptsToWindowWidth() throws {
        let label = WrappingLabel(wrappingLabelWithString: String(repeating: "An artist and a long album description. ",
                                                                  count: 12))
        label.font = .systemFont(ofSize: 14)
        let list = makeList(headerView: label, insets: NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24))
        list.setTracks(tracks(1))
        let table = try #require(list.scrollView.documentView as? NSTableView)
        list.view.layoutSubtreeIfNeeded()
        let wideHeight = table.rect(ofRow: 0).height
        list.view.frame.size.width = 300
        list.view.needsLayout = true
        list.view.layoutSubtreeIfNeeded()
        #expect(table.rect(ofRow: 0).height > wideHeight)
        #expect(table.rect(ofRow: 1).height == songHeight)
    }

    // MARK: Fixtures

    private func makeList(header: CGFloat? = nil, footer: CGFloat? = nil, headerView: NSView? = nil,
                          footerView: NSView? = nil, insets: NSEdgeInsets = NSEdgeInsets()) -> TrackListController {
        let list = TrackListController(style: .full)
        list.view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        list.view.layoutSubtreeIfNeeded()
        list.setHeader(headerView ?? header.map(FixedHeightView.init(height:)), insets: insets)
        list.setFooter(footerView ?? footer.map(FixedHeightView.init(height:)))
        return list
    }

    private func tracks(_ count: Int) -> [Track] {
        (0..<count).map { index in
            Track(id: index + 1, name: "Song \(index)", artists: [ArtistRef(id: 1, name: "Artist")],
                  album: AlbumRef(id: 1, name: "Album", picUrl: nil), durationMS: 180_000)
        }
    }

    /// Wraps at the width it is laid out at, as the pages' description labels do.
    private final class WrappingLabel: NSTextField {
        override func layout() {
            super.layout()
            if abs(preferredMaxLayoutWidth - bounds.width) > 0.5 { preferredMaxLayoutWidth = bounds.width }
        }
    }

    /// Chrome of a set height, like a page header measured by Auto Layout.
    private final class FixedHeightView: NSView {
        var height: CGFloat { didSet { invalidateIntrinsicContentSize() } }

        init(height: CGFloat) {
            self.height = height
            super.init(frame: NSRect(x: 0, y: 0, width: 100, height: height))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: height) }
    }
}
#endif
