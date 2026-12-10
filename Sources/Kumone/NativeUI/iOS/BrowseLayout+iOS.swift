#if os(iOS)
// Compositional-layout building blocks for the native iOS browse pages (the
// SwiftUI `Shelf`, `CardGrid` and `SectionHeader`).
//
// - `BrowseLayout.shelf(...)`: a horizontally scrolling (orthogonal) row of
//   fixed-size cards with the resting inset inside the scroll and an
//   optional header (`BrowseLayout.headerKind`).
// - `BrowseLayout.grid(...)`: `CardGrid` — two even columns on compact
//   widths (cards fill them), adaptive 160–200pt columns otherwise.
// - `BrowseLayout.isCompact(_:)`: `LayoutSizeClass` for trait collections.
// - `IOSPageMetrics`: the bottom clearance and safe-area pinning pages share.
// - `SectionHeaderView`: title2-semibold title, optional chevron action and
//   a trailing accessory link (`configure(title:action:accessory:)`).
// - `ShimmerView`: the `SkeletonView` placeholder.
// - `StateMessageView`: error / empty / prompt / loading states.
// - `GradientCapsuleButton`, `SoftCapsuleButton`: the accent capsule and
//   the 0.06-tinted capsule/circle buttons.
import UIKit

enum BrowseLayout {
    static let headerKind = UICollectionView.elementKindSectionHeader
    static let footerKind = UICollectionView.elementKindSectionFooter

    static func isCompact(_ traits: UITraitCollection) -> Bool {
        func sizeClass(_ value: UIUserInterfaceSizeClass) -> LayoutSizeClass.SizeClass? {
            switch value {
            case .compact: return .compact
            case .regular: return .regular
            default: return nil
            }
        }
        return LayoutSizeClass.isCompact(horizontal: sizeClass(traits.horizontalSizeClass),
                                         vertical: sizeClass(traits.verticalSizeClass),
                                         fallback: UIDevice.current.userInterfaceIdiom == .phone)
    }

    static func header(height: CGFloat = 30, pinned: Bool = false) -> NSCollectionLayoutBoundarySupplementaryItem {
        let item = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(height)),
            elementKind: headerKind, alignment: .top)
        item.pinToVisibleBounds = pinned
        return item
    }

    static func footer(height: CGFloat) -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
            elementKind: footerKind, alignment: .bottom)
    }

    /// A sideways row of `itemWidth` × `height` cards.
    /// The blank space under a shelf's last line of card text plus the next
    /// header's space above its glyphs.
    static let opticalTextTrim: CGFloat = 8

    /// `interSectionSpacing` for pages of shelves sized to their text (no
    /// bottom padding): the section spacing less the optical trim, so the
    /// visible gap from a shelf's last text line to the next title is
    /// `Theme.Layout.sectionSpacing`. Sections that end without text (feature
    /// cards, state messages) add `opticalTextTrim` to their bottom inset.
    static var textShelfSectionSpacing: CGFloat { Theme.Layout.sectionSpacing - opticalTextTrim }

    static func shelf(itemWidth: CGFloat, height: CGFloat, spacing: CGFloat = 16,
                      inset: CGFloat = Theme.Layout.contentInset, verticalPadding: CGFloat = 6,
                      hasHeader: Bool = true, headerSpacing: CGFloat = Theme.Layout.sectionHeaderSpacing)
        -> NSCollectionLayoutSection {
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(itemWidth), heightDimension: .absolute(height)),
            subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = spacing
        section.contentInsets = NSDirectionalEdgeInsets(
            top: (hasHeader ? headerSpacing : 0) + verticalPadding, leading: inset,
            bottom: verticalPadding, trailing: inset)
        if hasHeader { section.boundarySupplementaryItems = [header()] }
        return section
    }

    /// A card grid; `itemHeight` gets the column width.
    static func grid(environment: NSCollectionLayoutEnvironment, minColumn: CGFloat = Theme.Layout.cardSize,
                     maxColumn: CGFloat = Theme.Layout.cardSize + 40,
                     inset: CGFloat = Theme.Layout.contentInset,
                     compactSpacing: (column: CGFloat, row: CGFloat) = (16, 20),
                     regularSpacing: (column: CGFloat, row: CGFloat) = (20, 24),
                     forceAdaptive: Bool = false,
                     itemHeight: (_ columnWidth: CGFloat, _ compact: Bool) -> CGFloat) -> NSCollectionLayoutSection {
        let compact = !forceAdaptive && isCompact(environment.traitCollection)
        let width = environment.container.effectiveContentSize.width - 2 * inset
        let spacing = compact ? compactSpacing : regularSpacing
        let count: Int
        let column: CGFloat
        if compact {
            count = 2
            column = floor((width - spacing.column) / 2)
        } else {
            count = max(1, Int((width + spacing.column) / (minColumn + spacing.column)))
            column = floor(min(maxColumn, (width - CGFloat(count - 1) * spacing.column) / CGFloat(count)))
        }
        let height = itemHeight(column, compact)
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .absolute(column), heightDimension: .absolute(height)))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
            subitem: item, count: count)
        group.interItemSpacing = .fixed(spacing.column)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = spacing.row
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset)
        return section
    }

    /// One full-width item of `height` (headers, chips, states).
    static func single(height: NSCollectionLayoutDimension, insets: NSDirectionalEdgeInsets = .zero)
        -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height)
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = insets
        return section
    }
}

