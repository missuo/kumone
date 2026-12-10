#if os(macOS)
// MARK: - TrackListController (macOS)
//
// The reusable song list for native pages: a view-based `NSTableView` with a
// diffable data source inside one `NSScrollView`. The page's own header
// (cover, title, actions, loading/empty states) scrolls as the first row and
// its footer (status, more content) as the last, followed by the player
// chrome clearance — the layout `TrackListScrollView` / `TrackTable` had.
//
//     let list = TrackListController(style: .full)
//     list.source = .playlist(id); list.context = .playlist(id: id, name: name)
//     list.setHeader(headerView, insets: NSEdgeInsets(top: 16, left: 24, bottom: 20, right: 24))
//     list.setFooter(statusView, insets: …)            // optional
//     list.setTracks(tracks, queue: wholePlaylist)      // queue: what a row plays from
//     list.privileges = model.privileges               // greys VIP / no-copyright rows
//     embed list (addChild + view) in the page
//
// Rows (`TrackRowView`) mirror `TrackRow`: index / now-playing bars / hover
// play button, 42pt artwork (opens the album), title + alias + VIP badge,
// artist links, album column (`.full`), playability badge, optional trailing
// text (`trailingTexts`, e.g. play counts), download button (hover), like
// heart, duration; greyed at 45% when unplayable or needing the network.
// `.episode` rows (podcast episodes, #133) number by episode, show
// `detailTexts` (date, plays) instead of the artists and have no heart.
//
// Interaction: click selects (⇧/⌘ extend), double-click or Return plays,
// right-click opens the song menu (`TrackMenuBuilder`; several selected songs
// get the bulk actions), rows drag out as song links, type-select by title.
// `isSelecting` switches to the 选择 mode of the downloads page: a leading
// check circle, clicks toggle, ⌘A selects all; read `selectedTrackIDs` /
// `onSelectionChange`. Options: `removableFromPlaylistID` + `onRemoved`
// (从歌单中删除), `onRecommendationReplaced` (不感兴趣), `rowInset`,
// `bottomClearance`, `onNearEnd` (paging). Call `headerDidChange()` / `footerDidChange()` after the
// chrome's content changes height. Playback, likes and download state are
// observed here and only touch the affected visible rows.
import AppKit
import Combine

enum TrackListRowID: Hashable {
    case header
    case track(id: Int, occurrence: Int)
    case footer
}

@MainActor
final class TrackListController: NSViewController {
    // MARK: Configuration

    let style: TrackRowStyle
    var source: PlaySource = .none
    var context: PlayContext?
    var privileges: [Int: TrackPrivilege] = [:] {
        didSet { if privileges != oldValue { reconfigureVisibleRows() } }
    }
    var removableFromPlaylistID: Int?
    var onRemoved: (([Track]) -> Void)?
    var onRecommendationReplaced: ((Track, Track) -> Void)?
    /// Extra trailing text per song id (e.g. 最近播放's time or play count).
    var trailingTexts: [Int: String] = [:]
    /// Text per song id shown under the title instead of the artists (an
    /// episode's date and plays, `.episode`).
    var detailTexts: [Int: String] = [:]
    /// From the table's edge to a row's hover fill (`contentInset - 10`).
    var rowInset: CGFloat = Theme.Layout.contentInset - 10 { didSet { reconfigureVisibleRows() } }
    /// Space after the footer so the last row clears the floating player bar.
    var bottomClearance: CGFloat = Theme.Layout.playerChromeClearance + Theme.Layout.scrollBreathingMargin {
        didSet { footerDidChange() }
    }
    /// Called once when the user scrolls within ~10 rows of the end (paged
    /// lists: search results, artist songs); re-armed by the next `setTracks`.
    var onNearEnd: (() -> Void)?
    private var nearEndFired = false
    /// Rows ignore clicks (e.g. while a removal runs).
    var isInteractionEnabled = true { didSet { table.isInteractionEnabled = isInteractionEnabled } }

    // MARK: Selection mode

    var isSelecting = false {
        didSet {
            guard isSelecting != oldValue else { return }
            selectedIDs = []
            table.deselectAll(nil)
            table.allowsMultipleSelection = true
            reconfigureVisibleRows()
            onSelectionChange?(selectedIDs)
        }
    }
    var onSelectionChange: ((Set<Int>) -> Void)?
    private(set) var selectedIDs: Set<Int> = []
    var selectedTrackIDs: Set<Int> { selectedIDs }

