#if os(macOS)
import AppKit
import Combine

/// One lazily loaded pane of the macOS Settings window.
@MainActor
final class SettingsViewController: NSViewController {
    private let pane: SettingsPane
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()
    private let form = FormScrollView()
    private var autoMix: AutoMixSettingsRows?
    private var sources: AudioSourcesSettingsSection?
    private var sync: SyncSettingsRows?
    private var pendingRefit = false

    init(pane: SettingsPane) {
        self.pane = pane
        super.init(nibName: nil, bundle: nil)
        title = pane.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = form
        form.onContentHeightChange = { [weak self] in self?.scheduleRefit() }
        switch pane {
        case .general:
            buildGeneral()
            buildUpdates()
            buildFooter()
        case .playback:
            buildPlayback()
            buildDownloads()
        case .appearance:
            buildAppearance()
        case .lyrics:
            buildLyrics()
        case .sources:
            buildSources()
        case .account:
            buildAccount()
            let sync = SyncSettingsRows(presentingWindow: { [weak self] in self?.view.window })
            self.sync = sync
            form.add(sync.section)
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        autoMix?.pageWillAppear()
    }

    var fittingHeight: CGFloat {
        form.layoutSubtreeIfNeeded()
        return ceil(form.stack.fittingSize.height) + FormMetrics.pageInsets.top + FormMetrics.pageInsets.bottom
    }

    private func scheduleRefit() {
        guard !pendingRefit else { return }
        pendingRefit = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingRefit = false
            self.settingsNavigation?.refitWindow(for: self)
        }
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

    private func pickerRow<Value: Equatable>(_ title: String, subtitle: String? = nil,
                                             options: [(title: String, value: Value)],
                                             _ value: ReferenceWritableKeyPath<SettingsManager, Value>,
                                             _ publisher: KeyPath<SettingsManager, Published<Value>.Publisher>,
                                             map: @escaping (Value) -> Value = { $0 }) -> FormControlRow {
        let popUp = FormPopUp(options: options) { [settings] in settings[keyPath: value] = $0 }
        popUp.setAccessibilityLabel(title)
        settings[keyPath: publisher].sinkOnMain { [weak popUp] in popUp?.select(map($0)) }.store(in: &bag)
        return FormControlRow(title, subtitle: subtitle, accessory: popUp)
    }

    // MARK: 播放

    private func buildPlayback() {
        let section = FormSection(footer: String(localized: "无损与 Hi-Res 需要黑胶 VIP，否则使用可用音质"))
        section.add(pickerRow(String(localized: "音质"),
                              options: AudioQuality.allCases.map { ($0.displayName, $0) },
                              \.audioQuality, \.$audioQuality))
        form.add(section)

        let autoMix = AutoMixSettingsRows()
        self.autoMix = autoMix
        form.add(autoMix.section)
    }

    private func buildDownloads() {
        let section = FormSection(String(localized: "下载"))
        let options: [(String, AudioQuality?)] = [(String(localized: "跟随播放音质"), nil)]
            + AudioQuality.allCases.map { ($0.displayName, $0) }
        section.add(pickerRow(String(localized: "下载音质"), options: options, \.downloadQuality, \.$downloadQuality))
        section.add(toggleRow(String(localized: "第三方音源下载"),
                              subtitle: String(localized: "需开启灰色歌曲解锁"),
                              \.downloadFromSources, \.$downloadFromSources))
        form.add(section)
    }

    // MARK: 外观

    private func buildAppearance() {
        let section = FormSection()
        section.add(pickerRow(String(localized: "主题"),
                              options: AppAppearance.allCases.map { ($0.displayName, $0) },
                              \.appearance, \.$appearance))
        section.add(pickerRow(String(localized: "语言"),
                              subtitle: String(localized: "退出并重新打开 Kumone 后生效"),
                              options: AppLanguage.allCases.map { ($0.displayName, $0) },
                              \.language, \.$language))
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
        section.add(toggleRow(String(localized: "封面链接到专辑"), \.openAlbumOnArtworkClick, \.$openAlbumOnArtworkClick))
        section.add(toggleRow(String(localized: "显示热搜"), \.showHotSearch, \.$showHotSearch))
        section.add(toggleRow(String(localized: "环境色"),
                              \.showMainWindowAmbientBackground, \.$showMainWindowAmbientBackground))
        let intensity = AmbientIntensityRow(settings: settings)
        section.add(intensity)
        settings.$showMainWindowAmbientBackground
            .sinkDistinctOnMain { [weak intensity] in intensity?.isHidden = !$0 }
            .store(in: &bag)

        form.add(section)
    }

    private func buildLyrics() {
        let section = FormSection()
        section.add(toggleRow(String(localized: "歌词翻译"), \.showLyricsTranslation, \.$showLyricsTranslation))
        section.add(toggleRow(String(localized: "逐字歌词"), \.verbatimLyrics, \.$verbatimLyrics))
        section.add(pickerRow(String(localized: "日语读音"),
                              options: LyricsAnnotation.allCases.map { ($0.displayName, $0) },
                              \.lyricsAnnotation, \.$lyricsAnnotation))
        section.add(LyricsFontScaleRow(settings: settings))
        form.add(section)

        let desktop = FormSection()
        desktop.add(toggleRow(String(localized: "桌面歌词"), \.showDesktopLyrics, \.$showDesktopLyrics))
        let centered = toggleRow(String(localized: "水平居中"), \.desktopLyricsCentered, \.$desktopLyricsCentered)
        desktop.add(centered)
        settings.$showDesktopLyrics
            .sinkDistinctOnMain { [weak centered] in centered?.isHidden = !$0 }
            .store(in: &bag)
        form.add(desktop)
    }

    private func buildSources() {
        let section = FormSection()
        section.add(toggleRow(String(localized: "灰色歌曲解锁"),
                              subtitle: String(localized: "从备用音源播放不可用的歌曲"),
                              \.enableUnblock, \.$enableUnblock))
        form.add(section)
        let sources = AudioSourcesSettingsSection { [weak self] page in self?.settingsNavigation?.push(page) }
        self.sources = sources
        form.add(sources.section)
        settings.$enableUnblock
            .sinkDistinctOnMain { [weak sources] enabled in sources?.setShown(enabled) }
            .store(in: &bag)
    }

    private func buildGeneral() {
        let section = FormSection()
        let menuBar = FormSwitch(accessibilityLabel: String(localized: "菜单栏播放器"))
        let key = SettingsManager.Keys.menuBarPlayer
        menuBar.isOn = UserDefaults.standard.bool(forKey: key)
        menuBar.onChange = { UserDefaults.standard.set($0, forKey: key) }
        // Removing the item from the menu bar (⌘-drag) turns the setting off.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in UserDefaults.standard.bool(forKey: key) }
            .sinkDistinctOnMain { [weak menuBar] in menuBar?.isOn = $0 }
            .store(in: &bag)
        section.add(FormControlRow(String(localized: "菜单栏播放器"), accessory: menuBar))
        section.add(FormNavigationRow(String(localized: "存储空间"), symbol: "internaldrive") { [weak self] in
            self?.settingsNavigation?.push(StorageSpaceViewController())
        })
        section.add(FormNavigationRow(String(localized: "快捷键"), symbol: "keyboard") { [weak self] in
            self?.settingsNavigation?.push(ShortcutSettingsViewController())
        })
        form.add(section)
    }

    // MARK: 账号

    private func buildAccount() {
        let section = FormSection()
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
        AccountStore.shared.$profile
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
        section.add(toggleRow(String(localized: "自动检查更新"), \.autoCheckUpdates, \.$autoCheckUpdates))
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
