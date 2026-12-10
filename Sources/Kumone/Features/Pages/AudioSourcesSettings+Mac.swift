#if os(macOS)
import AppKit
import Combine
import UniformTypeIdentifiers

/// The 音源 group of the Settings page (shown while 灰色歌曲解锁 is on, #82):
/// one ordered list of the built-in and imported custom sources, each with
/// its switch, reordered by dragging (or 上移/下移 in the context menu); a
/// custom source shows its status and opens its detail page. 导入音源 adds a
/// script from a file, a link or pasted text.
@MainActor
final class AudioSourcesSettingsSection {
    let section = FormSection(String(localized: "音源"), footer: CustomSourceImport.footer)
    private let list: AudioSourceListView
    private let push: (NSViewController) -> Void

    init(push: @escaping (NSViewController) -> Void) {
        self.push = push
        list = AudioSourceListView()
        list.onOpen = { id in push(CustomSourceDetailViewController(scriptID: id)) }
        section.add(FormRow(content: list, insets: NSEdgeInsets()))

        let importButton = NSPopUpButton(frame: .zero, pullsDown: true)
        importButton.controlSize = .regular
        importButton.font = FormMetrics.bodyFont
        importButton.addItem(withTitle: CustomSourceImport.importTitle)
        for (title, selector) in [(CustomSourceImport.fromFileTitle, #selector(CustomSourceImporterMac.importFile(_:))),
                                  (CustomSourceImport.fromURLTitle, #selector(CustomSourceImporterMac.importURL(_:))),
                                  (CustomSourceImport.fromTextTitle, #selector(CustomSourceImporterMac.importText(_:)))] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = CustomSourceImporterMac.shared
            importButton.menu?.addItem(item)
        }
        importButton.setAccessibilityLabel(CustomSourceImport.importTitle)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [importButton, spacer])
        section.add(FormRow(content: row))
    }

    func setShown(_ shown: Bool) {
        section.isHidden = !shown
        section.box.rows.forEach { $0.isHidden = !shown }
    }
}

// MARK: - The list

/// A non-scrolling table of `CustomSourceStore.shared.sources` that grows to
/// fit its rows, inside the form's group box.
private final class AudioSourceListView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var onOpen: ((String) -> Void)?
    private let store = CustomSourceStore.shared
    private let scroll = PassScrollView()
    private let table = NSTableView()
    private var entries: [AudioSourceEntry] = []
    private var items: [String: CustomSourceItem] = [:]
    private var heightConstraint: NSLayoutConstraint!
    private var bag = CancellableBag()
    private static let dragType = NSPasteboard.PasteboardType("app.kumone.audio-source-row")
    private static let builtInHeight: CGFloat = 38
    private static let customHeight: CGFloat = 50

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let column = NSTableColumn(identifier: .init("source"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.style = .plain
        table.gridStyleMask = []
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([Self.dragType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.draggingDestinationFeedbackStyle = .gap
        table.doubleAction = #selector(doubleClicked)
        table.target = self
        table.setAccessibilityLabel(String(localized: "音源"))
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        addPinned(scroll)
        heightConstraint = heightAnchor.constraint(equalToConstant: 0)
        heightConstraint.isActive = true

        coalescedChanges(of: store) { [weak self] in self?.reload() }.store(in: &bag)
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func reload() {
        let newEntries = store.sources
        let newItems = Dictionary(uniqueKeysWithValues: store.items.map { ($0.id, $0) })
        guard newEntries != entries || newItems != items else { return }
        entries = newEntries
        items = newItems
        table.reloadData()
        heightConstraint.constant = entries.reduce(0) { $0 + height(for: $1) }
    }

    private func height(for entry: AudioSourceEntry) -> CGFloat {
        entry.isCustom ? Self.customHeight : Self.builtInHeight
    }

    // MARK: Data source

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        height(for: entries[row])
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = SeparatedRowView()
        view.showsSeparator = row > 0
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: AudioSourceCell.identifier, owner: nil) as? AudioSourceCell)
            ?? AudioSourceCell()
        let entry = entries[row]
        let item = entry.id.customScriptID.flatMap { items[$0] }
        cell.configure(entry, item: item)
        cell.onToggle = { [weak self] enabled in self?.store.setSourceEnabled(enabled, for: entry.id) }
        cell.onOpen = { [weak self] in
            if let id = entry.id.customScriptID { self?.onOpen?(id) }
        }
        return cell
    }

    @objc private func doubleClicked() {
        let row = table.clickedRow
        guard entries.indices.contains(row), let id = entries[row].id.customScriptID else { return }
        onOpen?(id)
    }

    // MARK: Reordering

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.dragType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingSource as? NSTableView === table else { return [] }
        if dropOperation == .on { tableView.setDropRow(row, dropOperation: .above) }
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let string = info.draggingPasteboard.pasteboardItems?.first?.string(forType: Self.dragType),
              let from = Int(string), entries.indices.contains(from) else { return false }
        guard row != from, row != from + 1 else { return false }
        store.moveSources(fromOffsets: IndexSet(integer: from), toOffset: row)
        return true
    }

    // MARK: Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow
        guard entries.indices.contains(row) else { return }
        let entry = entries[row]
        func add(_ title: String, enabled: Bool = true, _ action: @escaping () -> Void) {
            let item = ClosureMenuItem(title: title, action: action)
            item.isEnabled = enabled
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        add(String(localized: "上移"), enabled: row > 0) { [weak self] in
            self?.store.moveSources(fromOffsets: IndexSet(integer: row), toOffset: row - 1)
        }
        add(String(localized: "下移"), enabled: row < entries.count - 1) { [weak self] in
            self?.store.moveSources(fromOffsets: IndexSet(integer: row), toOffset: row + 2)
        }
        guard let id = entry.id.customScriptID else { return }
        menu.addItem(.separator())
        add(String(localized: "详情…")) { [weak self] in self?.onOpen?(id) }
        add(String(localized: "测试")) { CustomSourceVerification.run(id: id) }
        menu.addItem(.separator())
        add(String(localized: "删除…")) { [weak self] in
            CustomSourceDeletion.confirm(id: id, in: self?.window)
        }
    }
}

/// Passes wheel events on to the form, so the list never traps scrolling.
private final class PassScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }
}