    func setSelectedTrackIDs(_ ids: Set<Int>) {
        let valid = ids.intersection(tracks.map(\.id))
        guard valid != selectedIDs else { return }
        selectedIDs = valid
        syncTableSelection()
        reconfigureVisibleRows()
        onSelectionChange?(selectedIDs)
    }

    // MARK: Content

    private(set) var tracks: [Track] = []
    private var queue: [Track]?
    private var rowTrackIndex: [TrackListRowID: Int] = [:]
    let scrollView = TrackListScrollView()
    /// The list sits inside another scroll view (search 综合's few songs):
    /// it never scrolls itself and passes the wheel on, and adds no
    /// player-chrome clearance.
    var isEmbedded = false {
        didSet {
            scrollView.forwardsScrollWheel = isEmbedded
            scrollView.hasVerticalScroller = !isEmbedded
            if isEmbedded { bottomClearance = 0 }
        }
    }
    private let table = TrackTableView()
    private var dataSource: TrackTableDataSource!
    private let headerCell = ChromeCell()
    private let footerCell = ChromeCell()
    private var headerHeight: CGFloat = 1
    private var footerHeight: CGFloat = 1
    private var measuredWidth: CGFloat = 0
    private var currentTrackID: Int?
    private var hoveredRow = -1
    private var bag = CancellableBag()

    private var player: PlayerService { .shared }
    private var account: AccountStore { .shared }

    init(style: TrackRowStyle = .full) {
        self.style = style
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let view = TrackListRootView()
        view.onLayout = { [weak self] in self?.widthMayHaveChanged() }
        let column = NSTableColumn(identifier: .init("track"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowSizeStyle = .custom
        table.usesAutomaticRowHeights = false
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.allowsTypeSelect = true
        table.focusRingType = .none
        table.gridStyleMask = []
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.autoresizingMask = [.width]
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.owner = self
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.menu = NSMenu()
        table.menu?.delegate = self
        table.setAccessibilityLabel(String(localized: "歌曲"))

        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScroller?.controlSize = .small
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.width, .height]
        view.addSubview(scrollView)
        self.view = view

        configureDataSource()
        NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: scrollView.contentView)
            .sinkOnMain { [weak self] _ in
                self?.table.refreshHoverFromMouse()
                self?.checkNearEnd()
            }
            .store(in: &bag)
        observe()
        apply(animated: false)
    }

    /// A text field in the header or footer being edited, with its selection.
    private func editingChromeField() -> (NSTextField, NSRange)? {
        guard let editor = view.window?.firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSTextField,
              field.isDescendant(of: headerCell) || field.isDescendant(of: footerCell) else { return nil }
        return (field, editor.selectedRange())
    }

    // MARK: Public API

    /// Replaces the list. `queue` is what a row plays from (defaults to
    /// `tracks`): a search shows a subset but plays the whole list.
    func setTracks(_ tracks: [Track], queue: [Track]? = nil, animated: Bool = false) {
        self.tracks = tracks
        self.queue = queue
        nearEndFired = false
        if isSelecting {
            let ids = Set(tracks.map(\.id))
            let kept = selectedIDs.intersection(ids)
            if kept != selectedIDs {
                selectedIDs = kept
                onSelectionChange?(kept)
            }
        }
        guard isViewLoaded else { return }
        // Building the visible rows costs more than a frame: while a page
        // slides, wait for it to land (`PageTransition`).
        if !PageTransition.isIdle, view.window != nil {
            guard !applyDeferred else { return }
            applyDeferred = true
            PageTransition.afterTransition { [weak self] in
                guard let self, self.applyDeferred else { return }
                self.applyDeferred = false
                self.apply(animated: false)
            }
            return
        }
        applyDeferred = false
        apply(animated: animated)
    }
    private var applyDeferred = false

    func setHeader(_ header: NSView?, insets: NSEdgeInsets = NSEdgeInsets()) {
        headerCell.setContent(header, insets: insets)
        headerDidChange()
    }

