#if os(macOS)
// The toolbar search field's suggestions (#238): as the text changes, a
// dropdown under the capsule lists what `SearchSuggestionsModel` finds —
// whole search terms, then songs, artists, albums and playlists in the
// service's order — and, first, 打开链接 when the text holds a link (#160).
// ↑/↓ move the highlight, Return picks it (or searches the text), Esc
// closes the list. A keyword searches, a song plays, the rest open their
// page. The list is a child panel that never takes key status, so typing
// stays in the field.
import AppKit
import Combine

@MainActor
final class SearchSuggestionsController {
    enum Entry: Equatable {
        case link(String)
        case keyword(String)
        case song(Track)
        case artist(ArtistSummary)
        case album(AlbumSummary)
        case playlist(PlaylistSummary)
    }

    /// Searches a submitted query (the field's own submit path).
    var onSearch: ((String) -> Void)?

    private weak var field: CapsuleSearchField?
    private let model: SearchSuggestionsModel
    private let panel: SuggestionsPanel
    private let listView = SuggestionsListView()
    private var entries: [Entry] = []
    private var highlighted: Int? {
        didSet { listView.highlighted = highlighted }
    }
    private var bag = CancellableBag()
    private var windowObservers: [NSObjectProtocol] = []

    static let width: CGFloat = 340
    private static let maxKeywords = 6

    convenience init(field: CapsuleSearchField) {
        self.init(field: field, model: SearchSuggestionsModel())
    }

    init(field: CapsuleSearchField, model: SearchSuggestionsModel) {
        self.field = field
        self.model = model
        panel = SuggestionsPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .utilityWindow
        let glass = GlassBackgroundView(shape: .rounded(12))
        glass.contentView.addPinned(listView)
        panel.contentView = glass
        listView.onPick = { [weak self] index in self?.pick(index) }
        listView.onHover = { [weak self] index in self?.highlighted = index }

        field.onTextChange = { [weak self] text in self?.textChanged(text) }
        field.onFocusChange = { [weak self] focused in
            if !focused { self?.hide() }
        }
        field.commandHandler = { [weak self] selector in self?.handle(selector) ?? false }

        model.$suggestions.combineLatest(model.$suggestionsQuery)
            .sinkOnMain { [weak self] suggestions, query in
                DispatchQueue.main.async { self?.rebuild() }
            }
            .store(in: &bag)
    }

    // MARK: Input

    private func textChanged(_ text: String) {
        model.query = text
        highlighted = nil
        rebuild()
    }

