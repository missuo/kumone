#if os(iOS)
import Combine
import UIKit

/// Settings ▸ 存储空间: device capacity, what Kumone occupies, and the
/// image/song caches with their clear buttons (port of `StorageSpaceView`).
final class StorageSpaceViewController: SettingsListController {
    private let model = StorageSpaceModel()
    private let settings = SettingsManager.shared
    private let onManageDownloads: () -> Void
    private var automaticLimitMB: Int?
    private var cacheTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var cacheKey: Int?

    init(onManageDownloads: @escaping () -> Void) {
        self.onManageDownloads = onManageDownloads
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "存储空间")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: model, settings) { [weak self] in
            self?.setNeedsRowsUpdate()
            self?.applyCacheSettings()
        }
        .store(in: &bag)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sinkOnMain { [weak self] _ in self?.reload() }
            .store(in: &bag)
        applyCacheSettings()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    deinit {
        cacheTask?.cancel()
        reloadTask?.cancel()
    }

    private func reload() {
        guard !model.isClearing else { return }
        reloadTask?.cancel()
        reloadTask = Task { [model] in await model.reload() }
    }

    /// The SwiftUI page's `.task(id:)` over the cache switch and limit:
    /// re-runs (cancelling the previous run) whenever either changes.
    private func applyCacheSettings() {
        let key = settings.enableAudioCache ? (settings.audioCacheAutomatic ? -1 : settings.audioCacheSizeMB) : 0
        guard key != cacheKey else { return }
        cacheKey = key
        cacheTask?.cancel()
        let settings = settings, model = model
        cacheTask = Task { [weak self] in
            guard settings.enableAudioCache else { await DownloadManager.shared.refreshCachedTracks(); return }
            let limit = await settings.effectiveAudioCacheSizeMB(refresh: true)
            guard !Task.isCancelled else { return }
            self?.automaticLimitMB = settings.audioCacheAutomatic ? limit : nil
            self?.setNeedsRowsUpdate()
            try? await AudioCache.shared.enforce(maximumSizeMB: limit)
            await DownloadManager.shared.refreshCachedTracks()
            await model.reload()
        }
    }

    // MARK: Rows

    private var busy: Bool { model.isLoading || model.isClearing }

    private func format(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func size(_ category: StorageCategory) -> String {
        guard let snapshot = model.snapshot, !snapshot.unavailableCategories.contains(category) else { return "—" }
        return format(snapshot[category])
    }

    private func usageRow(_ id: String, _ title: String, icon: String, category: StorageCategory) -> SettingsRow {
        var row = SettingsRow(id: id, title: title, kind: .value(size(category)))
        row.image = icon
        return row
    }

    private func clearRow(_ id: String, _ title: String, category: StorageCategory) -> SettingsRow {
        var row = SettingsRow(id: id, title: title, kind: .button(
            destructive: true, busy: model.clearingCategory == category
        ) { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.clear(category) }
        })
        row.isEnabled = !busy && (model.snapshot?[category] ?? 0) > 0
        return row
    }

    override func makeSections() -> [SettingsSection] {
        let snapshot = model.snapshot
        var capacity = SettingsRow(id: "capacity", title: "", kind: .custom(
            reuseKey: "capacity",
            make: { StorageCapacityHeaderView() },
            update: { [weak self] view in
                guard let self else { return }
                (view as? StorageCapacityHeaderView)?.show(capacity: model.snapshot?.device,
                                                           appBytes: model.snapshot?.appBytes ?? 0,
                                                           isLoading: model.isLoading)
            }))
        capacity.extraSignature = "\(snapshot?.device?.total ?? -1)/\(snapshot?.device?.available ?? -1)/\(snapshot?.appBytes ?? -1)/\(snapshot?.device == nil && model.isLoading)"

        let totalTitle = snapshot?.partial == true ? String(localized: "已统计的 Kumone 占用") : String(localized: "Kumone 占用")
        var total = SettingsRow(id: "total", title: totalTitle, kind: .custom(
            reuseKey: "total",
            make: { StorageTotalRowView() },
            update: { [weak self] view in
                guard let self else { return }
                (view as? StorageTotalRowView)?.show(title: totalTitle, value: model.snapshot.map { self.format($0.appBytes) } ?? "—")
            }))
        total.extraSignature = snapshot.map { format($0.appBytes) } ?? "—"

        var music: [SettingsRow] = [usageRow("musicUsage", String(localized: "歌曲缓存"), icon: "music.note", category: .musicCache)]
        let settings = settings
        music.append(SettingsRow(id: "cacheToggle", title: String(localized: "歌曲缓存"),
                                 kind: .toggle(isOn: settings.enableAudioCache) { settings.enableAudioCache = $0 }))
        if settings.enableAudioCache {
            music.append(cacheLimitRow())
        }
        music.append(clearRow("clearMusic", String(localized: "清除歌曲缓存"), category: .musicCache))

        var downloads = SettingsRow(id: "downloads", title: String(localized: "已下载"),
                                    kind: .navigation(value: size(.downloads)) { [weak self] in self?.onManageDownloads() })
        downloads.image = "arrow.down.circle"

        var sections = [
            SettingsSection(id: "capacity", rows: [capacity]),
            SettingsSection(id: "total", rows: [total]),
            SettingsSection(id: "images", footer: String(localized: "清除后保留已下载歌曲的封面。"), rows: [
                usageRow("imageUsage", String(localized: "图片缓存"), icon: "photo.on.rectangle", category: .imageCache),
                clearRow("clearImages", String(localized: "清除图片缓存"), category: .imageCache),
            ]),
            SettingsSection(id: "music", footer: String(localized: "暂存最近播放的歌曲，不含已下载音乐。"), rows: music),
            SettingsSection(id: "downloads", footer: snapshot.flatMap { snapshot in
                snapshot.otherAccountDownloads > 0
                    ? String(localized: "其他账号的下载占用 \(format(snapshot.otherAccountDownloads))。") : nil
            }, rows: [downloads]),
            SettingsSection(id: "appData", footer: String(localized: "应用、歌词、离线封面与账号资料。"), rows: [
                usageRow("appData", String(localized: "应用数据"), icon: "internaldrive", category: .appData),
            ]),
        ]
        if let message = model.message ?? (snapshot?.partial == true ? String(localized: "部分存储信息不可用") : nil) {
            var row = SettingsRow(id: "message", title: message, kind: .caption(color: .secondaryLabel))
            row.accessibilityValue = message
            sections.append(SettingsSection(id: "message", rows: [row]))
        }
        return sections
    }

    /// 上限: 自动 (with the size it currently resolves to) or a fixed size.
    private func cacheLimitRow() -> SettingsRow {
        let settings = settings
        var sizes = [500, 1_000, 2_000, 5_000, 10_000]
        // A size chosen on the old slider stays selectable until it is changed.
        if !settings.audioCacheAutomatic, !sizes.contains(settings.audioCacheSizeMB) {
            sizes.append(settings.audioCacheSizeMB)
            sizes.sort()
        }
        let selected = settings.audioCacheAutomatic ? 0 : settings.audioCacheSizeMB
        let automaticTitle = automaticLimitMB.map { String(localized: "自动（\(format(Int64($0) * 1_000_000))）") }
            ?? String(localized: "自动")
        let options: [Int] = [0] + sizes
        let name: (Int) -> String = { [weak self] megabytes in
            megabytes == 0 ? automaticTitle : (self?.format(Int64(megabytes) * 1_000_000) ?? "")
        }
        return SettingsRow(id: "cacheLimit", title: String(localized: "上限"), kind: .menu(
            value: name(selected),
            options: options.map { megabytes in
                SettingsMenuOption(title: name(megabytes), isSelected: megabytes == selected) {
                    if megabytes == 0 { settings.audioCacheAutomatic = true }
                    else { settings.audioCacheAutomatic = false; settings.audioCacheSizeMB = megabytes }
                }
            }))
    }
}