/// A row with the form's inset hairline above it.
private final class SeparatedRowView: NSTableRowView {
    var showsSeparator = false

    override func drawBackground(in dirtyRect: NSRect) {}

    override func drawSeparator(in dirtyRect: NSRect) {}

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard showsSeparator else { return }
        NSColor.separatorColor.setFill()
        let inset = FormMetrics.rowInsets
        let scale = window?.backingScaleFactor ?? 2
        NSRect(x: inset.left, y: isFlipped ? 0 : bounds.height - 1 / scale,
               width: bounds.width - inset.left - inset.right, height: 1 / scale).fill()
    }

    override var isFlipped: Bool { true }
}

private final class AudioSourceCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("AudioSourceCell")
    var onToggle: ((Bool) -> Void)?
    var onOpen: (() -> Void)?
    private let handle = NSImageView()
    private let nameLabel = NSTextField.label(font: FormMetrics.bodyFont)
    private let detailLabel = NSTextField.label(font: FormMetrics.captionFont, color: .secondaryLabelColor)
    private let toggle = FormSwitch()
    private let infoButton = NSButton()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        handle.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        handle.contentTintColor = .tertiaryLabelColor
        handle.toolTip = String(localized: "拖动调整顺序")
        handle.setAccessibilityElement(false)
        let texts = NSStackView(views: [nameLabel, detailLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 3
        texts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        infoButton.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: String(localized: "详情"))
        infoButton.isBordered = false
        infoButton.bezelStyle = .regularSquare
        infoButton.contentTintColor = .secondaryLabelColor
        infoButton.toolTip = String(localized: "详情")
        infoButton.target = self
        infoButton.action = #selector(openPressed)
        toggle.onChange = { [weak self] in self?.onToggle?($0) }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [handle, texts, spacer, infoButton, toggle])
        row.alignment = .centerY
        row.spacing = 8
        row.setCustomSpacing(10, after: infoButton)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: FormMetrics.rowInsets.left),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -FormMetrics.rowInsets.right),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ entry: AudioSourceEntry, item: CustomSourceItem?) {
        nameLabel.stringValue = entry.displayName
        toggle.isOn = entry.isEnabled
        toggle.setAccessibilityLabel(entry.displayName)
        infoButton.isHidden = !entry.isCustom
        if let item {
            detailLabel.isHidden = false
            detailLabel.stringValue = item.listSubtitle
            detailLabel.toolTip = item.listSubtitle
            detailLabel.textColor = item.status.isFailure ? .systemRed : .secondaryLabelColor
            infoButton.setAccessibilityLabel(String(localized: "\(entry.displayName) 详情"))
        } else {
            detailLabel.isHidden = true
        }
    }

    @objc private func openPressed() { onOpen?() }
}

// MARK: - Actions shared by the list and the detail page