    func setFooter(_ footer: NSView?, insets: NSEdgeInsets = NSEdgeInsets()) {
        footerCell.setContent(footer, insets: insets)
        footerDidChange()
    }

    func headerDidChange() {
        let height = max(1, headerCell.measure(width: tableWidth))
        guard height != headerHeight else { return }
        headerHeight = height
        noteHeight(of: .header)
    }

    func footerDidChange() {
        let height = max(1, footerCell.measure(width: tableWidth) + bottomClearance)
        guard height != footerHeight else { return }
        footerHeight = height
        noteHeight(of: .footer)
    }

    private func checkNearEnd() {
        guard let onNearEnd, !nearEndFired, !tracks.isEmpty else { return }
        let remaining = table.bounds.height - scrollView.contentView.bounds.maxY
        guard remaining < footerHeight + 10 * (style.desktopRowHeight + 1) else { return }
        nearEndFired = true
        onNearEnd()
    }

    func scrollToTop() {
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The songs a play-all may start (`queue ?? tracks`, playable only).
    var playableQueue: [Track] { TrackPlayabilityResolver.playable(queue ?? tracks, privileges: privileges) }

    // MARK: Data

    private var tableWidth: CGFloat {
        let width = scrollView.contentSize.width
        return width > 0 ? width : view.bounds.width
    }

    private func configureDataSource() {
        dataSource = TrackTableDataSource(tableView: table) { [weak self] table, _, _, item in
            guard let self else { return NSView() }
            switch item {
            case .header: return self.headerCell
            case .footer: return self.footerCell
            case .track:
                let cell = table.makeView(withIdentifier: TrackRowView.reuseIdentifier, owner: nil) as? TrackRowView
                    ?? TrackRowView(style: self.style)
                cell.delegate = self
                self.configure(cell, item: item)
                return cell
            }
        }
        dataSource.rowViewProvider = { [weak self] table, row, _ in
            let rowView = table.makeView(withIdentifier: TrackTableRowView.reuseIdentifier, owner: nil) as? TrackTableRowView
                ?? TrackTableRowView()
            rowView.identifier = TrackTableRowView.reuseIdentifier
            rowView.isHovering = false
            rowView.inset = self?.rowInset ?? 14
            rowView.isSelectingMode = self?.isSelecting ?? false
            return rowView
        }
        dataSource.pasteboardWriter = { [weak self] row in self?.pasteboardWriter(forRow: row) }
        table.dataSource = dataSource
    }

    private func apply(animated: Bool) {
        var rows: [TrackListRowID] = [.header]
        var seen: [Int: Int] = [:]
        rowTrackIndex.removeAll(keepingCapacity: true)
        rows.reserveCapacity(tracks.count + 2)
        for (index, track) in tracks.enumerated() {
            let occurrence = seen[track.id, default: 0]
            seen[track.id] = occurrence + 1
            let id = TrackListRowID.track(id: track.id, occurrence: occurrence)
            rows.append(id)
            rowTrackIndex[id] = index
        }
        rows.append(.footer)
        var snapshot = NSDiffableDataSourceSnapshot<Int, TrackListRowID>()
        snapshot.appendSections([0])
        snapshot.appendItems(rows, toSection: 0)
        // Large lists (thousands of liked songs) and filter keystrokes apply
        // without row animations.
        let animate = animated && view.window != nil && !MacMotion.reduceMotion && tracks.count < 300
        // Applying without animation reloads the table, which takes the
        // header out of the window for a moment: a search field typing in it
        // (filtering the list) would lose its editor with every keystroke.
        let editing = editingChromeField()
        dataSource.apply(snapshot, animatingDifferences: animate)
        if let (field, selection) = editing, field.currentEditor() == nil,
           view.window?.makeFirstResponder(field) == true {
            field.currentEditor()?.selectedRange = selection
        }
        // Same identity, possibly new content (a reload, a replaced recommendation).
        reconfigureVisibleRows()
        syncTableSelection()
    }

    private func track(for item: TrackListRowID) -> (index: Int, track: Track)? {
        guard let index = rowTrackIndex[item], tracks.indices.contains(index) else { return nil }
        return (index, tracks[index])
    }

    private func track(atRow row: Int) -> Track? {
        guard row >= 0, let item = dataSource.itemIdentifier(forRow: row) else { return nil }
        return track(for: item)?.track
    }

    private func configure(_ cell: TrackRowView, item: TrackListRowID) {
        guard let (index, track) = track(for: item) else { return }
        let numbered = style == .albumTrack || style == .episode
        let displayIndex = numbered ? (track.trackNo > 0 ? track.trackNo : index + 1) : index + 1
        let isCurrent = currentTrackID == track.id
        cell.configure(TrackRowContent(
            track: track,
            index: displayIndex,
            playability: TrackPlayabilityResolver.playability(of: track, privileges: privileges),
            trailingText: trailingTexts[track.id],
            detailText: detailTexts[track.id],
            isCurrent: isCurrent,
            isAnimating: isCurrent && player.isPlaying && !player.showNowPlaying,
            isLiked: account.isLiked(track.id),
            selection: isSelecting ? selectedIDs.contains(track.id) : nil,
            inset: rowInset))
    }

    private func reconfigureVisibleRows() {
        guard isViewLoaded else { return }
        forEachVisibleRow { cell, item, rowView in
            rowView.inset = rowInset
            rowView.isSelectingMode = isSelecting
            configure(cell, item: item)
        }
    }

    private func forEachVisibleRow(_ body: (TrackRowView, TrackListRowID, TrackTableRowView) -> Void) {
        let visible = table.rows(in: table.visibleRect)
        guard visible.location != NSNotFound, visible.length > 0 else { return }
        for row in visible.location..<NSMaxRange(visible) {
            guard let item = dataSource.itemIdentifier(forRow: row),
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? TrackRowView,
                  let rowView = table.rowView(atRow: row, makeIfNecessary: false) as? TrackTableRowView else { continue }
            body(cell, item, rowView)
        }
    }

    private func noteHeight(of item: TrackListRowID) {
        guard isViewLoaded, let row = dataSource?.row(forItemIdentifier: item) else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
        }
    }

