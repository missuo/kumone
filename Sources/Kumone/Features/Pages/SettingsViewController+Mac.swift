#if os(macOS)
import AppKit
import Combine

/// The Settings window's root page: the grouped form SwiftUI's
/// `SettingsView` drew on macOS — 播放, AutoMix, 音源, 外观, 存储, 通用,
/// iCloud, 账号, 更新 and the version footer.
@MainActor
final class SettingsViewController: NSViewController {
    private let settings = SettingsManager.shared
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private let form = FormScrollView()
    private var autoMix: AutoMixSettingsRows?
    private var sources: AudioSourcesSettingsSection?
    private var sync: SyncSettingsRows?

    override func loadView() {
        title = String(localized: "设置")
        view = form
        buildPlayback()
        let autoMix = AutoMixSettingsRows()
        self.autoMix = autoMix
        form.add(autoMix.section)
        let sources = AudioSourcesSettingsSection { [weak self] page in self?.settingsNavigation?.push(page) }
        self.sources = sources
        form.add(sources.section)
        settings.$enableUnblock
            .sinkDistinctOnMain { [weak sources] enabled in sources?.setShown(enabled) }
            .store(in: &bag)
        buildAppearance()
        buildStorage()
        buildGeneral()
        buildNetwork()
        let sync = SyncSettingsRows(presentingWindow: { [weak self] in self?.view.window })
        self.sync = sync
        form.add(sync.section)
        buildAccount()
        buildUpdates()
        buildFooter()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        autoMix?.pageWillAppear()
    }

    #if DEBUG
    func debugScroll(to y: CGFloat) {
        let maxY = max(0, (form.documentView?.frame.height ?? 0) - form.contentView.bounds.height)
        form.contentView.scroll(to: NSPoint(x: 0, y: min(y, maxY)))
        form.reflectScrolledClipView(form.contentView)
    }
    #endif

    // MARK: Binding helpers

    private func bind(_ toggle: FormSwitch,
                      _ value: ReferenceWritableKeyPath<SettingsManager, Bool>,
                      _ publisher: KeyPath<SettingsManager, Published<Bool>.Publisher>) {
        settings[keyPath: publisher].sinkDistinctOnMain { [weak toggle] in toggle?.isOn = $0 }.store(in: &bag)
        toggle.onChange = { [settings] in settings[keyPath: value] = $0 }
    }

    private func toggleRow(_ title: String, subtitle: String? = nil,
                           _ value: ReferenceWritableKeyPath<SettingsManager, Bool>,
                           _ publisher: KeyPath<SettingsManager, Published<Bool>.Publisher>) -> FormControlRow {
        let toggle = FormSwitch(accessibilityLabel: title)
        bind(toggle, value, publisher)
        let row = FormControlRow(title, subtitle: subtitle, accessory: toggle)
        if let subtitle { toggle.setAccessibilityHelp(subtitle) }
        return row
    }

    private func pickerRow<Value: Equatable>(_ title: String, options: [(title: String, value: Value)],
                                             _ value: ReferenceWritableKeyPath<SettingsManager, Value>,
                                             _ publisher: KeyPath<SettingsManager, Published<Value>.Publisher>,
                                             map: @escaping (Value) -> Value = { $0 }) -> FormControlRow {
        let popUp = FormPopUp(options: options) { [settings] in settings[keyPath: value] = $0 }
        popUp.setAccessibilityLabel(title)
        settings[keyPath: publisher].sinkOnMain { [weak popUp] in popUp?.select(map($0)) }.store(in: &bag)
        return FormControlRow(title, accessory: popUp)
    }

    // MARK: 播放

