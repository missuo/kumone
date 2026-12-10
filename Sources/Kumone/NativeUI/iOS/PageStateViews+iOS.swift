#if os(iOS)
// UIKit building blocks for the native song-list pages (iOS):
//
// - `PageStateView`: `EmptyStateView` / `ErrorStateView` — a 40pt tertiary
//   symbol, a headline, an optional secondary line and an optional 重试
//   button, centred in at least `minHeight`.
// - `SkeletonBlockView`: `SkeletonView` — a quaternary rounded block with a
//   sliding highlight (layer animation only).
// - `CapsuleButton`: the gradient 播放全部 capsule (`.accent`) and the quiet
//   `.primary.opacity(0.06)` capsule (`.secondary`), pressable feel.
// - `CircleIconButton`: the 38pt round icon buttons of the compact headers.
// - `LoadingStatusView`: a small spinner with an optional note.
// - `ListSearchBarView`: the revealed in-list search row — a minimal
//   `UISearchBar` (marked text stays with the input method) and 取消.
// - `SongSearchSummaryView`: 找到 N 首匹配歌曲 (+ 清空搜索) and, once loading
//   settled without a match, the 没有匹配的歌曲 state.
// - `UIView.padded(_:)`: wraps a view with fixed insets for stack layouts.
import UIKit

extension UIView {
    /// The view inside a container with fixed insets.
    func padded(_ insets: UIEdgeInsets) -> UIView {
        let container = UIView()
        container.addPinnedSubview(self, insets: insets)
        return container
    }

    func padded(horizontal: CGFloat, top: CGFloat = 0, bottom: CGFloat = 0) -> UIView {
        padded(UIEdgeInsets(top: top, left: horizontal, bottom: bottom, right: horizontal))
    }
}

extension UIColor {
    /// SwiftUI `.primary.opacity(x)`.
    static func primary(_ opacity: CGFloat) -> UIColor {
        .dynamic(light: UIColor(white: 0, alpha: 0.85 * opacity), dark: UIColor(white: 1, alpha: 0.85 * opacity))
    }
}

// MARK: - States

