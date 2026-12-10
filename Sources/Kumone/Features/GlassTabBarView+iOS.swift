#if os(iOS)
import UIKit

/// Floating tab bar for iOS 16–25 (no system Liquid Glass), modelled on
/// Telegram's `TabBarComponent`:
///   • a full-height material capsule (56pt content + 4pt inset = 64pt),
///     12pt from the screen edges;
///   • a sliding selection capsule that fills the bar height, tinted black @
///     7.5% in light / white @ 10% in dark;
///   • items whose 23pt filled icon and 10pt semibold label share one colour:
///     the label colour @ 80% unselected, accent when selected;
///   • the pill can be dragged across the tabs — it tracks the finger and
///     switches tabs live, then settles with a spring; a tap slides it there.
final class GlassTabBarView: UIView {
    struct Item {
        let tab: IOSTab
        let title: String
        let icon: String
    }

    static let contentHeight: CGFloat = 56
    static let innerInset: CGFloat = 4
    static let horizontalMargin: CGFloat = 12

    var onSelect: ((IOSTab) -> Void)?
    var onReselect: ((IOSTab) -> Void)?

    private(set) var selection: IOSTab
    private let items: [Item]
    private let surface = GlassSurfaceView(shape: .capsule, material: .blur(.systemMaterial))
    private let pill = UIView()
    private var itemViews: [ItemView] = []

    /// Finger x (in surface content space) while the pill is being dragged.
    private var dragX: CGFloat?
    private var touchStartX: CGFloat?