    private func buildPlayback() {
        let section = FormSection(String(localized: "播放"))
        section.add(pickerRow(String(localized: "音质"),
                              options: AudioQuality.allCases.map { ($0.displayName, $0) },
                              \.audioQuality, \.$audioQuality))
        section.add(FormCaptionRow(String(localized: "无损与 Hi-Res 需要黑胶 VIP，未开通时自动回落到可用音质")))
        section.add(toggleRow(String(localized: "灰色歌曲解锁"), \.enableUnblock, \.$enableUnblock))
        section.add(FormCaptionRow(String(localized: "无版权或下架歌曲将从已启用音源中匹配播放")))
        form.add(section)
        buildDownloads()
    }

    // MARK: 下载 (#256)

    private func buildDownloads() {
        let section = FormSection(String(localized: "下载"))
        let options: [(String, AudioQuality?)] = [(String(localized: "跟随播放音质"), nil)]
            + AudioQuality.allCases.map { ($0.displayName, $0) }
        section.add(pickerRow(String(localized: "下载音质"), options: options, \.downloadQuality, \.$downloadQuality))
        section.add(toggleRow(String(localized: "使用第三方音源下载"), \.downloadFromSources, \.$downloadFromSources))
        section.add(FormCaptionRow(String(localized: "官方无法下载的歌曲，从已启用的音源下载（需开启灰色歌曲解锁）")))
        form.add(section)
    }

    // MARK: 外观

    private func buildAppearance() {
        let section = FormSection(String(localized: "外观"))
        section.add(pickerRow(String(localized: "主题"),
                              options: AppAppearance.allCases.map { ($0.displayName, $0) },
                              \.appearance, \.$appearance))
        // macOS only renders two now-playing layouts — 黑胶 and the regular
        // page; the iOS 沉浸/简洁 options all fall back to the regular page
        // here, so offering four was misleading (#105). Map any non-vinyl
        // value onto 经典模式 so a stored default (e.g. 沉浸模式) still shows a
        // valid selection.
        section.add(pickerRow(String(localized: "播放页模式"),
                              options: [(NowPlayingMode.vinyl.displayName, NowPlayingMode.vinyl),
                                        (NowPlayingMode.classic.displayName, NowPlayingMode.classic)],
                              \.nowPlayingMode, \.$nowPlayingMode,
                              map: { $0 == .vinyl ? .vinyl : .classic }))
        section.add(toggleRow(String(localized: "点击封面打开专辑"), \.openAlbumOnArtworkClick, \.$openAlbumOnArtworkClick))
        section.add(toggleRow(String(localized: "显示歌词翻译"), \.showLyricsTranslation, \.$showLyricsTranslation))
        section.add(toggleRow(String(localized: "逐字歌词（卡拉OK）"), \.verbatimLyrics, \.$verbatimLyrics))
        section.add(pickerRow(String(localized: "日文歌词读音"),
                              options: LyricsAnnotation.allCases.map { ($0.displayName, $0) },
                              \.lyricsAnnotation, \.$lyricsAnnotation))
        section.add(FormCaptionRow(String(localized: "罗马音在歌词上方另起一行，汉字读音把假名标在汉字正上方；缺少官方罗马音时自动生成读音")))
        section.add(LyricsFontScaleRow(settings: settings))
        section.add(toggleRow(String(localized: "显示热搜"), subtitle: String(localized: "在搜索页显示热搜榜"),
                              \.showHotSearch, \.$showHotSearch))

        section.add(toggleRow(String(localized: "主界面环境色"),
                              \.showMainWindowAmbientBackground, \.$showMainWindowAmbientBackground))
        let intensity = AmbientIntensityRow(settings: settings)
        section.add(intensity)
        settings.$showMainWindowAmbientBackground
            .sinkDistinctOnMain { [weak intensity] in intensity?.isHidden = !$0 }
            .store(in: &bag)

        section.add(toggleRow(String(localized: "桌面歌词"), \.showDesktopLyrics, \.$showDesktopLyrics))
        let centered = toggleRow(String(localized: "桌面歌词水平居中"), \.desktopLyricsCentered, \.$desktopLyricsCentered)
        section.add(centered)
        settings.$showDesktopLyrics
            .sinkDistinctOnMain { [weak centered] in centered?.isHidden = !$0 }
            .store(in: &bag)
        section.add(FormCaptionRow(String(localized: "在屏幕上悬浮显示当前歌词，可拖动调整位置")))
        form.add(section)
    }