final class PageStateView: UIView {
    init(symbol: String, title: String, subtitle: String? = nil, retry: (() -> Void)? = nil, minHeight: CGFloat = 300) {
        super.init(frame: .zero)
        let icon = UIImageView(image: UIImage(systemName: symbol,
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 40)))
        icon.tintColor = .tertiaryLabel
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [icon, titleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        if let subtitle, !subtitle.isEmpty {
            let label = UILabel()
            label.text = subtitle
            label.font = .preferredFont(forTextStyle: .subheadline)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .secondaryLabel
            label.numberOfLines = 0
            label.textAlignment = .center
            stack.addArrangedSubview(label)
        }
        if let retry {
            var config = UIButton.Configuration.borderedProminent()
            config.title = String(localized: "重试")
            config.baseBackgroundColor = NativeTheme.accent
            let button = UIButton(configuration: config, primaryAction: UIAction { _ in retry() })
            stack.addArrangedSubview(button)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 40),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: retry == nil ? 0 : 40),
            heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight),
        ])
        isAccessibilityElement = false
    }

    /// `ErrorStateView`: 加载失败, the message and 重试.
    static func error(_ message: String, minHeight: CGFloat = 300, retry: @escaping () -> Void) -> PageStateView {
        PageStateView(symbol: "wifi.exclamationmark", title: String(localized: "加载失败"), subtitle: message,
                      retry: retry, minHeight: minHeight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

final class SkeletonBlockView: UIView {
    private let shimmer = CAGradientLayer()

    init(cornerRadius: CGFloat = Theme.Radius.standard) {
        super.init(frame: .zero)
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true
        backgroundColor = UIColor { traits in
            let fill = UIColor.quaternaryLabel.resolvedColor(with: traits)
            return fill.withAlphaComponent(fill.cgColor.alpha * 0.5)
        }
        shimmer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(shimmer)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        shimmer.frame = CGRect(x: 0, y: 0, width: bounds.width * 0.6, height: bounds.height)
        startAnimating()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateColors()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        shimmer.removeAnimation(forKey: "slide")
        if window != nil { startAnimating() }
    }

    private func updateColors() {
        let highlight = UIColor.primary(0.08).resolvedColor(with: traitCollection).cgColor
        shimmer.colors = [UIColor.clear.cgColor, highlight, UIColor.clear.cgColor]
    }

    private func startAnimating() {
        guard window != nil, bounds.width > 0, shimmer.animation(forKey: "slide") == nil,
              !UIAccessibility.isReduceMotionEnabled else { return }
        let slide = CABasicAnimation(keyPath: "position.x")
        let width = bounds.width
        slide.fromValue = -width * 0.3
        slide.toValue = width * 1.3
        slide.duration = 1.5
        slide.repeatCount = .infinity
        shimmer.add(slide, forKey: "slide")
    }
}

// MARK: - Buttons

final class CapsuleButton: UIControl {
    enum Kind { case accent, secondary }

    private let kind: Kind
    private let label = UILabel()
    private let icon = UIImageView()
    private let gradient = CAGradientLayer()
    private let stack = UIStackView()
    private let fillsWidth: Bool

    init(title: String, symbol: String?, kind: Kind, fontSize: CGFloat = 13,
         horizontalPadding: CGFloat = 18, verticalPadding: CGFloat = 8, fillsWidth: Bool = false) {
        self.kind = kind
        self.fillsWidth = fillsWidth
        super.init(frame: .zero)
        let weight: UIFont.Weight = kind == .accent ? .semibold : .medium
        label.text = title
        label.font = .systemFont(ofSize: fontSize, weight: weight)
        label.textColor = kind == .accent ? .white : .label
        label.lineBreakMode = .byTruncatingTail
        // A capsule keeps its title whole; neighbours give way first.
        label.setContentCompressionResistancePriority(fillsWidth ? .defaultHigh : .required, for: .horizontal)
        if let symbol {
            let symbolWeight: UIImage.SymbolWeight = kind == .accent ? .semibold : .medium
            icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: fontSize, weight: symbolWeight))
            icon.tintColor = kind == .accent ? .white : .label
            icon.setContentHuggingPriority(.required, for: .horizontal)
            icon.setContentCompressionResistancePriority(.required, for: .horizontal)
            stack.addArrangedSubview(icon)
        }
        stack.addArrangedSubview(label)
        stack.spacing = 6
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        if kind == .accent {
            gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
            gradient.startPoint = CGPoint(x: 0, y: 0)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            layer.insertSublayer(gradient, at: 0)
            layer.shadowColor = NativeTheme.accent.cgColor
            layer.shadowOpacity = 0.3
            layer.shadowRadius = 3
            layer.shadowOffset = CGSize(width: 0, height: 2)
        } else {
            backgroundColor = .primary(0.06)
        }
        addSubview(stack)
        var constraints = [
            stack.topAnchor.constraint(equalTo: topAnchor, constant: verticalPadding),
            bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: verticalPadding),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: horizontalPadding),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
        ]
        if !fillsWidth {
            constraints.append(stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding))
        }
        NSLayoutConstraint.activate(constraints)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var title: String {
        get { label.text ?? "" }
        set { label.text = newValue; accessibilityLabel = newValue }
    }

    func setSymbol(_ name: String, tint: UIColor? = nil) {
        icon.image = UIImage(systemName: name, withConfiguration: icon.image?.symbolConfiguration)
        if let tint { icon.tintColor = tint }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        layer.cornerCurve = .continuous
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.cornerRadius = bounds.height / 2
        CATransaction.commit()
        if kind == .accent {
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
        }
    }

    override var isHighlighted: Bool {
        didSet { animatePress() }
    }

    override var isEnabled: Bool {
        didSet {
            alpha = isEnabled ? 1 : 0.5
            accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
        }
    }

    private func animatePress() {
        let pressed = isHighlighted
        UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.transform = pressed ? CGAffineTransform(scaleX: 0.95, y: 0.95) : .identity
            self.alpha = pressed ? 0.7 : (self.isEnabled ? 1 : 0.5)
        }
    }
}

/// A 38pt circle with one symbol on `.primary.opacity(0.06)`.
final class CircleIconButton: UIControl {
    private let icon = UIImageView()
    private let side: CGFloat

    init(symbol: String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .semibold, tint: UIColor = .label,
         side: CGFloat = 38) {
        self.side = side
        super.init(frame: .zero)
        backgroundColor = .primary(0.06)
        layer.cornerRadius = side / 2
        icon.contentMode = .center
        icon.isUserInteractionEnabled = false
        icon.tintColor = tint
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        icon.image = UIImage(systemName: symbol)
        addPinnedSubview(icon)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func set(symbol: String, tint: UIColor) {
        icon.image = UIImage(systemName: symbol)
        icon.tintColor = tint
    }

    override var isHighlighted: Bool {
        didSet {
            let pressed = isHighlighted
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.transform = pressed ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
                self.alpha = pressed ? 0.7 : 1
            }
        }
    }
}

