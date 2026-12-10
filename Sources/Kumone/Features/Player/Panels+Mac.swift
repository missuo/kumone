#if os(macOS)
// The main window's right-hand panels, native (`LyricsPanel`, `QueuePanel`):
//
// - `LyricsPanelViewController`: 320pt glass panel — 歌词 header with the
//   contributor and a close button, then the shared `LyricsListView` (panel
//   metrics) or the instrumental / loading / empty state.
// - `QueuePanelViewController`: the queue — handoff sessions from other
//   devices, 正在播放, 即将播放 (first 100) — as a diffable table. `.panel`
//   is the 340pt material panel with a close button; `.popover` is the same
//   list for the now-playing page's queue button (#187).
import AppKit
import Combine

// MARK: - Shared pieces

/// `EmptyStateView`: a large tertiary symbol over a headline and subtitle.
final class PanelEmptyStateView: FlippedView {
    private let icon = NSImageView()
    private let title: NSTextField
    private let subtitle: NSTextField?

    init(symbol: String, title: String, subtitle: String? = nil) {
        self.title = NSTextField.label(title, font: .preferredFont(forTextStyle: .headline))
        self.subtitle = subtitle.map {
            NSTextField.label($0, font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabelColor)
        }
        super.init(frame: .zero)
        icon.image = NSImage.symbol(symbol, pointSize: 40)
        icon.contentTintColor = .tertiaryLabelColor
        icon.imageScaling = .scaleNone
        addSubview(icon)
        for label in [self.title, self.subtitle].compactMap({ $0 }) {
            label.translatesAutoresizingMaskIntoConstraints = true
            label.alignment = .center
            addSubview(label)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let iconHeight = icon.image?.size.height ?? 40
        let titleHeight = title.textSize.height
        let subtitleHeight = subtitle.map { ceil($0.intrinsicContentSize.height) } ?? 0
        let total = iconHeight + 12 + titleHeight + (subtitle == nil ? 0 : 12 + subtitleHeight)
        var y = ((bounds.height - total) / 2).rounded()
        icon.frame = NSRect(x: 0, y: y, width: bounds.width, height: iconHeight)
        y += iconHeight + 12
        title.frame = NSRect(x: 0, y: y, width: bounds.width, height: titleHeight)
        y += titleHeight + 12
        subtitle?.frame = NSRect(x: 0, y: y, width: bounds.width, height: subtitleHeight)
    }
}

/// The panels' 22pt close circle.
private final class PanelCloseButton: PressableControl {
    private let icon = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.image = NSImage.symbol("xmark", pointSize: 11, weight: .semibold)
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleNone
        addSubview(icon)
        layer?.cornerRadius = 11
        setAccessibilityLabel(String(localized: "关闭"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        icon.frame = bounds
        layer?.backgroundColor = resolvedCGColor(.primary(0.06))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }
}

private func panelDivider() -> NSBox {
    let box = NSBox()
    box.boxType = .separator
    box.alphaValue = 0.3
    return box
}

// MARK: - Lyrics panel

@MainActor
final class LyricsPanelViewController: NSViewController {
    private let glass = GlassBackgroundView(shape: .rounded(Theme.Radius.panel), strokeOpacity: 0.06,
                                            interactive: true)
    private let titleLabel = NSTextField.label(String(localized: "歌词"), font: .preferredFont(forTextStyle: .headline))
    private let contributorLabel = NSTextField.label(font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor)
    private let closeButton = PanelCloseButton()
    private let divider = panelDivider()
    private let list = LyricsListView(metrics: .panel)
    private let instrumental = PanelEmptyStateView(symbol: "music.quarternote.3", title: String(localized: "纯音乐"),
                                                   subtitle: String(localized: "请欣赏"))
    private let empty = PanelEmptyStateView(symbol: "quote.bubble", title: String(localized: "暂无歌词"))
    private let loading = FlippedView()
    private let spinner = NSProgressIndicator()
    private let loadingLabel = NSTextField.label(String(localized: "歌词加载中…"), font: .systemFont(ofSize: 12),
                                                 color: .secondaryLabelColor)
    private var bag = CancellableBag()

