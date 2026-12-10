#if os(macOS)
// Horizontal shelves and section headers for the native macOS pages (the
// SwiftUI `Shelf` and `SectionHeader`).
//
// - `SectionHeaderView`: a title2-semibold title; with `action` the title
//   becomes a button with a chevron that nudges right on hover. An optional
//   trailing `accessory` button (`setAccessory(title:action:)`) sits at the
//   far end, e.g. 热门单曲's 全部歌曲.
// - `ShelfView`: a header over a horizontally scrolling row of cover or
//   artist cards whose track runs to the column edges, with the resting
//   inset inside the scroll (`contentInset`). Rows are an `NSCollectionView`
//   (cells reused, diffable). Set content with `setCovers(_:cardSize:)` (or
//   `fitsCardsToWidth` for the home page's 新碟上架) / `setArtists(_:metrics:)`.
//   Height: `ShelfView.height(rowHeight:)`.
// - `HorizontalScrollView`: an `NSScrollView` that scrolls sideways and
//   hands predominantly vertical wheel gestures to the page around it.
import AppKit

// MARK: - Section header

final class SectionHeaderView: NSView {
    static let titleFont: NSFont = {
        let base = NSFont.preferredFont(forTextStyle: .title2)
        return NSFont.systemFont(ofSize: base.pointSize, weight: .semibold)
    }()
    static var height: CGFloat { ceil(titleFont.ascender - titleFont.descender + titleFont.leading) + 2 }

    private let titleButton: HeaderTitleButton
    private var accessoryButton: HeaderAccessoryButton?

    init(title: String, action: (() -> Void)? = nil) {
        titleButton = HeaderTitleButton(title: title, showsChevron: action != nil)
        super.init(frame: .zero)
        titleButton.onPress = action
        titleButton.isEnabled = true
        titleButton.isInteractive = action != nil
        titleButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleButton)
        NSLayoutConstraint.activate([
            titleButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleButton.topAnchor.constraint(equalTo: topAnchor),
            titleButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            titleButton.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),
        ])
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var title: String {
        get { titleButton.title }
        set { titleButton.title = newValue }
    }

    /// A secondary link at the trailing end ("全部歌曲 ›").
    func setAccessory(title: String, identifier: String? = nil, action: @escaping () -> Void) {
        accessoryButton?.removeFromSuperview()
        let button = HeaderAccessoryButton(title: title)
        button.onPress = action
        if let identifier { button.setAccessibilityIdentifier(identifier) }
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.centerYAnchor.constraint(equalTo: titleButton.centerYAnchor, constant: 1),
            button.leadingAnchor.constraint(greaterThanOrEqualTo: titleButton.trailingAnchor, constant: 12),
        ])
        accessoryButton = button
    }
}

private final class HeaderTitleButton: PressableControl {
    private let label = NSTextField.label(font: SectionHeaderView.titleFont)
    private let chevron = NSImageView()
    private var chevronLeading: NSLayoutConstraint!
    var isInteractive = false

    init(title: String, showsChevron: Bool) {
        super.init(frame: .zero)
        pressScale = 1
        pressedOpacity = 0.75
        label.stringValue = title
        chevron.image = NSImage.symbol("chevron.right", pointSize: 13, weight: .semibold)
        chevron.contentTintColor = .tertiaryLabelColor
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.isHidden = !showsChevron
        addSubview(label)
        addSubview(chevron)
        chevronLeading = chevron.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4)
        var constraints = [
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronLeading!,
            chevron.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
        ]
        constraints.append(showsChevron
            ? trailingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 2)
            : trailingAnchor.constraint(equalTo: label.trailingAnchor))
        NSLayoutConstraint.activate(constraints)
        setAccessibilityLabel(title)
        setAccessibilityRole(showsChevron ? .button : .staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var title: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            setAccessibilityLabel(newValue)
        }
    }

    override func accessibilityRole() -> NSAccessibility.Role? { isInteractive ? .button : .staticText }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isInteractive ? super.hitTest(point) : nil
    }

    override func hoverDidChange() {
        guard isInteractive else { return }
        // `AppAnimation.quick`
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MacMotion.reduceMotion ? 0 : MacMotion.quick.duration
            context.timingFunction = MacMotion.quick.timing
            chevronLeading.animator().constant = isHovering ? 6 : 4
        }
    }
}

/// 全部歌曲 › — secondary text with a chevron; brightens on hover.
private final class HeaderAccessoryButton: PressableControl {
    private let label = NSTextField.label(font: .systemFont(ofSize: 13, weight: .medium), color: .secondaryLabelColor)
    private let chevron = NSImageView()

