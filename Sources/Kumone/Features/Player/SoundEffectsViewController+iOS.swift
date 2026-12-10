#if os(iOS)
import Combine
import UIKit

/// The 音效 sheet (`SoundEffectsPage` in a navigation stack with 完成): a
/// 预设 / 均衡器 switch over the preset list or the ten-band equalizer with
/// its live response curve. Settings stay in `SettingsManager`.
final class SoundEffectsViewController: UIViewController {
    enum Section: Int { case effects, equalizer }

    private let settings = SettingsManager.shared
    private let spectrum = AudioSpectrum.shared
    private var bag = CancellableBag()
    private var section: Section
    private let picker = UISegmentedControl(items: [String(localized: "预设"), String(localized: "均衡器")])
    private let presetsTable = UITableView(frame: .zero, style: .insetGrouped)
    private let equalizer = EqualizerEditorView()
    private let presets = SoundEffectPreset.allCases.filter { $0 != .custom }

    init(initialSection: Section = .effects) {
        section = initialSection
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The sheet as now playing opens it: on the equalizer, with 完成.
    static func sheet(initialSection: Section = .equalizer) -> UIViewController {
        let controller = SoundEffectsViewController(initialSection: initialSection)
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = UIDevice.current.userInterfaceIdiom == .pad ? .formSheet : .pageSheet
        controller.navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "完成"), primaryAction: UIAction { [weak navigation] _ in navigation?.dismiss(animated: true) })
        controller.navigationItem.rightBarButtonItem?.tintColor = .label
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "音效")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemGroupedBackground
        // No accent-coloured text here: controls that carry the accent (the
        // checkmark, the switch, the band handles) set it themselves.
        view.tintColor = .label
        view.accessibilityIdentifier = "soundEffectsPage"

        picker.selectedSegmentIndex = section.rawValue
        picker.accessibilityIdentifier = "soundEffectsSectionPicker"
        picker.addAction(UIAction { [weak self] _ in self?.selectSection() }, for: .valueChanged)
        picker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(picker)

        presetsTable.dataSource = self
        presetsTable.delegate = self
        presetsTable.register(PresetCell.self, forCellReuseIdentifier: "preset")
        presetsTable.register(NoticeCell.self, forCellReuseIdentifier: "notice")
        presetsTable.backgroundColor = .clear
        presetsTable.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(presetsTable)

        equalizer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(equalizer)

        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            picker.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            picker.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            presetsTable.topAnchor.constraint(equalTo: picker.bottomAnchor, constant: 8),
            presetsTable.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            presetsTable.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            presetsTable.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            equalizer.topAnchor.constraint(equalTo: picker.bottomAnchor, constant: 8),
            equalizer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            equalizer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            equalizer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        settings.$soundEffectPreset
            .sinkDistinctOnMain { [weak self] _ in DispatchQueue.main.async { self?.presetsTable.reloadData() } }
            .store(in: &bag)
        spectrum.$tapState.map { "\($0)" }
            .sinkDistinctOnMain { [weak self] _ in DispatchQueue.main.async { self?.presetsTable.reloadData() } }
            .store(in: &bag)
        selectSection()
    }

    private func selectSection() {
        section = Section(rawValue: picker.selectedSegmentIndex) ?? .effects
        presetsTable.isHidden = section != .effects
        equalizer.isHidden = section != .equalizer
    }

    private var showsNotice: Bool {
        spectrum.tapState == .preparing || spectrum.tapState == .untappable
    }
}

extension SoundEffectsViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { showsNotice ? 2 : 1 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        showsNotice && section == 0 ? 1 : presets.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if showsNotice, indexPath.section == 0 {
            let cell = tableView.dequeueReusableCell(withIdentifier: "notice", for: indexPath) as! NoticeCell
            cell.show(preparing: spectrum.tapState == .preparing)
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "preset", for: indexPath) as! PresetCell
        let preset = presets[indexPath.row]
        cell.show(preset, selected: settings.soundEffectPreset == preset)
        return cell
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        !(showsNotice && indexPath.section == 0)
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !(showsNotice && indexPath.section == 0) else { return }
        settings.selectSoundEffect(presets[indexPath.row])
    }
}

