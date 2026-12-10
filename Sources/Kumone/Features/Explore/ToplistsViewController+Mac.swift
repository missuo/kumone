#if os(macOS)
// 排行榜 — the native macOS toplists page, and `ToplistCardView` (the
// SwiftUI `ToplistGrid` card: a 110pt cover, the name, the update frequency
// and the first three songs on a 0.04-tinted 12pt card), also used by 精选's
// 排行榜 category.
import AppKit

@MainActor
final class ToplistsViewController: NSViewController {
    private var scrollView: NSScrollView!
    private var collectionView: NSCollectionView!
    private var dataSource: NSCollectionViewDiffableDataSource<Int, ToplistItem>!
    private let layout = CardGridLayout(minColumnWidth: 300, maxColumnWidth: 420, itemHeight: ToplistCardView.height,
                                        columnSpacing: 20, rowSpacing: 20)
    private var loadTask: Task<Void, Never>?

    override func loadView() {
        view = FlippedView()
        title = String(localized: "排行榜")
        (scrollView, collectionView) = CardGridPage.makeCollectionView(layout: layout)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addPinned(scrollView)
        layout.sectionInset = NSEdgeInsets(top: Theme.Layout.contentInset, left: 0,
                                           bottom: Theme.Layout.contentInset + PageMetrics.playerClearance, right: 0)
        collectionView.register(ToplistCardItem.self, forItemWithIdentifier: ToplistCardItem.identifier)
        dataSource = NSCollectionViewDiffableDataSource<Int, ToplistItem>(collectionView: collectionView) {
            collectionView, indexPath, toplist in
            let cell = collectionView.makeItem(withIdentifier: ToplistCardItem.identifier, for: indexPath)
            (cell as? ToplistCardItem)?.card.configure(with: toplist)
            return cell
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        loadTask = Task { [weak self] in
            let lists = (try? await MusicAPI.toplists()) ?? []
            guard !Task.isCancelled else { return }
            self?.apply(lists)
        }
    }

    deinit { loadTask?.cancel() }

    private func apply(_ lists: [ToplistItem]) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, ToplistItem>()
        snapshot.appendSections([0])
        snapshot.appendItems(lists)
        dataSource.apply(snapshot, animatingDifferences: false)
    }
}

final class ToplistCardView: PressableControl {
    static let height: CGFloat = 110 + 2 * 10

    private let fill = CALayer()
    private let cover = ArtworkImageView(cornerRadius: Theme.Radius.standard)
    private let nameLabel = NSTextField.label(font: .systemFont(ofSize: 14, weight: .semibold))
    private let frequencyLabel = NSTextField.label(font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor)
    private let previewLabels = (0..<3).map { _ in
        NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    }
    private var toplistID: Int?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 1
        pressedOpacity = 0.8
        fill.cornerRadius = Theme.Radius.large
        fill.cornerCurve = .continuous
        layer?.addSublayer(fill)
        for view in [cover, nameLabel, frequencyLabel] + previewLabels as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        updateFill()
        onPress = { [weak self] in
            guard let id = self?.toplistID else { return }
            AppRouter.shared.open(.playlist(id))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with toplist: ToplistItem) {
        toplistID = toplist.id
        cover.url = toplist.coverImgUrl?.resizedImageURL(256)
        nameLabel.stringValue = toplist.name
        frequencyLabel.stringValue = toplist.updateFrequency ?? ""
        let previews = Array(toplist.tracks.prefix(3))
        for (index, label) in previewLabels.enumerated() {
            if index < previews.count {
                label.stringValue = "\(index + 1). \(previews[index].first) - \(previews[index].second)"
                label.isHidden = false
            } else {
                label.isHidden = true
            }
        }
        setAccessibilityLabel(toplist.name)
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() {
        fill.backgroundColor = resolvedCGColor(.primary(0.04))
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        CATransaction.commit()
        cover.frame = NSRect(x: 10, y: 10, width: 110, height: 110)
        let x: CGFloat = 10 + 110 + 14
        let width = max(0, bounds.width - x - 10)
        // The text column is centred beside the cover, like the HStack.
        let visiblePreviews = previewLabels.filter { !$0.isHidden }.count
        let previewHeight = visiblePreviews == 0 ? 0 : CGFloat(visiblePreviews) * 14 + CGFloat(visiblePreviews - 1) * 3
        let total = 18 + 5 + 13 + (visiblePreviews == 0 ? 0 : 5 + previewHeight)
        var y = ((bounds.height - total) / 2).rounded()
        nameLabel.frame = NSRect(x: x - 2, y: y, width: width + 4, height: 18)
        y += 18 + 5
        frequencyLabel.frame = NSRect(x: x - 2, y: y, width: width + 4, height: 13)
        y += 13 + 5
        for label in previewLabels where !label.isHidden {
            label.frame = NSRect(x: x - 2, y: y, width: width + 4, height: 14)
            y += 14 + 3
        }
    }
}

final class ToplistCardItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("ToplistCardItem")
    let card = ToplistCardView()

    override func loadView() {
        view = card
    }
}
#endif
