#if os(macOS)
// Building blocks for native macOS pages (the SwiftUI design-system pieces
// they replace in parentheses):
//
// - `PageStateView`: `EmptyStateView` / `ErrorStateView` — 40pt tertiary
//   symbol, headline title, secondary subtitle, optional 重试 button.
// - `SkeletonBlock`: `SkeletonView` — quaternary rounded block with a
//   sweeping highlight (Core Animation, paused under Reduce Motion).
// - `TrackPageCapsuleButton`: the accent-gradient 播放全部 capsule with its shadow.
// - `CapsuleButton`: the `.primary.opacity(0.06)` capsule (收藏, 心动模式, 下载任务…).
// - `CircleIconButton`: an icon in a 0.06 circle (share).
// - `ListSearchField`: the in-list search capsule at the end of an action row.
// - `SpinnerRow`: a small spinner with an optional note, centered.
// - `NSView.fixedHeight(_:)` / `fixedSize(_:_:)`: Auto Layout size shorthands.
import AppKit

extension NSView {
    @discardableResult
    func fixedHeight(_ height: CGFloat) -> Self {
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true
        return self
    }

    @discardableResult
    func fixedSize(_ width: CGFloat, _ height: CGFloat) -> Self {
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: width).isActive = true
        heightAnchor.constraint(equalToConstant: height).isActive = true
        return self
    }
}

/// Empty / error state: icon, title, subtitle, optional retry.
final class PageStateView: NSView {
    private let stack = NSStackView()