private final class PresetCell: UITableViewCell {
    private let icon = UIImageView()
    private let name = UILabel()
    private let detail = UILabel()
    private let check = UIImageView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body).applying(UIImage.SymbolConfiguration(hierarchicalColor: .secondaryLabel))
        icon.contentMode = .center
        name.font = .preferredFont(forTextStyle: .body)
        name.adjustsFontForContentSizeCategory = true
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.adjustsFontForContentSizeCategory = true
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 0
        check.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .default)
            .applying(UIImage.SymbolConfiguration(weight: .semibold)))
        check.tintColor = NativeTheme.accent
        check.setContentHuggingPriority(.required, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [name, detail])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [icon, labels, check])
        row.spacing = 12
        row.alignment = .center
        contentView.addPinnedSubview(row, to: contentView.layoutMarginsGuide)
        icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ preset: SoundEffectPreset, selected: Bool) {
        icon.image = UIImage(systemName: preset.systemImage)
        name.text = preset.displayName
        detail.text = preset.effectDescription
        check.alpha = selected ? 1 : 0
        accessibilityLabel = preset.displayName
        accessibilityValue = preset.effectDescription
        accessibilityTraits = selected ? [.button, .selected] : .button
        accessibilityIdentifier = "soundEffectPreset.\(preset.rawValue)"
    }
}

private final class NoticeCell: UITableViewCell {
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let warning = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill"))
    private let label = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        warning.tintColor = .systemOrange
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        let row = UIStackView(arrangedSubviews: [spinner, warning, label])
        row.spacing = 10
        row.alignment = .top
        contentView.addPinnedSubview(row, to: contentView.layoutMarginsGuide)
        selectionStyle = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(preparing: Bool) {
        spinner.isHidden = !preparing
        warning.isHidden = preparing
        if preparing { spinner.startAnimating() } else { spinner.stopAnimating() }
        label.text = preparing
            ? String(localized: "正在准备当前音源的音效处理…")
            : String(localized: "当前音源暂不支持音效，将保持原声播放；所选方案会在下一首可处理歌曲自动生效。")
    }
}

// MARK: - Equalizer

