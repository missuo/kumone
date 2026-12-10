#if os(macOS)
// Round artist cards for the native macOS pages (the SwiftUI artist cards on
// Home, 我的收藏 and the artist page's 相似歌手).
//
// - `ArtistCardView`: a circular portrait and the name under it, centred in a
//   column `metrics.width` wide; a click opens the artist. Configure with an
//   `ArtistCardModel` and `ArtistCardView.Metrics` (`.standard` is 128pt with
//   a hairline and a 13pt name, `.similar` the artist page's 100pt one).
// - `ArtistCardItem`: the card as an `NSCollectionViewItem`.
import AppKit

final class ArtistCardView: PressableControl {
    struct Metrics: Hashable {
        var imageSize: CGFloat
        var width: CGFloat
        var spacing: CGFloat
        var fontSize: CGFloat
        var showsBorder: Bool

        /// Home's 推荐歌手 and 我的收藏: 128pt with a hairline, 140pt wide.
        static let standard = Metrics(imageSize: 128, width: 140, spacing: 10, fontSize: 13, showsBorder: true)
        /// Search results: the standard card without the hairline.
        static let search = Metrics(imageSize: 128, width: 140, spacing: 10, fontSize: 13, showsBorder: false)
        /// The artist page's 相似歌手.
        static let similar = Metrics(imageSize: 100, width: 100, spacing: 8, fontSize: 12, showsBorder: false)

        var height: CGFloat { imageSize + spacing + ceil(fontSize * 1.25) }
    }

    private(set) var model: ArtistCardModel?
    private var metrics = Metrics.standard
    private let artwork = ArtworkImageView(frame: .zero)
    private let nameLabel = NSTextField.label(font: .systemFont(ofSize: 13, weight: .medium))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 1
        pressedOpacity = 0.8
        artwork.isCircular = true
        nameLabel.alignment = .center
        nameLabel.translatesAutoresizingMaskIntoConstraints = true
        addSubview(artwork)
        addSubview(nameLabel)
        onPress = { [weak self] in
            guard let model = self?.model else { return }
            AppRouter.shared.open(model.destination)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with model: ArtistCardModel, metrics: Metrics = .standard) {
        self.model = model
        if metrics != self.metrics {
            self.metrics = metrics
            invalidateIntrinsicContentSize()
        }
        artwork.url = model.imageURL
        artwork.borderOpacity = metrics.showsBorder ? 0.08 : nil
        nameLabel.font = .systemFont(ofSize: metrics.fontSize, weight: .medium)
        nameLabel.stringValue = model.name
        setAccessibilityLabel(model.name)
        needsLayout = true
    }

    override var intrinsicContentSize: NSSize { NSSize(width: metrics.width, height: metrics.height) }

    override func layout() {
        super.layout()
        let side = metrics.imageSize
        artwork.frame = NSRect(x: ((bounds.width - side) / 2).rounded(), y: 0, width: side, height: side)
        let lineHeight = ceil(metrics.fontSize * 1.25)
        nameLabel.frame = NSRect(x: 0, y: side + metrics.spacing - 1, width: bounds.width, height: lineHeight + 2)
    }
}

final class ArtistCardItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("ArtistCardItem")

    let card = ArtistCardView()

    override func loadView() {
        view = card
    }

    func configure(with model: ArtistCardModel, metrics: ArtistCardView.Metrics) {
        card.configure(with: model, metrics: metrics)
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        card.setHovering(false)
        HoverSync.schedule(view.window)
    }
}
#endif