    private func widthMayHaveChanged() {
        let width = tableWidth
        guard width > 0, abs(width - measuredWidth) > 0.5 else { return }
        measuredWidth = width
        headerDidChange()
        footerDidChange()
    }

    fileprivate func height(of item: TrackListRowID) -> CGFloat {
        switch item {
        case .header: return headerHeight
        case .footer: return footerHeight
        case .track: return style.desktopRowHeight + 1
        }
    }

    // MARK: Observation

    private func observe() {
        currentTrackID = player.currentTrack?.id
        player.$currentTrack.map { $0?.id }
            .sinkDistinctOnMain { [weak self] id in self?.currentTrackChanged(id) }
            .store(in: &bag)
        player.$isPlaying.combineLatest(player.$showNowPlaying)
            .map { $0 && !$1 }
            .sinkDistinctOnMain { [weak self] animating in self?.updateIndicator(animating: animating) }
            .store(in: &bag)
        account.$likedTrackIDs
            .sinkOnMain { [weak self] liked in self?.updateLikes(liked) }
            .store(in: &bag)
        // Login, logout and VIP changes alter which rows are playable.
        account.$profile.map { $0.map { "\($0.userId):\($0.vipType ?? 0)" } }
            .dropFirst()
            .sinkDistinctOnMain { [weak self] _ in
                DispatchQueue.main.async { self?.reconfigureVisibleRows() }
            }
            .store(in: &bag)
    }

    private func currentTrackChanged(_ id: Int?) {
        let previous = currentTrackID
        currentTrackID = id
        forEachVisibleRow { cell, item, _ in
            guard case .track(let trackID, _) = item, trackID == id || trackID == previous else { return }
            configure(cell, item: item)
        }
    }

    private func updateIndicator(animating: Bool) {
        forEachVisibleRow { cell, _, _ in cell.setIndicatorAnimating(animating) }
    }

    private func updateLikes(_ liked: Set<Int>) {
        forEachVisibleRow { cell, _, _ in cell.setLiked(cell.trackID.map(liked.contains) ?? false) }
    }

    // MARK: Hover