private final class EqualizerEditorView: UIView {
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()
    private let scroll = UIScrollView()
    private let content = UIView()
    private let title = UILabel()
    private let subtitle = UILabel()
    private let reset = UIButton(type: .system)
    private let toggle = UISwitch()
    private let scale = UIStackView()
    private let bandsScroll = UIScrollView()
    private let bandsStack = UIStackView()
    private var bands: [BandControl] = []
    private let curve = ResponseCurveView()
    private var sliderHeight: NSLayoutConstraint!
    private var curveHeight: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.alwaysBounceVertical = true
        addPinnedSubview(scroll)
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)

        title.text = String(localized: "均衡器")
        title.font = .preferredFont(forTextStyle: .headline)
        subtitle.text = String(localized: "拖动频段即可实时试听，设置会自动保存")
        subtitle.font = .preferredFont(forTextStyle: .caption1)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        let titles = UIStackView(arrangedSubviews: [title, subtitle])
        titles.axis = .vertical
        titles.spacing = 3
        reset.setTitle(String(localized: "重置"), for: .normal)
        reset.titleLabel?.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        reset.tintColor = .label
        reset.addAction(UIAction { [weak self] _ in self?.settings.resetCustomEqualizer() }, for: .touchUpInside)
        toggle.onTintColor = NativeTheme.accent
        toggle.accessibilityLabel = String(localized: "均衡器")
        toggle.accessibilityIdentifier = "equalizerEnabledSwitch"
        toggle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.settings.setCustomEqualizerEnabled(self.toggle.isOn)
        }, for: .valueChanged)
        let actions = UIStackView(arrangedSubviews: [reset, toggle])
        actions.spacing = 16
        actions.alignment = .center
        let header = UIStackView(arrangedSubviews: [titles, actions])
        header.alignment = .top
        header.spacing = 12

        scale.axis = .vertical
        scale.distribution = .equalSpacing
        for text in ["+12", "0", "−12"] {
            let label = UILabel()
            label.text = text
            label.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .regular))
            label.textColor = .secondaryLabel
            label.textAlignment = .center
            scale.addArrangedSubview(label)
        }
        bandsScroll.showsHorizontalScrollIndicator = false
        bandsScroll.alwaysBounceHorizontal = true
        bandsStack.axis = .horizontal
        bandsStack.spacing = 8
        bandsStack.alignment = .top
        bandsStack.translatesAutoresizingMaskIntoConstraints = false
        bandsScroll.addSubview(bandsStack)
        for index in 0..<EqualizerConfiguration.bandCount {
            let band = BandControl(index: index)
            band.onChange = { [weak self] value in self?.settings.updateCustomEqualizerGain(at: index, to: value) }
            bands.append(band)
            bandsStack.addArrangedSubview(band)
        }
        curve.accessibilityIdentifier = "equalizerResponseCurve"

        for view in [header, scale, bandsScroll, curve] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        sliderHeight = scale.heightAnchor.constraint(equalToConstant: 300)
        curveHeight = curve.heightAnchor.constraint(equalToConstant: 200)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor),

            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            header.leadingAnchor.constraint(equalTo: content.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: content.safeAreaLayoutGuide.trailingAnchor, constant: -20),

            scale.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16 + 30),
            scale.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            scale.widthAnchor.constraint(equalToConstant: 28),
            sliderHeight,

            bandsScroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            bandsScroll.leadingAnchor.constraint(equalTo: scale.trailingAnchor, constant: 6),
            bandsScroll.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            bandsScroll.heightAnchor.constraint(equalTo: bandsStack.heightAnchor),
            bandsStack.topAnchor.constraint(equalTo: bandsScroll.contentLayoutGuide.topAnchor, constant: 4),
            bandsStack.bottomAnchor.constraint(equalTo: bandsScroll.contentLayoutGuide.bottomAnchor, constant: -4),
            bandsStack.leadingAnchor.constraint(equalTo: bandsScroll.contentLayoutGuide.leadingAnchor, constant: 2),
            bandsStack.trailingAnchor.constraint(equalTo: bandsScroll.contentLayoutGuide.trailingAnchor, constant: -2),

            curve.topAnchor.constraint(equalTo: bandsScroll.bottomAnchor, constant: 16),
            curve.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            curve.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            curveHeight,
            curve.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        for band in bands { band.sliderHeight.constant = 300 }

        settings.$customEqualizerGains
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.apply() } }
            .store(in: &bag)
        settings.$soundEffectPreset
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.apply() } }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The response graph takes whatever the bands leave; the bands take
        // 58% of the room, between 220 and 360pt (as the SwiftUI editor did).
        let available = max(bounds.height - 22, 520)
        let flexible = max(available - 140, 380)
        let slider = min(max(flexible * 0.58, 220), 360)
        if sliderHeight.constant != slider {
            sliderHeight.constant = slider
            for band in bands { band.sliderHeight.constant = slider }
        }
        let curveTarget = max(available - slider - 160, 160)
        if curveHeight.constant != curveTarget { curveHeight.constant = curveTarget }
    }

    private func apply() {
        let enabled = settings.isCustomEqualizerEnabled
        toggle.setOn(enabled, animated: window != nil)
        toggle.accessibilityValue = enabled ? String(localized: "已开启") : String(localized: "已关闭")
        reset.isEnabled = enabled
        let gains = settings.customEqualizerGains
        for (index, band) in bands.enumerated() where index < gains.count { band.value = gains[index] }
        // Keep the controls draggable while bypassed: the first value change
        // promotes the saved curve to the active custom preset.
        bandsStack.alpha = enabled ? 1 : 0.72
        scale.alpha = enabled ? 1 : 0.72
        curve.update(gains: gains, enabled: enabled)
    }
}

private final class BandControl: UIView {
    let index: Int
    var onChange: ((Float) -> Void)?
    var value: Float = 0 { didSet { if value != oldValue { apply() } } }
    private let valueLabel = UILabel()
    private let track = LayoutCallbackView()
    private let rail = UIView()
    private let zero = UIView()
    private let handle = UIView()
    private let frequency = UILabel()
    lazy var sliderHeight = track.heightAnchor.constraint(equalToConstant: 142)
    private var axis: NSLayoutConstraint.Axis?

