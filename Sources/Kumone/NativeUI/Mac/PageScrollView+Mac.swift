#if os(macOS)
// Building blocks for scrolling native macOS pages.
//
// - `PageScrollView`: a vertically scrolling page whose content is a
//   top-to-bottom `NSStackView` (`stack`) that spans the column width. Add
//   sections with `addSection(_:)` (full width) and set per-section gaps with
//   `stack.setCustomSpacing`. `topInset` / `bottomInset` pad the content; the
//   default bottom clears the floating player bar like `PlayerClearanceSpacer`.
// - `NSView.playerClearance`: that bottom inset.
// - `ShimmerView`: the SwiftUI `SkeletonView` — a quaternary rounded fill
//   with a moving highlight band (1.5s, Core Animation).
// - `StateMessageView`: the `ErrorStateView` / `EmptyStateView` / login-prompt
//   / spinner states, centred in whatever space it is given.
// - `GradientCapsuleButton`: the accent-gradient capsule (播放热门, 开始漫游,
//   播放全部) with an SF Symbol and title; `SoftCapsuleButton`: the 0.06
//   primary-tinted capsule (关注) and circle (⋯) beside it.
import AppKit

enum PageMetrics {
    /// The bottom inset that keeps the last row clear of the player bar.
    static var playerClearance: CGFloat {
        Theme.Layout.playerChromeClearance + Theme.Layout.scrollBreathingMargin
    }
}

final class PageScrollView: NSScrollView {
    let stack = NSStackView()
    private let document = FlippedView()
    private var topConstraint: NSLayoutConstraint!
    private var bottomConstraint: NSLayoutConstraint!

    var topInset: CGFloat {
        get { topConstraint.constant }
        set { topConstraint.constant = newValue }
    }

    var bottomInset: CGFloat {
        get { bottomConstraint.constant }
        set { bottomConstraint.constant = newValue }
    }