    // MARK: 存储 / 通用

    private func buildStorage() {
        let section = FormSection(String(localized: "存储"))
        section.add(FormNavigationRow(String(localized: "存储空间"), symbol: "internaldrive") { [weak self] in
            self?.settingsNavigation?.push(StorageSpaceViewController())
        })
        form.add(section)
    }

    private func buildGeneral() {
        let section = FormSection(String(localized: "通用"))
        let menuBar = FormSwitch(accessibilityLabel: String(localized: "在菜单栏显示"))
        let key = SettingsManager.Keys.menuBarPlayer
        menuBar.isOn = UserDefaults.standard.bool(forKey: key)
        menuBar.onChange = { UserDefaults.standard.set($0, forKey: key) }
        // Removing the item from the menu bar (⌘-drag) turns the setting off.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in UserDefaults.standard.bool(forKey: key) }
            .sinkDistinctOnMain { [weak menuBar] in menuBar?.isOn = $0 }
            .store(in: &bag)
        section.add(FormControlRow(String(localized: "在菜单栏显示"), accessory: menuBar))
        section.add(FormNavigationRow(String(localized: "快捷键"), symbol: "keyboard") { [weak self] in
            self?.settingsNavigation?.push(ShortcutSettingsViewController())
        })
        form.add(section)
    }

    // MARK: 网络

    private func buildNetwork() {
        let section = FormSection(String(localized: "网络"))
        let settings = settings
        let addressField = FormTextField(placeholder: "http://127.0.0.1:7890")
        addressField.stringValue = settings.httpProxyAddress
        addressField.isEnabled = settings.httpProxyEnabled
        addressField.setAccessibilityLabel(String(localized: "代理地址"))

        let status = FormCaptionRow("")
        let updateStatus: () -> Void = { [weak status, weak settings] in
            guard let status, let settings else { return }
            let hint = Self.proxyHint(enabled: settings.httpProxyEnabled, address: settings.httpProxyAddress)
            status.text = hint.text
            status.label.textColor = hint.invalid ? .systemRed : .secondaryLabelColor
        }

        let toggle = FormSwitch(accessibilityLabel: String(localized: "HTTP 代理"))
        toggle.isOn = settings.httpProxyEnabled
        toggle.onChange = { [weak settings, weak addressField] isOn in
            settings?.httpProxyEnabled = isOn
            addressField?.isEnabled = isOn
            updateStatus()
        }
        addressField.onChange = { [weak settings] value in
            settings?.httpProxyAddress = value
            updateStatus()
        }

        section.add(FormControlRow(
            String(localized: "HTTP 代理"),
            subtitle: String(localized: "应用内网络请求使用此 HTTP 代理，关闭时沿用系统代理设置"),
            accessory: toggle
        ))
        section.add(FormControlRow(String(localized: "代理地址"), accessory: addressField))
        section.add(status)
        updateStatus()
        form.add(section)
    }