    fileprivate func setHoveredRow(_ row: Int) {
        guard row != hoveredRow else { return }
        if hoveredRow >= 0, hoveredRow < table.numberOfRows {
            (table.view(atColumn: 0, row: hoveredRow, makeIfNecessary: false) as? TrackRowView)?.isHovering = false
            (table.rowView(atRow: hoveredRow, makeIfNecessary: false) as? TrackTableRowView)?.isHovering = false
        }
        hoveredRow = row
        HoverSync.track(table, hovering: row >= 0)
        guard row >= 0, row < table.numberOfRows, track(atRow: row) != nil, isInteractionEnabled else { return }
        (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? TrackRowView)?.isHovering = true
        (table.rowView(atRow: row, makeIfNecessary: false) as? TrackTableRowView)?.isHovering = true
    }

    // MARK: Playback

    fileprivate func play(_ track: Track) {
        let state = DownloadManager.shared.trackState(for: track.id)
        let playable = TrackPlayabilityResolver.playability(of: track, privileges: privileges) == .playable || state.isOffline
        TrackActions.play(track, needsNetwork: state.needsNetwork, isPlayable: playable) {
            player.play(tracks: playableQueue, source: source, startAt: track, context: context)
        }
    }

    @objc private func doubleClicked() {
        guard !isSelecting, isInteractionEnabled, let track = track(atRow: table.clickedRow) else { return }
        play(track)
    }

    fileprivate func playSelection() {
        guard !isSelecting, let row = table.selectedRowIndexes.first, let track = track(atRow: row) else { return }
        play(track)
    }

    // MARK: Selection

    fileprivate func toggleSelection(atRow row: Int) {
        guard let track = track(atRow: row) else { return }
        if selectedIDs.contains(track.id) { selectedIDs.remove(track.id) } else { selectedIDs.insert(track.id) }
        syncTableSelection()
        if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? TrackRowView,
           let item = dataSource.itemIdentifier(forRow: row) {
            configure(cell, item: item)
        }
        onSelectionChange?(selectedIDs)
    }

    fileprivate func selectAllTracks() {
        guard isSelecting else {
            table.selectRowIndexes(IndexSet(integersIn: 1..<max(1, table.numberOfRows - 1)), byExtendingSelection: false)
            return
        }
        let all = Set(tracks.map(\.id))
        setSelectedTrackIDs(selectedIDs == all ? [] : all)
    }

    private func syncTableSelection() {
        guard isSelecting, isViewLoaded else { return }
        var rows = IndexSet()
        for (item, index) in rowTrackIndex where selectedIDs.contains(tracks[index].id) {
            if let row = dataSource.row(forItemIdentifier: item) { rows.insert(row) }
        }
        table.selectRowIndexes(rows, byExtendingSelection: false)
    }

    // MARK: Menu, drag, sheets

    fileprivate func menuTracks(forClickedRow row: Int) -> [Track] {
        guard let clicked = track(atRow: row) else { return [] }
        let selected = isSelecting
            ? tracks.filter { selectedIDs.contains($0.id) }
            : table.selectedRowIndexes.compactMap { track(atRow: $0) }
        let clickedIsSelected = isSelecting ? selectedIDs.contains(clicked.id) : table.selectedRowIndexes.contains(row)
        return clickedIsSelected && selected.count > 1 ? selected : [clicked]
    }

    fileprivate func menuContext(anchorRow: Int) -> TrackMenuContext {
        TrackMenuContext(
            play: { [weak self] track in self?.play(track) },
            removableFromPlaylistID: removableFromPlaylistID,
            onRemoved: { [weak self] removed in self?.onRemoved?(removed) },
            onRecommendationReplaced: onRecommendationReplaced.map { handler in { handler($0, $1) } },
            presentAddToPlaylist: { [weak self] tracks in self?.presentAddToPlaylist(tracks) },
            presentComments: { [weak self] track in self?.presentComments(track) },
            share: { [weak self] track in self?.share(track, anchorRow: anchorRow) })
    }

    private func presentAddToPlaylist(_ tracks: [Track]) {
        AddToPlaylistController.present(tracks: tracks, from: self)
    }

    private func presentComments(_ track: Track) {
        SongCommentsPresenter.present(track: track, from: view.window?.contentViewController ?? self)
    }

    private func share(_ track: Track, anchorRow: Int) {
        let anchor = table.view(atColumn: 0, row: anchorRow, makeIfNecessary: false) ?? table
        anchor.presentShare(ShareLinks.url(for: track))
    }

