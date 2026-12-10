#if os(macOS)
import AppKit
import Combine

/// The AutoMix group of the Settings page: the master switch, 空间音频 while
/// it is off (#218), and while on 自动过渡 / 智能顺序 / 响度均衡 plus, on Apple
/// silicon, 增强过渡 and the 分离模型 rows with their download progress.
@MainActor
final class AutoMixSettingsRows {
    let section = FormSection("AutoMix")
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()
    #if arch(arm64)
    private let downloader = StemModelDownloader.shared
    private var stemRows: [StemModelRow] = []
    private var stemsToggle: FormSwitch?
    #endif

    init() {
        let master = switchRow(String(localized: "AutoMix"), \.automixEnabled, \.$automixEnabled)
        section.add(master)
        section.add(FormCaptionRow(String(localized: "让歌曲丝滑衔接，让听感更流畅")))

        let spatial = switchRow(String(localized: "空间音频"),
                                subtitle: String(localized: "使用系统播放器，支持 AirPods 空间音频；歌曲之间不再无缝衔接。"),
                                \.spatialAudioPlaybackEnabled, \.$spatialAudioPlaybackEnabled)
        section.add(spatial)

        var onlyWhenOn: [FormRow] = [
            switchRow(String(localized: "自动过渡"), \.automixTransitionsEnabled, \.$automixTransitionsEnabled),
            switchRow(String(localized: "智能顺序"), subtitle: String(localized: "按歌曲契合度排序，会增加网络用量。"),
                      \.automixOrderEnabled, \.$automixOrderEnabled),
            switchRow(String(localized: "响度均衡"), \.loudnessCompensationEnabled, \.$loudnessCompensationEnabled),
        ]
        #if arch(arm64)
        onlyWhenOn += stemRowsBuilt()
        #endif
        onlyWhenOn.forEach { section.add($0) }

        settings.$automixEnabled
            .sinkDistinctOnMain { [weak self, weak spatial] enabled in
                spatial?.isHidden = enabled
                onlyWhenOn.forEach { $0.isHidden = !enabled }
                if enabled { self?.loadStemModels() }
            }
            .store(in: &bag)
    }

    /// The models are hashed once per appearance of the page, as the SwiftUI
    /// `.task` on the caption did — and only while their rows show.
    func pageWillAppear() {
        if settings.automixEnabled { loadStemModels() }
    }

    private func loadStemModels() {
        #if arch(arm64)
        downloader.refresh()
        Task { await downloader.verifyInstalled() }
        #endif
    }

    private func switchRow(_ title: String, subtitle: String? = nil,
                           _ value: ReferenceWritableKeyPath<SettingsManager, Bool>,
                           _ publisher: KeyPath<SettingsManager, Published<Bool>.Publisher>) -> FormControlRow {
        let toggle = FormSwitch(accessibilityLabel: title)
        if let subtitle { toggle.setAccessibilityHelp(subtitle) }
        settings[keyPath: publisher].sinkDistinctOnMain { [weak toggle] in toggle?.isOn = $0 }.store(in: &bag)
        toggle.onChange = { [settings] in settings[keyPath: value] = $0 }
        return FormControlRow(title, subtitle: subtitle, accessory: toggle)
    }

    #if arch(arm64)
    private func stemRowsBuilt() -> [FormRow] {
        let hint = String(localized: "分离人声与伴奏，让衔接更自然。")
        let toggle = FormSwitch(accessibilityLabel: String(localized: "增强过渡"))
        toggle.setAccessibilityHelp(hint)
        toggle.onChange = { [settings] in settings.automixStemsEnabled = $0 }
        stemsToggle = toggle
        let stems = FormControlRow(String(localized: "增强过渡"), subtitle: hint, accessory: toggle)
        // Only these rows need model state; download progress never reaches
        // the rest of the form.
        stemRows = downloader.specs.map { StemModelRow(spec: $0, downloader: downloader) }
        let caption = FormCaptionRow(String(localized: "下载后可用，耗电较高。"))

        settings.$automixStemsEnabled.map { _ in () }
            .merge(with: downloader.$states.map { _ in () })
            .sinkOnMain { [weak self] in DispatchQueue.main.async { self?.applyStemState() } }
            .store(in: &bag)
        applyStemState()
        return [stems] + stemRows + [caption]
    }