    override func loadView() {
        let root = PanelRootView()
        root.onLayout = { [weak self] in self?.layoutPanel() }
        view = root
        root.addSubview(glass)
        let content = glass.contentView
        for subview in [titleLabel, contributorLabel, closeButton, divider, list, instrumental, empty, loading]
            as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = true
            content.addSubview(subview)
        }
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        loadingLabel.translatesAutoresizingMaskIntoConstraints = true
        loading.addSubview(spinner)
        loading.addSubview(loadingLabel)
        closeButton.onPress = { PlayerService.shared.activePanel = nil }
        root.setAccessibilityElement(true)
        root.setAccessibilityRole(.group)
        root.setAccessibilityLabel(String(localized: "歌词"))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        LyricsFeed.shared.$lyrics
            .sinkOnMain { [weak self] lyrics in self?.apply(lyrics) }
            .store(in: &bag)
        PlayerService.shared.$currentTrack
            .map { $0 != nil }
            .sinkDistinctOnMain { [weak self] _ in
                DispatchQueue.main.async { self?.apply(LyricsFeed.shared.lyrics) }
            }
            .store(in: &bag)
    }

    private func apply(_ lyrics: ParsedLyrics?) {
        contributorLabel.stringValue = lyrics?.contributor.map { String(localized: "贡献者：\($0)") } ?? ""
        contributorLabel.isHidden = lyrics?.contributor == nil
        let hasLines = lyrics.map { !$0.isEmpty } ?? false
        let isInstrumental = !hasLines && lyrics?.isInstrumental == true
        // Loaded-but-empty lyrics (an episode, a song without any) read 暂无歌词,
        // as on the now-playing page, instead of spinning for ever.
        let isLoading = lyrics == nil && PlayerService.shared.hasCurrentTrack
        list.isHidden = !hasLines
        instrumental.isHidden = !isInstrumental
        loading.isHidden = !isLoading
        empty.isHidden = hasLines || isInstrumental || isLoading
        if isLoading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        view.needsLayout = true
    }

    private func layoutPanel() {
        let bounds = view.bounds
        glass.frame = bounds
        let titleSize = titleLabel.textSize
        let contributorHeight = contributorLabel.isHidden ? 0 : contributorLabel.textSize.height
        let textHeight = ceil(titleSize.height) + (contributorLabel.isHidden ? 0 : 2 + contributorHeight)
        let headerHeight = max(textHeight, 22) + 28
        let textTop = ((headerHeight - textHeight) / 2).rounded()
        titleLabel.frame = NSRect(x: 16, y: textTop, width: bounds.width - 16 - 16 - 22 - 8, height: ceil(titleSize.height))
        contributorLabel.frame = NSRect(x: 16, y: titleLabel.frame.maxY + 2, width: titleLabel.frame.width,
                                        height: contributorHeight)
        closeButton.frame = NSRect(x: bounds.width - 16 - 22, y: ((headerHeight - 22) / 2).rounded(), width: 22, height: 22)
        divider.frame = NSRect(x: 0, y: headerHeight, width: bounds.width, height: 1)
        let content = NSRect(x: 0, y: headerHeight + 1, width: bounds.width, height: max(0, bounds.height - headerHeight - 1))
        for view in [list, instrumental, empty, loading] as [NSView] { view.frame = content }
        let labelSize = loadingLabel.textSize
        let stack = 16 + 10 + ceil(labelSize.height)
        let top = ((content.height - stack) / 2).rounded()
        spinner.frame = NSRect(x: (content.width - 16) / 2, y: top, width: 16, height: 16)
        loadingLabel.frame = NSRect(x: 0, y: top + 26, width: content.width, height: ceil(labelSize.height))
        loadingLabel.alignment = .center
    }
}

/// A flipped root that calls back on layout.
private final class PanelRootView: FlippedView {
    var onLayout: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        onLayout?()
    }
}

