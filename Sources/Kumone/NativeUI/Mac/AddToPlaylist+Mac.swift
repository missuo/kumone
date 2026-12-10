#if os(macOS)
// `AddToPlaylistController` (macOS) — the 收藏到歌单 sheet (`AddToPlaylistSheet`):
// 340pt wide; the account's own playlists (36pt cover, name, 首 count, a
// spinner on the one being added to), or 还没有创建歌单; a 新建歌单 field with
// 创建并收藏 at the bottom; a status line for errors. Esc closes it.
//
//     AddToPlaylistController.present(tracks: [track], from: someViewController)
import AppKit
import Combine

final class AddToPlaylistController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private let model: AddToPlaylistModel
    private let statusLabel = NSTextField.label(font: NativeTheme.font(12.5, .medium), lines: 0)
    private let table = NSTableView()
    private let scrollView = NSScrollView()
    private let emptyView = NSStackView()
    private let nameField = NSTextField()
    private let createButton = NSButton()
    private var playlists: [PlaylistSummary] = []
    private var bag = CancellableBag()

    /// Presents the sheet on `presenter`'s window (its content controller).
    static func present(tracks: [Track], from presenter: NSViewController) {
        guard !tracks.isEmpty else { return }
        let host = presenter.view.window?.contentViewController ?? presenter
        host.presentAsSheet(AddToPlaylistController(tracks: tracks))
    }

    init(tracks: [Track]) {
        model = AddToPlaylistModel(tracks: tracks)
        super.init(nibName: nil, bundle: nil)
        model.onChange = { [weak self] in self?.refresh() }
        model.dismiss = { [weak self] in self?.close() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let title = NSTextField.label(String(localized: "收藏到歌单"), font: .systemFont(ofSize: NSFont.systemFontSize, weight: .bold))
        statusLabel.setAccessibilityIdentifier("addToPlaylistStatus")
        statusLabel.isHidden = true

        let column = NSTableColumn(identifier: .init("playlist"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = 49
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.selectionHighlightStyle = .none
        table.focusRingType = .none
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.contentInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        scrollView.automaticallyAdjustsContentInsets = false

        let emptyIcon = NSImageView(image: NSImage.symbol("music.note.list", pointSize: 40) ?? NSImage())
        emptyIcon.contentTintColor = .tertiaryLabelColor
        let emptyTitle = NSTextField.label(String(localized: "还没有创建歌单"), font: .systemFont(ofSize: 13, weight: .bold))
        emptyView.setViews([emptyIcon, emptyTitle], in: .center)
        emptyView.orientation = .vertical
        emptyView.spacing = 12

        nameField.placeholderString = String(localized: "新建歌单")
        nameField.bezelStyle = .roundedBezel
        nameField.delegate = self
        nameField.translatesAutoresizingMaskIntoConstraints = false
        createButton.title = String(localized: "创建并收藏")
        createButton.bezelStyle = .push
        createButton.target = self
        createButton.action = #selector(create)
        createButton.translatesAutoresizingMaskIntoConstraints = false
        createButton.setContentHuggingPriority(.required, for: .horizontal)

        let topDivider = NSBox(), bottomDivider = NSBox()
        for divider in [topDivider, bottomDivider] {
            divider.boxType = .separator
            divider.alphaValue = 0.4
        }
        let root = NSView()
        for view in [title, statusLabel, topDivider, scrollView, emptyView, bottomDivider, nameField, createButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        let listHeight = scrollView.heightAnchor.constraint(equalToConstant: 280)
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 340),
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            title.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -16),
            statusLabel.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 16),
            statusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            topDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            listHeight,
            emptyView.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            bottomDivider.topAnchor.constraint(equalTo: scrollView.bottomAnchor),
            bottomDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            nameField.topAnchor.constraint(equalTo: bottomDivider.bottomAnchor, constant: 12),
            nameField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            createButton.leadingAnchor.constraint(equalTo: nameField.trailingAnchor, constant: 8),
            createButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            createButton.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            root.bottomAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 12),
        ])
        dividerBelowTitle = topDivider.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 16)
        dividerBelowStatus = topDivider.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 12)
        dividerBelowTitle?.isActive = true
        emptyHeight = listHeight
        view = root
    }

    private var dividerBelowTitle: NSLayoutConstraint?
    private var dividerBelowStatus: NSLayoutConstraint?
    private var emptyHeight: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        AccountStore.shared.$userPlaylists
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.reloadPlaylists() } }
            .store(in: &bag)
        reloadPlaylists()
        refresh()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // No row takes focus on open (macOS 27 drew a focus ring there, #97).
        view.window?.makeFirstResponder(nil)
    }

    private func reloadPlaylists() {
        playlists = model.playlists
        table.reloadData()
        let empty = playlists.isEmpty
        scrollView.isHidden = empty
        emptyView.isHidden = !empty
        emptyHeight?.constant = empty ? 200 : 280
    }

    private func refresh() {
        let message = model.statusMessage
        statusLabel.stringValue = message ?? ""
        statusLabel.isHidden = message == nil
        // Title to divider: 16pt below the title, or the message then 12pt.
        dividerBelowTitle?.isActive = message == nil
        dividerBelowStatus?.isActive = message != nil
        createButton.isEnabled = !model.isBusy
            && !nameField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        table.isEnabled = !model.isBusy
        let visible = table.rows(in: table.visibleRect)
        if visible.location != NSNotFound {
            for row in visible.location..<NSMaxRange(visible) {
                (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? PlaylistPickRow)?
                    .setBusy(playlists[row].id == model.busyPlaylistID, enabled: !model.isBusy)
            }
        }
    }

    private func close() {
        if let presenting = presentingViewController { presenting.dismiss(self) } else { dismiss(self) }
    }

    override func cancelOperation(_ sender: Any?) { close() }

    @objc private func rowClicked() {
        let row = table.clickedRow
        guard playlists.indices.contains(row) else { return }
        model.add(to: playlists[row])
    }

    @objc private func create() { model.createAndAdd(name: nameField.stringValue) }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if createButton.isEnabled { create() }
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        return false
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { playlists.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: PlaylistPickRow.identifier, owner: nil) as? PlaylistPickRow
            ?? PlaylistPickRow()
        let playlist = playlists[row]
        cell.show(playlist)
        cell.setBusy(playlist.id == model.busyPlaylistID, enabled: !model.isBusy)
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        HoverRowView()
    }
}

