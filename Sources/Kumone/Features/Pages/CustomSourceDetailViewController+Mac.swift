#if os(macOS)
import AppKit
import Combine

/// One imported custom source (#82), pushed in the Settings window: what its
/// header says, whether it runs (测试), any update notice it announced, its
/// diagnostics log this launch, and 删除.
@MainActor
final class CustomSourceDetailViewController: NSViewController {
    private let scriptID: String
    private let store = CustomSourceStore.shared
    private var bag = CancellableBag()
    private let form = FormScrollView()

    private let nameRow = FormValueRow(String(localized: "名称"))
    private let versionRow = FormValueRow(String(localized: "版本"))
    private let authorRow = FormValueRow(String(localized: "作者"))
    private let descriptionRow = FormCaptionRow("", color: .labelColor, font: FormMetrics.bodyFont)
    private let homepageRow = FormControlRow(String(localized: "主页"))
    private let homepageButton = NSButton()

    private let enabledToggle = FormSwitch(accessibilityLabel: String(localized: "启用"))
    private let statusRow = FormValueRow(String(localized: "状态"))
    private let failureRow = FormCaptionRow("", color: .systemRed)
    private let lastErrorRow = FormCaptionRow("", color: .systemRed)
    private let testButton = FormButton(String(localized: "测试"))
    private let testSpinner = makeSmallSpinner()

    private let updateSection = FormSection(String(localized: "更新"))
    private let updateLogRow = FormCaptionRow("", color: .labelColor, font: FormMetrics.bodyFont)
    private let updateLinkRow = FormRow()

    private let logEmptyLabel = NSTextField.label(String(localized: "暂无输出"), font: FormMetrics.captionFont,
                                                  color: .secondaryLabelColor)

    private let importedRow = FormValueRow(String(localized: "导入时间"))
    private let originRow = FormValueRow(String(localized: "下载链接"))
    private var shownItem: CustomSourceItem?

    init(scriptID: String) {
        self.scriptID = scriptID
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = form
        title = store.item(id: scriptID)?.metadata.name ?? String(localized: "自定义音源")

        let info = FormSection(String(localized: "信息"))
        [nameRow, versionRow, authorRow].forEach { info.add($0) }
        info.add(descriptionRow)
        homepageButton.bezelStyle = .inline
        homepageButton.isBordered = false
        homepageButton.contentTintColor = .linkColor
        homepageButton.target = self
        homepageButton.action = #selector(openHomepage)
        homepageButton.lineBreakMode = .byTruncatingMiddle
        homepageButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        homepageRow.setAccessory(homepageButton)
        info.add(homepageRow)
        form.add(info)

        let status = FormSection(String(localized: "状态"))
        status.add(FormControlRow(String(localized: "启用"), accessory: enabledToggle))
        enabledToggle.onChange = { [weak self] enabled in
            guard let self else { return }
            store.setEnabled(enabled, id: scriptID)
        }
        status.add(statusRow)
        status.add(failureRow)
        status.add(lastErrorRow)
        testButton.onPress = { [weak self] in self?.test() }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let testLine = NSStackView(views: [testButton, testSpinner, spacer])
        testLine.alignment = .centerY
        status.add(FormRow(content: testLine))
        status.footer = String(localized: "测试会重新启动脚本，确认它能否正常提供音源。")
        form.add(status)

        updateSection.add(updateLogRow)
        let open = FormButton(String(localized: "前往更新")) { [weak self] in self?.openUpdate() }
        let openSpacer = NSView()
        openSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let openLine = NSStackView(views: [open, openSpacer])
        updateLinkRow.setContent(openLine)
        updateSection.add(updateLinkRow)
        form.add(updateSection)

        form.add(diagnosticsSection())

        let source = FormSection(String(localized: "来源"))
        source.add(importedRow)
        originRow.valueLabel.lineBreakMode = .byTruncatingMiddle
        source.add(originRow)
        form.add(source)

        let delete = FormSection()
        let deleteButton = FormButton(String(localized: "删除音源"), destructive: true) { [weak self] in
            guard let self else { return }
            // The items observer below leaves the page once it is gone.
            CustomSourceDeletion.confirm(id: scriptID, in: view.window)
        }
        let deleteSpacer = NSView()
        deleteSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        delete.add(FormRow(content: NSStackView(views: [deleteButton, deleteSpacer])))
        form.add(delete)

        store.$items
            .sinkOnMain { [weak self] items in
                guard let self else { return }
                if let item = items.first(where: { $0.id == self.scriptID }) {
                    self.apply(item)
                } else if self.shownItem != nil {
                    // Deleted (here or elsewhere): nothing left to show.
                    self.settingsNavigation?.pop()
                }
            }
            .store(in: &bag)
        if let item = store.item(id: scriptID) { apply(item) }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reloadLog()
    }