    init(title: String) {
        super.init(frame: .zero)
        pressScale = 1
        pressedOpacity = 0.7
        label.stringValue = title
        chevron.image = NSImage.symbol("chevron.right", pointSize: 11, weight: .semibold)
        chevron.contentTintColor = .tertiaryLabelColor
        chevron.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        addSubview(chevron)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
            chevron.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 3),
            chevron.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            trailingAnchor.constraint(equalTo: chevron.trailingAnchor),
        ])
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hoverDidChange() {
        label.textColor = isHovering ? .labelColor : .secondaryLabelColor
        chevron.contentTintColor = isHovering ? .secondaryLabelColor : .tertiaryLabelColor
    }
}

// MARK: - Horizontal scroll view

/// Scrolls sideways; vertical wheel gestures go to the enclosing page. Never
/// shows a scroller (the SwiftUI `showsIndicators: false`): an
/// `NSCollectionView` with a horizontal flow layout turns its enclosing
/// scroll view's horizontal scroller back on when it tiles, so the scroller
/// properties are pinned off here rather than set once.
final class HorizontalScrollView: NSScrollView {
    private var forwardsGesture = false

    override var hasHorizontalScroller: Bool {
        get { false }
        set { super.hasHorizontalScroller = false }
    }

    override var hasVerticalScroller: Bool {
        get { false }
        set { super.hasVerticalScroller = false }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        super.hasHorizontalScroller = false
        super.hasVerticalScroller = false
        drawsBackground = false
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .allowed
        automaticallyAdjustsContentInsets = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            // Decide once per gesture (and per plain wheel click).
            forwardsGesture = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
        }
        if forwardsGesture {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

// MARK: - Shelf

final class ShelfView: NSView, NSCollectionViewDelegate, NSCollectionViewDelegateFlowLayout {
    enum Item: Hashable {
        case cover(CoverCardModel)
        case artist(ArtistCardModel)
    }

    /// Vertical breathing room inside the scroll (the SwiftUI `.padding(.vertical, 6)`).
    static let verticalPadding: CGFloat = 6
    /// The blank space under the last line of card text (its line box's
    /// descent) plus the next header's space above its glyphs. The shelf's
    /// frame ends this far (and the bottom padding) above its cards' row, so
    /// the visible gap from the last text line to the next section's title
    /// is the page's section spacing, as in the SwiftUI layout. The scroll
    /// view still extends to the full row (nothing is clipped).
    static let opticalBottomTrim: CGFloat = 8


    let header: SectionHeaderView
    private let scrollView = HorizontalScrollView()
    private let collectionView = NSCollectionView()
    private let flowLayout = NSCollectionViewFlowLayout()
    private var dataSource: NSCollectionViewDiffableDataSource<Int, Item>!
    /// The cards' row: the placeholder given at init until cards arrive,
    /// then what they need (`CoverCardView.rowHeight(for:)`, the artist
    /// metrics), so the next section follows the last line of text.
    private var rowHeight: CGFloat
    private var rowHeightConstraint: NSLayoutConstraint!
    private let verticalPadding: CGFloat
    private let headerSpacing: CGFloat
    private var covers: [CoverCardModel] = []
    private let contentInset: CGFloat
    private var cardSize = Theme.Layout.cardSize
    private var artistMetrics = ArtistCardView.Metrics.standard
    /// Size cards so a whole number fit the visible width (新碟上架).
    var fitsCardsToWidth = false
    private var lastWidth: CGFloat = 0

    /// `headerSpacing` separates the header from the cards; `verticalPadding`
    /// is the room above and below the cards inside the scroll.
    init(title: String, seeAll: (() -> Void)? = nil, rowHeight: CGFloat,
         spacing: CGFloat = 16, contentInset: CGFloat = Theme.Layout.contentInset,
         headerSpacing: CGFloat = Theme.Layout.sectionHeaderSpacing,
         verticalPadding: CGFloat = ShelfView.verticalPadding) {
        header = SectionHeaderView(title: title, action: seeAll)
        self.rowHeight = rowHeight
        self.contentInset = contentInset
        self.verticalPadding = verticalPadding
        self.headerSpacing = headerSpacing
        super.init(frame: .zero)

        flowLayout.scrollDirection = .horizontal
        flowLayout.minimumLineSpacing = spacing
        flowLayout.minimumInteritemSpacing = 0
        flowLayout.sectionInset = NSEdgeInsets(top: verticalPadding, left: contentInset,
                                           bottom: verticalPadding, right: contentInset)
        flowLayout.itemSize = NSSize(width: cardSize, height: rowHeight)
        collectionView.collectionViewLayout = flowLayout
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = false
        collectionView.delegate = self
        collectionView.register(CoverCardItem.self, forItemWithIdentifier: CoverCardItem.identifier)
        collectionView.register(ArtistCardItem.self, forItemWithIdentifier: ArtistCardItem.identifier)
        scrollView.documentView = collectionView

        dataSource = NSCollectionViewDiffableDataSource<Int, Item>(collectionView: collectionView) {
            [weak self] collectionView, indexPath, item in
            guard let self else { return nil }
            switch item {
            case .cover(let model):
                let cell = collectionView.makeItem(withIdentifier: CoverCardItem.identifier, for: indexPath)
                (cell as? CoverCardItem)?.configure(with: model, size: self.cardSize)
                return cell
            case .artist(let model):
                let cell = collectionView.makeItem(withIdentifier: ArtistCardItem.identifier, for: indexPath)
                (cell as? ArtistCardItem)?.configure(with: model, metrics: self.artistMetrics)
                return cell
            }
        }

        header.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: contentInset),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -contentInset),
            header.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: headerSpacing),
            bottomAnchor.constraint(equalTo: scrollView.bottomAnchor,
                                    constant: -(verticalPadding + Self.opticalBottomTrim)),
        ])
        rowHeightConstraint = scrollView.heightAnchor.constraint(equalToConstant: rowHeight + 2 * verticalPadding)
        rowHeightConstraint.isActive = true
    }

    /// The whole shelf's height: header, spacing, the cards' row and padding.
    var preferredHeight: CGFloat {
        SectionHeaderView.height + headerSpacing + rowHeight + verticalPadding - Self.opticalBottomTrim
    }

    private func setRowHeight(_ height: CGFloat) {
        guard abs(height - rowHeight) > 0.5 else { return }
        rowHeight = height
        flowLayout.itemSize = NSSize(width: flowLayout.itemSize.width, height: height)
        rowHeightConstraint.constant = height + 2 * verticalPadding
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isEmpty: Bool { dataSource.snapshot().numberOfItems == 0 }

    func setCovers(_ models: [CoverCardModel], cardSize: CGFloat = Theme.Layout.cardSize) {
        covers = models
        if !fitsCardsToWidth { setCardSize(cardSize) }
        if let height = CoverCardView.rowHeight(for: models, size: self.cardSize) { setRowHeight(height) }
        apply(models.map(Item.cover))
    }

    func setArtists(_ models: [ArtistCardModel], metrics: ArtistCardView.Metrics = .standard) {
        artistMetrics = metrics
        covers = []
        if !models.isEmpty { setRowHeight(metrics.height) }
        flowLayout.itemSize = NSSize(width: metrics.width, height: rowHeight)
        apply(models.map(Item.artist))
    }

    private func apply(_ items: [Item]) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func setCardSize(_ size: CGFloat) {
        guard abs(size - cardSize) > 0.25 || flowLayout.itemSize.width != size else { return }
        cardSize = size
        if let height = CoverCardView.rowHeight(for: covers, size: size) { setRowHeight(height) }
        flowLayout.itemSize = NSSize(width: size, height: rowHeight)
        // Reconfigure visible cards at the new size.
        for case let item as CoverCardItem in collectionView.visibleItems() {
            if let model = item.card.model { item.configure(with: model, size: size) }
        }
    }

    override func layout() {
        super.layout()
        guard fitsCardsToWidth, abs(bounds.width - lastWidth) > 0.5 else { return }
        lastWidth = bounds.width
        setCardSize(Theme.Layout.fittedShelfCardSize(availableWidth: bounds.width, leadingInset: contentInset))
    }
}
/// An `NSCollectionView` with orthogonal (sideways) sections: AppKit nests
/// a scroll view per such section, with a scroller; shelves never show one,
/// so each nested scroll view loses its scrollers as it appears (sections
/// added later and after reloads included).
final class ShelfCollectionView: NSCollectionView {
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        Self.hideScrollers(in: subview)
    }

    override func layout() {
        super.layout()
        for subview in subviews { Self.hideScrollers(in: subview) }
    }

    /// The nested scroll views may sit in AppKit's own containers.
    private static func hideScrollers(in view: NSView, depth: Int = 0) {
        if let scroll = view as? NSScrollView {
            if scroll.hasHorizontalScroller { scroll.hasHorizontalScroller = false }
            if scroll.hasVerticalScroller { scroll.hasVerticalScroller = false }
            scroll.horizontalScroller?.isHidden = true
            return
        }
        guard depth < 3, !(view is NSCollectionViewElement) else { return }
        for subview in view.subviews { hideScrollers(in: subview, depth: depth + 1) }
    }
}
#endif