    init(index: Int) {
        self.index = index
        super.init(frame: .zero)
        valueLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .regular))
        valueLabel.textColor = .secondaryLabel
        valueLabel.textAlignment = .center
        frequency.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .medium))
        frequency.textColor = UIColor.label.withAlphaComponent(0.72)
        frequency.textAlignment = .center
        frequency.text = EqualizerConfiguration.frequencyLabel(at: index)
        rail.backgroundColor = UIColor.label.withAlphaComponent(0.15)
        rail.layer.cornerRadius = 2.5
        zero.backgroundColor = UIColor.label.withAlphaComponent(0.22)
        handle.backgroundColor = NativeTheme.accent
        handle.layer.cornerRadius = 3.5
        handle.layer.shadowColor = NativeTheme.accent.cgColor
        handle.layer.shadowOpacity = 0.35
        handle.layer.shadowRadius = 2.5
        handle.layer.shadowOffset = .zero
        for view in [rail, zero, handle] { track.addSubview(view) }
        // The track gets its size from the stack after this view's own
        // layout pass; place the rail and handle from the track's.
        track.onLayout = { [weak self] in self?.apply() }
        let stack = UIStackView(arrangedSubviews: [valueLabel, track, frequency])
        stack.axis = .vertical
        stack.spacing = 8
        stack.alignment = .center
        addPinnedSubview(stack)
        NSLayoutConstraint.activate([
            valueLabel.widthAnchor.constraint(equalToConstant: 42),
            track.widthAnchor.constraint(equalToConstant: 34),
            sliderHeight,
        ])
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        track.addGestureRecognizer(pan)
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = "\(EqualizerConfiguration.frequencyLabel(at: index)) Hz"
        accessibilityIdentifier = "equalizerBand.\(index)"
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var formatted: String {
        let rounded = Int(value.rounded())
        return rounded > 0 ? "+\(rounded) dB" : "\(rounded) dB"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        apply()
    }

    private func position(for value: Float, height: CGFloat) -> CGFloat {
        let range = EqualizerConfiguration.gainRange
        let fraction = CGFloat((range.upperBound - value) / (range.upperBound - range.lowerBound))
        return min(max(fraction * height, 4), height - 4)
    }

    private func apply() {
        valueLabel.text = formatted
        accessibilityValue = formatted
        let height = track.bounds.height
        let width = track.bounds.width
        rail.frame = CGRect(x: (width - 5) / 2, y: 0, width: 5, height: height)
        zero.frame = CGRect(x: (width - 18) / 2, y: height / 2 - 0.5, width: 18, height: 1)
        handle.bounds = CGRect(x: 0, y: 0, width: 16, height: 7)
        handle.center = CGPoint(x: width / 2, y: position(for: value, height: height))
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard track.bounds.height > 0 else { return }
        let fraction = Float(min(max(pan.location(in: track).y / track.bounds.height, 0), 1))
        let range = EqualizerConfiguration.gainRange
        let raw = range.upperBound - fraction * (range.upperBound - range.lowerBound)
        onChange?(raw.rounded())
    }

    override func accessibilityIncrement() {
        onChange?(min(value + 1, EqualizerConfiguration.gainRange.upperBound))
    }

    override func accessibilityDecrement() {
        onChange?(max(value - 1, EqualizerConfiguration.gainRange.lowerBound))
    }
}

extension BandControl: UIGestureRecognizerDelegate {
    /// Vertical drags move the band; horizontal ones scroll the bands.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: self)
        return abs(velocity.y) >= abs(velocity.x)
    }
}

private final class LayoutCallbackView: UIView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

private final class ResponseCurveView: UIView {
    private let shape = CAShapeLayer()
    private var gains: [Float] = []
    private var enabled = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        shape.fillColor = nil
        shape.lineWidth = 2.5
        shape.lineCap = .round
        shape.lineJoin = .round
        layer.addSublayer(shape)
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "实时频响曲线")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(gains: [Float], enabled: Bool) {
        self.gains = gains
        self.enabled = enabled
        accessibilityValue = enabled ? String(localized: "已开启") : String(localized: "已关闭")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = bounds.inset(by: UIEdgeInsets(top: 10, left: 10, bottom: 0, right: 10))
        guard rect.width > 0, rect.height > 0 else { return }
        let path = UIBezierPath()
        let count = 160
        for point in 0..<count {
            let fraction = Double(point) / Double(count - 1)
            let frequency = 20 * pow(1_000, fraction)
            let value = EqualizerMath.responseDB(gains: gains, frequency: frequency, sampleRate: 48_000)
            let clamped = min(max(value, -12), 12)
            let location = CGPoint(x: rect.minX + rect.width * CGFloat(fraction),
                                   y: rect.minY + rect.height * CGFloat((12 - clamped) / 24))
            if point == 0 { path.move(to: location) } else { path.addLine(to: location) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = path.cgPath
        shape.strokeColor = (enabled ? NativeTheme.accent : UIColor.secondaryLabel).resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsLayout()
    }
}
#endif
