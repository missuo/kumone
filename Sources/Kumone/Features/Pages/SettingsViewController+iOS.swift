#if os(iOS)
import Combine
import UIKit
import UniformTypeIdentifiers

/// The iOS Settings sheet: a navigation stack (large 设置 title on iPhone,
/// inline on iPad) with a 完成 button around `SettingsViewController`.
/// Presented from the app's root, so tab updates never re-host it and pushed
/// pages (音效, 存储空间, a custom source) keep their place.
final class SettingsSheetController: UINavigationController {
    var onDismiss: (() -> Void)?

    init() {
        let root = SettingsViewController()
        super.init(rootViewController: root)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        navigationBar.prefersLargeTitles = !isPad
        root.navigationItem.largeTitleDisplayMode = isPad ? .never : .automatic
        modalPresentationStyle = isPad ? .formSheet : .pageSheet
        navigationBar.tintColor = NativeTheme.accent
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.tintColor = NativeTheme.accent
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            onDismiss?()
            onDismiss = nil
        }
    }
}

final class SettingsViewController: SettingsListController, UIDocumentPickerDelegate {
    private let settings = SettingsManager.shared
    private let account = AccountStore.shared
    private let sync = SyncService.shared
    private let sources = CustomSourceStore.shared
    private var syncConnectionError: String?
    private var pickingSyncFolder = false