    init(spacing: CGFloat = Theme.Layout.sectionSpacing, topInset: CGFloat = Theme.Layout.pageTopPadding,
         bottomInset: CGFloat = Theme.Layout.contentInset - 8 + PageMetrics.playerClearance) {
        super.init(frame: .zero)
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        drawsBackground = false
        horizontalScrollElasticity = .none
        automaticallyAdjustsContentInsets = false
        contentView.drawsBackground = false

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        documentView = document
        topConstraint = stack.topAnchor.constraint(equalTo: document.topAnchor, constant: topInset)
        bottomConstraint = document.bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: bottomInset)
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: contentView.topAnchor),
            // At least as tall as the visible area, so a short page's centred
            // states sit mid-page.
            document.heightAnchor.constraint(greaterThanOrEqualTo: contentView.heightAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            topConstraint,
            bottomConstraint,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Adds `view` as a full-width section.
    func addSection(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    /// Removes every section.
    func removeAllSections() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    func scrollToTop() {
        contentView.scroll(to: .zero)
        reflectScrolledClipView(contentView)
    }
}

/// Holds one view inset from its edges (Auto Layout).
final class InsetContainerView: FlippedView {
    private let content: NSView
    private let insets: NSEdgeInsets

    /// `content` pinned inside `insets` with Auto Layout.
    init(_ content: NSView, insets: NSEdgeInsets) {
        self.content = content
        self.insets = insets
        super.init(frame: .zero)
        addPinned(content, insets: insets)
    }

    convenience init(_ content: NSView, horizontal: CGFloat, top: CGFloat = 0, bottom: CGFloat = 0) {
        self.init(content, insets: NSEdgeInsets(top: top, left: horizontal, bottom: bottom, right: horizontal))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Shimmer

final class ShimmerView: NSView {
    private let band = CAGradientLayer()
    var cornerRadius: CGFloat {
        didSet { layer?.cornerRadius = cornerRadius }
    }

    init(cornerRadius: CGFloat = Theme.Radius.standard) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = cornerRadius
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.addSublayer(band)
        updateColors()
    }

    convenience init(width: CGFloat, height: CGFloat, cornerRadius: CGFloat = Theme.Radius.standard) {
        self.init(cornerRadius: cornerRadius)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: height),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restartAnimation()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        band.frame = CGRect(x: 0, y: 0, width: bounds.width * 0.6, height: bounds.height)
        CATransaction.commit()
        restartAnimation()
    }

    private func updateColors() {
        // `.quaternary.opacity(0.5)` with a `.primary.opacity(0.08)` band.
        let fill = NSColor.quaternaryLabelColor
        layer?.backgroundColor = resolvedCGColor(fill.withAlphaComponent(fill.alphaComponent * 0.5))
        let shine = resolvedCGColor(.primary(0.08))
        band.colors = [NSColor.clear.cgColor, shine, NSColor.clear.cgColor]
    }

    private func restartAnimation() {
        band.removeAnimation(forKey: "shimmer")
        guard window != nil, bounds.width > 0, !MacMotion.reduceMotion else { return }
        let width = bounds.width
        let slide = CABasicAnimation(keyPath: "position.x")
        // From fully left of the view to fully right (band is 0.6 wide).
        slide.fromValue = -width * 0.3
        slide.toValue = width * 1.3
        slide.duration = 1.5
        slide.repeatCount = .infinity
        band.add(slide, forKey: "shimmer")
    }
}

// MARK: - States

final class StateMessageView: NSView {
    enum Kind {
        case error(message: String, retry: () -> Void)
        case empty(symbol: String, title: String, subtitle: String?)
        /// An action prompt (login): symbol, title, subtitle, accent button.
        case prompt(symbol: String, symbolSize: CGFloat, title: String, subtitle: String?, button: String, action: () -> Void)
        case loading
    }

    private var action: (() -> Void)?

    init(_ kind: Kind) {
        super.init(frame: .zero)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        func icon(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImageView {
            let view = NSImageView(image: NSImage.symbol(name, pointSize: size, weight: weight) ?? NSImage())
            view.contentTintColor = .tertiaryLabelColor
            return view
        }
        let headline = NSFont.preferredFont(forTextStyle: .headline)
        let subheadline = NSFont.preferredFont(forTextStyle: .subheadline)

        switch kind {
        case .loading:
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .regular
            spinner.startAnimation(nil)
            stack.addArrangedSubview(spinner)
        case .error(let message, let retry):
            action = retry
            stack.addArrangedSubview(icon("wifi.exclamationmark", size: 40))
            stack.addArrangedSubview(NSTextField.label(String(localized: "加载失败"), font: headline))
            let detail = NSTextField.label(message, font: subheadline, color: .secondaryLabelColor, lines: 0)
            detail.alignment = .center
            stack.addArrangedSubview(detail)
            stack.addArrangedSubview(accentButton(String(localized: "重试")))
        case .empty(let symbol, let title, let subtitle):
            stack.addArrangedSubview(icon(symbol, size: 40))
            stack.addArrangedSubview(NSTextField.label(title, font: headline))
            if let subtitle {
                stack.addArrangedSubview(NSTextField.label(subtitle, font: subheadline, color: .secondaryLabelColor))
            }
        case .prompt(let symbol, let symbolSize, let title, let subtitle, let button, let handler):
            action = handler
            stack.spacing = 16
            stack.addArrangedSubview(icon(symbol, size: symbolSize, weight: .light))
            stack.addArrangedSubview(NSTextField.label(title, font: headline))
            if let subtitle {
                stack.addArrangedSubview(NSTextField.label(subtitle, font: subheadline, color: .secondaryLabelColor))
            }
            stack.addArrangedSubview(accentButton(button))
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 40),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 20),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// `.borderedProminent` tinted with the accent.
    private func accentButton(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: self, action: #selector(performAction))
        button.bezelStyle = .push
        button.bezelColor = NativeTheme.accent
        // The default button draws filled, like `.borderedProminent`.
        button.keyEquivalent = "\r"
        return button
    }

    @objc private func performAction() { action?() }
}

// MARK: - Capsule buttons

/// The accent gradient capsule (`Theme.accentGradient` in a Capsule) with a
/// white symbol and semibold title — 播放全部 and the other primary actions
/// of the browse, list and podcast pages. `.shadow(color: accent 0.3,
/// radius: 6, y: 2)` by default.
///
/// `GradientCapsuleButton.form(title:)` is the forms' full-width variant
/// (login, 15pt, no shadow): flat `secondary 0.25` while disabled instead of
/// dimmed, and `isBusy` swaps the title for a spinner.
final class GradientCapsuleButton: PressableControl {
    enum DisabledStyle {
        /// The whole button at half opacity.
        case dimmed
        /// The gradient gives way to a flat `secondary 0.25` capsule.
        case flat
    }

    private let gradient = CAGradientLayer()
    private let icon = NSImageView()
    private let label: NSTextField
    private let insets: NSEdgeInsets
    private let iconGap: CGFloat
    private lazy var spinner: NSProgressIndicator = {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.appearance = NSAppearance(named: .darkAqua)
        addSubview(spinner)
        return spinner
    }()
    var disabledStyle = DisabledStyle.dimmed { didSet { updateEnabledLook() } }
    /// Shows a spinner in place of the title (a request in flight).
    var isBusy = false {
        didSet {
            guard isBusy != oldValue else { return }
            label.alphaValue = isBusy ? 0 : 1
            icon.alphaValue = isBusy ? 0 : 1
            if isBusy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
            needsLayout = true
        }
    }

    /// The forms' primary button (登录): full width at 15pt semibold.
    static func form(title: String, verticalPadding: CGFloat = 13) -> GradientCapsuleButton {
        let button = GradientCapsuleButton(title: title, symbol: nil, fontSize: 15, horizontalPadding: 16,
                                           verticalPadding: verticalPadding, shadowOpacity: 0)
        button.disabledStyle = .flat
        button.pressScale = 0.97
        return button
    }

    init(title: String, symbol: String?, fontSize: CGFloat = 13, horizontalPadding: CGFloat = 18,
         verticalPadding: CGFloat = 8, iconGap: CGFloat = 6, shadowColor: NSColor = NativeTheme.accent,
         shadowRadius: CGFloat = 6, shadowY: CGFloat = 2, shadowOpacity: Float = 0.3) {
        label = NSTextField.label(title, font: .systemFont(ofSize: fontSize, weight: .semibold), color: .white)
        insets = NSEdgeInsets(top: verticalPadding, left: horizontalPadding, bottom: verticalPadding, right: horizontalPadding)
        self.iconGap = symbol == nil ? 0 : iconGap
        super.init(frame: .zero)
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        // Top-leading → bottom-trailing in a flipped layer.
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.masksToBounds = true
        layer?.addSublayer(gradient)
        setDropShadow(shadowColor, opacity: CGFloat(shadowOpacity), radius: shadowRadius, y: shadowY)
        if let symbol {
            icon.image = NSImage.symbol(symbol, pointSize: fontSize, weight: .semibold)
            icon.contentTintColor = .white
            icon.imageScaling = .scaleNone
            addSubview(icon)
        }
        label.translatesAutoresizingMaskIntoConstraints = true
        addSubview(label)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var title: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            setAccessibilityLabel(newValue)
            invalidateIntrinsicContentSize()
        }
    }

    private var iconWidth: CGFloat { icon.image.map { ceil($0.size.width) } ?? 0 }
    private var labelSize: NSSize { label.intrinsicContentSize }

    override var intrinsicContentSize: NSSize {
        let text = labelSize
        return NSSize(width: insets.left + iconWidth + iconGap + ceil(text.width) + 4 + insets.right,
                      height: insets.top + ceil(text.height) + insets.bottom)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.cornerRadius = bounds.height / 2
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: bounds.height / 2,
                                   cornerHeight: bounds.height / 2, transform: nil)
        CATransaction.commit()
        let text = labelSize
        let contentWidth = iconWidth + iconGap + ceil(text.width)
        var x = ((bounds.width - contentWidth) / 2).rounded()
        if icon.image != nil {
            icon.frame = NSRect(x: x, y: 0, width: iconWidth, height: bounds.height)
            x += iconWidth + iconGap
        }
        // Text fields inset their text by 2pt on each side.
        label.frame = NSRect(x: x - 2, y: ((bounds.height - text.height) / 2).rounded(),
                             width: ceil(text.width) + 4, height: ceil(text.height))
        if isBusy {
            spinner.frame = NSRect(x: (bounds.width - 16) / 2, y: (bounds.height - 16) / 2, width: 16, height: 16)
        }
    }

    override var isEnabled: Bool {
        didSet { updateEnabledLook() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateEnabledLook()
    }

    private func updateEnabledLook() {
        let flat = !isEnabled && disabledStyle == .flat
        alphaValue = isEnabled || flat ? 1 : 0.5
        gradient.isHidden = flat
        layer?.backgroundColor = flat ? resolvedCGColor(.secondary(0.25)) : nil
        layer?.cornerRadius = bounds.height / 2
    }
}

/// A capsule (or circle) filled with `.primary.opacity(0.06)`.
final class SoftCapsuleButton: PressableControl {
    private let icon = NSImageView()
    private let label: NSTextField
    private let isCircle: Bool
    private let side: CGFloat
    var tint: NSColor = .labelColor { didSet { applyTint() } }

    /// A circle holding just a symbol.
    init(symbol: String, side: CGFloat = 38, symbolSize: CGFloat = 14, help: String? = nil) {
        isCircle = true
        self.side = side
        label = NSTextField.label(font: .systemFont(ofSize: 13))
        super.init(frame: .zero)
        icon.image = NSImage.symbol(symbol, pointSize: symbolSize, weight: .semibold)
        icon.imageScaling = .scaleNone
        addSubview(icon)
        toolTip = help
        setAccessibilityLabel(help)
        setup()
    }

    /// A capsule with a symbol and a title.
    init(title: String, symbol: String) {
        isCircle = false
        side = 0
        label = NSTextField.label(title, font: .systemFont(ofSize: 13, weight: .medium))
        super.init(frame: .zero)
        icon.image = NSImage.symbol(symbol, pointSize: 13, weight: .medium)
        icon.imageScaling = .scaleNone
        addSubview(icon)
        label.translatesAutoresizingMaskIntoConstraints = true
        addSubview(label)
        setAccessibilityLabel(title)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        layer?.cornerCurve = .continuous
        applyTint()
        updateFill()
    }

    func set(title: String, symbol: String) {
        label.stringValue = title
        icon.image = NSImage.symbol(symbol, pointSize: 13, weight: .medium)
        setAccessibilityLabel(title)
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    func set(symbol: String, symbolSize: CGFloat = 14) {
        icon.image = NSImage.symbol(symbol, pointSize: symbolSize, weight: .semibold)
        needsLayout = true
    }

    private func applyTint() {
        icon.contentTintColor = tint
        label.textColor = tint
    }

    override var intrinsicContentSize: NSSize {
        if isCircle { return NSSize(width: side, height: side) }
        let text = label.intrinsicContentSize
        let iconWidth = icon.image.map { ceil($0.size.width) } ?? 0
        return NSSize(width: 14 + iconWidth + 6 + ceil(text.width) + 4 + 14, height: 8 + ceil(text.height) + 8)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() {
        layer?.backgroundColor = resolvedCGColor(.primary(0.06))
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        if isCircle {
            icon.frame = bounds
            return
        }
        let text = label.intrinsicContentSize
        let iconWidth = icon.image.map { ceil($0.size.width) } ?? 0
        let contentWidth = iconWidth + 6 + ceil(text.width)
        let x = ((bounds.width - contentWidth) / 2).rounded()
        icon.frame = NSRect(x: x, y: 0, width: iconWidth, height: bounds.height)
        label.frame = NSRect(x: x + iconWidth + 6 - 2, y: ((bounds.height - text.height) / 2).rounded(),
                             width: ceil(text.width) + 4, height: ceil(text.height))
    }
}
#endif