@MainActor
enum CustomSourceVerification {
    static func run(id: String, completion: ((CustomSourceItem.Status) -> Void)? = nil) {
        Task {
            let status = await CustomSourceStore.shared.verify(id: id)
            switch status {
            case .ready: ToastCenter.shared.show(String(localized: "测试通过：\(status.summary)"))
            case .failed(let message): ToastCenter.shared.show(String(localized: "测试失败：\(message)"))
            case .unknown: break
            }
            completion?(status)
        }
    }
}

@MainActor
enum CustomSourceDeletion {
    static func confirm(id: String, in window: NSWindow?, onDeleted: (() -> Void)? = nil) {
        guard let item = CustomSourceStore.shared.item(id: id) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "删除「\(item.metadata.name)」？")
        alert.informativeText = String(localized: "删除后需重新导入才能使用这个音源。")
        let delete = alert.addButton(withTitle: String(localized: "删除"))
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "取消"))
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            CustomSourceStore.shared.remove(id: id)
            onDeleted?()
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: handle) }
        else { handle(alert.runModal()) }
    }
}

/// 从文件导入… / 从链接导入… / 粘贴脚本导入…, presented on the Settings window.
@MainActor
final class CustomSourceImporterMac: NSObject {
    static let shared = CustomSourceImporterMac()

    private var window: NSWindow? {
        NSApp.windows.first { $0 is SettingsWindow && $0.isVisible } ?? NSApp.keyWindow
    }

    @objc func importFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.javaScript, .plainText, .text, .data]
        panel.message = String(localized: "选择洛雪音乐自定义源脚本（.js）")
        let handle: (NSApplication.ModalResponse) -> Void = { [weak panel] response in
            guard response == .OK, let url = panel?.url else { return }
            CustomSourceImport.run { try await CustomSourceStore.shared.import(from: url) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handle) }
        else { handle(panel.runModal()) }
    }

    @objc func importURL(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = String(localized: "从链接导入")
        alert.informativeText = String(localized: "输入自定义源脚本的 http(s) 下载链接。")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 22))
        field.placeholderString = "https://"
        if let pasted = NSPasteboard.general.string(forType: .string), CustomSourceImport.url(from: pasted) != nil {
            field.stringValue = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "导入"))
        alert.addButton(withTitle: String(localized: "取消"))
        alert.window.initialFirstResponder = field
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            guard let url = CustomSourceImport.url(from: field.stringValue) else {
                ToastCenter.shared.show(CustomSourceError.unsupportedURL.localizedDescription)
                return
            }
            CustomSourceImport.run { try await CustomSourceStore.shared.import(from: url) }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: handle) }
        else { handle(alert.runModal()) }
    }

    @objc func importText(_ sender: Any?) {
        let editor = CustomSourcePasteViewController()
        if let presenter = window?.contentViewController {
            presenter.presentAsSheet(editor)
        }
    }
}

/// 粘贴脚本: a monospaced text editor and 导入.
private final class CustomSourcePasteViewController: NSViewController, NSTextViewDelegate {
    private let importButton = NSButton()

    override func loadView() {
        let title = NSTextField.label(String(localized: "粘贴脚本"), font: .boldSystemFont(ofSize: 13))
        let hint = NSTextField.label(String(localized: "粘贴洛雪音乐自定义源脚本的完整内容。"),
                                     font: FormMetrics.captionFont, color: .secondaryLabelColor)
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        let text = scroll.documentView as! NSTextView
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.allowsUndo = true
        text.delegate = self
        text.setAccessibilityLabel(String(localized: "脚本内容"))
        self.editor = text

        let cancelButton = NSButton(title: String(localized: "取消"), target: self, action: #selector(dismissSheet))
        cancelButton.keyEquivalent = "\u{1b}"
        importButton.title = String(localized: "导入")
        importButton.bezelStyle = .push
        importButton.keyEquivalent = "\r"
        importButton.keyEquivalentModifierMask = .command
        importButton.target = self
        importButton.action = #selector(importScript)
        importButton.isEnabled = false
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, cancelButton, importButton])

        let stack = NSStackView(views: [title, hint, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        for view in [scroll, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        }
        scroll.heightAnchor.constraint(equalToConstant: 260).isActive = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalToConstant: 480).isActive = true
        view = stack
    }

    private var editor: NSTextView?

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(editor)
    }

    func textDidChange(_ notification: Notification) {
        importButton.isEnabled = !(editor?.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    @objc private func dismissSheet() { dismiss(nil) }

    @objc private func importScript() {
        let script = editor?.string ?? ""
        dismiss(nil)
        CustomSourceImport.run { try CustomSourceStore.shared.importScript(script) }
    }
}
#endif
