#if os(iOS)
// 排行榜 — the native iOS toplists page, and `ToplistCardView` (the SwiftUI
// `ToplistGrid` card: 110pt cover, name, update frequency and the first
// three songs on a 0.04-tinted 12pt card), also used by 精选's 排行榜.
import UIKit

@MainActor
final class ToplistsViewController: UIViewController, UICollectionViewDelegate {
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, ToplistItem>!
    private var loadTask: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "排行榜")
        view.backgroundColor = .systemBackground
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let grid = BrowseLayout.grid(environment: environment, minColumn: 300, maxColumn: 420,
                                         regularSpacing: (20, 20), forceAdaptive: true) { _, _ in ToplistCardView.height }
            grid.contentInsets.top = Theme.Layout.contentInset
            grid.contentInsets.bottom = Theme.Layout.contentInset
            return grid
        }
        collectionView = ShelfCollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.contentInset.bottom = IOSPageMetrics.playerClearance
        collectionView.register(ToplistCardCell.self, forCellWithReuseIdentifier: ToplistCardCell.reuseIdentifier)
        IOSPageMetrics.pinHorizontallyToSafeArea(collectionView, in: view)
        adoptContentScrollView(collectionView)
        dataSource = UICollectionViewDiffableDataSource<Int, ToplistItem>(collectionView: collectionView) {
            collectionView, indexPath, toplist in
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ToplistCardCell.reuseIdentifier,
                                                          for: indexPath) as! ToplistCardCell
            cell.card.configure(with: toplist)
            return cell
        }
        loadTask = Task { [weak self] in
            let lists = (try? await MusicAPI.toplists()) ?? []
            guard !Task.isCancelled, let self else { return }
            var snapshot = NSDiffableDataSourceSnapshot<Int, ToplistItem>()
            snapshot.appendSections([0])
            snapshot.appendItems(lists)
            await self.dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    deinit { loadTask?.cancel() }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if let toplist = dataSource.itemIdentifier(for: indexPath) { AppRouter.shared.open(.playlist(toplist.id)) }
    }
}

final class ToplistCardView: UIView {
    static let height: CGFloat = 110 + 2 * 10

    private let cover = ArtworkImageView()
    private let nameLabel = UILabel()
    private let frequencyLabel = UILabel()
    private let previewLabels = (0..<3).map { _ in UILabel() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.label.withAlphaComponent(0.04)
        layer.cornerRadius = Theme.Radius.large
        layer.cornerCurve = .continuous
        cover.shape = .rounded(Theme.Radius.standard)
        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        frequencyLabel.font = .systemFont(ofSize: 10.5)
        frequencyLabel.textColor = .tertiaryLabel
        for label in previewLabels {
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabel
        }
        for view in [cover, nameLabel, frequencyLabel] + previewLabels { addSubview(view) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with toplist: ToplistItem) {
        cover.setURL(toplist.coverImgUrl?.resizedImageURL(256))
        nameLabel.text = toplist.name
        frequencyLabel.text = toplist.updateFrequency ?? ""
        let previews = Array(toplist.tracks.prefix(3))
        for (index, label) in previewLabels.enumerated() {
            label.isHidden = index >= previews.count
            if index < previews.count {
                label.text = "\(index + 1). \(previews[index].first) - \(previews[index].second)"
            }
        }
        accessibilityLabel = toplist.name
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        cover.frame = CGRect(x: 10, y: 10, width: 110, height: 110)
        let x: CGFloat = 10 + 110 + 14
        let width = max(0, bounds.width - x - 10)
        let visible = previewLabels.filter { !$0.isHidden }
        let previewHeight = visible.isEmpty ? 0 : CGFloat(visible.count) * 14 + CGFloat(visible.count - 1) * 3
        let total = 18 + 5 + 13 + (visible.isEmpty ? 0 : 5 + previewHeight)
        var y = ((bounds.height - total) / 2).rounded()
        nameLabel.frame = CGRect(x: x, y: y, width: width, height: 18)
        y += 18 + 5
        frequencyLabel.frame = CGRect(x: x, y: y, width: width, height: 13)
        y += 13 + 5
        for label in visible {
            label.frame = CGRect(x: x, y: y, width: width, height: 14)
            y += 14 + 3
        }
    }
}

final class ToplistCardCell: CardCell {
    static let reuseIdentifier = "ToplistCardCell"
    let card = ToplistCardView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(card)
        card.frame = contentView.bounds
        card.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
#endif