    fileprivate func pasteboardWriter(forRow row: Int) -> NSPasteboardWriting? {
        guard !isSelecting, let track = track(atRow: row), let url = ShareLinks.url(for: track) else { return nil }
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .URL)
        item.setString("\(track.name) - \(track.artistNames) \(url.absoluteString)", forType: .string)
        return item
    }

    fileprivate func typeSelectString(forRow row: Int) -> String? { track(atRow: row)?.name }

    fileprivate func isTrackRow(_ row: Int) -> Bool { track(atRow: row) != nil }
}

#if DEBUG
extension TrackListController {
    /// `MacShellDebugHooks`: drive the list without clicks.
    func debugRun(_ args: [String]) {
        let row = args.count > 1 ? Int(args[1]) ?? 1 : 1
        switch args.first {
        case "select":
            isSelecting.toggle()
            if isSelecting { setSelectedTrackIDs(Set(tracks.prefix(3).map(\.id))) }
        case "menu":
            let tracks = menuTracks(forClickedRow: row)
            let menu = NSMenu(trackEntries: TrackMenuBuilder.entries(for: tracks, context: menuContext(anchorRow: row)))
            print("MENU row \(row): " + menu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | "))
            fflush(stdout)
        case "play":
            if let track = track(atRow: row) { play(track) }
        case "hover":
            setHoveredRow(row)
        case "add":
            if let track = track(atRow: row) { presentAddToPlaylist([track]) }
        case "rows":
            table.selectRowIndexes(IndexSet(integersIn: row..<(row + 3)), byExtendingSelection: false)
        case "geometry":
            // tracklist:geometry — row rects, the scroll offset and the first songs.
            let rects = (0..<min(4, table.numberOfRows)).map { "\($0):\(table.rect(ofRow: $0))" }
            print("GEOMETRY offset=\(scrollView.contentView.bounds.origin.y) header=\(headerHeight) "
                  + rects.joined(separator: " ") + " tracks=" + tracks.prefix(2).map(\.name).joined(separator: ","))
            fflush(stdout)
        default: break
        }
    }
}
#endif

// MARK: - Delegates

extension TrackListController: NSTableViewDelegate, NSMenuDelegate, TrackRowViewDelegate {
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let item = dataSource?.itemIdentifier(forRow: row) else { return style.desktopRowHeight + 1 }
        return height(of: item)
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        !isSelecting && isInteractionEnabled && isTrackRow(row)
    }

    func tableView(_ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet {
        guard !isSelecting else { return tableView.selectedRowIndexes }
        return proposed.filteredIndexSet { isTrackRow($0) }
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        typeSelectString(forRow: row)
    }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        (rowView as? TrackTableRowView)?.isHovering = false
        if row == hoveredRow { hoveredRow = -1 }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = table.clickedRow
        let tracks = isInteractionEnabled ? menuTracks(forClickedRow: row) : []
        menu.setTrackEntries(TrackMenuBuilder.entries(for: tracks, context: menuContext(anchorRow: row)))
    }

    func trackRowDidRequestPlay(_ row: TrackRowView) {
        guard let id = row.trackID, let track = tracks.first(where: { $0.id == id }) else { return }
        play(track)
    }
}

// MARK: - Data source

/// Adds dragging out songs to the diffable data source.
private final class TrackTableDataSource: NSTableViewDiffableDataSource<Int, TrackListRowID> {
    var pasteboardWriter: ((Int) -> NSPasteboardWriting?)?

    @objc func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        pasteboardWriter?(row)
    }
}

/// Re-runs the controller's width check on every layout pass.
private final class TrackListRootView: NSView {
    var onLayout: (() -> Void)?
    override func layout() {
        super.layout()
        onLayout?()
    }
}

/// The list's scroll view; an embedded list hands the wheel to the page.
final class TrackListScrollView: NSScrollView {
    var forwardsScrollWheel = false

