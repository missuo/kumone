#if os(iOS)
import Combine
import UIKit

/// The sideload updater sheet (port of `IOSUpdaterSheet`): checking, up to
/// date, a new version (TrollStore install / IPA download / later), the
/// download ring, the downloaded IPA, the TrollStore hand-off and failures.
final class IOSUpdaterViewController: UIViewController {
    var onDismiss: (() -> Void)?

    private let updater = IOSUpdater.shared
    private let stack = UIStackView()
    private var bag = CancellableBag()
    private var ring: ProgressRingView?
    private var downloadLabel: UILabel?
    private var shownPhaseKind: String?

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [.custom { _ in 360 }]
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.tintColor = NativeTheme.accent
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 22
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
            stack.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 32),
        ])
        updater.$phase
            .sinkOnMain { [weak self] phase in self?.render(phase) }
            .store(in: &bag)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            onDismiss?()
            onDismiss = nil
        }
    }

    // MARK: Phases

    private func kind(_ phase: IOSUpdater.Phase) -> String {
        switch phase {
        case .idle: return "idle"
        case .checking: return "checking"
        case .upToDate: return "upToDate"
        case .available(let release): return "available\(release.version)"
        case .downloading: return "downloading"
        case .readyToInstall(let url): return "ready\(url.path)"
        case .handedOff: return "handedOff"
        case .failed(let message): return "failed\(message)"
        }
    }

    private func render(_ phase: IOSUpdater.Phase) {
        let kind = kind(phase)
        if kind == shownPhaseKind, case .downloading(let progress) = phase {
            ring?.setProgress(progress, animated: true)
            downloadLabel?.text = String(localized: "正在下载 \(Int(progress * 100))%")
            return
        }
        shownPhaseKind = kind
        for view in stack.arrangedSubviews { view.removeFromSuperview() }
        ring = nil
        downloadLabel = nil
        switch phase {
        case .checking:
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            add(spinner)
            add(label(String(localized: "正在检查更新…"), style: .body, color: .secondaryLabel))

        case .upToDate:
            add(symbol("checkmark.circle.fill", size: 44, color: .systemGreen))
            add(label(String(localized: "已是最新版本"), style: .headline))
            add(doneButton())

        case .available(let release):
            add(symbol("arrow.down.circle.fill", size: 44, color: NativeTheme.accent))
            let titles = UIStackView(arrangedSubviews: [
                label(String(localized: "发现新版本 \(release.version)"), style: .headline),
                label(String(localized: "当前版本 \(ReleaseChecker.currentVersion)"), style: .caption1, color: .secondaryLabel),
            ])
            titles.axis = .vertical
            titles.alignment = .center
            titles.spacing = 4
            add(titles)
            add(label(String(localized: "已装 TrollStore（巨魔）将自动安装；否则用「下载 IPA」手动侧载"),
                      style: .caption1, color: .secondaryLabel))
            let install = GradientCapsuleButton(title: String(localized: "自动安装（TrollStore）"), verticalPadding: 12)
            install.addAction(UIAction { [weak self] _ in self?.updater.installViaTrollStore(release) }, for: .touchUpInside)
            add(install, fullWidth: true)
            let download = UIButton(type: .system)
            download.setTitle(String(localized: "下载 IPA 手动侧载"), for: .normal)
            download.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
            download.tintColor = NativeTheme.accent
            download.addAction(UIAction { [weak self] _ in self?.updater.download(release) }, for: .touchUpInside)
            add(download)
            let later = UIButton(type: .system)
            later.setTitle(String(localized: "稍后"), for: .normal)
            later.titleLabel?.font = .systemFont(ofSize: 13)
            later.tintColor = .secondaryLabel
            later.addAction(UIAction { [weak self] _ in
                IOSUpdater.shared.showSheet = false
                self?.dismiss(animated: true)
            }, for: .touchUpInside)
            add(later)
            // Three stacked buttons read tighter than 22pt apart.
            stack.setCustomSpacing(22, after: install)

        case .downloading(let progress):
            let ring = ProgressRingView()
            ring.setProgress(progress, animated: false)
            self.ring = ring
            add(ring)
            let label = label(String(localized: "正在下载 \(Int(progress * 100))%"), style: .headline)
            label.font = .monospacedDigitSystemFont(ofSize: label.font.pointSize, weight: .semibold)
            downloadLabel = label
            add(label)

        case .readyToInstall(let url):
            add(symbol("square.and.arrow.down.fill", size: 40, color: NativeTheme.accent))
            add(label(String(localized: "下载完成"), style: .headline))
            add(label(String(localized: "已保存到「文件」App ▸ 我的 iPhone ▸ Kumone。用下方按钮直接导入签名工具（全能签 / ESign 等），或在「文件」里手动打开。"),
                      style: .caption1, color: .secondaryLabel))
            let share = GradientCapsuleButton(title: String(localized: "导入到签名工具"), verticalPadding: 12)
            share.addAction(UIAction { [weak self] _ in self?.updater.share(url) }, for: .touchUpInside)
            add(share, fullWidth: true)
            add(doneButton())

        case .handedOff:
            add(symbol("checkmark.circle.fill", size: 44, color: .systemGreen))
            add(label(String(localized: "已移交 TrollStore 安装"), style: .headline))
            add(label(String(localized: "请在 TrollStore 中完成安装"), style: .caption1, color: .secondaryLabel))
            add(doneButton())

        case .failed(let message):
            add(symbol("exclamationmark.triangle.fill", size: 40, color: .systemOrange))
            add(label(message, style: .subheadline, color: .secondaryLabel))
            add(doneButton())

        case .idle:
            break
        }
    }

    private func add(_ view: UIView, fullWidth: Bool = false) {
        stack.addArrangedSubview(view)
        if fullWidth { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    }

    private func symbol(_ name: String, size: CGFloat, color: UIColor) -> UIImageView {
        let view = UIImageView(image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size)))
        view.tintColor = color
        view.isAccessibilityElement = false
        return view
    }

    private func label(_ text: String, style: UIFont.TextStyle, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        label.textAlignment = .center
        return label
    }

    private func doneButton() -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(String(localized: "完成"), for: .normal)
        button.tintColor = NativeTheme.accent
        button.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        return button
    }
}

