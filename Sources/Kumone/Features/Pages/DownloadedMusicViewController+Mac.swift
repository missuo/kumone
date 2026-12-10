#if os(macOS)
// 已下载 (macOS), replacing `DownloadedMusicView`: the account's saved songs
// (or one saved playlist/album, `collectionID`) with 下载任务 and 播放全部.
// 选择 (formerly a toolbar button, now in the page header) switches the list
// to its selection mode: 已选择 N 首, 全选 / 取消全选 (⌘A), 移除下载 with a
// confirmation. Also 下载任务 (`DownloadTasksViewController`).
import AppKit
import Combine

final class DownloadedMusicViewController: NSViewController {
    private let model: DownloadedMusicModel
    private let list = TrackListController(style: .full)
    private let headerStack = PageStack(spacing: 16)
    private var stateKey: String?
    private var shownTracks: [Track] = []
    // Normal header
    private let countLabel = NSTextField.label(font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let selectButton = CapsuleButton(title: String(localized: "选择"), symbol: nil, fontSize: 12.5,
                                             padding: NSSize(width: 14, height: 7))
    private let tasksButton = CapsuleButton(title: String(localized: "下载任务"), symbol: "arrow.down.circle",
                                            fontSize: 12.5, padding: NSSize(width: 14, height: 7))
    private let playAllButton = GradientCapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill", fontSize: 12.5,
                                                      horizontalPadding: 14, verticalPadding: 7, shadowOpacity: 0)
    // Selection header
    private let selectedLabel = NSTextField.label(font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let selectAllButton = NSButton()
    private let removeButton = NSButton()
    private let doneButton = CapsuleButton(title: String(localized: "完成"), symbol: nil, fontSize: 12.5,
                                           padding: NSSize(width: 14, height: 7))

    init(collectionID: String? = nil) {
        model = DownloadedMusicModel(collectionID: collectionID)
        super.init(nibName: nil, bundle: nil)
        title = model.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        // NavigationStack used to keep the previous page behind this one; the
        // page paints its own surface so nothing shows through.
        let view = SurfaceView()
        addChild(list)
        list.view.frame = view.bounds
        list.view.autoresizingMask = [.width, .height]
        view.addSubview(list.view)
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        list.source = .none
        list.onSelectionChange = { [weak self] ids in self?.model.selectedIDs = ids }
        selectButton.onPress = { [weak self] in self?.model.toggleSelecting() }
        selectButton.setAccessibilityIdentifier("select-downloads")
        doneButton.onPress = { [weak self] in self?.model.toggleSelecting() }
        doneButton.setAccessibilityIdentifier("select-downloads")
        tasksButton.onPress = { AppRouter.shared.open(.downloadTasks) }
        playAllButton.onPress = { [weak self] in self?.model.playAll() }
        for button in [selectAllButton, removeButton] {
            button.bezelStyle = .inline
            button.isBordered = false
            button.font = .systemFont(ofSize: 12.5, weight: .medium)
            button.target = self
        }
        selectAllButton.action = #selector(toggleSelectAll)
        selectAllButton.keyEquivalent = "a"
        selectAllButton.keyEquivalentModifierMask = .command
        selectAllButton.setAccessibilityIdentifier("select-all-downloads")
        removeButton.title = String(localized: "移除下载")
        removeButton.contentTintColor = .systemRed
        removeButton.action = #selector(removeSelection)
        removeButton.setAccessibilityIdentifier("remove-selected-downloads")
        list.setHeader(headerStack, insets: NSEdgeInsets(top: 12, left: 0, bottom: 16, right: 0))
        model.onChange = { [weak self] in PageTransition.whenIdle(self) { self?.refresh() } }
        model.start()
        refresh()
    }

    private func refresh() {
        title = model.title
        let tracks = model.visibleTracks
        list.isSelecting = model.isSelecting
        if model.isSelecting, list.selectedTrackIDs != model.selectedIDs { list.setSelectedTrackIDs(model.selectedIDs) }
        list.isInteractionEnabled = !model.isRemoving
        if tracks != shownTracks {
            shownTracks = tracks
            list.setTracks(tracks)
        }
        refreshHeader()
    }

    private func refreshHeader() {
        let all = model.tracks
        countLabel.stringValue = String(localized: "已下载 \(all.count) 首")
        tasksButton.count = model.pendingCount > 0 ? String(model.pendingCount) : nil
        playAllButton.isEnabled = !all.isEmpty
        selectButton.isEnabled = !model.isRemoving && !all.isEmpty
        selectedLabel.stringValue = String(localized: "已选择 \(model.selectedIDs.count) 首")
        selectAllButton.title = model.allSelected ? String(localized: "取消全选") : String(localized: "全选")
        selectAllButton.isEnabled = !model.isRemoving
        removeButton.isEnabled = !model.isRemoving && !model.selectedIDs.isEmpty
        doneButton.isEnabled = !model.isRemoving

        // Rebuild the stack only when its structure changes.
        let state: String
        if !model.isReady { state = "loading" }
        else if let error = model.errorMessage, all.isEmpty { state = "error:\(error)" }
        else if all.isEmpty { state = "empty" }
        else { state = "list" }
        let key = "\(model.isSelecting):\(state)"
        guard key != stateKey else { return }
        stateKey = key
        var views: [NSView] = [model.isSelecting ? selectionRow() : actionRow()]
        switch state {
        case "loading": views.append(SpinnerRow(verticalPadding: 140, large: true))
        case "empty":
            views.append(PageStateView(icon: "arrow.down.circle", title: String(localized: "还没有下载歌曲"),
                                       subtitle: String(localized: "在歌曲菜单或歌单页面选择下载，即可离线收听")))
        case "list": break
        default:
            views.append(PageStateView(icon: "exclamationmark.triangle", title: String(localized: "无法读取下载"),
                                       subtitle: model.errorMessage))
        }
        headerStack.replaceAll(views)
        list.headerDidChange()
    }

    private func actionRow() -> NSView {
        let row = NSStackView()
        row.setViews([countLabel], in: .leading)
        row.setViews([selectButton, tasksButton, playAllButton], in: .trailing)
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 0, left: Theme.Layout.contentInset, bottom: 0, right: Theme.Layout.contentInset)
        return row
    }

