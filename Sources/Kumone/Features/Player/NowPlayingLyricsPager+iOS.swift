#if os(iOS)
import Combine
import SwiftUI // TRANSITIONAL: the comments list is still SwiftUI, hosted here.
import UIKit

/// The iPhone now-playing lyrics with the song's comments one page to their
/// right (`NowPlayingLyricsPager`): swipe left for the comments, right for
/// the lyrics again. Songs without a public thread (cloud uploads), or with
/// the swipe turned off in settings (#225), show the lyrics alone.
final class NowPlayingLyricsPagerView: UIView, UIScrollViewDelegate {
    let lyrics: UIView
    /// The layout's horizontal margin: pages slide edge to edge across it and
    /// keep it inside.
    var horizontalInset: CGFloat { didSet { setNeedsLayout() } }
    /// Whether the lyrics are on screen. Hiding them returns to the lyrics
    /// page, so they open on the lyrics next time.
    var isShown = true {
        didSet {
            guard isShown != oldValue else { return }
            if !isShown, page != 0 { setPage(0, animated: false) }
            updateCommentsActivity()
        }
    }

    private let player = PlayerService.shared
    private let settings = SettingsManager.shared
    private var bag = CancellableBag()
    private let pager = UIScrollView()
    private let lyricsPage = UIView()
    private var comments: NowPlayingCommentsHost?
    private let indicator = PageIndicator()
    private var page = 0

    init(lyrics: UIView, horizontalInset: CGFloat) {
        self.lyrics = lyrics
        self.horizontalInset = horizontalInset
        super.init(frame: .zero)
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.showsVerticalScrollIndicator = false
        pager.alwaysBounceVertical = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.delegate = self
        pager.scrollsToTop = false
        pager.clipsToBounds = true
        addSubview(pager)
        pager.addSubview(lyricsPage)
        lyricsPage.addSubview(lyrics)
        indicator.isHidden = true
        addSubview(indicator)

        Publishers.CombineLatest(settings.$swipeToComments, player.$currentTrack.map { $0 }.removeDuplicates { $0?.id == $1?.id })
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.refreshComments() } }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var commentsTrack: Track? {
        guard settings.swipeToComments, let track = player.currentTrack,
              SongCommentsMenuButton.isAvailable(for: track) else { return nil }
        return track
    }

    private func refreshComments() {
        let track = commentsTrack
        if comments?.track.id != track?.id {
            comments?.removeFromSuperview()
            comments = nil
            if let track {
                let host = NowPlayingCommentsHost(track: track)
                host.accessibilityIdentifier = "nowPlayingComments"
                pager.addSubview(host)
                comments = host
            }
            if page != 0 { setPage(0, animated: false) }
        }
        let enabled = comments != nil
        pager.isScrollEnabled = enabled
        indicator.isHidden = !enabled
        setNeedsLayout()
        updateCommentsActivity()
        #if DEBUG
        if enabled, ProcessInfo.processInfo.environment["KUMONE_DEBUG_NP_COMMENTS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.isShown else { return }
                self.layoutIfNeeded()
                self.setPage(1, animated: true)
            }
        }
        #endif
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The pager reaches across the layout margin; each page keeps it.
        let inset = horizontalInset
        pager.frame = CGRect(x: -inset, y: 0, width: bounds.width + inset * 2, height: bounds.height)
        let pageWidth = pager.bounds.width
        lyricsPage.frame = CGRect(x: 0, y: 0, width: pageWidth, height: bounds.height)
        lyrics.frame = CGRect(x: inset, y: 0, width: bounds.width, height: bounds.height)
        // The comment list keeps a 16pt margin of its own.
        let commentsInset = max(inset - 16, 0)
        comments?.frame = CGRect(x: pageWidth + commentsInset, y: 0, width: pageWidth - commentsInset * 2, height: bounds.height)
        pager.contentSize = CGSize(width: pageWidth * (comments == nil ? 1 : 2), height: bounds.height)
        pager.contentOffset = CGPoint(x: CGFloat(page) * pageWidth, y: 0)
        let size = indicator.intrinsicContentSize
        indicator.frame = CGRect(x: (bounds.width - size.width) / 2, y: bounds.height - size.height - 2,
                                 width: size.width, height: size.height)
    }

    private func setPage(_ page: Int, animated: Bool) {
        self.page = page
        indicator.setPage(page, animated: animated)
        pager.setContentOffset(CGPoint(x: CGFloat(page) * pager.bounds.width, y: 0), animated: animated)
        updateCommentsActivity()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView.isDragging || scrollView.isDecelerating, scrollView.bounds.width > 0 else { return }
        let newPage = Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded())
        if newPage != page {
            page = newPage
            indicator.setPage(newPage, animated: true)
            updateCommentsActivity()
        }
    }

    private func updateCommentsActivity() {
        comments?.isActive = isShown && page == 1
    }

    /// The pager's own pan, which the card lets run alongside its pull.
    var pagerScrollView: UIScrollView { pager }

    /// Two capsules: the wide one marks the page shown.
    private final class PageIndicator: UIView {
        private let dots = [UIView(), UIView()]
        private var page = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            for dot in dots {
                dot.layer.cornerRadius = 2.5
                addSubview(dot)
            }
            apply()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override var intrinsicContentSize: CGSize { CGSize(width: 14 + 6 + 5, height: 5) }

        func setPage(_ page: Int, animated: Bool) {
            guard page != self.page else { return }
            self.page = page
            guard animated, !UIAccessibility.isReduceMotionEnabled else { apply(); return }
            let animator = UIViewPropertyAnimator(duration: 0, timingParameters: SpringTiming.parameters(response: 0.3, damping: 0.85))
            animator.addAnimations { self.apply() }
            animator.startAnimation()
        }

        private func apply() {
            var x: CGFloat = 0
            for (index, dot) in dots.enumerated() {
                let width: CGFloat = index == page ? 14 : 5
                dot.frame = CGRect(x: x, y: 0, width: width, height: 5)
                dot.backgroundColor = UIColor.white.withAlphaComponent(index == page ? 0.8 : 0.28)
                x += width + 6
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            apply()
        }
    }
}