    private static func proxyHint(enabled: Bool, address: String) -> (text: String, invalid: Bool) {
        guard enabled else {
            return (String(localized: "关闭时网络请求沿用系统代理设置；修改后需重启 Kumone 生效"), false)
        }
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return (String(localized: "请输入代理地址，例如 http://127.0.0.1:7890"), true)
        }
        guard NetworkProxy.endpoint(from: trimmed) != nil else {
            return (String(localized: "格式应为 http://主机:端口，例如 http://127.0.0.1:7890（不支持代理认证）"), true)
        }
        return (String(localized: "支持 HTTP 和 HTTPS 请求，不支持代理认证；修改后需重启 Kumone 生效"), false)
    }

    // MARK: 账号

    private func buildAccount() {
        let section = FormSection(String(localized: "账号"))
        let current = FormValueRow(String(localized: "当前账号"))
        let logout = FormButton(String(localized: "退出登录"), destructive: true) {
            Task {
                do { try await AccountStore.shared.logout() }
                catch { ToastCenter.shared.show(error.localizedDescription) }
            }
        }
        let logoutRow = FormRow(content: leading(logout))
        let signedOut = FormCaptionRow(String(localized: "未登录"), font: FormMetrics.bodyFont)
        section.add(current)
        section.add(logoutRow)
        section.add(signedOut)
        account.$profile
            .sinkOnMain { profile in
                current.value = profile?.nickname ?? ""
                current.isHidden = profile == nil
                logoutRow.isHidden = profile == nil
                signedOut.isHidden = profile != nil
            }
            .store(in: &bag)
        form.add(section)
    }

    // MARK: 更新

    private func buildUpdates() {
        let section = FormSection(String(localized: "更新"))
        section.add(toggleRow(String(localized: "启动时自动检查更新"), \.autoCheckUpdates, \.$autoCheckUpdates))
        section.add(FormCaptionRow(String(localized: "关闭后启动不再自动弹出更新提示，仍可手动检查更新")))
        form.add(section)
    }

    private func buildFooter() {
        let name = NSTextField.label("Kumone", font: .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .footnote).pointSize),
                                     color: .secondaryLabelColor)
        let version = NSTextField.label(AppVersionInfo.versionAndBuild,
                                        font: .monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption2).pointSize,
                                                                         weight: .regular),
                                        color: .tertiaryLabelColor)
        let stack = NSStackView(views: [name, version])
        stack.orientation = .vertical
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 24 - FormMetrics.sectionSpacing / 2, left: 0, bottom: 32 - FormMetrics.pageInsets.bottom, right: 0)
        stack.setAccessibilityElement(true)
        stack.setAccessibilityRole(.staticText)
        stack.setAccessibilityLabel(AppVersionInfo.accessibilityLabel)
        form.add(stack)
    }

    private func leading(_ view: NSView) -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [view, spacer])
        stack.alignment = .centerY
        return stack
    }
}

// MARK: - Slider rows

/// 背景色强度: label and percentage, the slider, then 50% … 150%.
private final class AmbientIntensityRow: FormRow {
    private let value = NSTextField.label(font: FormMetrics.bodyFont, color: .secondaryLabelColor)
    private let slider = NSSlider()
    private var bag = CancellableBag()