    override func scrollWheel(with event: NSEvent) {
        if forwardsScrollWheel { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}

/// Holds the page's header or footer view in the first or last row.
private final class ChromeCell: NSView {
    private var content: NSView?
    private var insets = NSEdgeInsets()
    private var contentConstraints: [NSLayoutConstraint] = []

    override var isFlipped: Bool { true }

    func setContent(_ view: NSView?, insets: NSEdgeInsets) {
        content?.removeFromSuperview()
        NSLayoutConstraint.deactivate(contentConstraints)
        contentConstraints = []
        content = view
        self.insets = insets
        guard let view else { return }
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        let bottom = bottomAnchor.constraint(greaterThanOrEqualTo: view.bottomAnchor, constant: insets.bottom)
        contentConstraints = [
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: insets.right),
            view.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            bottom,
        ]
        NSLayoutConstraint.activate(contentConstraints)
    }

    /// The height the content needs at `width` (plus insets); 0 without content.
    func measure(width: CGFloat) -> CGFloat {
        guard let content else { return 0 }
        let innerWidth = max(1, width - insets.left - insets.right)
        // Lay the cell out at the new width first (the table resizes it only
        // later), so wrapping text measures against the width it will get.
        if abs(frame.width - width) > 0.5 {
            frame.size.width = width
        }
        layoutSubtreeIfNeeded()
        let constraint = content.widthAnchor.constraint(equalToConstant: innerWidth)
        constraint.isActive = true
        content.layoutSubtreeIfNeeded()
        let height = content.fittingSize.height
        constraint.isActive = false
        return ceil(height + insets.top + insets.bottom)
    }
}

// MARK: - Table

/// Hover tracking for the whole table (one tracking area, refreshed on
/// scroll), Return to play, and the selection mode's click-to-toggle.
private final class TrackTableView: NSTableView, HoverSyncing {
    weak var owner: TrackListController?
    var isInteractionEnabled = true
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        owner?.setHoveredRow(-1)
    }

    func syncHover(chain: Set<ObjectIdentifier>, point: NSPoint?) {
        guard let point, chain.contains(ObjectIdentifier(self)) else { return owner?.setHoveredRow(-1) ?? () }
        updateHover(at: convert(point, from: nil))
    }

    /// Rows move under a still pointer while scrolling.
    func refreshHoverFromMouse() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        updateHover(at: visibleRect.contains(point) ? point : NSPoint(x: -1, y: -1))
    }

    private func updateHover(at point: NSPoint) {
        owner?.setHoveredRow(visibleRect.contains(point) ? row(at: point) : -1)
    }

    override func mouseDown(with event: NSEvent) {
        guard isInteractionEnabled else { return }
        if let owner, owner.isSelecting {
            let row = row(at: convert(event.locationInWindow, from: nil))
            // Leave the click to a control inside the row (none in this mode).
            owner.toggleSelection(atRow: row)
            window?.makeFirstResponder(self)
            return
        }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard isInteractionEnabled else { return }
        super.rightMouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: // Return, Enter
            owner?.playSelection()
        default:
            super.keyDown(with: event)
        }
    }

    override func selectAll(_ sender: Any?) {
        owner?.selectAllTracks()
    }

    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        // Controls in rows (heart, download) take clicks without the table
        // stealing first responder from a header field mid-typing.
        responder is PressableControl ? true : super.validateProposedFirstResponder(responder, for: event)
    }
}

/// Draws the hover and selection fills inset like the SwiftUI rows: a
/// continuous 8pt rounded rect `rowInset` in from the table's edges, the
/// row's 1pt gap left clear.
final class TrackTableRowView: NSTableRowView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("TrackTableRowView")
    var inset: CGFloat = 14 { didSet { if inset != oldValue { needsDisplay = true } } }
    var isHovering = false { didSet { if isHovering != oldValue { needsDisplay = true } } }
    var isSelectingMode = false { didSet { if isSelectingMode != oldValue { needsDisplay = true } } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var fillRect: NSRect {
        NSRect(x: inset, y: 0, width: max(0, bounds.width - 2 * inset), height: max(0, bounds.height - 1))
    }

    private func fill(_ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: fillRect, xRadius: Theme.Radius.standard, yRadius: Theme.Radius.standard).fill()
    }

    override func drawBackground(in dirtyRect: NSRect) {
        if isHovering, !isSelected { fill(.primary(0.06)) }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        if isSelectingMode {
            fill(NativeTheme.accent.withAlphaComponent(0.07))
        } else {
            fill(isEmphasized ? NativeTheme.accent.withAlphaComponent(0.16) : .primary(0.09))
        }
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}
#endif