    private func applyStemState() {
        let installed = downloader.vocalsInstalled
        stemsToggle?.isOn = settings.automixStemsEnabled && installed
        stemsToggle?.isEnabled = installed
        for row in stemRows { row.apply(downloader.state(for: row.spec)) }
    }
    #endif
}

#if arch(arm64)
/// One 分离模型: name, "size · status" (red on failure), a progress bar while
/// downloading, and 下载 / 取消 / 重试, a spinner while verifying, or a
/// green check once installed.
private final class StemModelRow: FormRow {
    let spec: StemModelSpec
    private let downloader: StemModelDownloader
    private let nameLabel = NSTextField.label(font: FormMetrics.bodyFont)
    private let statusLabel = NSTextField.label(font: FormMetrics.captionFont, color: .secondaryLabelColor)
    private let progress = NSProgressIndicator()
    private let accessorySlot = NSStackView()
    private let check = NSImageView()
    private let spinner = makeSmallSpinner()
    private let button = NSButton()
    private var state: StemModelState?

    init(spec: StemModelSpec, downloader: StemModelDownloader) {
        self.spec = spec
        self.downloader = downloader
        super.init(insets: FormMetrics.rowInsets)
        nameLabel.stringValue = spec.displayName
        progress.style = .bar
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.controlSize = .small
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        let texts = NSStackView(views: [nameLabel, statusLabel, progress])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        check.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: String(localized: "已安装"))
        check.contentTintColor = .systemGreen
        button.bezelStyle = .push
        button.target = self
        button.action = #selector(pressed)
        accessorySlot.addArrangedSubview(check)
        accessorySlot.addArrangedSubview(spinner)
        accessorySlot.addArrangedSubview(button)
        accessorySlot.setContentHuggingPriority(.required, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [texts, spacer, accessorySlot])
        row.alignment = .firstBaseline
        row.spacing = 8
        setContent(row)
        apply(downloader.state(for: spec))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ newState: StemModelState) {
        guard newState != state else { return }
        state = newState
        statusLabel.stringValue = "\(spec.sizeLabel) · \(statusText(newState))"
        if case .failed = newState { statusLabel.textColor = .systemRed } else { statusLabel.textColor = .secondaryLabelColor }
        if case .downloading(let value) = newState {
            progress.isHidden = false
            progress.doubleValue = value
        } else {
            progress.isHidden = true
        }
        check.isHidden = newState != .installed
        if newState == .verifying { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        switch newState {
        case .downloading:
            button.title = String(localized: "取消")
            button.isBordered = false
            button.isHidden = false
        case .notInstalled:
            button.title = String(localized: "下载")
            button.isBordered = true
            button.isHidden = false
        case .failed:
            button.title = String(localized: "重试")
            button.isBordered = true
            button.isHidden = false
        case .installed, .verifying:
            button.isHidden = true
        }
        setAccessibilityElement(false)
    }

    @objc private func pressed() {
        guard let state else { return }
        switch state {
        case .downloading: downloader.cancel(spec)
        case .notInstalled, .failed: downloader.download(spec)
        default: break
        }
    }

    private func statusText(_ state: StemModelState) -> String {
        switch state {
        case .notInstalled: return String(localized: "未下载")
        case .downloading(let progress): return String(localized: "下载中 \(Int(progress * 100))%")
        case .verifying: return String(localized: "校验中…")
        case .installed: return String(localized: "已安装")
        case .failed(let message): return message
        }
    }
}
#endif
#endif