    private func apply(_ item: CustomSourceItem) {
        guard item != shownItem else { return }
        shownItem = item
        title = item.metadata.name
        nameRow.value = item.metadata.name
        versionRow.value = item.metadata.version.isEmpty ? "—" : item.metadata.version
        authorRow.value = item.metadata.author.isEmpty ? "—" : item.metadata.author
        descriptionRow.text = item.metadata.description
        descriptionRow.isHidden = item.metadata.description.isEmpty
        homepageButton.title = item.metadata.homepage
        homepageRow.isHidden = item.homepageURL == nil
        enabledToggle.isOn = item.isEnabled

        switch item.status {
        case .failed(let message):
            statusRow.value = String(localized: "失败")
            failureRow.text = message
            failureRow.isHidden = false
        default:
            statusRow.value = item.status.summary
            failureRow.isHidden = true
        }
        if let error = item.lastError, error != failureRow.text || failureRow.isHidden {
            lastErrorRow.text = String(localized: "最近错误：\(error)")
            lastErrorRow.isHidden = false
        } else {
            lastErrorRow.isHidden = true
        }

        let alert = item.updateAlert
        updateLogRow.text = alert.map { $0.log.isEmpty ? String(localized: "这个音源有新版本。") : $0.log } ?? ""
        updateLogRow.isHidden = alert == nil
        updateLinkRow.isHidden = alert?.updateURL == nil

        importedRow.value = item.importedAt.formatted(date: .abbreviated, time: .shortened)
        originRow.value = item.originURL?.absoluteString ?? String(localized: "本地文件或粘贴")
        originRow.valueLabel.toolTip = item.originURL?.absoluteString
    }

    // MARK: Diagnostics

    private func diagnosticsSection() -> FormSection {
        let section = FormSection(String(localized: "诊断日志"),
                                  footer: String(localized: "脚本本次启动以来的输出与错误。"))
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.textContainerInset = NSSize(width: 0, height: 2)
        text.setAccessibilityLabel(String(localized: "诊断日志"))
        logTextView = text
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 160).isActive = true
        logEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(logEmptyLabel)
        NSLayoutConstraint.activate([
            logEmptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            logEmptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        section.add(FormRow(content: scroll))

        let refresh = FormButton(String(localized: "刷新"), small: true) { [weak self] in self?.reloadLog() }
        let copy = FormButton(String(localized: "拷贝"), small: true) { [weak self] in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self?.logTextView?.string ?? "", forType: .string)
            ToastCenter.shared.show(String(localized: "已拷贝诊断日志"))
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        section.add(FormRow(content: NSStackView(views: [refresh, copy, spacer])))
        return section
    }

    private var logTextView: NSTextView?

    private func reloadLog() {
        Task { [weak self] in
            guard let self else { return }
            let entries = await store.diagnostics(for: scriptID)
            let body = NSMutableAttributedString()
            let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            for entry in entries {
                let color: NSColor = entry.level == .error ? .systemRed : entry.level == .warn ? .systemOrange : .labelColor
                body.append(NSAttributedString(string: entry.formattedLine + "\n",
                                               attributes: [.font: font, .foregroundColor: color]))
            }
            logTextView?.textStorage?.setAttributedString(body)
            logTextView?.scrollToEndOfDocument(nil)
            logEmptyLabel.isHidden = !entries.isEmpty
        }
    }

    // MARK: Actions

    private func test() {
        testButton.isEnabled = false
        testSpinner.startAnimation(nil)
        CustomSourceVerification.run(id: scriptID) { [weak self] _ in
            self?.testButton.isEnabled = true
            self?.testSpinner.stopAnimation(nil)
            self?.reloadLog()
        }
    }

    @objc private func openHomepage() {
        if let url = shownItem?.homepageURL { NSWorkspace.shared.open(url) }
    }

    private func openUpdate() {
        if let url = shownItem?.updateAlert?.updateURL { NSWorkspace.shared.open(url) }
    }
}
#endif
