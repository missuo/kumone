#if os(macOS)
import AppKit
import Combine

/// 存储空间, pushed from Settings: the Mac's capacity with Kumone's share,
/// then image cache, song cache (switch #158, limit, clear), downloads and
/// app data. Reloads whenever it appears or the app becomes active, and when
/// the cache settings change.
@MainActor
final class StorageSpaceViewController: NSViewController {
    private let model = StorageSpaceModel()
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()
    private let form = FormScrollView()

    private let capacityTitle = NSTextField.label("Mac", font: .boldSystemFont(ofSize: NSFont.systemFontSize))
    private let capacityText = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                                                 color: .secondaryLabelColor)
    private let capacityBar = StorageCapacityBarView()
    private let capacityLoading = NSStackView()
    private let capacityUnavailable = NSTextField.label(String(localized: "暂时无法读取设备容量"),
                                                        font: FormMetrics.bodyFont, color: .secondaryLabelColor)
    private let capacityLoaded = NSStackView()
    private let totalRow = FormValueRow("")
    private let imageRow = FormValueRow(String(localized: "图片缓存"), symbol: "photo.on.rectangle")
    private let clearImages = ClearButtonRow(String(localized: "清除图片缓存"))
    private let musicRow = FormValueRow(String(localized: "歌曲缓存"), symbol: "music.note")
    private let cacheToggle = FormSwitch(accessibilityLabel: String(localized: "歌曲缓存"))
    private var limitRow: FormControlRow!
    private let clearMusic = ClearButtonRow(String(localized: "清除歌曲缓存"))
    private let downloadsRow = FormNavigationRow(String(localized: "已下载"), symbol: "arrow.down.circle", value: "—")
    private let downloadsSection = FormSection()
    private let appDataRow = FormValueRow(String(localized: "应用数据"), symbol: "internaldrive")
    private let messageRow = FormCaptionRow("", font: .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .footnote).pointSize))

    override func loadView() {
        title = String(localized: "存储空间")
        view = form
        buildCapacity()

        let total = FormSection()
        totalRow.valueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        totalRow.valueLabel.textColor = .labelColor
        total.add(totalRow)
        form.add(total)

        let images = FormSection(nil, footer: String(localized: "清除后保留已下载歌曲的封面。"))
        images.add(imageRow)
        clearImages.button.onPress = { [weak self] in self?.clear(.imageCache) }
        images.add(clearImages)
        form.add(images)

        let music = FormSection(nil, footer: String(localized: "暂存最近播放的歌曲，不含已下载音乐。"))
        music.add(musicRow)
        cacheToggle.onChange = { [settings] in settings.enableAudioCache = $0 }
        music.add(FormControlRow(String(localized: "歌曲缓存"), accessory: cacheToggle))
        let limit = FormPopUp<Int64>(options: [("512 MB", Int64(512) << 20), ("2 GB", Int64(2) << 30),
                                               ("8 GB", Int64(8) << 30), (String(localized: "不限"), 0)]) { [settings] in
            settings.audioCacheLimit = $0
        }
        limit.setAccessibilityLabel(String(localized: "上限"))
        limitRow = FormControlRow(String(localized: "上限"), accessory: limit)
        music.add(limitRow)
        clearMusic.button.onPress = { [weak self] in self?.clear(.musicCache) }
        music.add(clearMusic)
        form.add(music)

        downloadsRow.onPress = {
            NotificationCenter.default.post(name: .showDownloadedMusic, object: nil)
            AppDelegate.shared?.reopenMainWindow()
        }
        downloadsRow.valueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        downloadsSection.add(downloadsRow)
        form.add(downloadsSection)

        let appData = FormSection(nil, footer: String(localized: "应用、歌词、离线封面与账号资料。"))
        appData.add(appDataRow)
        form.add(appData)

        let message = FormSection()
        message.add(messageRow)
        form.add(message)

        for row in [imageRow, musicRow, appDataRow] {
            row.valueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        }

        coalescedChanges(of: model) { [weak self] in self?.apply() }.store(in: &bag)
        settings.$enableAudioCache
            .sinkDistinctOnMain { [weak self] enabled in
                self?.cacheToggle.isOn = enabled
                self?.limitRow.isHidden = !enabled
            }
            .store(in: &bag)
        settings.$audioCacheLimit
            .sinkDistinctOnMain { [weak limit] in limit?.select($0) }
            .store(in: &bag)
        // A changed limit or switch trims or keeps the cache: show the result.
        settings.$audioCacheLimit.map { _ in () }
            .merge(with: settings.$enableAudioCache.map { _ in () })
            .dropFirst(2)
            .sinkOnMain { [weak self] in
                Task { [weak self] in await self?.model.reload() }
            }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sinkOnMain { [weak self] _ in self?.reloadIfVisible() }
            .store(in: &bag)
        apply()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reloadIfVisible(force: true)
    }

    private func reloadIfVisible(force: Bool = false) {
        guard force || view.window != nil, !model.isClearing else { return }
        Task { await model.reload() }
    }

    private func clear(_ category: StorageCategory) {
        Task { await model.clear(category) }
    }

    // MARK: Layout

    private func buildCapacity() {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        capacityTitle.stringValue = "Mac"
        let header = NSStackView(views: [capacityTitle, spacer, capacityText])
        header.alignment = .firstBaseline
        capacityLoaded.orientation = .vertical
        capacityLoaded.alignment = .leading
        capacityLoaded.spacing = 12
        capacityLoaded.addArrangedSubview(header)
        capacityLoaded.addArrangedSubview(capacityBar)
        for view in [header, capacityBar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: capacityLoaded.widthAnchor).isActive = true
        }
        let spinner = makeSmallSpinner()
        spinner.startAnimation(nil)
        capacityLoading.addArrangedSubview(spinner)
        capacityLoading.addArrangedSubview(NSTextField.label(String(localized: "正在计算存储空间…"),
                                                             font: FormMetrics.bodyFont, color: .secondaryLabelColor))
        capacityLoading.spacing = 8
        let stack = NSStackView(views: [capacityLoaded, capacityLoading, capacityUnavailable])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        capacityLoaded.translatesAutoresizingMaskIntoConstraints = false
        capacityLoaded.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let section = FormSection()
        section.add(FormRow(content: stack))
        form.add(section)
    }

    private func apply() {
        let snapshot = model.snapshot
        if let capacity = snapshot?.device {
            capacityLoaded.isHidden = false
            capacityLoading.isHidden = true
            capacityUnavailable.isHidden = true
            capacityText.stringValue = String(localized: "已用 \(format(capacity.used))，共 \(format(capacity.total))")
            capacityBar.show(capacity, appBytes: snapshot?.appBytes ?? 0)
        } else {
            capacityLoaded.isHidden = true
            capacityLoading.isHidden = !model.isLoading
            capacityUnavailable.isHidden = model.isLoading
        }

        totalRow.titleLabel.stringValue = snapshot?.partial == true
            ? String(localized: "已统计的 Kumone 占用") : String(localized: "Kumone 占用")
        totalRow.value = snapshot.map { format($0.appBytes) } ?? "—"
        imageRow.value = size(.imageCache)
        musicRow.value = size(.musicCache)
        downloadsRow.value = size(.downloads)
        appDataRow.value = size(.appData)

        let busy = model.isLoading || model.isClearing
        clearImages.update(enabled: !busy && (snapshot?[.imageCache] ?? 0) > 0,
                           clearing: model.clearingCategory == .imageCache)
        clearMusic.update(enabled: !busy && (snapshot?[.musicCache] ?? 0) > 0,
                          clearing: model.clearingCategory == .musicCache)

        if let other = snapshot?.otherAccountDownloads, other > 0 {
            downloadsSection.footer = String(localized: "其他账号的下载占用 \(format(other))。")
        } else {
            downloadsSection.footer = nil
        }

        let message = model.message ?? (snapshot?.partial == true ? String(localized: "部分存储信息不可用") : nil)
        messageRow.text = message ?? ""
        messageRow.isHidden = message == nil
        if let message { NSAccessibility.post(element: messageRow, notification: .announcementRequested,
                                              userInfo: [.announcement: message]) }
    }

    private func size(_ category: StorageCategory) -> String {
        guard let snapshot = model.snapshot, !snapshot.unavailableCategories.contains(category) else { return "—" }
        return format(snapshot[category])
    }

    private func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// 清除…: a destructive button with a spinner beside it while clearing.
private final class ClearButtonRow: FormRow {
    let button: FormButton
    private let spinner = makeSmallSpinner()

    init(_ title: String) {
        button = FormButton(title, destructive: true)
        super.init(insets: FormMetrics.rowInsets)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [button, spinner, spacer])
        stack.alignment = .centerY
        setContent(stack)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(enabled: Bool, clearing: Bool) {
        button.isEnabled = enabled
        if clearing { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }
}
#endif