    init(icon: String, title: String, subtitle: String? = nil, minHeight: CGFloat = 300,
         retryTitle: String? = nil, retry: (() -> Void)? = nil) {
        super.init(frame: .zero)
        let image = NSImageView(image: NSImage.symbol(icon, pointSize: 40) ?? NSImage())
        image.contentTintColor = .tertiaryLabelColor
        let titleLabel = NSTextField.label(title, font: .systemFont(ofSize: 13, weight: .bold))
        titleLabel.alignment = .center
        var views: [NSView] = [image, titleLabel]
        if let subtitle {
            let label = NSTextField.label(subtitle, font: .systemFont(ofSize: 11), color: .secondaryLabelColor, lines: 0)
            label.alignment = .center
            label.preferredMaxLayoutWidth = 420
            views.append(label)
        }
        if let retry {
            let button = ProminentButton(title: retryTitle ?? String(localized: "重试"))
            button.onPress = retry
            views.append(button)
        }
        stack.setViews(views, in: .center)
        stack.orientation = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 40),
            heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight),
            heightAnchor.constraint(greaterThanOrEqualTo: stack.heightAnchor, constant: 80),
        ])
    }

    /// `ErrorStateView`: 加载失败, the message, 重试.
    static func error(_ message: String, minHeight: CGFloat = 400, retry: @escaping () -> Void) -> PageStateView {
        PageStateView(icon: "wifi.exclamationmark", title: String(localized: "加载失败"), subtitle: message,
                      minHeight: minHeight, retry: retry)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// `.borderedProminent` tinted with the accent: white label on an accent
/// rounded rect.
final class ProminentButton: PressableControl {
    private let label: NSTextField

    init(title: String) {
        label = NSTextField.label(title, font: .systemFont(ofSize: 13), color: .white)
        super.init(frame: .zero)
        pressScale = 1
        pressedOpacity = 0.8
        layer?.backgroundColor = NativeTheme.accent.cgColor
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        addPinned(label, insets: NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10))
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A push button running a closure.
final class ClosureButton: NSButton {
    private let handler: () -> Void

    init(title: String, action: @escaping () -> Void) {
        handler = action
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .push
        target = self
        self.action = #selector(run)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}

/// `SkeletonView`: a placeholder block with a sweeping highlight.
final class SkeletonBlock: NSView {
    private let shimmer = CAGradientLayer()
    private let radius: CGFloat

    init(cornerRadius: CGFloat = Theme.Radius.standard) {
        radius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        shimmer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmer.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.addSublayer(shimmer)
        translatesAutoresizingMaskIntoConstraints = false
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shimmer.frame = NSRect(x: 0, y: 0, width: bounds.width * 0.6, height: bounds.height)
        CATransaction.commit()
        startAnimating()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window == nil ? shimmer.removeAllAnimations() : startAnimating()
    }

    private func updateColors() {
        let fill = NSColor.quaternaryLabelColor
        layer?.backgroundColor = resolvedCGColor(fill.withAlphaComponent(fill.alphaComponent * 0.5))
        shimmer.colors = [NSColor.clear.cgColor, resolvedCGColor(.primary(0.08)), NSColor.clear.cgColor]
    }

    private func startAnimating() {
        guard window != nil, bounds.width > 0, !MacMotion.reduceMotion else { return }
        shimmer.removeAnimation(forKey: "sweep")
        let sweep = CABasicAnimation(keyPath: "position.x")
        let width = bounds.width
        sweep.fromValue = -width * 0.3
        sweep.toValue = width * 1.3
        sweep.duration = 1.5
        sweep.repeatCount = .infinity
        shimmer.add(sweep, forKey: "sweep")
    }
}

/// The accent-gradient capsule (播放全部): white semibold label with an icon.
final class TrackPageCapsuleButton: PressableControl {
    private let gradient = CAGradientLayer()
    private let label: NSTextField
    private let icon = NSImageView()
    private let padding: NSSize

    init(title: String, symbol: String = "play.fill", fontSize: CGFloat = 13,
         padding: NSSize = NSSize(width: 18, height: 8), shadowOpacity: CGFloat = 0.3) {
        label = NSTextField.label(title, font: .systemFont(ofSize: fontSize, weight: .semibold), color: .white)
        self.padding = padding
        super.init(frame: .zero)
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        layer?.addSublayer(gradient)
        layer?.shadowColor = NativeTheme.accent.cgColor
        layer?.shadowOpacity = Float(shadowOpacity)
        layer?.shadowRadius = 3
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        icon.image = NSImage.symbol(symbol, pointSize: fontSize, weight: .semibold)
        icon.contentTintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 6
        // Hug the label: the capsule never grows to fill a row.
        stack.setHuggingPriority(.required, for: .horizontal)
        stack.setHuggingPriority(.required, for: .vertical)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding.width),
            trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: padding.width),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: padding.height),
            bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: padding.height),
        ])
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var title: String {
        get { label.stringValue }
        set { label.stringValue = newValue; setAccessibilityLabel(newValue) }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.cornerRadius = bounds.height / 2
        layer?.cornerRadius = bounds.height / 2
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: bounds.height / 2,
                                   cornerHeight: bounds.height / 2, transform: nil)
        CATransaction.commit()
    }
}

/// A capsule with a `.primary.opacity(0.06)` fill: icon + label.
final class CapsuleButton: PressableControl {
    private let label: NSTextField
    private let icon = NSImageView()
    private let trailingLabel: NSTextField

    init(title: String, symbol: String?, fontSize: CGFloat = 13, weight: NSFont.Weight = .medium,
         padding: NSSize = NSSize(width: 14, height: 8)) {
        label = NSTextField.label(title, font: .systemFont(ofSize: fontSize, weight: weight))
        trailingLabel = NSTextField.label("", font: .monospacedDigitSystemFont(ofSize: fontSize, weight: weight))
        super.init(frame: .zero)
        icon.image = symbol.flatMap { NSImage.symbol($0, pointSize: fontSize, weight: weight) }
        icon.contentTintColor = .labelColor
        icon.isHidden = symbol == nil
        trailingLabel.isHidden = true
        let stack = NSStackView(views: [icon, label, trailingLabel])
        stack.spacing = 6
        // Hug the label: the capsule never grows to fill a row.
        stack.setHuggingPriority(.required, for: .horizontal)
        stack.setHuggingPriority(.required, for: .vertical)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding.width),
            trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: padding.width),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: padding.height),
            bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: padding.height),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityLabel(title)
        updateFill()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func set(title: String, symbol: String?, tint: NSColor = .labelColor) {
        label.stringValue = title
        icon.image = symbol.flatMap { NSImage.symbol($0, pointSize: label.font?.pointSize ?? 13, weight: .medium) }
        icon.isHidden = symbol == nil
        icon.contentTintColor = tint
        setAccessibilityLabel(title)
    }

    /// A trailing count (下载任务 3); nil hides it.
    var count: String? {
        didSet {
            trailingLabel.stringValue = count ?? ""
            trailingLabel.isHidden = count == nil
        }
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() {
        layer?.backgroundColor = resolvedCGColor(.primary(0.06))
    }
}