/// Circular download-progress ring: a faint track, the accent-gradient arc
/// from 12 o'clock and the percentage in bold rounded digits.
final class ProgressRingView: UIView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let gradient = CAGradientLayer()
    private let percent = UILabel()
    private var progress: Double = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        for layer in [track, arc] {
            layer.fillColor = nil
            layer.lineWidth = 8
            layer.lineCap = .round
        }
        arc.strokeColor = UIColor.black.cgColor
        arc.strokeEnd = 0
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.mask = arc
        layer.addSublayer(track)
        layer.addSublayer(gradient)
        let digits = UIFont.monospacedDigitSystemFont(ofSize: 22, weight: .bold)
        percent.font = digits.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 22) } ?? digits
        percent.textAlignment = .center
        addPinnedSubview(percent)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 96),
            heightAnchor.constraint(equalToConstant: 96),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .updatesFrequently
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = bounds.insetBy(dx: 4, dy: 4)
        let path = UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: inset.width / 2,
                                startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
        track.path = path
        arc.path = path
        gradient.frame = bounds
        arc.frame = bounds
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateColors()
    }

    private func updateColors() {
        track.strokeColor = UIColor.label.withAlphaComponent(0.12).resolvedColor(with: traitCollection).cgColor
    }

    func setProgress(_ value: Double, animated: Bool) {
        progress = value
        percent.text = "\(Int(value * 100))"
        accessibilityLabel = String(localized: "正在下载 \(Int(value * 100))%")
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && !UIAccessibility.isReduceMotionEnabled ? 0.2 : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setDisableActions(!animated)
        arc.strokeEnd = CGFloat(min(max(value, 0), 1))
        CATransaction.commit()
    }
}
#endif