// MARK: - Queue

@MainActor
final class QueuePanelViewController: NSViewController, NSTableViewDelegate {
    enum Style { case panel, popover }

    fileprivate enum Item: Hashable {
        case handoff(UUID)
        case section(String, first: Bool)
        case current(Int)
        case upcoming(Int, Int)
        case empty
    }

    private let style: Style
    private let background: NSView
    private let titleLabel = NSTextField.label(String(localized: "播放队列"), font: .preferredFont(forTextStyle: .headline))
    private let countLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .tertiaryLabelColor)
    private let closeButton = PanelCloseButton()
    private let divider = panelDivider()
    private let scrollView = NSScrollView()
    private let table = NSTableView()
    private var dataSource: NSTableViewDiffableDataSource<Int, Item>!
    private var items: [Item] = []
    private var current: Track?
    private var upcoming: [Track] = []
    private var sessions: [UUID: SyncRecord<PlaybackCheckpoint>] = [:]
    private var bag = CancellableBag()

    init(style: Style) {
        self.style = style
        switch style {
        case .panel:
            let material = NSVisualEffectView()
            material.material = .popover
            material.blendingMode = .withinWindow
            material.state = .active
            material.wantsLayer = true
            material.layer?.cornerRadius = Theme.Radius.panel
            material.layer?.cornerCurve = .continuous
            material.layer?.masksToBounds = true
            background = material
        case .popover:
            background = NSView()
        }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = PanelRootView(frame: NSRect(x: 0, y: 0, width: 340, height: 480))
        root.onLayout = { [weak self] in self?.layoutPanel() }
        view = root
        if style == .popover { preferredContentSize = NSSize(width: 340, height: 480) }
        root.addSubview(background)
        for subview in [titleLabel, countLabel, closeButton, divider, scrollView] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = true
            root.addSubview(subview)
        }
        closeButton.isHidden = style == .popover
        closeButton.onPress = { PlayerService.shared.activePanel = nil }
        if style == .panel {
            // `.strokeBorder(.primary.opacity(0.06))` over the material.
            root.layer?.cornerRadius = Theme.Radius.panel
            root.layer?.cornerCurve = .continuous
            root.layer?.borderWidth = 0.5
        }

        let column = NSTableColumn(identifier: .init("queue"))
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.style = .plain
        table.usesAutomaticRowHeights = false
        table.focusRingType = .none
        table.delegate = self
        table.setAccessibilityLabel(String(localized: "播放队列"))
        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)

        dataSource = NSTableViewDiffableDataSource(tableView: table) { [weak self] table, _, row, item in
            self?.makeCell(item, table: table) ?? NSView()
        }
        dataSource.rowViewProvider = { table, _, _ in
            let row = table.makeView(withIdentifier: QueueRowContainer.identifier, owner: nil) as? QueueRowContainer
                ?? QueueRowContainer()
            row.identifier = QueueRowContainer.identifier
            return row
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let player = PlayerService.shared
        coalescedChanges(of: player, SyncService.shared, AccountStore.shared) { [weak self] in self?.reload() }
            .store(in: &bag)
        player.$isPlaying
            .sinkDistinctOnMain { [weak self] playing in self?.applyPlaying(playing) }
            .store(in: &bag)
        reload()
    }

    // MARK: Data

    private func reload() {
        let player = PlayerService.shared
        let sync = SyncService.shared
        var sessionList: [SyncRecord<PlaybackCheckpoint>] = []
        if let account = AccountStore.shared.authenticatedAccountID {
            sessionList = sync.sessions.filter { $0.payload?.accountID == account && $0.payload != nil }
        }
        sessions = Dictionary(sessionList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        current = player.currentTrack
        upcoming = Array(player.upcomingTracks.prefix(100))
        var next: [Item] = sessionList.map { .handoff($0.id) }
        if let current {
            next.append(.section(String(localized: "正在播放"), first: true))
            next.append(.current(current.id))
            if !upcoming.isEmpty {
                next.append(.section(String(localized: "即将播放"), first: false))
                next += upcoming.enumerated().map { .upcoming($0.offset, $0.element.id) }
            }
        } else {
            next.append(.empty)
        }
        // `upcomingTracks` itself is not capped at 100: count it all.
        let total = player.upcomingTracks.count + (player.hasCurrentTrack ? 1 : 0)
        countLabel.stringValue = String(localized: "\(total) 首")
        view.needsLayout = true
        guard next != items else {
            refreshVisibleCells()
            return
        }
        items = next
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(next)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Same rows, fresher state (resuming spinner, track metadata).
    private func refreshVisibleCells() {
        table.enumerateAvailableRowViews { rowView, row in
            guard let item = dataSource.itemIdentifier(forRow: row) else { return }
            if case .handoff(let id) = item, let cell = rowView.view(atColumn: 0) as? HandoffCellView,
               let record = sessions[id] {
                cell.configure(record)
            }
        }
    }

    private func applyPlaying(_ playing: Bool) {
        table.enumerateAvailableRowViews { rowView, _ in
            (rowView.view(atColumn: 0) as? QueueTrackCellView)?.isPlaying = playing
        }
    }

    private func makeCell(_ item: Item, table: NSTableView) -> NSView {
        switch item {
        case .handoff(let id):
            let cell = table.makeView(withIdentifier: HandoffCellView.identifier, owner: nil) as? HandoffCellView
                ?? HandoffCellView()
            if let record = sessions[id] { cell.configure(record) }
            return cell
        case .section(let title, let first):
            let cell = table.makeView(withIdentifier: SectionCellView.identifier, owner: nil) as? SectionCellView
                ?? SectionCellView()
            cell.configure(title: title, topPadding: first ? 0 : 10)
            return cell
        case .current:
            let cell = trackCell(table)
            if let current { cell.configure(track: current, upcomingIndex: nil) }
            cell.isPlaying = PlayerService.shared.isPlaying
            return cell
        case .upcoming(let index, _):
            let cell = trackCell(table)
            if upcoming.indices.contains(index) { cell.configure(track: upcoming[index], upcomingIndex: index) }
            return cell
        case .empty:
            return table.makeView(withIdentifier: EmptyQueueCellView.identifier, owner: nil) as? EmptyQueueCellView
                ?? EmptyQueueCellView()
        }
    }

    private func trackCell(_ table: NSTableView) -> QueueTrackCellView {
        table.makeView(withIdentifier: QueueTrackCellView.identifier, owner: nil) as? QueueTrackCellView
            ?? QueueTrackCellView()
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch dataSource.itemIdentifier(forRow: row) {
        case .handoff: return 42 + 6
        case .section(_, let first): return (first ? 0 : 10) + 21 + 2
        case .current, .upcoming: return 46 + 2
        case .empty: return max(240, scrollView.bounds.height - 30)
        case nil: return 1
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    // MARK: Layout

    private func layoutPanel() {
        let bounds = view.bounds
        background.frame = bounds
        if style == .panel { view.layer?.borderColor = view.resolvedCGColor(.primary(0.06)) }
        let titleSize = titleLabel.textSize
        let headerHeight = max(ceil(titleSize.height), 22) + 28
        titleLabel.frame = NSRect(x: 16, y: ((headerHeight - titleSize.height) / 2).rounded(),
                                  width: ceil(titleSize.width), height: ceil(titleSize.height))
        let countSize = countLabel.textSize
        countLabel.frame = NSRect(x: titleLabel.frame.maxX + 8,
                                  y: titleLabel.frame.minY + titleSize.height - countSize.height - 1,
                                  width: ceil(countSize.width), height: ceil(countSize.height))
        closeButton.frame = NSRect(x: bounds.width - 16 - 22, y: ((headerHeight - 22) / 2).rounded(), width: 22, height: 22)
        divider.frame = NSRect(x: 0, y: headerHeight, width: bounds.width, height: 1)
        scrollView.frame = NSRect(x: 0, y: headerHeight + 1, width: bounds.width,
                                  height: max(0, bounds.height - headerHeight - 1))
        table.tableColumns.first?.width = scrollView.contentSize.width
    }
}

/// Plain row container: no selection or hover drawing of its own.
private final class QueueRowContainer: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("queueRow")
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawBackground(in dirtyRect: NSRect) {}
}

// MARK: Cells

private final class SectionCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("queueSection")
    private let label = NSTextField.label(font: .systemFont(ofSize: 11, weight: .semibold), color: .tertiaryLabelColor)
    private var topPadding: CGFloat = 0

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.translatesAutoresizingMaskIntoConstraints = true
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func configure(title: String, topPadding: CGFloat) {
        label.stringValue = title
        self.topPadding = topPadding
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = label.textSize.height
        label.frame = NSRect(x: 10 + 8, y: topPadding + 4, width: bounds.width - 36, height: height)
    }
}

private final class EmptyQueueCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("queueEmpty")
    private let state = PanelEmptyStateView(symbol: "list.bullet", title: String(localized: "播放队列是空的"),
                                            subtitle: String(localized: "播放一些音乐吧"))

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        addSubview(state)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        state.frame = bounds
    }
}

