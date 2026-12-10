#if os(macOS)
// `CardGridLayout` — the SwiftUI `CardGrid` / `ToplistGrid` columns for an
// `NSCollectionView`: `GridItem(.adaptive(minimum:maximum:))` columns with
// fixed spacing, as many as fit the width, each at most `maxColumnWidth`
// wide and left-aligned. Rows are `itemHeight` tall. Supports the flow
// layout's header/footer (`headerReferenceSize` / `footerReferenceSize`),
// whose widths follow the collection view.
import AppKit

final class CardGridLayout: NSCollectionViewFlowLayout {
    var minColumnWidth: CGFloat { didSet { invalidateLayout() } }
    var maxColumnWidth: CGFloat { didSet { invalidateLayout() } }
    var itemHeight: CGFloat { didSet { invalidateLayout() } }
    var columnSpacing: CGFloat { didSet { invalidateLayout() } }
    var horizontalInset: CGFloat { didSet { invalidateLayout() } }
    private var preparedWidth: CGFloat = -1
    private var columnCount = 1

    init(minColumnWidth: CGFloat = Theme.Layout.cardSize, maxColumnWidth: CGFloat = Theme.Layout.cardSize + 40,
         itemHeight: CGFloat, columnSpacing: CGFloat = 20, rowSpacing: CGFloat = 24,
         horizontalInset: CGFloat = Theme.Layout.contentInset) {
        self.minColumnWidth = minColumnWidth
        self.maxColumnWidth = maxColumnWidth
        self.itemHeight = itemHeight
        self.columnSpacing = columnSpacing
        self.horizontalInset = horizontalInset
        super.init()
        scrollDirection = .vertical
        minimumInteritemSpacing = columnSpacing
        minimumLineSpacing = rowSpacing
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Column count and width for a content width.
    static func columns(width: CGFloat, minimum: CGFloat, maximum: CGFloat, spacing: CGFloat) -> (count: Int, width: CGFloat) {
        let count = max(1, Int((width + spacing) / (minimum + spacing)))
        let column = min(maximum, (width - CGFloat(count - 1) * spacing) / CGFloat(count))
        return (count, max(1, floor(column)))
    }

    override func prepare() {
        if let collectionView {
            let width = collectionView.bounds.width - 2 * horizontalInset
            let columns = Self.columns(width: width, minimum: minColumnWidth, maximum: maxColumnWidth,
                                       spacing: columnSpacing)
            minimumInteritemSpacing = columnSpacing
            columnCount = columns.count
            itemSize = NSSize(width: columns.width, height: itemHeight)
            // Left-aligned like the SwiftUI grid: what the columns leave over
            // goes to the trailing inset, so the flow layout cannot spread it.
            let used = CGFloat(columns.count) * columns.width + CGFloat(columns.count - 1) * columnSpacing
            let spare = max(0, width - used)
            sectionInset = NSEdgeInsets(top: sectionInset.top, left: horizontalInset,
                                        bottom: sectionInset.bottom, right: horizontalInset + spare)
            preparedWidth = collectionView.bounds.width
            if headerReferenceSize.height > 0 {
                headerReferenceSize = NSSize(width: collectionView.bounds.width, height: headerReferenceSize.height)
            }
            if footerReferenceSize.height > 0 {
                footerReferenceSize = NSSize(width: collectionView.bounds.width, height: footerReferenceSize.height)
            }
        }
        super.prepare()
    }

    // A short last row stays left-aligned (the flow layout would spread it).
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        let attributes = super.layoutAttributesForElements(in: rect)
        for item in attributes where item.representedElementCategory == .item {
            if let indexPath = item.indexPath { item.frame.origin.x = columnX(for: indexPath.item) }
        }
        return attributes
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        let attributes = super.layoutAttributesForItem(at: indexPath)
        attributes?.frame.origin.x = columnX(for: indexPath.item)
        return attributes
    }

    private func columnX(for index: Int) -> CGFloat {
        horizontalInset + CGFloat(index % max(1, columnCount)) * (itemSize.width + columnSpacing)
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        abs(newBounds.width - preparedWidth) > 0.5 || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }
}

/// A grid page's collection view: no selection, clear background, and a
/// scroll view that fills the page.
enum CardGridPage {
    static func makeCollectionView(layout: NSCollectionViewLayout) -> (NSScrollView, NSCollectionView) {
        let collectionView = NSCollectionView()
        collectionView.collectionViewLayout = layout
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = false
        let scrollView = NSScrollView()
        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.horizontalScrollElasticity = .none
        return (scrollView, collectionView)
    }
}

/// A collection-view supplementary view hosting one arbitrary view.
final class ContainerSupplementaryView: NSView, NSCollectionViewElement {
    static let headerIdentifier = NSUserInterfaceItemIdentifier("ContainerHeader")
    static let footerIdentifier = NSUserInterfaceItemIdentifier("ContainerFooter")

    private(set) var hosted: NSView?

    func host(_ view: NSView) {
        guard view !== hosted else { return }
        hosted?.removeFromSuperview()
        hosted = view
        view.removeFromSuperview()
        addPinned(view)
    }

    override var isFlipped: Bool { true }
}
#endif
