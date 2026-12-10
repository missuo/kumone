#if os(macOS)
// `CardGridLayout` — the SwiftUI `CardGrid` / `ToplistGrid` columns for an
// `NSCollectionView`: `GridItem(.adaptive(minimum:maximum:))` columns with
// fixed spacing, as many as fit the width, each at most `maxColumnWidth`
// wide and left-aligned. Rows are `itemHeight` tall. Supports a section
// header/footer (`headerReferenceSize` / `footerReferenceSize`, the names
// the flow layout used), whose widths follow the collection view.
import AppKit

final class CardGridLayout: NSCollectionViewLayout {
    var minColumnWidth: CGFloat { didSet { invalidateLayout() } }
    var maxColumnWidth: CGFloat { didSet { invalidateLayout() } }
    var itemHeight: CGFloat { didSet { invalidateLayout() } }
    var columnSpacing: CGFloat { didSet { invalidateLayout() } }
    var horizontalInset: CGFloat { didSet { invalidateLayout() } }
    /// Space between rows.
    var minimumLineSpacing: CGFloat { didSet { invalidateLayout() } }
    /// Only `top` and `bottom` are used: the sides are `horizontalInset`.
    var sectionInset = NSEdgeInsetsZero { didSet { invalidateLayout() } }
    /// Header and footer heights (widths follow the collection view).
    var headerReferenceSize = NSSize.zero { didSet { invalidateLayout() } }
    var footerReferenceSize = NSSize.zero { didSet { invalidateLayout() } }

    // Every frame is computed here from the current width — rows are simply
    // index / columns. (A flow layout used to break the rows and a modulo
    // placed the columns; after the page width changed the two disagreed and
    // cards overlapped or landed in the wrong column.)
    private var items: [IndexPath: NSCollectionViewLayoutAttributes] = [:]
    private var headers: [IndexPath: NSCollectionViewLayoutAttributes] = [:]
    private var footers: [IndexPath: NSCollectionViewLayoutAttributes] = [:]
    private var contentSize = NSSize.zero
    private var preparedWidth: CGFloat = -1

    init(minColumnWidth: CGFloat = Theme.Layout.cardSize, maxColumnWidth: CGFloat = Theme.Layout.cardSize + 40,
         itemHeight: CGFloat, columnSpacing: CGFloat = 20, rowSpacing: CGFloat = 24,
         horizontalInset: CGFloat = Theme.Layout.contentInset) {
        self.minColumnWidth = minColumnWidth
        self.maxColumnWidth = maxColumnWidth
        self.itemHeight = itemHeight
        self.columnSpacing = columnSpacing
        self.horizontalInset = horizontalInset
        self.minimumLineSpacing = rowSpacing
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Column count and width for a content width.
    static func columns(width: CGFloat, minimum: CGFloat, maximum: CGFloat, spacing: CGFloat) -> (count: Int, width: CGFloat) {
        let count = max(1, Int((width + spacing) / (minimum + spacing)))
        let column = min(maximum, (width - CGFloat(count - 1) * spacing) / CGFloat(count))
        return (count, max(1, floor(column)))
    }

    /// The width the grid lays out for: the visible width of the scroll
    /// view, which follows a resize at once (the document view's own frame
    /// can lag a pass behind).
    private var layoutWidth: CGFloat {
        guard let collectionView else { return 0 }
        return collectionView.enclosingScrollView?.contentView.bounds.width ?? collectionView.bounds.width
    }

    override func prepare() {
        super.prepare()
        items.removeAll(keepingCapacity: true)
        headers.removeAll(keepingCapacity: true)
        footers.removeAll(keepingCapacity: true)
        guard let collectionView else { contentSize = .zero; return }
        let width = layoutWidth
        let columns = Self.columns(width: width - 2 * horizontalInset, minimum: minColumnWidth,
                                   maximum: maxColumnWidth, spacing: columnSpacing)
        var y: CGFloat = 0
        for section in 0..<collectionView.numberOfSections {
            if headerReferenceSize.height > 0 {
                let path = IndexPath(item: 0, section: section)
                let attributes = NSCollectionViewLayoutAttributes(
                    forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, with: path)
                attributes.frame = NSRect(x: 0, y: y, width: width, height: headerReferenceSize.height)
                headers[path] = attributes
                y += headerReferenceSize.height
            }
            y += sectionInset.top
            let count = collectionView.numberOfItems(inSection: section)
            for item in 0..<count {
                let path = IndexPath(item: item, section: section)
                let row = item / columns.count, column = item % columns.count
                let attributes = NSCollectionViewLayoutAttributes(forItemWith: path)
                attributes.frame = NSRect(x: horizontalInset + CGFloat(column) * (columns.width + columnSpacing),
                                          y: y + CGFloat(row) * (itemHeight + minimumLineSpacing),
                                          width: columns.width, height: itemHeight)
                items[path] = attributes
            }
            let rows = (count + columns.count - 1) / columns.count
            if rows > 0 { y += CGFloat(rows) * itemHeight + CGFloat(rows - 1) * minimumLineSpacing }
            y += sectionInset.bottom
            if footerReferenceSize.height > 0 {
                let path = IndexPath(item: 0, section: section)
                let attributes = NSCollectionViewLayoutAttributes(
                    forSupplementaryViewOfKind: NSCollectionView.elementKindSectionFooter, with: path)
                attributes.frame = NSRect(x: 0, y: y, width: width, height: footerReferenceSize.height)
                footers[path] = attributes
                y += footerReferenceSize.height
            }
        }
        contentSize = NSSize(width: width, height: y)
        preparedWidth = width
    }

    override var collectionViewContentSize: NSSize { contentSize }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        (Array(headers.values) + Array(items.values) + Array(footers.values)).filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        items[indexPath]
    }

    override func layoutAttributesForSupplementaryView(ofKind elementKind: NSCollectionView.SupplementaryElementKind,
                                                       at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        switch elementKind {
        case NSCollectionView.elementKindSectionHeader: return headers[indexPath]
        case NSCollectionView.elementKindSectionFooter: return footers[indexPath]
        default: return nil
        }
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        abs(layoutWidth - preparedWidth) > 0.5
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