    override func viewDidLoad() {
        title = String(localized: "设置")
        super.viewDidLoad()
        // A plain 完成 in the accent colour, as the SwiftUI toolbar button
        // (not the system's prominent blue Done).
        let done = UIBarButtonItem(title: String(localized: "完成"), style: .plain, target: self, action: #selector(done))
        done.tintColor = NativeTheme.accent
        navigationItem.rightBarButtonItem = done
        coalescedChanges(of: settings, account, sync, sources) { [weak self] in self?.setNeedsRowsUpdate() }
            .store(in: &bag)
    }

    @objc private func done() {
        dismiss(animated: true)
    }

    // MARK: Sections

    override func makeSections() -> [SettingsSection] {
        var sections = [playbackSection(), downloadsSection()]
        sections += automixSections()
        if settings.enableUnblock { sections.append(sourcesSection()) }
        sections.append(appearanceSection())
        sections.append(tabBarSection())
        sections.append(SettingsSection(id: "storage", header: String(localized: "存储"), rows: [
            {
                var row = SettingsRow(id: "storage", title: String(localized: "存储空间"),
                                      kind: .navigation(value: nil) { [weak self] in self?.openStorage() })
                row.image = "internaldrive"
                return row
            }(),
        ]))
        sections.append(syncSection())
        sections.append(accountSection())
        if DistributionChannel.current.allowsSelfUpdate { sections.append(updateSection()) }
        sections.append(versionSection())
        return sections
    }

    private func caption(_ id: String, _ text: String, color: UIColor = .secondaryLabel) -> SettingsRow {
        SettingsRow(id: id, title: text, kind: .caption(color: color))
    }

    private func toggle(_ id: String, _ title: String, subtitle: String? = nil, _ isOn: Bool,
                        _ action: @escaping (Bool) -> Void) -> SettingsRow {
        SettingsRow(id: id, title: title, subtitle: subtitle, kind: .toggle(isOn: isOn, action: action))
    }

    private func menu<T: Equatable>(_ id: String, _ title: String, _ options: [T], selected: T,
                                    name: (T) -> String, set: @escaping (T) -> Void) -> SettingsRow {
        SettingsRow(id: id, title: title, kind: .menu(
            value: name(selected),
            options: options.map { option in
                SettingsMenuOption(title: name(option), isSelected: option == selected) { set(option) }
            }))
    }

    private func playbackSection() -> SettingsSection {
        let settings = settings
        var soundEffects = SettingsRow(id: "soundEffects", title: String(localized: "音效"),
                                       kind: .navigation(value: settings.soundEffectPreset.displayName) { [weak self] in
                                           self?.openSoundEffects()
                                       })
        soundEffects.accessibilityIdentifier = "settingsSoundEffectsButton"
        soundEffects.accessibilityValue = settings.soundEffectPreset.displayName
        return SettingsSection(id: "playback", header: String(localized: "播放"), rows: [
            menu("quality", String(localized: "音质"), AudioQuality.allCases, selected: settings.audioQuality,
                 name: \.displayName) { settings.audioQuality = $0 },
            caption("qualityCaption", String(localized: "无损与 Hi-Res 需要黑胶 VIP，未开通时自动回落到可用音质")),
            soundEffects,
            toggle("unblock", String(localized: "灰色歌曲解锁"), settings.enableUnblock) { settings.enableUnblock = $0 },
            caption("unblockCaption", String(localized: "无版权或下架歌曲将从已启用音源中匹配播放")),
        ])
    }

    /// 下载 (#256): the quality downloads ask for, and the third-party
    /// fallback for songs the service won't let download.
    private func downloadsSection() -> SettingsSection {
        let settings = settings
        let options: [AudioQuality?] = [nil] + AudioQuality.allCases
        return SettingsSection(id: "downloads", header: String(localized: "下载"), rows: [
            menu("downloadQuality", String(localized: "下载音质"), options, selected: settings.downloadQuality,
                 name: { $0?.displayName ?? String(localized: "跟随播放音质") }) { settings.downloadQuality = $0 },
            toggle("downloadFromSources", String(localized: "使用第三方音源下载"),
                   settings.downloadFromSources) { settings.downloadFromSources = $0 },
            caption("downloadFromSourcesCaption", String(localized: "官方无法下载的歌曲，从已启用的音源下载（需开启灰色歌曲解锁）")),
        ])
    }

    /// AutoMix on iOS (#222): the master switch picks the engine backend;
    /// smart order is macOS-only, so it isn't offered here.
    private func automixSections() -> [SettingsSection] {
        let settings = settings
        var rows: [SettingsRow] = [
            toggle("automix", "AutoMix", settings.automixEnabled) { settings.automixEnabled = $0 },
            caption("automixCaption", String(localized: "让歌曲丝滑衔接，让听感更流畅")),
        ]
        if settings.automixEnabled {
            rows.append(toggle("automixTransitions", String(localized: "自动过渡"),
                               settings.automixTransitionsEnabled) { settings.automixTransitionsEnabled = $0 })
            rows.append(toggle("loudness", String(localized: "响度均衡"),
                               settings.loudnessCompensationEnabled) { settings.loudnessCompensationEnabled = $0 })
        }
        return [SettingsSection(id: "automix", header: "AutoMix", rows: rows)]
    }

    // MARK: 音源 (#82)

    private func sourcesSection() -> SettingsSection {
        let items = Dictionary(uniqueKeysWithValues: sources.items.map { ($0.sourceID, $0) })
        var rows: [SettingsRow] = sources.sources.map { entry in
            var row = toggle("source:\(entry.id.rawValue)", entry.displayName, entry.isEnabled) { [weak self] isOn in
                self?.sources.setSourceEnabled(isOn, for: entry.id)
            }
            row.reorderable = true
            if let item = items[entry.id] {
                row.subtitle = item.listSubtitle
                row.subtitleColor = item.status.isFailure ? .systemRed : .secondaryLabel
                row.tapAction = { [weak self] in self?.openCustomSource(item.id) }
                row.deleteAction = { [weak self] in self?.confirmDelete(item) }
            }
            return row
        }
        rows.append(SettingsRow(id: "sourceImport", title: CustomSourceImport.importTitle, kind: .custom(
            reuseKey: "import",
            make: { [weak self] in self?.makeImportButton() ?? UIView() },
            update: { _ in })))
        return SettingsSection(id: "sources", header: String(localized: "音源"),
                               footer: CustomSourceImport.footer, rows: rows)
    }

    override func didReorder(section: String, from: Int, to: Int) {
        guard section == "sources" else { return }
        // Offsets in the section are offsets in `sources.sources` (the
        // import row is last and does not move).
        sources.moveSources(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }

    private func makeImportButton() -> UIView {
        var configuration = UIButton.Configuration.plain()
        configuration.title = CustomSourceImport.importTitle
        configuration.image = UIImage(systemName: "plus.circle")
        configuration.imagePadding = 8
        configuration.baseForegroundColor = NativeTheme.accent
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)
        let button = UIButton(configuration: configuration)
        button.contentHorizontalAlignment = .leading
        button.showsMenuAsPrimaryAction = true
        button.menu = UIMenu(children: [
            UIAction(title: CustomSourceImport.fromFileTitle, image: UIImage(systemName: "doc")) { [weak self] _ in
                self?.importFromFile()
            },
            UIAction(title: CustomSourceImport.fromURLTitle, image: UIImage(systemName: "link")) { [weak self] _ in
                self?.importFromURL()
            },
            UIAction(title: CustomSourceImport.fromTextTitle, image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in
                self?.importFromText()
            },
        ])
        button.accessibilityIdentifier = "settingsImportSource"
        return button
    }

    private func importFromFile() {
        var types: [UTType] = [.plainText, .sourceCode, .data]
        if let javaScript = UTType("com.netscape.javascript-source") { types.insert(javaScript, at: 0) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        pickingSyncFolder = false
        present(picker, animated: true)
    }

    private func importFromURL() {
        let alert = UIAlertController(title: CustomSourceImport.fromURLTitle.replacingOccurrences(of: "…", with: ""),
                                      message: String(localized: "输入自定义源脚本的 http(s) 链接"),
                                      preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "https://"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel))
        let confirm = UIAlertAction(title: String(localized: "导入"), style: .default) { [weak alert] _ in
            guard let url = CustomSourceImport.url(from: alert?.textFields?.first?.text ?? "") else {
                ToastCenter.shared.show(CustomSourceError.unsupportedURL.localizedDescription)
                return
            }
            CustomSourceImport.run { try await CustomSourceStore.shared.import(from: url) }
        }
        alert.addAction(confirm)
        alert.preferredAction = confirm
        present(alert, animated: true)
    }

    private func importFromText() {
        navigationController?.pushViewController(CustomSourceScriptEditorController(), animated: true)
    }

    private func confirmDelete(_ item: CustomSourceItem) {
        CustomSourceDetailController.confirmDelete(item, from: self) {}
    }

    private func openCustomSource(_ id: String) {
        navigationController?.pushViewController(CustomSourceDetailController(sourceID: id), animated: true)
    }

    // MARK: 外观

    private func appearanceSection() -> SettingsSection {
        let settings = settings
        var rows: [SettingsRow] = [
            menu("appearance", String(localized: "主题"), AppAppearance.allCases, selected: settings.appearance,
                 name: \.displayName) { settings.appearance = $0 },
            menu("nowPlayingMode", String(localized: "播放页模式"), NowPlayingMode.allCases,
                 selected: settings.nowPlayingMode, name: \.displayName) { settings.nowPlayingMode = $0 },
            menu("landscapeStyle", String(localized: "横屏播放页样式"), LandscapeNowPlayingStyle.allCases,
                 selected: settings.landscapeNowPlayingStyle, name: \.displayName) { settings.landscapeNowPlayingStyle = $0 },
            caption("landscapeCaption", String(localized: "iPhone 横放或 iPad 打开播放页时使用；竖屏仍按上面的「播放页模式」")),
            toggle("openAlbum", String(localized: "点击封面打开专辑"), settings.openAlbumOnArtworkClick) {
                settings.openAlbumOnArtworkClick = $0
            },
            toggle("swipeComments", String(localized: "左滑歌词查看评论"), settings.swipeToComments) {
                settings.swipeToComments = $0
            },
            caption("swipeCaption", String(localized: "关闭后仍可在播放页菜单中「查看评论」")),
            toggle("haptics", String(localized: "触感反馈"), settings.hapticsEnabled) {
                settings.hapticsEnabled = $0
            },
            toggle("translation", String(localized: "显示歌词翻译"), settings.showLyricsTranslation) {
                settings.showLyricsTranslation = $0
            },
            toggle("verbatim", String(localized: "逐字歌词（卡拉OK）"), settings.verbatimLyrics) {
                settings.verbatimLyrics = $0
            },
            menu("annotation", String(localized: "日文歌词读音"), LyricsAnnotation.allCases,
                 selected: settings.lyricsAnnotation, name: \.displayName) { settings.lyricsAnnotation = $0 },
            caption("annotationCaption",
                    String(localized: "罗马音在歌词上方另起一行，汉字读音把假名标在汉字正上方；缺少官方罗马音时自动生成读音")),
            lyricsFontRow(),
            toggle("hotSearch", String(localized: "显示热搜"), settings.showHotSearch) { settings.showHotSearch = $0 },
            caption("hotSearchCaption", String(localized: "在搜索页显示热搜榜")),
            toggle("ambient", String(localized: "主界面环境色"), settings.showMainWindowAmbientBackground) {
                settings.showMainWindowAmbientBackground = $0
            },
        ]
        if settings.showMainWindowAmbientBackground {
            rows.append(ambientIntensityRow())
        }
        return SettingsSection(id: "appearance", header: String(localized: "外观"), rows: rows)
    }

    /// 歌词字号 (#187): a slider with the percentage and a live preview line.
    private func lyricsFontRow() -> SettingsRow {
        let scale = settings.lyricsFontScale
        var row = SettingsRow(id: "lyricsFont", title: String(localized: "歌词字号"), kind: .custom(
            reuseKey: "lyricsFont",
            make: { SettingsSliderView(kind: .lyricsFont) },
            update: { ($0 as? SettingsSliderView)?.update() }))
        row.extraSignature = "\(scale)"
        return row
    }

    private func ambientIntensityRow() -> SettingsRow {
        var row = SettingsRow(id: "ambientIntensity", title: String(localized: "背景色强度"), kind: .custom(
            reuseKey: "ambient",
            make: { SettingsSliderView(kind: .ambientIntensity) },
            update: { ($0 as? SettingsSliderView)?.update() }))
        row.extraSignature = "\(settings.mainWindowAmbientBackgroundIntensity)"
        return row
    }

    // MARK: 标签栏 (#110)

    private func tabBarSection() -> SettingsSection {
        let settings = settings
        return SettingsSection(id: "tabs", header: String(localized: "标签栏"), rows: [
            toggle("tabExplore", IOSTab.explore.title, settings.showExploreTab) { settings.showExploreTab = $0 },
            toggle("tabFM", IOSTab.fm.title, settings.showFMTab) { settings.showFMTab = $0 },
            toggle("tabSearch", IOSTab.search.title, settings.showSearchTab) { settings.showSearchTab = $0 },
            caption("tabSearchCaption", String(localized: "关闭「搜索」后，可点「推荐」右上角的放大镜搜索")),
        ])
    }

    // MARK: iCloud

    private var syncError: String? { syncConnectionError ?? sync.errorMessage }

    private func syncSection() -> SettingsSection {
        let sync = sync
        var rows: [SettingsRow] = [
            toggle("sync", String(localized: "同步"), subtitle: String(localized: "在设备间接续播放，同步设置"),
                   sync.enabled) { [weak self] enabled in self?.setSyncEnabled(enabled) },
        ]
        if sync.enabled {
            rows.append(toggle("loginSync", String(localized: "登录同步"), sync.loginEnabled) { [weak self] enabled in
                self?.setLoginSyncEnabled(enabled)
            })
            rows.append(caption("loginSyncCaption", String(localized: "允许已连接的设备登录此账号，登录信息以同步密码加密")))
            if sync.loginEnabled, sync.connected {
                switch sync.loginKeyState {
                case .unset:
                    rows.append(passphraseButton("setPassphrase", String(localized: "设置同步密码"), .create))
                case .locked:
                    rows.append(passphraseButton("enterPassphrase", String(localized: "输入同步密码"), .unlock))
                    // A forgotten passphrase is replaced, not recovered.
                    rows.append(passphraseButton("resetPassphrase", String(localized: "重设同步密码"), .create))
                case .unlocked:
                    rows.append(passphraseButton("changePassphrase", String(localized: "更改同步密码"), .create))
                }
            }
        }
        if !sync.connected, sync.enabled || syncError != nil {
            rows.append(SettingsRow(id: "reconnect", title: String(localized: "重新连接"),
                                    kind: .button(destructive: false, busy: false) { [weak self] in self?.pickSyncFolder() }))
        }
        if let error = syncError {
            rows.append(caption("syncError", error, color: .systemRed))
        }
        return SettingsSection(id: "sync", header: "iCloud", rows: rows)
    }

    private func passphraseButton(_ id: String, _ title: String, _ mode: LoginPassphraseMode) -> SettingsRow {
        SettingsRow(id: id, title: title, kind: .button(destructive: false, busy: false) { [weak self] in
            self?.askPassphrase(mode)
        })
    }

    private func setSyncEnabled(_ enabled: Bool) {
        Task {
            syncConnectionError = nil
            setNeedsRowsUpdate()
            if enabled {
                do {
                    if try await !sync.enable() { pickSyncFolder() }
                } catch is CancellationError {
                    return
                } catch {
                    syncConnectionError = error.localizedDescription
                }
            } else {
                _ = await sync.disable()
            }
            setNeedsRowsUpdate()
        }
    }

    private func setLoginSyncEnabled(_ enabled: Bool) {
        // Nothing is shared until this device holds the folder's key.
        if enabled, sync.loginKeyState != .unlocked {
            askPassphrase(sync.loginKeyState == .unset ? .create : .unlock)
        } else {
            Task { await sync.setLoginEnabled(enabled) }
        }
    }

    private func askPassphrase(_ mode: LoginPassphraseMode) {
        LoginPassphrasePrompt.present(mode, from: self) { [weak self] passphrase, confirmation in
            guard let self else { return }
            Task {
                self.syncConnectionError = nil
                do {
                    switch mode {
                    case .create: try await self.sync.createLoginKey(passphrase: passphrase, confirmation: confirmation)
                    case .unlock: try await self.sync.unlockLogin(passphrase: passphrase)
                    }
                    if !self.sync.loginEnabled { await self.sync.setLoginEnabled(true) }
                } catch is CancellationError {
                } catch { self.syncConnectionError = error.localizedDescription }
                self.setNeedsRowsUpdate()
            }
        }
    }

    private func pickSyncFolder() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        pickingSyncFolder = true
        topmostPresented.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        if pickingSyncFolder {
            pickingSyncFolder = false
            syncConnectionError = nil
            Task { await sync.connect(to: url) }
        } else {
            CustomSourceImport.run { try await CustomSourceStore.shared.import(from: url) }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        pickingSyncFolder = false
    }

    // MARK: 账号 / 更新 / version

    private func accountSection() -> SettingsSection {
        var rows: [SettingsRow]
        if let profile = account.profile {
            rows = [
                SettingsRow(id: "currentAccount", title: String(localized: "当前账号"), kind: .value(profile.nickname)),
                SettingsRow(id: "logout", title: String(localized: "退出登录"), kind: .button(destructive: true, busy: false) {
                    Task {
                        do { try await AccountStore.shared.logout() }
                        catch { ToastCenter.shared.show(error.localizedDescription) }
                    }
                }),
            ]
        } else {
            var row = SettingsRow(id: "signedOut", title: String(localized: "未登录"), kind: .value(""))
            row.titleColor = .secondaryLabel
            rows = [row]
        }
        return SettingsSection(id: "account", header: String(localized: "账号"), rows: rows)
    }

    private func updateSection() -> SettingsSection {
        let settings = settings
        var rows = [
            toggle("autoUpdate", String(localized: "启动时自动检查更新"), settings.autoCheckUpdates) {
                settings.autoCheckUpdates = $0
            },
            caption("autoUpdateCaption", String(localized: "关闭后启动不再自动弹出更新提示，仍可手动检查更新")),
        ]
        if DistributionChannel.current == .sideload {
            var check = SettingsRow(id: "checkUpdate", title: String(localized: "检查更新"),
                                    kind: .button(destructive: false, busy: false) {
                                        IOSUpdater.shared.check(interactive: true)
                                    })
            check.image = "arrow.triangle.2.circlepath"
            rows.append(check)
            rows.append(caption("checkUpdateCaption",
                                String(localized: "装有 TrollStore（巨魔）可在应用内一键自动安装；否则可下载 IPA 用侧载工具重装（登录状态与设置保留）")))
        }
        return SettingsSection(id: "update", header: String(localized: "更新"), rows: rows)
    }

    private func versionSection() -> SettingsSection {
        var row = SettingsRow(id: "version", title: "Kumone", kind: .custom(
            reuseKey: "version",
            make: {
                let name = UILabel()
                name.text = "Kumone"
                name.font = .preferredFont(forTextStyle: .footnote)
                name.adjustsFontForContentSizeCategory = true
                name.textColor = .secondaryLabel
                let version = UILabel()
                version.text = AppVersionInfo.versionAndBuild
                let caption2 = UIFont.preferredFont(forTextStyle: .caption2)
                version.font = .monospacedDigitSystemFont(ofSize: caption2.pointSize, weight: .regular)
                version.textColor = .tertiaryLabel
                let stack = UIStackView(arrangedSubviews: [name, version])
                stack.axis = .vertical
                stack.alignment = .center
                stack.spacing = 2
                let container = UIView()
                container.addPinnedSubview(stack, insets: UIEdgeInsets(top: 24, left: 0, bottom: 32, right: 0))
                container.isAccessibilityElement = true
                container.accessibilityLabel = AppVersionInfo.accessibilityLabel
                return container
            },
            update: { _ in }))
        row.plainBackground = true
        return SettingsSection(id: "version", rows: [row])
    }

    // MARK: Navigation

    private func openSoundEffects() {
        navigationController?.pushViewController(SoundEffectsViewController(initialSection: .effects), animated: true)
    }

    private func openStorage() {
        let storage = StorageSpaceViewController { [weak self] in
            // Shows once the sheet is gone.
            self?.dismiss(animated: true) { AppRouter.shared.open(.downloaded) }
        }
        navigationController?.pushViewController(storage, animated: true)
    }
}

/// The slider rows: 歌词字号 with a live preview line (#187), and the ambient
/// background 背景色强度 (50%–150%, step 10%).
final class SettingsSliderView: UIView {
    enum Kind { case lyricsFont, ambientIntensity }