/// One playlist: 36pt cover, name and track count, a spinner while adding.
private final class PlaylistPickRow: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("PlaylistPickRow")
    private let cover = ArtworkImageView(cornerRadius: 6)
    private let nameLabel = NSTextField.label(font: NativeTheme.font(13, .medium))
    private let countLabel = NSTextField.label(font: NativeTheme.font(11), color: .secondaryLabelColor)
    private let spinner = NSProgressIndicator()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        cover.animatesReveal = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let labels = NSStackView(views: [nameLabel, countLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        for view in [cover, labels, spinner] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            cover.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            cover.centerYAnchor.constraint(equalTo: centerYAnchor),
            cover.widthAnchor.constraint(equalToConstant: 36),
            cover.heightAnchor.constraint(equalToConstant: 36),
            labels.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: 10),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: spinner.leadingAnchor, constant: -8),
            spinner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ playlist: PlaylistSummary) {
        nameLabel.stringValue = playlist.name
        countLabel.stringValue = String(localized: "\(playlist.trackCount) 首")
        cover.url = playlist.coverURL?.resizedImageURL(80)
        setAccessibilityLabel("\(playlist.name)，\(countLabel.stringValue)")
    }

    func setBusy(_ busy: Bool, enabled: Bool) {
        busy ? spinner.startAnimation(nil) : spinner.stopAnimation(nil)
        alphaValue = enabled || busy ? 1 : 0.5
    }
}

/// `interactiveRow`: an 8pt rounded hover fill.
private final class HoverRowView: NSTableRowView, HoverSyncing {
    private var area: NSTrackingArea?
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            HoverSync.track(self, hovering: hovering)
            needsDisplay = true
        }
    }

    func syncHover(chain: Set<ObjectIdentifier>, point: NSPoint?) {
        hovering = chain.contains(ObjectIdentifier(self))
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        hovering = false
        HoverSync.schedule(window)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        self.area = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func drawBackground(in dirtyRect: NSRect) {
        guard hovering else { return }
        NSColor.primary(0.06).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 0), xRadius: Theme.Radius.standard,
                     yRadius: Theme.Radius.standard).fill()
    }
}
#endif