    private func handle(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            guard panel.isVisible, !entries.isEmpty else { return false }
            highlighted = min((highlighted ?? -1) + 1, entries.count - 1)
            listView.scrollToHighlight()
            return true
        case #selector(NSResponder.moveUp(_:)):
            guard panel.isVisible, !entries.isEmpty else { return false }
            highlighted = highlighted.map { $0 > 0 ? $0 - 1 : nil } ?? nil
            listView.scrollToHighlight()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if panel.isVisible, let highlighted {
                pick(highlighted)
                return true
            }
            let trimmed = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, MusicLinkOpener.containsLink(trimmed) {
                finish()
                MusicLinkOpener.open(text: trimmed)
                return true
            }
            hide()
            return false
        case #selector(NSResponder.cancelOperation(_:)):
            guard panel.isVisible else { return false }
            hide()
            return true
        default:
            return false
        }
    }

    // MARK: Entries

    private func rebuild() {
        let trimmed = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        var next: [Entry] = []
        if !trimmed.isEmpty, MusicLinkOpener.containsLink(trimmed) {
            next.append(.link(trimmed))
        } else if !trimmed.isEmpty, model.suggestionsQuery == trimmed {
            let suggestions = model.suggestions
            var keywords = Array(suggestions.keywords.prefix(Self.maxKeywords))
            if !keywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                keywords.insert(trimmed, at: 0)
                keywords = Array(keywords.prefix(Self.maxKeywords))
            }
            next += keywords.map(Entry.keyword)
            for category in suggestions.order {
                switch category {
                case .songs: next += suggestions.songs.prefix(4).map(Entry.song)
                case .artists: next += suggestions.artists.prefix(3).map(Entry.artist)
                case .albums: next += suggestions.albums.prefix(3).map(Entry.album)
                case .playlists: next += suggestions.playlists.prefix(3).map(Entry.playlist)
                }
            }
        } else if !trimmed.isEmpty {
            // Until the lookup answers, offer the text itself.
            next.append(.keyword(trimmed))
        }
        if next != entries {
            entries = next
            if let highlighted, highlighted >= entries.count { self.highlighted = nil }
            listView.setEntries(entries)
            listView.highlighted = highlighted
        }
        if entries.isEmpty || !(field?.window?.isKeyWindow ?? false) || field?.stringValue.isEmpty == true {
            hide()
        } else {
            show()
        }
    }

    private func pick(_ index: Int) {
        guard entries.indices.contains(index) else { return }
        let entry = entries[index]
        finish()
        switch entry {
        case .link(let text):
            MusicLinkOpener.open(text: text)
        case .keyword(let keyword):
            field?.stringValue = keyword
            onSearch?(keyword)
        case .song(let track):
            // Suggested songs come without artwork: play the full song.
            MusicLinkOpener.playSong(id: track.id)
        case .artist(let artist):
            AppRouter.shared.open(.artist(artist.id))
        case .album(let album):
            AppRouter.shared.open(.album(album.id))
        case .playlist(let playlist):
            AppRouter.shared.open(.playlist(playlist.id))
        }
    }

    /// Done with the list: hide it and give up focus, as a search does.
    private func finish() {
        hide()
        field?.resignFocus()
    }

    // MARK: Panel

    private func show() {
        guard let field, let window = field.window else { return }
        let height = min(listView.contentHeight + 12, maxHeight(in: window))
        let capsule = field.convert(field.capsuleFrame, to: nil)
        let onScreen = window.convertToScreen(capsule)
        let frame = NSRect(x: onScreen.maxX - Self.width, y: onScreen.minY - 6 - height,
                           width: Self.width, height: height)
        panel.setFrame(frame, display: true)
        if panel.parent == nil {
            window.addChildWindow(panel, ordered: .above)
            observe(window)
        }
        if !panel.isVisible { panel.orderFront(nil) }
    }

    private func maxHeight(in window: NSWindow) -> CGFloat {
        let visible = window.screen?.visibleFrame ?? window.frame
        let fieldBottom = field.map { window.convertToScreen($0.convert($0.capsuleFrame, to: nil)).minY } ?? visible.maxY
        return max(120, min(520, fieldBottom - visible.minY - 16))
    }

    private func hide() {
        guard panel.isVisible || panel.parent != nil else { return }
        // Cancel the lookup and leave queued rebuilds with no query to show.
        // The field keeps its text for submission and further editing.
        model.query = ""
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        highlighted = nil
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
    }

    private func observe(_ window: NSWindow) {
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.willStartLiveResizeNotification,
                     NSWindow.didMiniaturizeNotification] {
            windowObservers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            })
        }
    }

    #if DEBUG
    /// Types `text` as if into the field (debug hook).
    func debugType(_ text: String) {
        field?.window?.makeFirstResponder(nil)
        field?.stringValue = text
        textChanged(text)
    }

    func debugMove(down: Bool) {
        _ = handle(down ? #selector(NSResponder.moveDown(_:)) : #selector(NSResponder.moveUp(_:)))
    }

    var debugPanel: NSWindow { panel }

    /// Shows the list even though the field is not focused (snapshots).
    func debugShow() {
        guard !entries.isEmpty, let field, let window = field.window else { return }
        let height = min(listView.contentHeight + 12, maxHeight(in: window))
        let capsule = window.convertToScreen(field.convert(field.capsuleFrame, to: nil))
        panel.setFrame(NSRect(x: capsule.maxX - Self.width, y: capsule.minY - 6 - height, width: Self.width,
                              height: height), display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }
    #endif
}

/// Never key: the search field keeps typing focus while the list is up.
private final class SuggestionsPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - List

private final class SuggestionsListView: NSView {
    var onPick: ((Int) -> Void)?
    var onHover: ((Int?) -> Void)?
    var highlighted: Int? {
        didSet {
            for (index, row) in rows.enumerated() { row.isPicked = index == highlighted }
        }
    }

    private let scrollView = NSScrollView()
    private let document = FlippedView()
    private var rows: [SuggestionRow] = []
    private var headers: [NSTextField] = []
    private(set) var contentHeight: CGFloat = 0

    private static let rowHeight: CGFloat = 32
    private static let richRowHeight: CGFloat = 42
    private static let headerHeight: CGFloat = 24

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollView.documentView = document
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        addPinned(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setEntries(_ entries: [SearchSuggestionsController.Entry]) {
        rows.forEach { $0.removeFromSuperview() }
        headers.forEach { $0.removeFromSuperview() }
        rows = []
        headers = []
        var y: CGFloat = 0
        var lastGroup: String?
        let width = SearchSuggestionsController.width
        for (index, entry) in entries.enumerated() {
            let group = Self.group(of: entry)
            if let group, group != lastGroup {
                let header = NSTextField.label(group, font: .systemFont(ofSize: 11, weight: .semibold),
                                               color: .tertiaryLabelColor)
                header.translatesAutoresizingMaskIntoConstraints = true
                header.frame = NSRect(x: 16, y: y + 8, width: width - 32, height: 14)
                document.addSubview(header)
                headers.append(header)
                y += Self.headerHeight
            }
            lastGroup = group
            let row = SuggestionRow(entry: entry)
            let height = row.hasSubtitle ? Self.richRowHeight : Self.rowHeight
            row.frame = NSRect(x: 6, y: y, width: width - 12, height: height)
            row.onPress = { [weak self] in self?.onPick?(index) }
            row.onHoverChange = { [weak self] hovering in if hovering { self?.onHover?(index) } }
            document.addSubview(row)
            rows.append(row)
            y += height
        }
        contentHeight = y
        document.frame = NSRect(x: 0, y: 0, width: width, height: y)
    }

    func scrollToHighlight() {
        guard let highlighted, rows.indices.contains(highlighted) else { return }
        document.scrollToVisible(rows[highlighted].frame.insetBy(dx: 0, dy: -6))
    }

    private static func group(of entry: SearchSuggestionsController.Entry) -> String? {
        switch entry {
        case .link, .keyword: return nil
        case .song: return String(localized: "单曲")
        case .artist: return String(localized: "歌手")
        case .album: return String(localized: "专辑")
        case .playlist: return String(localized: "歌单")
        }
    }
}

private final class SuggestionRow: PressableControl {
    var isPicked = false { didSet { updateFill() } }
    let hasSubtitle: Bool

    private let icon = NSImageView()
    private let artwork = ArtworkImageView(cornerRadius: 4)
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 13))
    private let subtitleLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)

    init(entry: SearchSuggestionsController.Entry) {
        var subtitle: String?
        var symbol = "magnifyingglass"
        var imageURL: URL?
        var circular = false
        let title: String
        switch entry {
        case .link:
            title = String(localized: "打开链接")
            subtitle = Self.linkSummary(entry)
            symbol = "link"
        case .keyword(let keyword):
            title = keyword
        case .song(let track):
            title = track.name
            subtitle = track.artistNames
            symbol = "music.note"
        case .artist(let artist):
            title = artist.name
            symbol = "person"
            imageURL = artist.picUrl?.resizedImageURL(80)
            circular = true
        case .album(let album):
            title = album.name
            subtitle = album.artistName
            symbol = "square.stack"
            imageURL = album.picUrl?.resizedImageURL(80)
        case .playlist(let playlist):
            title = playlist.name
            subtitle = playlist.trackCount > 0 ? String(localized: "\(playlist.trackCount) 首") : nil
            symbol = "music.note.list"
            imageURL = playlist.coverURL?.resizedImageURL(80)
        }
        hasSubtitle = subtitle?.isEmpty == false
        super.init(frame: .zero)
        pressScale = 1
        pressedOpacity = 0.85
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        icon.image = NSImage.symbol(symbol, pointSize: 12, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleNone
        artwork.url = imageURL
        artwork.isCircular = circular
        artwork.animatesReveal = false
        artwork.isHidden = imageURL == nil
        icon.isHidden = imageURL != nil
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = !hasSubtitle
        for view in [icon, artwork, titleLabel, subtitleLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        setAccessibilityLabel(hasSubtitle ? "\(title), \(subtitle ?? "")" : title)
        setAccessibilityIdentifier("searchSuggestion")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func linkSummary(_ entry: SearchSuggestionsController.Entry) -> String? {
        guard case .link(let text) = entry else { return nil }
        guard let link = MusicLinkOpener.immediateLink(in: text) else { return String(localized: "分享链接") }
        switch link {
        case .song: return String(localized: "单曲")
        case .playlist: return String(localized: "歌单")
        case .album: return String(localized: "专辑")
        case .artist: return String(localized: "歌手")
        case .radio: return String(localized: "播客")
        case .program: return String(localized: "播客节目")
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        let height = bounds.height
        let leadingBox = NSRect(x: 10, y: (height - 26) / 2, width: 26, height: 26)
        icon.frame = leadingBox
        artwork.frame = leadingBox
        let x = leadingBox.maxX + 10
        let width = max(0, bounds.width - x - 10)
        titleLabel.sizeToFit()
        let titleHeight = titleLabel.frame.height
        if hasSubtitle {
            subtitleLabel.sizeToFit()
            let total = titleHeight + 1 + subtitleLabel.frame.height
            let top = (height - total) / 2
            titleLabel.frame = NSRect(x: x, y: top, width: width, height: titleHeight)
            subtitleLabel.frame = NSRect(x: x, y: top + titleHeight + 1, width: width,
                                         height: subtitleLabel.frame.height)
        } else {
            titleLabel.frame = NSRect(x: x, y: (height - titleHeight) / 2, width: width, height: titleHeight)
        }
    }

    override func hoverDidChange() { updateFill() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() {
        layer?.backgroundColor = isPicked || isHovering
            ? resolvedCGColor(NativeTheme.accent.withAlphaComponent(isPicked ? 0.16 : 0.08))
            : NSColor.clear.cgColor
    }
}
#endif