    private let kind: Kind
    private let settings = SettingsManager.shared
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    private let slider = UISlider()
    private let preview = UILabel()

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        valueLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        valueLabel.textColor = .secondaryLabel
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [titleLabel, valueLabel])
        header.spacing = 8
        slider.minimumTrackTintColor = NativeTheme.accent
        slider.addAction(UIAction { [weak self] _ in self?.sliderChanged() }, for: .valueChanged)

        let stack = UIStackView(arrangedSubviews: [header, slider])
        stack.axis = .vertical
        stack.spacing = 6
        switch kind {
        case .lyricsFont:
            titleLabel.text = String(localized: "歌词字号")
            let range = SettingsManager.lyricsFontScaleRange
            slider.minimumValue = Float(range.lowerBound)
            slider.maximumValue = Float(range.upperBound)
            slider.accessibilityLabel = String(localized: "歌词字号")
            preview.text = String(localized: "这是一行歌词预览")
            preview.textAlignment = .center
            preview.adjustsFontSizeToFitWidth = true
            preview.minimumScaleFactor = 0.5
            preview.isAccessibilityElement = false
            let previewBox = UIView()
            previewBox.backgroundColor = .tertiarySystemFill
            previewBox.layer.cornerRadius = 10
            previewBox.layer.cornerCurve = .continuous
            previewBox.addPinnedSubview(preview, insets: UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
            stack.addArrangedSubview(previewBox)
            stack.setCustomSpacing(10, after: slider)
        case .ambientIntensity:
            titleLabel.text = String(localized: "背景色强度")
            let range = SettingsManager.mainWindowAmbientBackgroundIntensityRange
            slider.minimumValue = Float(range.lowerBound)
            slider.maximumValue = Float(range.upperBound)
            slider.accessibilityLabel = String(localized: "背景色强度")
            let low = UILabel(), high = UILabel()
            low.text = "50%"
            high.text = "150%"
            for label in [low, high] {
                label.font = .preferredFont(forTextStyle: .caption1)
                label.textColor = .secondaryLabel
            }
            let ends = UIStackView(arrangedSubviews: [low, UIView(), high])
            stack.addArrangedSubview(ends)
        }
        addPinnedSubview(stack, insets: UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0))
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var value: Double {
        kind == .lyricsFont ? settings.lyricsFontScale : settings.mainWindowAmbientBackgroundIntensity
    }

    func update() {
        let value = value
        if !slider.isTracking { slider.value = Float(value) }
        valueLabel.text = "\(Int((value * 100).rounded()))%"
        slider.accessibilityValue = valueLabel.text
        if kind == .lyricsFont {
            // The active line of the now-playing lyrics: 26pt bold.
            preview.font = .systemFont(ofSize: 26 * value, weight: .bold)
        }
    }

    private func sliderChanged() {
        switch kind {
        case .lyricsFont:
            // 5% steps.
            settings.lyricsFontScale = (Double(slider.value) * 20).rounded() / 20
        case .ambientIntensity:
            settings.mainWindowAmbientBackgroundIntensity = (Double(slider.value) * 10).rounded() / 10
        }
        update()
    }
}
#endif