// MARK: - Comments (hosted SwiftUI list)

/// The playing song's comments, as the SwiftUI `SongCommentsList` (owned by
/// the comments page port) hosted in UIKit. They load the first time the
/// page is turned to, not with every song that plays; a load that ended back
/// at idle (cancelled) restarts while the page is up (#214).
final class NowPlayingCommentsHost: UIView {
    let track: Track
    private let content: SongCommentsContent
    private let host: UIViewController
    private let fade = CAGradientLayer()
    private var bag = CancellableBag()

    var isActive = false { didSet { if isActive != oldValue { loadIfNeeded() } } }

    init(track: Track, bottomPadding: CGFloat = 12) {
        self.track = track
        content = SongCommentsContent(songID: track.id)
        let share: (SongComment) -> Void = { comment in
            // Presented outside the list, from the top of the chain.
            guard let presenter = UIApplication.shared.connectedScenes
                .compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first?.topmostPresented else { return }
            presenter.present(BridgedSheetController(CommentShareSheet(track: track, comment: comment)), animated: true)
        }
        let list = SongCommentsList(track: track, content: content, onShare: share)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, bottomPadding)
            .environment(\.colorScheme, .dark)
        host = SwiftUIBridge.controller(list)
        super.init(frame: .zero)
        host.view.backgroundColor = .clear
        addPinnedSubview(host.view)
        fade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        fade.locations = [0, 0.03, 0.94, 1]
        layer.mask = fade
        content.$phase
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.loadIfNeeded() } }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The hosting controller joins the nearest controller so the list's
        // own sheets and safe areas behave.
        if window != nil, host.parent == nil, let parent = owningViewController {
            parent.addChild(host)
            host.didMove(toParent: parent)
        }
    }

    override func removeFromSuperview() {
        if host.parent != nil {
            host.willMove(toParent: nil)
            host.removeFromParent()
        }
        super.removeFromSuperview()
    }

    /// Unstructured so that turning back to the lyrics mid-load doesn't
    /// cancel it into an error.
    private func loadIfNeeded() {
        guard isActive, content.phase == .idle else { return }
        let content = self.content
        Task { await content.loadFirstPage() }
    }
}
#endif