/// One queue song: cover, title (accent when current), artist; a download
/// button on hover; the spectrum bars (current), a remove ✕ (hover) or the
/// duration at the trailing edge. Clicking jumps to it.
@MainActor
private final class QueueTrackCellView: NSTableCellView, HoverSyncing {
    static let identifier = NSUserInterfaceItemIdentifier("queueTrack")

    var isPlaying = false { didSet { bars.animating = isPlaying && isCurrent } }

    private let hoverFill = CALayer()
    private let body = PressableControl()
    private let cover = ArtworkImageView(cornerRadius: 6)
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 12.5, weight: .medium))
    private let artistLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    private let durationLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                                                  color: .quaternaryLabelColor)
    private let removeButton = PressableControl()
    private let removeIcon = NSImageView()
    private let bars = SpectrumBarsView()
    private let download = TrackDownloadControl()
    private var track: Track?
    private var upcomingIndex: Int?
    private var isCurrent: Bool { upcomingIndex == nil }
    private var isHovering = false
    private var trackingArea: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        wantsLayer = true
        hoverFill.cornerRadius = Theme.Radius.standard
        hoverFill.cornerCurve = .continuous
        layer?.addSublayer(hoverFill)
        body.pressScale = 1
        addSubview(body)
        for view in [cover, titleLabel, artistLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            body.addSubview(view)
        }
        durationLabel.translatesAutoresizingMaskIntoConstraints = true
        durationLabel.alignment = .center
        addSubview(durationLabel)
        removeIcon.image = NSImage.symbol("xmark", pointSize: 9, weight: .semibold)
        removeIcon.contentTintColor = .tertiaryLabelColor
        removeIcon.imageScaling = .scaleNone
        removeButton.addSubview(removeIcon)
        removeButton.toolTip = String(localized: "移除")
        removeButton.setAccessibilityLabel(String(localized: "移除"))
        addSubview(removeButton)
        addSubview(bars)
        download.translatesAutoresizingMaskIntoConstraints = true
        addSubview(download)
        body.onPress = { [weak self] in self?.jump() }
        removeButton.onPress = { [weak self] in self?.remove() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func configure(track: Track, upcomingIndex: Int?) {
        self.track = track
        self.upcomingIndex = upcomingIndex
        cover.url = track.album.picUrl?.resizedImageURL(96)
        titleLabel.stringValue = track.name
        titleLabel.textColor = upcomingIndex == nil ? NativeTheme.accent : .labelColor
        artistLabel.stringValue = track.artistNames
        durationLabel.stringValue = Formatters.duration(track.duration)
        body.setAccessibilityLabel("\(track.name), \(track.artistNames)")
        updateDownload()
        updateTrailing()
        needsLayout = true
    }

    private func updateDownload() {
        download.track = track
        download.isHoverVisible = isHovering
    }

    private func updateTrailing() {
        bars.isHidden = !isCurrent
        bars.animating = isCurrent && isPlaying
        removeButton.isHidden = isCurrent || !isHovering
        durationLabel.isHidden = isCurrent || isHovering
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverFill.backgroundColor = resolvedCGColor(.primary(isHovering ? 0.06 : 0))
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { setHovering(true) }
    override func mouseExited(with event: NSEvent) { setHovering(false) }

    func syncHover(chain: Set<ObjectIdentifier>, point: NSPoint?) {
        setHovering(chain.contains(ObjectIdentifier(self)))
    }

    private func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        HoverSync.track(self, hovering: hovering)
        updateDownload()
        updateTrailing()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        setHovering(false)
        bars.animating = false
        HoverSync.schedule(window)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTrailing()
    }

    override func layout() {
        super.layout()
        // 10pt list inset, 8 × 5 row padding.
        let row = NSRect(x: 10, y: 1, width: bounds.width - 20, height: 46)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverFill.frame = row
        CATransaction.commit()
        let inner = row.insetBy(dx: 8, dy: 5)
        // 32pt as the SwiftUI row had, wider for hour-long episodes (62:47).
        let trailingWidth = max(32, ceil(durationLabel.textSize.width))
        let trailing = NSRect(x: inner.maxX - trailingWidth, y: inner.minY, width: trailingWidth, height: inner.height)
        let downloadFrame = NSRect(x: trailing.minX - 6 - 24, y: inner.midY - 12, width: 24, height: 24)
        download.frame = downloadFrame
        body.frame = NSRect(x: inner.minX, y: inner.minY, width: max(0, downloadFrame.minX - 6 - inner.minX),
                            height: inner.height)
        cover.frame = NSRect(x: 0, y: 0, width: 36, height: 36)
        let textX: CGFloat = 36 + 10
        let titleHeight = titleLabel.textSize.height
        let artistHeight = artistLabel.textSize.height
        let textTop = ((36 - titleHeight - 2 - artistHeight) / 2).rounded()
        let textWidth = max(0, body.bounds.width - textX)
        titleLabel.frame = NSRect(x: textX, y: textTop, width: textWidth, height: titleHeight)
        artistLabel.frame = NSRect(x: textX, y: textTop + titleHeight + 2, width: textWidth, height: artistHeight)
        let durationHeight = durationLabel.textSize.height
        durationLabel.frame = NSRect(x: trailing.minX, y: trailing.midY - durationHeight / 2, width: trailing.width,
                                     height: durationHeight)
        removeButton.frame = NSRect(x: trailing.midX - 11, y: trailing.midY - 11, width: 22, height: 22)
        removeIcon.frame = removeButton.bounds
        bars.frame = NSRect(x: trailing.midX - SpectrumBarsView.width / 2, y: trailing.midY - SpectrumBarsView.maxHeight / 2,
                            width: SpectrumBarsView.width, height: SpectrumBarsView.maxHeight)
    }

    private func jump() {
        guard let track, let upcomingIndex else { return }
        PlayerService.shared.jumpToUpcoming(at: upcomingIndex, matching: track.id)
    }

    private func remove() {
        guard let track, let upcomingIndex else { return }
        PlayerService.shared.removeUpcoming(at: upcomingIndex, matching: track.id)
    }
}