    private func selectionRow() -> NSView {
        let row = NSStackView()
        row.setViews([selectedLabel], in: .leading)
        row.setViews([selectAllButton, removeButton, doneButton], in: .trailing)
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 0, left: Theme.Layout.contentInset, bottom: 0, right: Theme.Layout.contentInset)
        return row.fixedHeight(28)
    }

    @objc private func toggleSelectAll() {
        guard model.isSelecting else { return }
        model.toggleSelectAll()
        list.setSelectedTrackIDs(model.selectedIDs)
    }

    @objc private func removeSelection() {
        guard let prompt = model.removalPrompt() else { return }
        view.presentRemovalPrompt(prompt)
    }
}

/// The window background behind a page.
final class SurfaceView: NSView {
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }
}

// MARK: - 下载任务

final class DownloadTasksViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let scrollView = NSScrollView()
    private let countLabel = NSTextField.label(font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let pauseAll = CapsuleButton(title: String(localized: "全部暂停"), symbol: "pause.fill", fontSize: 12.5,
                                         padding: NSSize(width: 14, height: 7))
    private let resumeAll = CapsuleButton(title: String(localized: "继续全部"), symbol: "play.fill", fontSize: 12.5,
                                          padding: NSSize(width: 14, height: 7))
    private let moreButton = CircleIconButton(symbol: "ellipsis", side: 30, pointSize: 13,
                                              help: String(localized: "更多下载操作"))
    private let emptyView = PageStateView(icon: "arrow.down.circle", title: String(localized: "暂无下载任务"))
    private var jobs: [DownloadJob] = []
    private var bag = CancellableBag()

    override func loadView() {
        let view = SurfaceView()
        let header = NSStackView()
        header.setViews([countLabel], in: .leading)
        header.setViews([pauseAll, resumeAll, moreButton], in: .trailing)
        header.spacing = 10
        header.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: .init("job"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 8)
        table.selectionHighlightStyle = .none
        table.usesAutomaticRowHeights = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0,
                                                bottom: Theme.Layout.playerChromeClearance + Theme.Layout.scrollBreathingMargin,
                                                right: 0)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)
        view.addSubview(scrollView)
        view.addSubview(emptyView)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Theme.Layout.contentInset),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Theme.Layout.contentInset),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Theme.Layout.contentInset - 10),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -(Theme.Layout.contentInset - 10)),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "下载任务")
        pauseAll.onPress = { DownloadTaskActions.pauseAll() }
        resumeAll.onPress = { DownloadTaskActions.resumeAll() }
        moreButton.onPress = { [weak self] in self?.showMoreMenu() }
        Task { await DownloadManager.shared.start() }
        // Job list changes rebuild rows; byte progress refreshes visible rows only.
        DownloadManager.shared.$jobs
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.reloadJobs() } }
            .store(in: &bag)
        DownloadManager.shared.$network
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.refreshVisibleRows() } }
            .store(in: &bag)
        DownloadManager.shared.progress.$values
            .throttle(for: .milliseconds(250), scheduler: DispatchQueue.main, latest: true)
            .sinkOnMain { [weak self] _ in self?.refreshVisibleRows() }
            .store(in: &bag)
        reloadJobs()
    }

    private func reloadJobs() {
        let next = DownloadTaskActions.displayedJobs
        let structureChanged = next.map(\.id) != jobs.map(\.id)
        jobs = next
        countLabel.stringValue = String(localized: "任务：\(DownloadManager.shared.pendingJobs.count)")
        pauseAll.isEnabled = DownloadTaskActions.canPauseAll
        resumeAll.isEnabled = DownloadTaskActions.canResumeAll
        moreButton.isEnabled = !jobs.isEmpty
        emptyView.isHidden = !jobs.isEmpty
        scrollView.isHidden = jobs.isEmpty
        if structureChanged { table.reloadData() } else { refreshVisibleRows() }
    }

    private func refreshVisibleRows() {
        let visible = table.rows(in: table.visibleRect)
        guard visible.location != NSNotFound else { return }
        for row in visible.location..<NSMaxRange(visible) where jobs.indices.contains(row) {
            (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? DownloadTaskRowView)?.show(jobs[row])
        }
    }

    private func showMoreMenu() {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: String(localized: "重试失败任务")) { DownloadTaskActions.retryFailed() })
        menu.addItem(ClosureMenuItem(title: String(localized: "取消未完成任务")) { [weak self] in
            self?.view.presentRemovalPrompt(DownloadTaskActions.cancelAllPrompt)
        })
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { jobs.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: DownloadTaskRowView.identifier, owner: nil) as? DownloadTaskRowView
            ?? DownloadTaskRowView()
        cell.show(jobs[row])
        return cell
    }
}