/// 「iPhone 已用 …，共 …」 over the segmented capacity bar, or the loading /
/// unavailable line.
private final class StorageCapacityHeaderView: UIView {
    private let deviceLabel = UILabel()
    private let capacityLabel = UILabel()
    private let header = UIStackView()
    private let bar = StorageCapacityBarView()
    private let loading = UIStackView()
    private let unavailable = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        deviceLabel.font = .preferredFont(forTextStyle: .headline)
        deviceLabel.adjustsFontForContentSizeCategory = true
        deviceLabel.text = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        deviceLabel.setContentHuggingPriority(.required, for: .horizontal)
        capacityLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize,
                                                        weight: .regular)
        capacityLabel.textColor = .secondaryLabel
        capacityLabel.numberOfLines = 0
        capacityLabel.textAlignment = .natural
        header.addArrangedSubview(deviceLabel)
        header.addArrangedSubview(capacityLabel)
        header.alignment = .firstBaseline
        header.spacing = 8

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let loadingLabel = UILabel()
        loadingLabel.text = String(localized: "正在计算存储空间…")
        loadingLabel.textColor = .secondaryLabel
        loading.addArrangedSubview(spinner)
        loading.addArrangedSubview(loadingLabel)
        loading.spacing = 8
        unavailable.text = String(localized: "暂时无法读取设备容量")
        unavailable.textColor = .secondaryLabel

        updateAxis()
        let stack = UIStackView(arrangedSubviews: [header, bar, loading, unavailable])
        stack.axis = .vertical
        stack.spacing = 12
        addPinnedSubview(stack, insets: UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateAxis()
    }

    /// ViewThatFits: name and capacity on one line; stacked at the
    /// accessibility text sizes, where they no longer fit side by side.
    private func updateAxis() {
        let vertical = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        header.axis = vertical ? .vertical : .horizontal
        header.alignment = vertical ? .leading : .firstBaseline
        header.spacing = vertical ? 4 : 8
        capacityLabel.textAlignment = vertical ? .natural : .right
    }

    func show(capacity: DeviceStorageCapacity?, appBytes: Int64, isLoading: Bool) {
        header.isHidden = capacity == nil
        bar.isHidden = capacity == nil
        loading.isHidden = capacity != nil || !isLoading
        unavailable.isHidden = capacity != nil || isLoading
        if let capacity {
            let format = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
            capacityLabel.text = String(localized: "已用 \(format(capacity.used))，共 \(format(capacity.total))")
            bar.show(capacity: capacity, appBytes: appBytes)
        }
    }
}

/// 「Kumone 占用」 with the total in semibold.
private final class StorageTotalRowView: UIView {
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        let body = UIFont.preferredFont(forTextStyle: .body)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: body.pointSize, weight: .semibold)
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [titleLabel, valueLabel])
        stack.spacing = 8
        addPinnedSubview(stack, insets: UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0))
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(title: String, value: String) {
        titleLabel.text = title
        valueLabel.text = value
        accessibilityLabel = title
        accessibilityValue = value
    }
}
#endif
