#if os(iOS)
// `PagingFooterView` — the footer of a paged list (artist 全部歌曲, podcast
// episodes): a spinner while the next page loads, a 重试 button when it
// failed, and `onVisible` when it comes into view (the list's end), which
// is when a page asks for more. Put it in `TrackListController.setFooter`.
import UIKit

/// The next page's spinner, or a retry when it failed; reports when it
/// comes on screen (the list's end).
final class PagingFooterView: UIView {
    var onRetry: (() -> Void)?
    var onVisible: (() -> Void)?
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var retry = UIButton(configuration: .bordered(), primaryAction: UIAction(title: String(localized: "重试")) {
        [weak self] _ in self?.onRetry?()
    })

    override init(frame: CGRect) {
        super.init(frame: frame)
        spinner.hidesWhenStopped = true
        addSubview(spinner)
        addSubview(retry)
        retry.isHidden = true
        heightAnchor.constraint(equalToConstant: 56).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isOnScreen: Bool {
        guard let window else { return false }
        return convert(bounds, to: window).intersects(window.bounds)
    }

    func update(isLoading: Bool, failed: Bool) {
        if isLoading { spinner.startAnimating() } else { spinner.stopAnimating() }
        retry.isHidden = !failed || isLoading
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { DispatchQueue.main.async { [weak self] in self?.onVisible?() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        retry.sizeToFit()
        retry.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}
#endif
