#if os(iOS)
// Cover and artist cards for the native iOS pages (the SwiftUI
// `CoverCardBody` and the round artist cards).
//
// - `CoverCardView`: a square cover as wide as the view (8pt continuous
//   radius, 0.08 hairline), the title (13pt medium, `titleLines`) and an
//   optional subtitle (11pt secondary) under it, a ▶︎ play-count badge, and an
//   optional caption over a darkened bottom edge (toplists).
//   `CoverCardView.height(width:titleLines:hasSubtitle:)` sizes layouts.
// - `ArtistCardView`: a circular portrait and the name, centred.
// - `CoverCardCell` / `ArtistCardCell`: the cards as collection view cells
//   (dim while highlighted, like `.buttonStyle(.plain)`); selecting one is the
//   page's job — `cell.model.destination` / `ArtistCardModel.destination`.
//   A fixed `cardWidth` centres a 160pt card in a wider grid column.
import UIKit

final class CoverCardView: UIView {
    static let titleFont = UIFont.systemFont(ofSize: 13, weight: .medium)
    static let subtitleFont = UIFont.systemFont(ofSize: 11)
    static let titleLineHeight: CGFloat = ceil(titleFont.lineHeight)
    static let subtitleLineHeight: CGFloat = ceil(subtitleFont.lineHeight)
    static let spacing: CGFloat = 8

    static func height(width: CGFloat = Theme.Layout.cardSize, titleLines: Int, hasSubtitle: Bool) -> CGFloat {
        width + spacing + titleLineHeight * CGFloat(titleLines)
            + (hasSubtitle ? spacing + subtitleLineHeight : 0)
    }

    /// The height a shelf row of these cards needs: the tallest title as it
    /// actually wraps (up to its `titleLines`), plus the subtitle line only
    /// if some card has one — no blank lines under the cards.
    static func rowHeight(for models: [CoverCardModel], width: CGFloat = Theme.Layout.cardSize) -> CGFloat? {
        guard !models.isEmpty else { return nil }
        let hasSubtitle = models.contains { !($0.subtitle ?? "").isEmpty }
        let title = models.map { model -> CGFloat in
            let fitted = (model.title as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: titleFont], context: nil).height
            return max(titleLineHeight, min(ceil(fitted), titleLineHeight * CGFloat(model.titleLines)))
        }.max() ?? titleLineHeight
        return width + spacing + title + (hasSubtitle ? spacing + subtitleLineHeight : 0)
    }

    private(set) var model: CoverCardModel?
    private let artwork = ArtworkImageView()
    private let border = CAShapeLayer()
    private let captionShade = CAGradientLayer()
    private let captionLabel = UILabel()
    private let badge = PlayCountBadgeView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        artwork.shape = .rounded(Theme.Radius.standard)
        addSubview(artwork)
        captionShade.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.55).cgColor]
        captionShade.startPoint = CGPoint(x: 0.5, y: 0.5)
        captionShade.endPoint = CGPoint(x: 0.5, y: 1)
        artwork.layer.addSublayer(captionShade)
        border.fillColor = nil
        border.lineWidth = 0.5
        layer.addSublayer(border)
        captionLabel.font = .systemFont(ofSize: 10, weight: .medium)
        captionLabel.textColor = UIColor.white.withAlphaComponent(0.9)
        titleLabel.font = Self.titleFont
        titleLabel.textColor = .label
        subtitleLabel.font = Self.subtitleFont
        subtitleLabel.textColor = .secondaryLabel
        for view in [captionLabel, badge, titleLabel, subtitleLabel] { addSubview(view) }
        isAccessibilityElement = true
        accessibilityTraits = .button
        updateBorder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with model: CoverCardModel) {
        self.model = model
        artwork.setURL(model.coverURL)
        titleLabel.text = model.title
        titleLabel.numberOfLines = model.titleLines
        subtitleLabel.text = model.subtitle
        subtitleLabel.isHidden = (model.subtitle ?? "").isEmpty
        badge.count = model.playCount
        badge.isHidden = model.playCount <= 0
        captionShade.isHidden = model.caption == nil
        captionLabel.isHidden = model.caption == nil
        captionLabel.text = model.caption
        accessibilityLabel = [model.title, model.subtitle].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: ", ")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = bounds.width
        artwork.frame = CGRect(x: 0, y: 0, width: side, height: side)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        captionShade.frame = artwork.bounds
        border.frame = artwork.frame
        border.path = UIBezierPath(roundedRect: artwork.bounds.insetBy(dx: 0.25, dy: 0.25),
                                   cornerRadius: Theme.Radius.standard).cgPath
        CATransaction.commit()
        captionLabel.frame = CGRect(x: 8, y: side - 8 - 13, width: side - 16, height: 13)
        let badgeSize = badge.intrinsicContentSize
        badge.frame = CGRect(x: side - 6 - badgeSize.width, y: 6, width: badgeSize.width, height: badgeSize.height)

        var y = side + Self.spacing
        let lines = model?.titleLines ?? 2
        let fitted = titleLabel.sizeThatFits(CGSize(width: side, height: .greatestFiniteMagnitude)).height
        let titleHeight = min(ceil(fitted), Self.titleLineHeight * CGFloat(lines))
        titleLabel.frame = CGRect(x: 0, y: y, width: side, height: max(Self.titleLineHeight, titleHeight))
        y += titleLabel.frame.height + Self.spacing
        subtitleLabel.frame = CGRect(x: 0, y: y, width: side, height: Self.subtitleLineHeight)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBorder()
    }

    private func updateBorder() {
        border.strokeColor = UIColor.label.withAlphaComponent(0.08).resolvedColor(with: traitCollection).cgColor
    }
}