    init(items: [Item], selection: IOSTab) {
        self.items = items
        self.selection = selection
        super.init(frame: .zero)

        surface.strokeColor = .dynamic(light: UIColor.white.withAlphaComponent(0.22),
                                       dark: UIColor.white.withAlphaComponent(0.08))
        surface.shadow = .init(color: .dynamic(light: UIColor.black.withAlphaComponent(0.10),
                                               dark: UIColor.black.withAlphaComponent(0.28)),
                               radius: 12, offset: CGSize(width: 0, height: 4))
        addPinnedSubview(surface, insets: UIEdgeInsets(top: 0, left: Self.horizontalMargin,
                                                       bottom: 0, right: Self.horizontalMargin))

        pill.backgroundColor = .dynamic(light: UIColor.black.withAlphaComponent(0.075),
                                        dark: UIColor.white.withAlphaComponent(0.10))
        pill.layer.cornerCurve = .continuous
        pill.isUserInteractionEnabled = false
        surface.contentView.addSubview(pill)

        for item in items {
            let view = ItemView(item: item)
            view.owner = self
            itemViews.append(view)
            surface.contentView.addSubview(view)
        }
        updateItemStates()

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.contentHeight + Self.innerInset * 2),
        ])
        isAccessibilityElement = false
        accessibilityContainerType = .semanticGroup
        accessibilityTraits = .tabBar
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setSelection(_ tab: IOSTab, animated: Bool) {
        guard tab != selection else { return }
        selection = tab
        updateItemStates()
        if animated { settle() } else { setNeedsLayout() }
    }

    // MARK: Layout

    private var contentBounds: CGRect { surface.contentView.bounds.insetBy(dx: Self.innerInset, dy: Self.innerInset) }

    private var cellWidth: CGFloat { contentBounds.width / CGFloat(max(items.count, 1)) }

    private var selectedIndex: Int { items.firstIndex { $0.tab == selection } ?? 0 }

    private func pillCenterX() -> CGFloat {
        let cell = cellWidth
        let rest = contentBounds.minX + cell * (CGFloat(selectedIndex) + 0.5)
        guard let dragX else { return rest }
        return min(max(dragX, contentBounds.minX + cell / 2), contentBounds.maxX - cell / 2)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        surface.layoutIfNeeded()
        let content = contentBounds
        let cell = cellWidth
        for (index, view) in itemViews.enumerated() {
            view.frame = CGRect(x: content.minX + cell * CGFloat(index), y: content.minY,
                                width: cell, height: content.height)
        }
        layoutPill()
    }

    private func layoutPill() {
        let content = contentBounds
        let size = CGSize(width: max(0, cellWidth - 8), height: Self.contentHeight)
        pill.bounds = CGRect(origin: .zero, size: size)
        pill.center = CGPoint(x: pillCenterX(), y: content.midY)
        pill.layer.cornerRadius = size.height / 2
    }

    private func settle() {
        let animator = UIViewPropertyAnimator(duration: 0, timingParameters: SpringTiming.parameters(response: 0.35, damping: 0.82))
        animator.addAnimations { self.layoutPill() }
        animator.startAnimation()
    }

    private func updateItemStates() {
        for view in itemViews { view.isSelected = view.item.tab == selection }
    }

    // MARK: Touches

    private func index(for x: CGFloat) -> Int {
        min(max(Int((x - contentBounds.minX) / cellWidth), 0), items.count - 1)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        touchStartX = touch.location(in: surface.contentView).x
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let start = touchStartX else { return }
        let x = touch.location(in: surface.contentView).x
        // Wait for a clear horizontal intent before lifting the pill, so a
        // plain tap slides rather than teleporting to the finger.
        if dragX == nil, abs(x - start) < 8 { return }
        dragX = x
        let tab = items[index(for: x)].tab
        if tab != selection {
            selection = tab
            updateItemStates()
            Haptics.selection()
            onSelect?(tab)
        }
        layoutPill()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { touchStartX = nil }
        guard let touch = touches.first, touchStartX != nil else { return }
        let x = touch.location(in: surface.contentView).x
        let tab = items[index(for: x)].tab
        if dragX != nil {
            dragX = nil
            if tab != selection {
                selection = tab
                updateItemStates()
                onSelect?(tab)
            }
            settle()
        } else if tab == selection {
            onReselect?(tab)
        } else {
            selection = tab
            updateItemStates()
            onSelect?(tab)
            settle()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchStartX = nil
        if dragX != nil {
            dragX = nil
            settle()
        }
    }

    // MARK: Accessibility

    override var accessibilityElements: [Any]? {
        get { itemViews }
        set {}
    }

    fileprivate func activate(_ tab: IOSTab) {
        if tab == selection {
            onReselect?(tab)
        } else {
            setSelection(tab, animated: true)
            onSelect?(tab)
        }
    }

    private final class ItemView: UIView {
        let item: Item
        weak var owner: GlassTabBarView?
        private let iconView = UIImageView()
        private let label = UILabel()

        var isSelected = false {
            didSet {
                let color = isSelected ? NativeTheme.accent : UIColor.label.withAlphaComponent(0.8)
                iconView.tintColor = color
                label.textColor = color
                accessibilityTraits = isSelected ? [.button, .selected] : .button
            }
        }

        init(item: Item) {
            self.item = item
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            let configuration = UIImage.SymbolConfiguration(pointSize: 23, weight: .semibold)
            iconView.image = UIImage(systemName: "\(item.icon).fill", withConfiguration: configuration)
                ?? UIImage(systemName: item.icon, withConfiguration: configuration)
            iconView.contentMode = .center
            label.text = item.title
            label.font = .systemFont(ofSize: 10, weight: .semibold)
            label.textAlignment = .center
            let stack = UIStackView(arrangedSubviews: [iconView, label])
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 3
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            ])
            isAccessibilityElement = true
            accessibilityLabel = item.title
            accessibilityIdentifier = "tab-\(item.tab)"
            isSelected = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func accessibilityActivate() -> Bool {
            owner?.activate(item.tab)
            return true
        }
    }
}

/// SwiftUI spring tokens as UIKit timing parameters.
enum SpringTiming {
    /// `Animation.spring(response:dampingFraction:)` → mass 1 spring.
    static func parameters(response: CGFloat, damping: CGFloat,
                           initialVelocity: CGVector = .zero) -> UISpringTimingParameters {
        let stiffness = pow(2 * .pi / response, 2)
        let dampingCoefficient = 4 * .pi * damping / response
        return UISpringTimingParameters(mass: 1, stiffness: stiffness, damping: dampingCoefficient,
                                        initialVelocity: initialVelocity)
    }
}
#endif