// MARK: - Page metrics

/// Shared page metrics for the iOS browse pages.
@MainActor
enum IOSPageMetrics {
    /// The `PlayerClearanceSpacer` margin: the shells already inset the safe
    /// area for the tab bar and mini player.
    static var playerClearance: CGFloat {
        if #available(iOS 26.0, *) { return Theme.Layout.scrollBreathingMargin }
        return Theme.Layout.FloatingChrome.extraPadding
    }

    /// Fills `view` vertically and its safe area horizontally, so sideways
    /// shelves clip at the content edge in landscape / on iPhone Duo.
    static func pinHorizontallyToSafeArea(_ scrollView: UIScrollView, in view: UIView) {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
}

// MARK: - Section header

final class SectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "SectionHeaderView"
    static var titleFont: UIFont {
        let base = UIFont.preferredFont(forTextStyle: .title2)
        return UIFontMetrics(forTextStyle: .title2).scaledFont(
            for: .systemFont(ofSize: base.pointSize, weight: .semibold))
    }

    private let titleButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let chevron = UIImageView()
    private let accessoryButton = UIButton(type: .system)
    private var action: (() -> Void)?
    private var accessoryAction: (() -> Void)?
    /// Horizontal inset of the title (the section's own inset when the header
    /// spans the full width).
    var horizontalInset: CGFloat = 0 { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        chevron.image = UIImage(systemName: "chevron.right",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        chevron.tintColor = .tertiaryLabel
        addSubview(titleLabel)
        addSubview(chevron)
        titleButton.addAction(UIAction { [weak self] _ in self?.action?() }, for: .primaryActionTriggered)
        addSubview(titleButton)
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 0)
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 3
        configuration.image = UIImage(systemName: "chevron.right",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        configuration.baseForegroundColor = .secondaryLabel
        accessoryButton.configuration = configuration
        accessoryButton.addAction(UIAction { [weak self] _ in self?.accessoryAction?() }, for: .primaryActionTriggered)
        addSubview(accessoryButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, action: (() -> Void)? = nil,
                   accessory: (title: String, identifier: String?, action: () -> Void)? = nil) {
        titleLabel.text = title
        titleLabel.font = Self.titleFont
        self.action = action
        chevron.isHidden = action == nil
        titleButton.isHidden = action == nil
        titleButton.accessibilityLabel = title
        titleLabel.accessibilityTraits = .header
        if let accessory {
            var configuration = accessoryButton.configuration
            configuration?.attributedTitle = AttributedString(accessory.title, attributes: AttributeContainer([
                .font: UIFont.systemFont(ofSize: 14, weight: .medium),
            ]))
            accessoryButton.configuration = configuration
            accessoryButton.accessibilityIdentifier = accessory.identifier
            accessoryAction = accessory.action
            accessoryButton.isHidden = false
        } else {
            accessoryButton.isHidden = true
            accessoryAction = nil
        }
        setNeedsLayout()
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority,
                                          verticalFittingPriority vertical: UILayoutPriority) -> CGSize {
        CGSize(width: targetSize.width, height: ceil(titleLabel.font?.lineHeight ?? 28) + 2)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let accessorySize = accessoryButton.isHidden ? .zero : accessoryButton.intrinsicContentSize
        let maxTitle = bounds.width - 2 * horizontalInset - (accessoryButton.isHidden ? 0 : accessorySize.width + 12)
            - (chevron.isHidden ? 0 : 20)
        let titleSize = titleLabel.sizeThatFits(CGSize(width: maxTitle, height: bounds.height))
        titleLabel.frame = CGRect(x: horizontalInset, y: (bounds.height - titleSize.height) / 2,
                                  width: min(titleSize.width, maxTitle), height: titleSize.height)
        let chevronSize = chevron.intrinsicContentSize
        chevron.frame = CGRect(x: titleLabel.frame.maxX + 4, y: titleLabel.frame.midY - chevronSize.height / 2 + 1,
                               width: chevronSize.width, height: chevronSize.height)
        titleButton.frame = CGRect(x: horizontalInset, y: 0, width: chevron.frame.maxX - horizontalInset,
                                   height: bounds.height)
        accessoryButton.frame = CGRect(x: bounds.width - horizontalInset - accessorySize.width,
                                       y: (bounds.height - accessorySize.height) / 2 + 1,
                                       width: accessorySize.width, height: accessorySize.height)
    }
}

// MARK: - Shimmer

final class ShimmerView: UIView {
    private let band = CAGradientLayer()

    init(cornerRadius: CGFloat = Theme.Radius.standard) {
        super.init(frame: .zero)
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true
        backgroundColor = UIColor { traits in
            let fill = UIColor.quaternaryLabel.resolvedColor(with: traits)
            return fill.withAlphaComponent(fill.cgColor.alpha * 0.5)
        }
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(band)
        updateBand()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBand()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        restart()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        band.frame = CGRect(x: 0, y: 0, width: bounds.width * 0.6, height: bounds.height)
        CATransaction.commit()
        restart()
    }

    private func updateBand() {
        let shine = UIColor.label.withAlphaComponent(0.08).resolvedColor(with: traitCollection).cgColor
        band.colors = [UIColor.clear.cgColor, shine, UIColor.clear.cgColor]
    }

    private func restart() {
        band.removeAnimation(forKey: "shimmer")
        guard window != nil, bounds.width > 0, !UIAccessibility.isReduceMotionEnabled else { return }
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = -bounds.width * 0.3
        slide.toValue = bounds.width * 1.3
        slide.duration = 1.5
        slide.repeatCount = .infinity
        band.add(slide, forKey: "shimmer")
    }
}

// MARK: - States

final class StateMessageView: UIView {
    enum Kind {
        case error(message: String, retry: () -> Void)
        case empty(symbol: String, title: String, subtitle: String?)
        case prompt(symbol: String, symbolSize: CGFloat, title: String, subtitle: String?, button: String, action: () -> Void)
        case loading
    }

    init(_ kind: Kind) {
        super.init(frame: .zero)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        func icon(_ name: String, size: CGFloat, weight: UIImage.SymbolWeight = .regular) -> UIImageView {
            let view = UIImageView(image: UIImage(systemName: name, withConfiguration:
                UIImage.SymbolConfiguration(pointSize: size, weight: weight)))
            view.tintColor = .tertiaryLabel
            return view
        }
        func label(_ text: String, style: UIFont.TextStyle, color: UIColor) -> UILabel {
            UILabel.make(text, style: style, color: color, lines: 0, alignment: .center)
        }
        func button(_ title: String, action: @escaping () -> Void) -> UIButton {
            var configuration = UIButton.Configuration.borderedProminent()
            configuration.title = title
            configuration.baseBackgroundColor = NativeTheme.accent
            configuration.cornerStyle = .medium
            return UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        }
        switch kind {
        case .loading:
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            stack.addArrangedSubview(spinner)
        case .error(let message, let retry):
            stack.addArrangedSubview(icon("wifi.exclamationmark", size: 40))
            stack.addArrangedSubview(label(String(localized: "加载失败"), style: .headline, color: .label))
            stack.addArrangedSubview(label(message, style: .subheadline, color: .secondaryLabel))
            stack.addArrangedSubview(button(String(localized: "重试"), action: retry))
        case .empty(let symbol, let title, let subtitle):
            stack.addArrangedSubview(icon(symbol, size: 40))
            stack.addArrangedSubview(label(title, style: .headline, color: .label))
            if let subtitle { stack.addArrangedSubview(label(subtitle, style: .subheadline, color: .secondaryLabel)) }
        case .prompt(let symbol, let symbolSize, let title, let subtitle, let buttonTitle, let action):
            stack.spacing = 16
            stack.addArrangedSubview(icon(symbol, size: symbolSize, weight: .light))
            stack.addArrangedSubview(label(title, style: .headline, color: .label))
            if let subtitle { stack.addArrangedSubview(label(subtitle, style: .subheadline, color: .secondaryLabel)) }
            stack.addArrangedSubview(button(buttonTitle, action: action))
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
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
}

/// A collection cell showing a `StateMessageView`.
final class StateMessageCell: UICollectionViewCell {
    static let reuseIdentifier = "StateMessageCell"
    private var state: StateMessageView?

    func show(_ kind: StateMessageView.Kind) {
        state?.removeFromSuperview()
        let view = StateMessageView(kind)
        contentView.addPinnedSubview(view)
        state = view
    }
}

// MARK: - Capsule buttons

/// The accent-gradient capsule (`Theme.accentGradient` in a Capsule) with a
/// white symbol and semibold title, with the `.pressable` feedback (0.9
/// scale, 0.7 opacity while pressed).
///
/// `GradientCapsuleButton.form(title:)` is the forms' full-width variant
/// (login, updater, 15pt, no shadow): flat `secondary 0.25` while disabled
/// instead of dimmed, and `isBusy` swaps the title for a spinner.
final class GradientCapsuleButton: UIControl {
    enum DisabledStyle {
        /// The whole button at half opacity.
        case dimmed
        /// The gradient gives way to a flat `secondary 0.25` capsule.
        case flat
        /// No change (inert while `isBusy`).
        case unchanged
    }

    private let gradient = CAGradientLayer()
    private let icon = UIImageView()
    private let label = UILabel()
    private let padding: UIEdgeInsets
    private let iconGap: CGFloat
    private lazy var spinner: UIActivityIndicatorView = {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        addSubview(spinner)
        return spinner
    }()
    var fillsWidth = false
    var pressScale: CGFloat = 0.9
    var disabledStyle = DisabledStyle.dimmed { didSet { updateEnabledLook() } }
    /// Shows a spinner in place of the title (a request in flight).
    var isBusy = false {
        didSet {
            guard isBusy != oldValue else { return }
            label.alpha = isBusy ? 0 : 1
            icon.alpha = isBusy ? 0 : 1
            if isBusy { spinner.startAnimating() } else { spinner.stopAnimating() }
            setNeedsLayout()
        }
    }

    /// The forms' primary button (登录, 自动安装): full width at 15pt semibold.
    static func form(title: String, verticalPadding: CGFloat = 13) -> GradientCapsuleButton {
        let button = GradientCapsuleButton(title: title, symbol: nil, fontSize: 15, horizontalPadding: 16,
                                           verticalPadding: verticalPadding, shadowOpacity: 0)
        button.disabledStyle = .flat
        return button
    }

    init(title: String, symbol: String?, fontSize: CGFloat = 13, horizontalPadding: CGFloat = 18,
         verticalPadding: CGFloat = 8, shadowRadius: CGFloat = 6, shadowY: CGFloat = 2, shadowOpacity: Float = 0.3) {
        padding = UIEdgeInsets(top: verticalPadding, left: horizontalPadding, bottom: verticalPadding, right: horizontalPadding)
        iconGap = symbol == nil ? 0 : 6
        super.init(frame: .zero)
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        gradient.startPoint = .zero
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(gradient)
        layer.shadowColor = NativeTheme.accent.cgColor
        layer.shadowOpacity = shadowOpacity
        layer.shadowRadius = shadowRadius
        layer.shadowOffset = CGSize(width: 0, height: shadowY)
        if let symbol {
            icon.image = UIImage(systemName: symbol, withConfiguration:
                UIImage.SymbolConfiguration(pointSize: fontSize, weight: .semibold))
            icon.tintColor = .white
            addSubview(icon)
        }
        label.text = title
        label.font = .systemFont(ofSize: fontSize, weight: .semibold)
        label.textColor = .white
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        let text = label.intrinsicContentSize
        let iconWidth = icon.image?.size.width ?? 0
        return CGSize(width: padding.left + iconWidth + iconGap + ceil(text.width) + padding.right,
                      height: padding.top + ceil(text.height) + padding.bottom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.cornerRadius = bounds.height / 2
        layer.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
        CATransaction.commit()
        let text = label.intrinsicContentSize
        let iconSize = icon.image?.size ?? .zero
        let content = iconSize.width + iconGap + ceil(text.width)
        var x = ((bounds.width - content) / 2).rounded()
        icon.frame = CGRect(x: x, y: (bounds.height - iconSize.height) / 2, width: iconSize.width, height: iconSize.height)
        x += iconSize.width + iconGap
        let labelWidth = min(ceil(text.width), bounds.width - padding.left - padding.right)
        label.frame = CGRect(x: max(x, padding.left), y: (bounds.height - text.height) / 2, width: labelWidth,
                             height: ceil(text.height))
        if isBusy { spinner.center = CGPoint(x: bounds.midX, y: bounds.midY) }
    }

    func setTitle(_ title: String) {
        label.text = title
        accessibilityLabel = title
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var isHighlighted: Bool {
        didSet { if isHighlighted != oldValue { animatePress(isHighlighted) } }
    }

    override var isEnabled: Bool {
        didSet { updateEnabledLook() }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateEnabledLook()
    }

    private var restingAlpha: CGFloat { isEnabled || disabledStyle != .dimmed ? 1 : 0.5 }

    private func updateEnabledLook() {
        let flat = !isEnabled && disabledStyle == .flat
        gradient.isHidden = flat
        backgroundColor = flat ? UIColor.secondaryLabel.withAlphaComponent(0.25) : .clear
        layer.cornerRadius = bounds.height / 2
        alpha = restingAlpha
        accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
    }

    /// `PressableButtonStyle`: 0.9 scale, 70% opacity.
    fileprivate func animatePress(_ pressed: Bool) {
        UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.transform = pressed ? CGAffineTransform(scaleX: self.pressScale, y: self.pressScale) : .identity
            self.alpha = pressed ? 0.7 : self.restingAlpha
        }
    }
}

/// A capsule (title + symbol) or circle (symbol) on `.primary.opacity(0.06)`.
final class SoftCapsuleButton: UIControl {
    private let icon = UIImageView()
    private let label = UILabel()
    private let side: CGFloat?
    private var symbolSize: CGFloat

    init(symbol: String, side: CGFloat = 38, symbolSize: CGFloat = 14, label accessibility: String? = nil) {
        self.side = side
        self.symbolSize = symbolSize
        super.init(frame: .zero)
        setup()
        set(symbol: symbol)
        accessibilityLabel = accessibility
    }

    init(title: String, symbol: String) {
        side = nil
        symbolSize = 13
        super.init(frame: .zero)
        setup()
        set(title: title, symbol: symbol)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        backgroundColor = UIColor.label.withAlphaComponent(0.06)
        icon.contentMode = .center
        icon.tintColor = .label
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .label
        addSubview(icon)
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    var tint: UIColor = .label {
        didSet {
            icon.tintColor = tint
            label.textColor = tint
        }
    }

    func set(symbol: String, size: CGFloat? = nil) {
        if let size { symbolSize = size }
        icon.image = UIImage(systemName: symbol, withConfiguration:
            UIImage.SymbolConfiguration(pointSize: symbolSize, weight: side == nil ? .medium : .semibold))
        setNeedsLayout()
    }

    func set(title: String, symbol: String) {
        label.text = title
        accessibilityLabel = title
        set(symbol: symbol)
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: CGSize {
        if let side { return CGSize(width: side, height: side) }
        let text = label.intrinsicContentSize
        return CGSize(width: 14 + (icon.image?.size.width ?? 0) + 6 + ceil(text.width) + 14, height: 8 + ceil(text.height) + 8)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        if side != nil {
            icon.frame = bounds
            label.isHidden = true
            return
        }
        let text = label.intrinsicContentSize
        let iconWidth = icon.image?.size.width ?? 0
        let content = iconWidth + 6 + ceil(text.width)
        let x = ((bounds.width - content) / 2).rounded()
        icon.frame = CGRect(x: x, y: 0, width: iconWidth, height: bounds.height)
        label.frame = CGRect(x: x + iconWidth + 6, y: (bounds.height - text.height) / 2, width: ceil(text.width),
                             height: ceil(text.height))
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
                self.alpha = self.isHighlighted ? 0.7 : 1
            }
        }
    }
}
#endif

#if os(iOS)
// MARK: - Standalone shelf

/// A header over a sideways row of cover or artist cards, as a plain view —
/// for pages whose content is not one compositional collection view (the
/// artist page's footer under its song list). Pick a card with
/// `setCovers(_:)` / `setArtists(_:metrics:)`; taps open the destination.
final class ShelfView: UIView, UICollectionViewDelegate {
    enum Item: Hashable {
        case cover(CoverCardModel)
        case artist(ArtistCardModel)
    }

    private let header = SectionHeaderView()
    private let layout = UICollectionViewFlowLayout()
    private let collectionView: UICollectionView
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private var artistMetrics = ArtistCardView.Metrics.standard

    init(title: String, itemSize: CGSize, inset: CGFloat = Theme.Layout.contentInset,
         headerSpacing: CGFloat = Theme.Layout.sectionHeaderSpacing) {
        layout.scrollDirection = .horizontal
        layout.itemSize = itemSize
        layout.minimumLineSpacing = 16
        layout.sectionInset = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)
        header.configure(title: title)
        header.horizontalInset = inset
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.delegate = self
        collectionView.register(CoverCardCell.self, forCellWithReuseIdentifier: CoverCardCell.reuseIdentifier)
        collectionView.register(ArtistCardCell.self, forCellWithReuseIdentifier: ArtistCardCell.reuseIdentifier)
        dataSource = UICollectionViewDiffableDataSource<Int, Item>(collectionView: collectionView) {
            [weak self] collectionView, indexPath, item in
            switch item {
            case .cover(let card):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CoverCardCell.reuseIdentifier,
                                                              for: indexPath) as! CoverCardCell
                cell.configure(with: card)
                return cell
            case .artist(let artist):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ArtistCardCell.reuseIdentifier,
                                                              for: indexPath) as! ArtistCardCell
                cell.configure(with: artist, metrics: self?.artistMetrics ?? .standard)
                return cell
            }
        }
        for view in [header, collectionView] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),
            header.heightAnchor.constraint(equalToConstant: ceil(SectionHeaderView.titleFont.lineHeight) + 2),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: headerSpacing),
            collectionView.heightAnchor.constraint(equalToConstant: itemSize.height),
            bottomAnchor.constraint(equalTo: collectionView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setCovers(_ models: [CoverCardModel]) {
        apply(models.map(Item.cover))
    }

    func setArtists(_ models: [ArtistCardModel], metrics: ArtistCardView.Metrics) {
        artistMetrics = metrics
        apply(models.map(Item.artist))
    }

    private func apply(_ items: [Item]) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .cover(let card): card.destination.map { AppRouter.shared.open($0) }
        case .artist(let artist): AppRouter.shared.open(artist.destination)
        case nil: break
        }
    }
}
/// The collection view for pages with orthogonal (sideways) sections. UIKit
/// gives each such section its own embedded scroll view with a horizontal
/// indicator; shelves never show one (the SwiftUI `showsIndicators: false`),
/// so every embedded scroll view — including sections added later and
/// after reloads — has its indicators turned off as it appears.
final class ShelfCollectionView: UICollectionView {
    override init(frame: CGRect, collectionViewLayout layout: UICollectionViewLayout) {
        super.init(frame: frame, collectionViewLayout: layout)
        showsHorizontalScrollIndicator = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        Self.hideIndicators(in: subview)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for subview in subviews { Self.hideIndicators(in: subview) }
    }

    private static func hideIndicators(in view: UIView) {
        guard let scroll = view as? UIScrollView, !(scroll is UICollectionView) else { return }
        if scroll.showsHorizontalScrollIndicator { scroll.showsHorizontalScrollIndicator = false }
        if scroll.showsVerticalScrollIndicator { scroll.showsVerticalScrollIndicator = false }
    }
}
#endif