/// ▶︎ 1.2万 on a dark translucent capsule.
final class PlayCountBadgeView: UIView {
    var count = 0 {
        didSet {
            guard count != oldValue else { return }
            label.text = Formatters.playCount(count)
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let shade = UIView()
    private let icon = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        blur.alpha = 0.6
        shade.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        icon.image = UIImage(systemName: "play.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .bold))
        icon.tintColor = .white
        icon.contentMode = .center
        label.font = .systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .white
        for view in [blur, shade, icon, label] { addSubview(view) }
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        let text = label.intrinsicContentSize
        return CGSize(width: 7 + 8 + 3 + ceil(text.width) + 7, height: ceil(text.height) + 7)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        blur.frame = bounds
        shade.frame = bounds
        icon.frame = CGRect(x: 7, y: 0, width: 8, height: bounds.height)
        let text = label.intrinsicContentSize
        label.frame = CGRect(x: 7 + 8 + 3, y: (bounds.height - text.height) / 2, width: ceil(text.width),
                             height: ceil(text.height))
    }
}

final class ArtistCardView: UIView {
    struct Metrics: Hashable {
        var imageSize: CGFloat
        var spacing: CGFloat
        var fontSize: CGFloat
        var showsBorder: Bool

        static let standard = Metrics(imageSize: 128, spacing: 10, fontSize: 13, showsBorder: true)
        static let collection = Metrics(imageSize: 128, spacing: 10, fontSize: 13, showsBorder: false)
        static let similarCompact = Metrics(imageSize: 80, spacing: 8, fontSize: 12, showsBorder: false)
        static let similarRegular = Metrics(imageSize: 100, spacing: 8, fontSize: 12, showsBorder: false)

        var height: CGFloat { imageSize + spacing + ceil(UIFont.systemFont(ofSize: fontSize, weight: .medium).lineHeight) }
    }

    private(set) var model: ArtistCardModel?
    private var metrics = Metrics.standard
    private let artwork = ArtworkImageView()
    private let border = CAShapeLayer()
    private let nameLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        artwork.shape = .circle
        addSubview(artwork)
        border.fillColor = nil
        border.lineWidth = 0.5
        layer.addSublayer(border)
        nameLabel.textAlignment = .center
        nameLabel.textColor = .label
        addSubview(nameLabel)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with model: ArtistCardModel, metrics: Metrics) {
        self.model = model
        self.metrics = metrics
        artwork.setURL(model.imageURL)
        nameLabel.text = model.name
        nameLabel.font = .systemFont(ofSize: metrics.fontSize, weight: .medium)
        border.isHidden = !metrics.showsBorder
        accessibilityLabel = model.name
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = metrics.imageSize
        artwork.frame = CGRect(x: ((bounds.width - side) / 2).rounded(), y: 0, width: side, height: side)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        border.frame = artwork.frame
        border.path = UIBezierPath(ovalIn: artwork.bounds.insetBy(dx: 0.25, dy: 0.25)).cgPath
        border.strokeColor = UIColor.label.withAlphaComponent(0.08).resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
        let lineHeight = ceil(nameLabel.font.lineHeight)
        nameLabel.frame = CGRect(x: 0, y: side + metrics.spacing, width: bounds.width, height: lineHeight)
    }
}

// MARK: - Cells

/// Dims while pressed, like the SwiftUI plain button style.
class CardCell: UICollectionViewCell {
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.contentView.alpha = self.isHighlighted ? 0.8 : 1
            }
        }
    }
}

final class CoverCardCell: CardCell {
    static let reuseIdentifier = "CoverCardCell"
    let card = CoverCardView()
    /// A fixed card width centred in the cell; nil fills the cell.
    var cardWidth: CGFloat? { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(card)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var model: CoverCardModel? { card.model }

    func configure(with model: CoverCardModel, cardWidth: CGFloat? = nil) {
        self.cardWidth = cardWidth
        card.configure(with: model)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = min(cardWidth ?? contentView.bounds.width, contentView.bounds.width)
        card.frame = CGRect(x: ((contentView.bounds.width - width) / 2).rounded(), y: 0,
                            width: width, height: contentView.bounds.height)
    }
}

/// A cover card outside a collection view (a plain stack of cards): a
/// fixed-width `CoverCardView` that dims while pressed and opens the model's
/// destination when tapped.
final class CoverCardControl: UIControl {
    let card = CoverCardView()
    private let width: CGFloat

    init(model: CoverCardModel, width: CGFloat = Theme.Layout.cardSize) {
        self.width = width
        super.init(frame: .zero)
        card.isUserInteractionEnabled = false
        card.configure(with: model)
        addSubview(card)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = card.accessibilityLabel
        addAction(UIAction { [weak self] _ in
            guard let destination = self?.card.model?.destination else { return }
            AppRouter.shared.open(destination)
        }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        let model = card.model
        return CGSize(width: width, height: CoverCardView.height(width: width, titleLines: model?.titleLines ?? 2,
                                                                 hasSubtitle: !(model?.subtitle ?? "").isEmpty))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.card.alpha = self.isHighlighted ? 0.8 : 1
            }
        }
    }
}

final class ArtistCardCell: CardCell {
    static let reuseIdentifier = "ArtistCardCell"
    let card = ArtistCardView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(card)
        card.frame = contentView.bounds
        card.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with model: ArtistCardModel, metrics: ArtistCardView.Metrics) {
        card.configure(with: model, metrics: metrics)
    }
}
#endif