/// One download job: artwork, title, artists, controls, progress and status.
private final class DownloadTaskRowView: NSTableCellView, HoverSyncing {
    static let identifier = NSUserInterfaceItemIdentifier("DownloadTaskRow")
    private let artwork = ArtworkImageView(cornerRadius: Theme.Radius.small)
    private let nameLabel = NSTextField.label(font: .systemFont(ofSize: 13, weight: .medium))
    private let artistLabel = NSTextField.label(font: .systemFont(ofSize: 10), color: .secondaryLabelColor)
    private let resumeButton = IconButton(symbol: "play.fill", size: 13, side: 28)
    private let pauseButton = IconButton(symbol: "pause.fill", size: 13, side: 28, help: String(localized: "暂停下载"))
    private let cancelButton = IconButton(symbol: "xmark", size: 13, side: 28, help: String(localized: "取消下载"))
    private let progress = NSProgressIndicator()
    private let statusLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    private let bytesLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                                               color: .secondaryLabelColor)
    private let meteredButton = NSButton()
    private var job: DownloadJob?
    private var hoverArea: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        wantsLayer = true
        layer?.cornerRadius = Theme.Radius.standard
        layer?.cornerCurve = .continuous
        artwork.animatesReveal = false
        for button in [resumeButton, pauseButton, cancelButton] {
            button.tint = .secondaryLabelColor
            button.hoverFill = .clear
        }
        resumeButton.toolTip = String(localized: "继续下载")
        resumeButton.setAccessibilityLabel(String(localized: "继续下载"))
        resumeButton.onPress = { [weak self] in self?.job.map(DownloadTaskActions.resume) }
        pauseButton.onPress = { [weak self] in self?.job.map(DownloadTaskActions.pause) }
        cancelButton.onPress = { [weak self] in self?.job.map(DownloadTaskActions.cancel) }
        progress.style = .bar
        progress.isIndeterminate = false
        progress.controlSize = .small
        progress.minValue = 0
        progress.maxValue = 1
        meteredButton.title = String(localized: "使用当前网络下载")
        meteredButton.isBordered = false
        meteredButton.font = .systemFont(ofSize: 11.5)
        meteredButton.contentTintColor = NativeTheme.accent
        meteredButton.target = self
        meteredButton.action = #selector(useCurrentNetwork)

        let titles = NSStackView(views: [nameLabel, artistLabel])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 2
        let top = NSStackView()
        top.setViews([titles], in: .leading)
        top.setViews([resumeButton, pauseButton, cancelButton], in: .trailing)
        top.spacing = 10
        let status = NSStackView()
        status.setViews([statusLabel], in: .leading)
        status.setViews([bytesLabel], in: .trailing)
        let column = PageStack([top, progress, status], spacing: 6)
        column.addArrangedSubview(meteredButton)
        column.alignment = .leading
        for view in [artwork, column] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            artwork.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            artwork.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            artwork.widthAnchor.constraint(equalToConstant: 42),
            artwork.heightAnchor.constraint(equalToConstant: 42),
            column.leadingAnchor.constraint(equalTo: artwork.trailingAnchor, constant: 12),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: 10),
            bottomAnchor.constraint(greaterThanOrEqualTo: artwork.bottomAnchor, constant: 10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ job: DownloadJob) {
        self.job = job
        nameLabel.stringValue = job.track.name
        artistLabel.stringValue = job.track.artistNames
        artwork.url = job.track.album.picUrl?.resizedImageURL(160)
        resumeButton.isHidden = !job.status.canResume
        resumeButton.symbolName = job.status == .paused ? "play.fill" : "arrow.clockwise"
        pauseButton.isHidden = job.status.canResume || ![.queued, .resolving, .downloading].contains(job.status)
        let (received, expected) = DownloadTaskActions.bytes(job)
        progress.isHidden = !DownloadTaskActions.showsProgress(job)
        if expected > 0 { progress.doubleValue = min(1, Double(received) / Double(expected)) }
        statusLabel.stringValue = DownloadTaskActions.statusText(job)
        bytesLabel.stringValue = DownloadTaskActions.byteText(job) ?? ""
        meteredButton.isHidden = !DownloadTaskActions.waitsForWiFi(job)
    }

    @objc private func useCurrentNetwork() { job.map(DownloadTaskActions.useCurrentNetwork) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { setHovering(true) }
    override func mouseExited(with event: NSEvent) { setHovering(false) }

    func syncHover(chain: Set<ObjectIdentifier>, point: NSPoint?) {
        setHovering(chain.contains(ObjectIdentifier(self)))
    }

    private var isHovering = false

    private func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        HoverSync.track(self, hovering: hovering)
        layer?.backgroundColor = hovering ? resolvedCGColor(.primary(0.06)) : nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        setHovering(false)
        HoverSync.schedule(window)
    }
}
#endif