    init(settings: SettingsManager) {
        super.init(insets: FormMetrics.rowInsets)
        let range = SettingsManager.mainWindowAmbientBackgroundIntensityRange
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        // `step: 0.1`, without tick marks, as SwiftUI's slider; see `changed`.
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(changed)
        slider.setAccessibilityLabel(String(localized: "背景色强度"))
        let title = NSTextField.label(String(localized: "背景色强度"), font: FormMetrics.bodyFont)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let header = NSStackView(views: [title, spacer, value])
        let low = NSTextField.label("50%", font: FormMetrics.captionFont, color: .secondaryLabelColor)
        let high = NSTextField.label("150%", font: FormMetrics.captionFont, color: .secondaryLabelColor)
        let spacer2 = NSView()
        spacer2.setContentHuggingPriority(.init(1), for: .horizontal)
        let scale = NSStackView(views: [low, spacer2, high])
        let stack = NSStackView(views: [header, slider, scale])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        for view in [header, slider, scale] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        setContent(stack)
        settings.$mainWindowAmbientBackgroundIntensity
            .sinkDistinctOnMain { [weak self] intensity in
                self?.slider.doubleValue = intensity
                self?.value.stringValue = "\(Int((intensity * 100).rounded()))%"
                self?.slider.setAccessibilityValue("\(Int((intensity * 100).rounded()))%")
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func changed() {
        let stepped = (slider.doubleValue * 10).rounded() / 10
        SettingsManager.shared.mainWindowAmbientBackgroundIntensity = stepped
    }
}

/// 歌词字号 (#187): a slider over `lyricsFontScaleRange` with the
/// percentage, and a preview lyric line drawn at the scaled size.
final class LyricsFontScaleRow: FormRow {
    /// The now-playing page's active lyric line at scale 1.
    static let baseFontSize: CGFloat = 26
    private let value = NSTextField.label(font: FormMetrics.bodyFont, color: .secondaryLabelColor)
    private let slider = NSSlider()
    private let preview = NSTextField.label(String(localized: "这是一行歌词预览"), font: .systemFont(ofSize: 26, weight: .bold))
    private let previewBox = NSView()
    private var previewHeight: NSLayoutConstraint?
    private var bag = CancellableBag()

    init(settings: SettingsManager) {
        super.init(insets: FormMetrics.rowInsets)
        let range = SettingsManager.lyricsFontScaleRange
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(changed)
        slider.setAccessibilityLabel(String(localized: "歌词字号"))
        let title = NSTextField.label(String(localized: "歌词字号"), font: FormMetrics.bodyFont)
        let reset = NSButton(title: String(localized: "还原"), target: self, action: #selector(resetScale))
        reset.bezelStyle = .push
        reset.controlSize = .small
        reset.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let header = NSStackView(views: [title, spacer, value, reset])
        header.alignment = .centerY
        let small = NSTextField.label("A", font: .systemFont(ofSize: 10), color: .secondaryLabelColor)
        let large = NSTextField.label("A", font: .systemFont(ofSize: 16), color: .secondaryLabelColor)
        let sliderRow = NSStackView(views: [small, slider, large])
        sliderRow.alignment = .centerY
        sliderRow.spacing = 8
        preview.alignment = .center
        preview.lineBreakMode = .byTruncatingTail
        preview.setAccessibilityElement(false)
        previewBox.wantsLayer = true
        previewBox.layer?.cornerRadius = 8
        previewBox.layer?.cornerCurve = .continuous
        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewBox.addSubview(preview)
        let height = previewBox.heightAnchor.constraint(equalToConstant: 44)
        previewHeight = height
        NSLayoutConstraint.activate([
            preview.centerYAnchor.constraint(equalTo: previewBox.centerYAnchor),
            preview.leadingAnchor.constraint(greaterThanOrEqualTo: previewBox.leadingAnchor, constant: 10),
            preview.trailingAnchor.constraint(lessThanOrEqualTo: previewBox.trailingAnchor, constant: -10),
            preview.centerXAnchor.constraint(equalTo: previewBox.centerXAnchor),
            height,
        ])
        let stack = NSStackView(views: [header, sliderRow, previewBox])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        for view in [header, sliderRow, previewBox] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        setContent(stack)
        updatePreviewColors()
        settings.$lyricsFontScale
            .sinkDistinctOnMain { [weak self] scale in self?.apply(scale) }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply(_ scale: Double) {
        slider.doubleValue = scale
        let percent = "\(Int((scale * 100).rounded()))%"
        value.stringValue = percent
        slider.setAccessibilityValue(percent)
        let size = Self.baseFontSize * scale
        preview.font = .systemFont(ofSize: size, weight: .bold)
        previewHeight?.constant = ceil(size * 1.3) + 16
    }

    @objc private func changed() {
        let stepped = (slider.doubleValue * 10).rounded() / 10
        SettingsManager.shared.lyricsFontScale = stepped
    }

    @objc private func resetScale() {
        SettingsManager.shared.lyricsFontScale = 1
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updatePreviewColors()
    }

    private func updatePreviewColors() {
        previewBox.layer?.backgroundColor = previewBox.resolvedCGColor(.primary(0.05))
        preview.textColor = .labelColor
    }
}
#endif
