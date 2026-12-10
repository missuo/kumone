#if os(iOS)
import UIKit

/// The SwiftUI `CoverCardBody` (albums, playlists) and the round artist
/// card, as collection view cells. Cards fill their cell's width, so a grid
/// on a narrow iPhone shows two even columns.
final class SearchCoverCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SearchCoverCardCell"

    private let artwork = ArtworkImageView()
    private let border = UIView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let badge = SearchPlayCountBadgeView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        artwork.shape = .rounded(Theme.Radius.standard)
        artwork.translatesAutoresizingMaskIntoConstraints = false
        border.isUserInteractionEnabled = false
        border.layer.cornerRadius = Theme.Radius.standard
        border.layer.cornerCurve = .continuous
        border.layer.borderWidth = 0.5
        border.translatesAutoresizingMaskIntoConstraints = false
        badge.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.numberOfLines = 2
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabel

        let stack = UIStackView(arrangedSubviews: [artwork, titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(8, after: artwork)
        stack.setCustomSpacing(2, after: titleLabel)
        stack.alignment = .fill
        contentView.addPinnedSubview(stack)
        contentView.addSubview(border)
        contentView.addSubview(badge)
        NSLayoutConstraint.activate([
            artwork.heightAnchor.constraint(equalTo: artwork.widthAnchor),
            border.topAnchor.constraint(equalTo: artwork.topAnchor),
            border.leadingAnchor.constraint(equalTo: artwork.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: artwork.trailingAnchor),
            border.bottomAnchor.constraint(equalTo: artwork.bottomAnchor),
            badge.topAnchor.constraint(equalTo: artwork.topAnchor, constant: 6),
            badge.trailingAnchor.constraint(equalTo: artwork.trailingAnchor, constant: -6),
        ])
        updateBorder()
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.userInterfaceStyle != traitCollection.userInterfaceStyle { updateBorder() }
    }

    private func updateBorder() {
        border.layer.borderColor = UIColor.label.withAlphaComponent(0.08).resolvedColor(with: traitCollection).cgColor
    }

    override var isHighlighted: Bool {
        didSet { contentView.alpha = isHighlighted ? 0.8 : 1 }
    }

    func configure(coverURL: URL?, title: String, subtitle: String?, playCount: Int = 0) {
        artwork.setURL(coverURL)
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle?.isEmpty ?? true
        badge.count = playCount
        badge.isHidden = playCount <= 0
        accessibilityLabel = [title, subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The circular artist card: a 128pt round picture and the name below.
final class SearchArtistCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SearchArtistCardCell"

    private let artwork = ArtworkImageView()
    private let nameLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        artwork.shape = .circle
        artwork.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 13, weight: .medium)
        nameLabel.textAlignment = .center
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artwork)
        contentView.addSubview(nameLabel)
        NSLayoutConstraint.activate([
            artwork.topAnchor.constraint(equalTo: contentView.topAnchor),
            artwork.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            artwork.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -12),
            artwork.widthAnchor.constraint(lessThanOrEqualToConstant: 128),
            artwork.heightAnchor.constraint(equalTo: artwork.widthAnchor),
            nameLabel.topAnchor.constraint(equalTo: artwork.bottomAnchor, constant: 10),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            nameLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.alpha = isHighlighted ? 0.8 : 1 }
    }

    func configure(_ artist: ArtistSummary) {
        artwork.setURL(artist.picUrl?.resizedImageURL(256))
        nameLabel.text = artist.name
        accessibilityLabel = artist.name
    }
}

/// The `PlayCountBadge`: ▶︎ count on a dark translucent capsule.
final class SearchPlayCountBadgeView: UIView {
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let label = UILabel()
    private let icon = UIImageView()

    var count = 0 { didSet { label.text = Formatters.playCount(count) } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        blur.alpha = 0.6
        blur.clipsToBounds = true
        addPinnedSubview(blur)
        let tint = UIView()
        tint.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        addPinnedSubview(tint)
        icon.image = UIImage(systemName: "play.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .bold))
        icon.tintColor = .white
        label.font = .systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .white
        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.spacing = 3
        stack.alignment = .center
        addPinnedSubview(stack, insets: UIEdgeInsets(top: 3.5, left: 7, bottom: 3.5, right: 7))
        clipsToBounds = true
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}
#endif
