#if os(macOS)
// `PagingFooterView` — the footer of a paged list (artist 全部歌曲, podcast
// episodes): a spinner while the next page loads, a 重试 button when it
// failed, and `onVisible` when it comes into view (the list's end), which
// is when a page asks for more. Put it in `TrackListController.setFooter`.
import AppKit

/// The next page's spinner, or a retry when it failed; reports when it comes
/// into view (the list's end).
final class PagingFooterView: FlippedView {
    var onRetry: (() -> Void)?
    var onVisible: (() -> Void)?
    private let spinner = NSProgressIndicator()
    private let retry = NSButton(title: String(localized: "重试"), target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        retry.bezelStyle = .push
        retry.target = self
        retry.action = #selector(retryPressed)
        retry.isHidden = true
        addSubview(spinner)
        addSubview(retry)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 52).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isVisibleInWindow: Bool { window != nil && !visibleRect.isEmpty }

    func update(isLoadingMore: Bool, failed: Bool) {
        if isLoadingMore { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        retry.isHidden = !failed || isLoadingMore
    }

    @objc private func retryPressed() { onRetry?() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { DispatchQueue.main.async { [weak self] in self?.onVisible?() } }
    }

    override func layout() {
        super.layout()
        spinner.frame = NSRect(x: (bounds.width - 16) / 2, y: 18, width: 16, height: 16)
        let size = retry.fittingSize
        retry.frame = NSRect(x: (bounds.width - size.width) / 2, y: 12, width: size.width, height: size.height)
    }
}
#endif
