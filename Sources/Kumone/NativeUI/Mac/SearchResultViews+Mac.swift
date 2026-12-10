#if os(macOS)
// The search page's 综合 rows:
//
// - `SearchSongsItem`: the first songs as an embedded `TrackListController`.
// - `SearchSectionHeaderView`: `SectionHeader` — title2 semibold title with
//   an optional chevron that nudges on hover.
//
// Cards are the browse ones (`CoverCardItem`, `CenteredCoverCardItem`,
// `ArtistCardItem` with `.search` metrics); the 单曲 tab is the shared
// `TrackListController`.
import AppKit
import Combine

// MARK: - Section header

final class SearchSectionHeaderView: NSView, NSCollectionViewElement {
    static let kind = "search.sectionHeader"
    static let identifier = NSUserInterfaceItemIdentifier("SearchSectionHeaderView")

    var onPress: (() -> Void)? { didSet { updateChevron() } }

    private let control = PressableControl()
    private let label = NSTextField.label(font: .systemFont(ofSize: 17, weight: .semibold))
    private let chevron = NSImageView()
    private let trailingStack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        control.pressScale = 1
        control.pressedOpacity = 0.8
        control.translatesAutoresizingMaskIntoConstraints = false
        addSubview(control)
        chevron.image = NSImage.symbol("chevron.right", pointSize: 13, weight: .semibold)
        chevron.contentTintColor = .tertiaryLabelColor
        chevron.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(label)
        control.addSubview(chevron)
        trailingStack.orientation = .horizontal
        trailingStack.spacing = 8
        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trailingStack)
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: leadingAnchor),
            control.topAnchor.constraint(equalTo: topAnchor),
            control.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.leadingAnchor.constraint(equalTo: control.leadingAnchor),
            label.centerYAnchor.constraint(equalTo: control.centerYAnchor),
            chevron.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4),
            chevron.centerYAnchor.constraint(equalTo: label.centerYAnchor, constant: 1),
            control.trailingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 4),
            trailingStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailingStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingStack.leadingAnchor.constraint(greaterThanOrEqualTo: control.trailingAnchor, constant: 8),
        ])
        control.onPress = { [weak self] in self?.onPress?() }
        control.onHoverChange = { [weak self] hovering in
            guard let self, self.onPress != nil else { return }
            MacMotion.animate(duration: MacMotion.quick.duration, timing: MacMotion.quick.timing) {
                self.chevron.layer?.transform = CATransform3DMakeTranslation(hovering ? 2 : 0, 0, 0)
            }
        }
        chevron.wantsLayer = true
        updateChevron()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, accessories: [NSView] = [], onPress: (() -> Void)?) {
        label.stringValue = title
        control.setAccessibilityLabel(title)
        trailingStack.setViews(accessories, in: .trailing)
        self.onPress = onPress
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onPress = nil
        trailingStack.setViews([], in: .trailing)
    }

    private func updateChevron() {
        chevron.isHidden = onPress == nil
        control.isEnabled = onPress != nil
        control.alphaValue = 1
        control.setAccessibilityRole(onPress == nil ? .staticText : .button)
    }
}

// MARK: - Songs (综合)

/// The 综合 tab's first songs as the shared `TrackListController` (the
/// rows, hover, menus, likes and downloads every song list has), embedded:
/// the page scrolls, not the list. Height: `height(rows:)`.
final class SearchSongsItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("SearchSongsItem")

    /// A song row of the list.
    static let rowHeight = TrackRowStyle.full.desktopRowHeight + 1

    /// The item's height for `rows` songs (the list's 1pt header and footer rows included).
    static func height(rows: Int) -> CGFloat { CGFloat(rows) * rowHeight + 2 }

    let list = TrackListController(style: .full)

    override func loadView() {
        view = FlippedView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        list.isEmbedded = true
        list.source = .none
        addChild(list)
        list.view.frame = view.bounds
        list.view.autoresizingMask = [.width, .height]
        view.addSubview(list.view)
    }

    /// The songs shown, and the whole result list they play from.
    func configure(songs: [Track], queue: [Track]) {
        list.setTracks(songs, queue: queue)
    }
}
#endif