/// An SF Symbol in a filled circle (share and other round page actions).
final class CircleIconButton: PressableControl {
    private let icon = NSImageView()
    private let side: CGFloat

    init(symbol: String, side: CGFloat = 34, pointSize: CGFloat = 14, help: String) {
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        icon.image = NSImage.symbol(symbol, pointSize: pointSize, weight: .medium)
        icon.contentTintColor = .labelColor
        icon.imageScaling = .scaleNone
        addSubview(icon)
        toolTip = help
        setAccessibilityLabel(help)
        fixedSize(side, side)
        layer?.cornerRadius = side / 2
        updateFill()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        icon.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() { layer?.backgroundColor = resolvedCGColor(.primary(0.06)) }
}

/// The in-list search capsule (SwiftUI `ListFilterField`): magnifying glass and a
/// 130pt plain field in a `.primary.opacity(0.05)` capsule. Text changes
/// (committed, not mid-composition) go to `onChange`.
final class ListSearchField: NSView, NSTextFieldDelegate {
    var onChange: ((String) -> Void)?
    private let field = NSTextField()
    private let icon = NSImageView()

    init(placeholder: String) {
        super.init(frame: .zero)
        wantsLayer = true
        icon.image = NSImage.symbol("magnifyingglass", pointSize: 11)
        icon.contentTintColor = .secondaryLabelColor
        field.placeholderString = placeholder
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel(placeholder)
        let stack = NSStackView(views: [icon, field])
        stack.spacing = 6
        // Hug the label: the capsule never grows to fill a row.
        stack.setHuggingPriority(.required, for: .horizontal)
        stack.setHuggingPriority(.required, for: .vertical)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            field.widthAnchor.constraint(equalToConstant: 130),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: 10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 28),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        updateFill()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var text: String {
        get { field.stringValue }
        set { if field.stringValue != newValue { field.stringValue = newValue } }
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() { layer?.backgroundColor = resolvedCGColor(.primary(0.05)) }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(field) }

    func controlTextDidChange(_ obj: Notification) {
        // Marked text belongs to the input method until it is committed.
        if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() { return }
        onChange?(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)), !field.stringValue.isEmpty {
            field.stringValue = ""
            onChange?("")
            return true
        }
        return false
    }
}

/// A centered small spinner with an optional note.
final class SpinnerRow: NSView {
    private let spinner = NSProgressIndicator()
    private let note = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)

    init(note text: String? = nil, verticalPadding: CGFloat = 12, large: Bool = false) {
        super.init(frame: .zero)
        spinner.style = .spinning
        spinner.controlSize = large ? .regular : .small
        spinner.startAnimation(nil)
        note.stringValue = text ?? ""
        note.isHidden = text == nil
        let stack = NSStackView(views: [spinner, note])
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalTo: stack.heightAnchor, constant: verticalPadding * 2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { spinner.startAnimation(nil) }
    }
}

/// A vertical stack whose arranged subviews fill its width (page headers).
final class PageStack: NSStackView {
    init(_ views: [NSView] = [], spacing: CGFloat) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        self.spacing = spacing
        translatesAutoresizingMaskIntoConstraints = false
        for view in views { addFull(view) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func addFull(_ view: NSView) {
        addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    func replaceAll(_ views: [NSView]) {
        for view in arrangedSubviews {
            removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for view in views { addFull(view) }
    }
}
#endif