/// A playback session on another device of this account, with 接续.
@MainActor
private final class HandoffCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("queueHandoff")

    private let card = CALayer()
    private let iconCircle = CALayer()
    private let icon = NSImageView()
    private let deviceLabel = NSTextField.label(font: .systemFont(ofSize: 12.5, weight: .medium))
    private let trackLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    private let resumeButton = PressableControl()
    private let resumeLabel = NSTextField.label(String(localized: "接续"), font: .systemFont(ofSize: 11.5, weight: .semibold),
                                                color: NativeTheme.accent)
    private let spinner = NSProgressIndicator()
    private var record: SyncRecord<PlaybackCheckpoint>?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        wantsLayer = true
        card.cornerRadius = 8
        card.cornerCurve = .continuous
        layer?.addSublayer(card)
        iconCircle.backgroundColor = NativeTheme.accent.withAlphaComponent(0.12).cgColor
        layer?.addSublayer(iconCircle)
        icon.contentTintColor = NativeTheme.accent
        icon.imageScaling = .scaleNone
        for view in [icon, deviceLabel, trackLabel, resumeButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        resumeLabel.translatesAutoresizingMaskIntoConstraints = true
        resumeButton.pressScale = 1
        resumeButton.wantsLayer = true
        resumeButton.layer?.backgroundColor = NativeTheme.accent.withAlphaComponent(0.12).cgColor
        resumeButton.addSubview(resumeLabel)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        resumeButton.addSubview(spinner)
        resumeButton.onPress = { [weak self] in self?.resume() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func configure(_ record: SyncRecord<PlaybackCheckpoint>) {
        self.record = record
        icon.image = NSImage.symbol(record.deviceSymbolName, pointSize: 13, weight: .medium)
        deviceLabel.stringValue = record.deviceName
        trackLabel.stringValue = record.payload?.currentTrack.name ?? ""
        let resuming = SyncService.shared.resumingDeviceID == record.id
        resumeLabel.alphaValue = resuming ? 0 : 1
        resumeButton.isEnabled = !resuming
        resumeButton.alphaValue = 1
        if resuming { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        needsLayout = true
    }

    private func resume() {
        guard let record else { return }
        Task {
            do { try await SyncService.shared.resume(record) }
            catch is CancellationError {}
            catch { ToastCenter.shared.show(error.localizedDescription) }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let row = NSRect(x: 10, y: 0, width: bounds.width - 20, height: 42)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        card.frame = row
        card.backgroundColor = resolvedCGColor(.primary(0.04))
        let iconFrame = NSRect(x: row.minX + 10, y: row.midY - 14, width: 28, height: 28)
        iconCircle.frame = iconFrame
        iconCircle.cornerRadius = 14
        CATransaction.commit()
        icon.frame = iconFrame
        let labelSize = resumeLabel.textSize
        let buttonSize = NSSize(width: ceil(labelSize.width) + 20 - 4, height: ceil(labelSize.height) + 8)
        resumeButton.frame = NSRect(x: row.maxX - 10 - buttonSize.width, y: row.midY - buttonSize.height / 2,
                                    width: buttonSize.width, height: buttonSize.height)
        resumeButton.layer?.cornerRadius = buttonSize.height / 2
        resumeLabel.frame = NSRect(x: 8, y: 4, width: ceil(labelSize.width), height: ceil(labelSize.height))
        spinner.frame = NSRect(x: (buttonSize.width - 16) / 2, y: (buttonSize.height - 16) / 2, width: 16, height: 16)
        let textX = iconFrame.maxX + 10
        let textWidth = max(0, resumeButton.frame.minX - 8 - textX)
        let deviceHeight = deviceLabel.textSize.height
        let trackHeight = trackLabel.textSize.height
        let top = (row.midY - (deviceHeight + 2 + trackHeight) / 2).rounded()
        deviceLabel.frame = NSRect(x: textX, y: top, width: textWidth, height: deviceHeight)
        trackLabel.frame = NSRect(x: textX, y: top + deviceHeight + 2, width: textWidth, height: trackHeight)
    }
}
#endif
