#if os(iOS)
import UIKit

/// Cover/avatar view backed by `ImageCache.shared`: memory hits show at once,
/// cached previews before the network, a crossfade on reveal, and the load is
/// cancelled when the URL changes (cell reuse). Draws the app's quiet
/// music-note placeholder until pixels arrive.
final class ArtworkImageView: UIView {
    enum Shape: Equatable {
        case rect
        case rounded(CGFloat)
        case circle
    }

    var shape: Shape = .rounded(Theme.Radius.small) {
        didSet { setNeedsLayout() }
    }

    /// Fade the image in when it arrives asynchronously.
    var animatesReveal = true

    /// Placeholder glyph size; the SwiftUI placeholder used 20pt.
    var placeholderSymbolPointSize: CGFloat = 20 {
        didSet { updatePlaceholderSymbol() }
    }

    var image: UIImage? { imageView.image }

    private let placeholderView = UIView()
    private let placeholderIcon = UIImageView()
    private let imageView = UIImageView()
    private var url: URL?
    private var loadTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.cornerCurve = .continuous

        placeholderView.backgroundColor = Self.placeholderFill
        placeholderIcon.tintColor = .quaternaryLabel
        placeholderIcon.contentMode = .center
        updatePlaceholderSymbol()

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true

        for view in [placeholderView, placeholderIcon, imageView] {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(view)
        }
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    /// SwiftUI drew `.quaternary.opacity(0.5)`.
    private static let placeholderFill = UIColor { traits in
        UIColor.quaternaryLabel.resolvedColor(with: traits).withAlphaComponent(
            UIColor.quaternaryLabel.resolvedColor(with: traits).cgColor.alpha * 0.5
        )
    }

    private func updatePlaceholderSymbol() {
        placeholderIcon.image = UIImage(
            systemName: "music.note",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: placeholderSymbolPointSize, weight: .medium)
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        switch shape {
        case .rect: layer.cornerRadius = 0
        case .rounded(let radius): layer.cornerRadius = radius
        case .circle: layer.cornerRadius = min(bounds.width, bounds.height) / 2
        }
    }

    /// Shows the artwork at `url`; nil clears to the placeholder.
    func setURL(_ url: URL?) {
        guard url != self.url else { return }
        loadTask?.cancel()
        loadTask = nil
        self.url = url

        guard let url else {
            show(nil, animated: false)
            return
        }
        // Synchronous memory hit first — no actor hop, no placeholder frame.
        if let cached = ImageCache.shared.cachedImage(for: url) {
            show(cached, animated: false)
            return
        }
        show(nil, animated: false)
        loadTask = Task { [weak self] in
            let image = await ImageCache.shared.image(for: url) { preview in
                self?.finish(preview, for: url)
            }
            guard !Task.isCancelled, let image else { return }
            self?.finish(image, for: url)
        }
    }

    private func finish(_ image: UIImage, for url: URL) {
        guard self.url == url, imageView.image !== image else { return }
        show(image, animated: animatesReveal && imageView.image == nil && window != nil)
    }

    private func show(_ image: UIImage?, animated: Bool) {
        imageView.image = image
        placeholderIcon.isHidden = image != nil
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            imageView.alpha = 1
            return
        }
        imageView.alpha = 0
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseIn, .allowUserInteraction]) {
            self.imageView.alpha = 1
        }
    }
}
#endif