// MARK: - Status

final class LoadingStatusView: UIView {
    init(note: String? = nil) {
        super.init(frame: .zero)
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let stack = UIStackView(arrangedSubviews: [spinner])
        stack.spacing = 8
        stack.alignment = .center
        if let note {
            let label = UILabel()
            label.text = note
            label.font = .preferredFont(forTextStyle: .subheadline)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .secondaryLabel
            label.numberOfLines = 0
            stack.addArrangedSubview(label)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: 12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// 未完整加载 notes: a headline, the error and 重试 (bordered).
final class IncompleteLoadView: UIView {
    init(title: String, message: String, retry: @escaping () -> Void) {
        super.init(frame: .zero)
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .subheadline)
        let messageLabel = UILabel()
        messageLabel.text = message
        messageLabel.font = .preferredFont(forTextStyle: .caption1)
        messageLabel.textColor = .secondaryLabel
        for label in [titleLabel, messageLabel] {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
        }
        var config = UIButton.Configuration.bordered()
        config.title = String(localized: "重试")
        config.baseForegroundColor = NativeTheme.accent
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in retry() })
        let stack = UIStackView(arrangedSubviews: [titleLabel, messageLabel, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        addPinnedSubview(stack)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - In-list search

final class ListSearchBarView: UIView, UISearchBarDelegate {
    let searchBar = UISearchBar()
    var onTextChange: ((String) -> Void)?
    var onCancel: (() -> Void)?

    init(placeholder: String, hint: String, identifier: String) {
        super.init(frame: .zero)
        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = placeholder
        searchBar.searchTextField.accessibilityHint = hint
        searchBar.searchTextField.accessibilityIdentifier = identifier
        searchBar.autocapitalizationType = .none
        searchBar.autocorrectionType = .no
        searchBar.delegate = self
        let cancel = UIButton(type: .system)
        cancel.setTitle(String(localized: "取消"), for: .normal)
        cancel.tintColor = NativeTheme.accent
        cancel.setContentHuggingPriority(.required, for: .horizontal)
        cancel.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [searchBar, cancel])
        row.spacing = 4
        row.alignment = .center
        addPinnedSubview(row, insets: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 8))
        heightAnchor.constraint(equalToConstant: 52).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var text: String {
        get { searchBar.text ?? "" }
        set {
            // Marked text belongs to the input method until committed.
            guard searchBar.searchTextField.markedTextRange == nil, searchBar.text != newValue else { return }
            searchBar.text = newValue
        }
    }

    func focus() {
        // A newly revealed field joins the window after this layout pass.
        DispatchQueue.main.async { [weak self] in self?.searchBar.searchTextField.becomeFirstResponder() }
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        guard searchBar.searchTextField.markedTextRange == nil else { return }
        onTextChange?(searchText)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.searchTextField.resignFirstResponder()
    }
}

final class SongSearchSummaryView: UIView {
    init(count: Int, isSettled: Bool, emptySubtitle: String = String(localized: "试试其他歌名、歌手或专辑"),
         horizontalPadding: CGFloat, onClear: (() -> Void)?) {
        super.init(frame: .zero)
        let label = UILabel()
        label.text = String(localized: "找到 \(count) 首匹配歌曲")
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        let row = UIStackView(arrangedSubviews: [label])
        row.alignment = .center
        if let onClear {
            let spacer = UIView()
            let clear = UIButton(type: .system)
            clear.setTitle(String(localized: "清空搜索"), for: .normal)
            clear.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
            clear.tintColor = NativeTheme.accent
            clear.addAction(UIAction { _ in onClear() }, for: .touchUpInside)
            row.addArrangedSubview(spacer)
            row.addArrangedSubview(clear)
        }
        let stack = UIStackView(arrangedSubviews: [row.padded(horizontal: horizontalPadding)])
        stack.axis = .vertical
        stack.spacing = 0
        if count == 0 && isSettled {
            stack.addArrangedSubview(PageStateView(symbol: "magnifyingglass", title: String(localized: "没有匹配的歌曲"),
                                                   subtitle: emptySubtitle, minHeight: 180))
        }
        addPinnedSubview(stack)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
#endif
