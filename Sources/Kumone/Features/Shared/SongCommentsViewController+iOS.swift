#if os(iOS)
import Combine
import UIKit

/// A song's comments (SwiftUI `SongCommentsView` / `SongCommentsList`).
///
/// - `.sheet`: the comments sheet — the song's header with a close button,
///   then the list. Present it with `SongCommentsPresenter.present(track:)`.
/// - `.embedded`: just the list, on a transparent background in the dark
///   appearance with faded top and bottom edges, for the Now Playing page
///   (the iPhone pager's comments page, the regular layout's right column).
///   Add it as a child controller anywhere; set `isActive` when it is on
///   screen so the first page loads only when the comments are looked at.
///
/// Both offer 推荐 / 最热 / 最新, page as the list scrolls, like comments,
/// open a comment's replies (楼层) in place, and share a comment as a picture.
final class SongCommentsViewController: UIViewController, UISheetPresentationControllerDelegate {
    enum Style { case sheet, embedded }

    let track: Track
    let style: Style
    let content: SongCommentsContent
    /// Presents the share sheet for a comment; nil presents `CommentShareViewController` from here.
    var onShare: ((SongComment) -> Void)?
    /// Whether the list is on screen. Embedded lists load their first page
    /// the first time this becomes true (and again after a cancelled load).
    var isActive = false {
        didSet { if isActive { loadIfNeeded() } }
    }

    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private let list = CommentListController()
    private let sortControl = UISegmentedControl(items: SongCommentsContent.Sort.allCases.map(\.title))
    private let subtitleLabel = UILabel()
    private let body = MaskedBodyView()
    private let toastOverlay = ToastOverlayView()
    private let fade = CAGradientLayer()
    private var floor: CommentFloorViewController?

    init(track: Track, style: Style = .sheet, content: SongCommentsContent? = nil) {
        self.track = track
        self.style = style
        self.content = content ?? SongCommentsContent(track: track)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let stack = UIStackView()
        stack.axis = .vertical
        view.addPinnedSubview(stack)
        switch style {
        case .sheet:
            view.backgroundColor = .systemBackground
            view.accessibilityIdentifier = "songCommentsSheet"
            stack.addArrangedSubview(makeHeader())
            let divider = UIView()
            divider.backgroundColor = UIColor.separator.withAlphaComponent(0.4)
            divider.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
            stack.addArrangedSubview(divider)
        case .embedded:
            view.backgroundColor = .clear
            overrideUserInterfaceStyle = .dark
            view.accessibilityIdentifier = "nowPlayingComments"
        }
        stack.addArrangedSubview(makeSortBar())
        stack.addArrangedSubview(body)

        addChild(list)
        body.addPinnedSubview(list.view)
        list.didMove(toParent: self)
        list.embedded = style == .embedded
        list.onLoadMore = { [weak self] in Task { await self?.content.loadMore() } }
        list.onRetry = { [weak self] in Task { await self?.content.retry() } }
        list.onLike = { [weak self] comment in self?.like(comment) }
        list.onShare = { [weak self] comment in self?.share(comment) }
        list.onReplies = { [weak self] comment in self?.openReplies(comment) }
        if style == .embedded {
            fade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            fade.locations = [0, 0.03, 0.94, 1]
            body.fade = fade
        } else {
            view.addPinnedSubview(toastOverlay)
        }

        coalescedChanges(of: content) { [weak self] in self?.render() }.store(in: &bag)
        account.$profile.map { _ in () }
            .sinkOnMain { [weak self] in DispatchQueue.main.async { self?.render() } }
            .store(in: &bag)
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if style == .sheet { isActive = true }
        updateToastVisibility()
    }

    private func loadIfNeeded() {
        guard content.phase == .idle else { return }
        // Unstructured, so turning away mid-load doesn't cancel it into an error.
        Task { await content.loadFirstPage() }
    }

    // MARK: Header

    private func makeHeader() -> UIView {
        let artwork = ArtworkImageView()
        artwork.shape = .rounded(Theme.Radius.small)
        artwork.animatesReveal = false
        artwork.setURL(track.album.picUrl?.resizedImageURL(96))
        artwork.translatesAutoresizingMaskIntoConstraints = false
        let title = UILabel()
        title.text = track.name
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = .secondaryLabel
        let texts = UIStackView(arrangedSubviews: [title, subtitleLabel])
        texts.axis = .vertical
        texts.spacing = 2
        let close = CircleCloseButton()
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [artwork, texts, close])
        row.spacing = 12
        row.alignment = .center
        let container = UIView()
        container.addPinnedSubview(row, insets: UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
        NSLayoutConstraint.activate([
            artwork.widthAnchor.constraint(equalToConstant: 44),
            artwork.heightAnchor.constraint(equalToConstant: 44),
        ])
        return container
    }

    /// Embedded (Now Playing): a single trailing sort button with the order
    /// as a menu, instead of the segment bar, so the comments stay immersive.
    private lazy var sortButton: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: SongCommentsContent.Sort.menuSymbol,
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        configuration.baseForegroundColor = UIColor.white.withAlphaComponent(0.75)
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        let button = UIButton(configuration: configuration)
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = String(localized: "评论排序")
        button.accessibilityIdentifier = "songCommentsSort"
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private func makeSortMenu() -> UIMenu {
        UIMenu(options: .singleSelection, children: SongCommentsContent.Sort.allCases.map { sort in
            UIAction(title: sort.title, state: sort == content.sort ? .on : .off) { [weak self] _ in
                guard let self, sort != self.content.sort else { return }
                Task { await self.content.setSort(sort) }
            }
        })
    }

    private func makeSortBar() -> UIView {
        if style == .embedded {
            let bar = UIView()
            sortButton.menu = makeSortMenu()
            bar.addSubview(sortButton)
            NSLayoutConstraint.activate([
                sortButton.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8),
                sortButton.topAnchor.constraint(equalTo: bar.topAnchor),
                sortButton.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            ])
            return bar
        }
        sortControl.selectedSegmentIndex = content.sort.rawValue
        sortControl.addTarget(self, action: #selector(sortChanged), for: .valueChanged)
        sortControl.accessibilityIdentifier = "songCommentsSort"
        sortControl.translatesAutoresizingMaskIntoConstraints = false
        // 192pt as the SwiftUI picker, wider when a title needs it (English
        // "Recommended").
        sortControl.apportionsSegmentWidthsByContent = true
        let bar = UIView()
        bar.addSubview(sortControl)
        NSLayoutConstraint.activate([
            sortControl.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 16),
            sortControl.trailingAnchor.constraint(lessThanOrEqualTo: bar.trailingAnchor, constant: -16),
            sortControl.widthAnchor.constraint(greaterThanOrEqualToConstant: 192),
            sortControl.topAnchor.constraint(equalTo: bar.topAnchor, constant: style == .sheet ? 10 : 2),
            sortControl.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -4),
        ])
        return bar
    }

    @objc private func closeTapped() { dismiss(animated: true) }

    override var keyCommands: [UIKeyCommand]? {
        guard style == .sheet else { return nil }
        return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeTapped))]
    }

    @objc private func sortChanged() {
        guard let sort = SongCommentsContent.Sort(rawValue: sortControl.selectedSegmentIndex) else { return }
        Task { await content.setSort(sort) }
    }

    // MARK: State

    private func render() {
        var parts: [String] = []
        if !track.artistNames.isEmpty { parts.append(track.artistNames) }
        if content.phase == .loaded, content.total > 0 { parts.append(String(localized: "\(content.total) 条评论")) }
        subtitleLabel.text = parts.joined(separator: " · ")
        sortControl.selectedSegmentIndex = content.sort.rawValue

        var sections: [CommentListController.Section] = []
        // No title over the first group: the order already says what it is.
        // 推荐 lists 热门 then 最新, so the second group keeps its divider.
        switch content.sort {
        case .recommended:
            sections.append(.init(id: "hot", title: nil, comments: content.hot))
            sections.append(.init(id: "latest", title: content.hot.isEmpty ? nil : String(localized: "最新评论"),
                                  comments: content.latest))
        case .hot:
            sections.append(.init(id: "hot", title: nil, comments: content.hot))
        case .latest:
            sections.append(.init(id: "latest", title: nil, comments: content.latest))
        }
        if style == .embedded { sortButton.menu = makeSortMenu() }
        let paged = content.sort == .hot ? content.hot : content.latest
        list.apply(.init(phase: content.phase, sections: sections, isLoadingMore: content.isLoadingMore,
                         loadMoreError: content.loadMoreError, showsEnd: !content.hasMore && !paged.isEmpty,
                         pending: content.pendingLikes, canLike: account.authenticatedAccountID != nil))
    }

    // MARK: Actions

    private func like(_ comment: SongComment) {
        guard account.authenticatedAccountID != nil else {
            ToastCenter.shared.show(String(localized: "登录后可点赞评论"))
            return
        }
        Task {
            do {
                try await content.toggleLike(commentID: comment.id)
            } catch is CancellationError {
                return
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    private func share(_ comment: SongComment) {
        if let onShare {
            onShare(comment)
        } else {
            CommentSharePresenter.present(track: track, comment: comment, from: self)
        }
    }

    private func openReplies(_ comment: SongComment) {
        guard floor == nil else { return }
        let floor = CommentFloorViewController(track: track, threadID: content.threadID, parent: comment,
                                               embedded: style == .embedded)
        floor.onShare = { [weak self] comment in self?.share(comment) }
        floor.onClose = { [weak self] in self?.closeReplies() }
        self.floor = floor
        addChild(floor)
        floor.view.frame = body.frame
        floor.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if toastOverlay.superview === view {
            view.insertSubview(floor.view, belowSubview: toastOverlay)
        } else {
            view.addSubview(floor.view)
        }
        floor.didMove(toParent: self)
        slide(floor.view, in: true)
    }

    private func closeReplies() {
        guard let floor else { return }
        self.floor = nil
        floor.willMove(toParent: nil)
        slide(floor.view, in: false) {
            floor.view.removeFromSuperview()
            floor.removeFromParent()
        }
    }

    private func slide(_ panel: UIView, in entering: Bool, completion: (() -> Void)? = nil) {
        let offset = CGAffineTransform(translationX: view.bounds.width, y: 0)
        guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else {
            completion?()
            return
        }
        panel.transform = entering ? offset : .identity
        let animator = UIViewPropertyAnimator(duration: 0.35, dampingRatio: 1) {
            panel.transform = entering ? .identity : offset
            self.body.alpha = entering ? 0 : 1
        }
        animator.addCompletion { _ in completion?() }
        animator.startAnimation()
    }

    // MARK: Toasts (#182)

    /// The sheet covers the window's toasts; at the medium detent the window's
    /// own toast is still in view above the sheet.
    private func updateToastVisibility() {
        guard style == .sheet else { return }
        let detent = sheetPresentationController?.selectedDetentIdentifier
        toastOverlay.isHidden = detent == .medium
            || (detent == nil && sheetPresentationController?.detents.first?.identifier == .medium
                && traitCollection.horizontalSizeClass == .compact)
    }

    func sheetPresentationControllerDidChangeSelectedDetentIdentifier(_ controller: UISheetPresentationController) {
        updateToastVisibility()
    }
}

/// Presents the comments sheet for a song.
@MainActor
enum SongCommentsPresenter {
    static func present(track: Track, from source: UIViewController? = nil,
                        style: UIUserInterfaceStyle = .unspecified) {
        guard track.hasPublicComments else { return }
        let controller = SongCommentsViewController(track: track, style: .sheet)
        controller.overrideUserInterfaceStyle = style
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        controller.modalPresentationStyle = isPad ? .formSheet : .pageSheet
        if let sheet = controller.sheetPresentationController {
            sheet.detents = isPad ? [.large()] : [.medium(), .large()]
            sheet.selectedDetentIdentifier = isPad ? .large : .medium
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            sheet.delegate = controller
        }
        presenter(for: source)?.present(controller, animated: true)
    }

    /// The top of the window's presentation chain, so a sheet is never raised
    /// from a page that the tabs might re-host.
    static func presenter(for source: UIViewController?) -> UIViewController? {
        let window = source?.view.window ?? UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return (window?.rootViewController ?? source)?.topmostPresented
    }
}

// MARK: - Replies (楼层)

/// One comment's replies over the comments list: a back bar, the comment
/// itself, then its replies oldest first.
final class CommentFloorViewController: UIViewController {
    var onShare: ((SongComment) -> Void)?
    var onClose: (() -> Void)?

    private let track: Track
    private let content: CommentFloorContent
    private let embedded: Bool
    private let list = CommentListController()
    private let titleLabel = UILabel()
    private let account = AccountStore.shared
    private var bag = CancellableBag()

    init(track: Track, threadID: String, parent: SongComment, embedded: Bool) {
        self.track = track
        self.embedded = embedded
        content = CommentFloorContent(threadID: threadID, parent: parent)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = embedded ? .clear : .systemBackground
        view.accessibilityIdentifier = "commentFloor"

        var back = UIButton.Configuration.plain()
        back.image = UIImage(systemName: "chevron.left",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        back.title = String(localized: "评论")
        back.imagePadding = 4
        back.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 8)
        let backButton = UIButton(configuration: back)
        backButton.tintColor = embedded ? .white : NativeTheme.accent
        backButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        backButton.accessibilityIdentifier = "commentFloorBack"
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        backButton.translatesAutoresizingMaskIntoConstraints = false
        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(backButton)
        bar.addSubview(titleLabel)
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44),
            backButton.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            backButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            titleLabel.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 8),
        ])

        addChild(list)
        list.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(list.view)
        NSLayoutConstraint.activate([
            list.view.topAnchor.constraint(equalTo: bar.bottomAnchor),
            list.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            list.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            list.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        list.didMove(toParent: self)
        list.embedded = embedded
        list.quoteHiddenForReplyTo = content.parent.id
        list.onLoadMore = { [weak self] in Task { await self?.content.loadMore() } }
        list.onRetry = { [weak self] in Task { await self?.content.retry() } }
        list.onShare = { [weak self] comment in self?.onShare?(comment) }
        list.onLike = { [weak self] comment in self?.like(comment) }

        coalescedChanges(of: content) { [weak self] in self?.render() }.store(in: &bag)
        render()
        Task { await content.loadFirstPage() }
    }

    private func render() {
        titleLabel.text = content.total > 0 ? String(localized: "\(content.total) 条回复") : String(localized: "回复")
        // The comment itself stays on top whatever the replies' state.
        let phase: SongCommentsContent.Phase = content.phase == .loaded ? .loaded
            : (content.phase == .idle || content.phase == .loading ? .loading : content.phase)
        list.apply(.init(phase: .loaded,
                         sections: [
                            .init(id: "parent", title: nil, comments: [content.parent]),
                            .init(id: "replies", title: String(localized: "全部回复"),
                                  comments: content.replies),
                         ],
                         isLoadingMore: content.isLoadingMore || phase == .loading,
                         loadMoreError: content.loadMoreError ?? { if case .failed(let message) = phase { return message } else { return nil } }(),
                         showsEnd: phase == .loaded && !content.hasMore && !content.replies.isEmpty,
                         pending: content.pendingLikes,
                         canLike: account.authenticatedAccountID != nil,
                         showsReplyLinks: false))
    }

    private func like(_ comment: SongComment) {
        guard account.authenticatedAccountID != nil else {
            ToastCenter.shared.show(String(localized: "登录后可点赞评论"))
            return
        }
        Task {
            do {
                try await content.toggleLike(commentID: comment.id)
            } catch is CancellationError {
                return
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}

// MARK: - The list

/// The scrolling list of comments shared by the comments page and the
/// replies: titled sections of comment rows, a footer for paging, and the
/// loading, error and empty states.
final class CommentListController: UIViewController, UICollectionViewDelegate {
    struct Section {
        let id: String
        let title: String?
        let comments: [SongComment]
    }

    struct State {
        var phase: SongCommentsContent.Phase
        var sections: [Section]
        var isLoadingMore: Bool
        var loadMoreError: String?
        var showsEnd: Bool
        var pending: Set<Int>
        var canLike: Bool
        var showsReplyLinks = true
    }

    private enum Item: Hashable {
        case title(String)
        case comment(String, Int)
        case footer
    }

    var onLoadMore: (() -> Void)?
    var onRetry: (() -> Void)?
    var onLike: ((SongComment) -> Void)?
    var onShare: ((SongComment) -> Void)?
    var onReplies: ((SongComment) -> Void)?
    /// In a reply thread, replies to this comment need no quote.
    var quoteHiddenForReplyTo: Int?
    var embedded = false

    private var state = State(phase: .idle, sections: [], isLoadingMore: false, loadMoreError: nil, showsEnd: false,
                              pending: [], canLike: false)
    private var comments: [Item: SongComment] = [:]
    private var titles: [String: String] = [:]
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let errorView = CommentStateView()
    private let emptyView = CommentStateView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(80))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 12, trailing: 16)
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: UICollectionViewCompositionalLayout(section: section))
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        view.addSubview(collectionView)
        adoptContentScrollView(collectionView)

        let titleCell = UICollectionView.CellRegistration<CommentSectionTitleCell, String> { [weak self] cell, _, id in
            cell.configure(self?.titles[id] ?? "")
        }
        let commentCell = UICollectionView.CellRegistration<SongCommentCell, Item> { [weak self] cell, _, item in
            guard let self, let comment = self.comments[item] else { return }
            let hidesQuote = comment.reply?.commentID != nil && comment.reply?.commentID == self.quoteHiddenForReplyTo
            cell.configure(comment, canLike: self.state.canLike, isPending: self.state.pending.contains(comment.id),
                           showsReplies: self.state.showsReplyLinks, hidesQuote: hidesQuote)
            cell.onLike = { [weak self] in self?.onLike?(comment) }
            cell.onReplies = { [weak self] in self?.onReplies?(comment) }
            cell.onShare = { [weak self] in self?.onShare?(comment) }
        }
        let footerCell = UICollectionView.CellRegistration<CommentFooterCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.configure(loading: self.state.isLoadingMore, error: self.state.loadMoreError, showsEnd: self.state.showsEnd)
            cell.onRetry = { [weak self] in self?.onRetry?() }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            switch item {
            case .title(let id): return view.dequeueConfiguredReusableCell(using: titleCell, for: indexPath, item: id)
            case .comment: return view.dequeueConfiguredReusableCell(using: commentCell, for: indexPath, item: item)
            case .footer: return view.dequeueConfiguredReusableCell(using: footerCell, for: indexPath, item: item)
            }
        }

        spinner.color = .secondaryLabel
        errorView.retry = { [weak self] in self?.onRetry?() }
        emptyView.configureEmpty()
        for overlay in [spinner, errorView, emptyView] as [UIView] {
            overlay.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                overlay.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                overlay.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 40),
            ])
        }
        render(animated: false)
    }

    func apply(_ newState: State) {
        state = newState
        if isViewLoaded { render(animated: false) }
    }

    private func render(animated: Bool) {
        let phase = state.phase
        spinner.isHidden = !(phase == .idle || phase == .loading)
        if spinner.isHidden { spinner.stopAnimating() } else { spinner.startAnimating() }
        if case .failed(let message) = phase {
            errorView.configureError(message)
            errorView.isHidden = false
        } else {
            errorView.isHidden = true
        }
        let isEmpty = state.sections.allSatisfy(\.comments.isEmpty)
        emptyView.isHidden = !(phase == .loaded && isEmpty)
        collectionView.isHidden = phase != .loaded || isEmpty

        var previous = comments
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        comments = [:]
        titles = [:]
        for section in state.sections where !section.comments.isEmpty {
            if let title = section.title {
                titles[section.id] = title
                snapshot.appendItems([.title(section.id)])
            }
            var seen: Set<Int> = []
            for comment in section.comments where seen.insert(comment.id).inserted {
                let item = Item.comment(section.id, comment.id)
                comments[item] = comment
                snapshot.appendItems([item])
            }
        }
        snapshot.appendItems([.footer])
        // Likes change a comment in place: redraw only those rows.
        let changed = comments.filter { item, comment in
            guard let old = previous.removeValue(forKey: item) else { return false }
            return old != comment
        }.map(\.key)
        let pendingChanged = comments.keys.filter { item in
            guard case .comment(_, let id) = item else { return false }
            return renderedPending.contains(id) != state.pending.contains(id)
        }
        let canLikeChanged = renderedCanLike != state.canLike
        renderedPending = state.pending
        renderedCanLike = state.canLike
        var reconfigure = Set(changed).union(pendingChanged)
        if canLikeChanged { reconfigure.formUnion(comments.keys) }
        snapshot.reconfigureItems(Array(reconfigure) + [.footer])
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    private var renderedPending: Set<Int> = []
    private var renderedCanLike = false

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        // The last comment appearing asks for the next page.
        let items = dataSource.snapshot().itemIdentifiers
        guard let item = dataSource.itemIdentifier(for: indexPath), case .comment = item,
              items.last(where: { if case .comment = $0 { return true } else { return false } }) == item else { return }
        onLoadMore?()
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool { false }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPaths.count == 1, let item = dataSource.itemIdentifier(for: indexPaths[0]),
              let comment = comments[item] else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: String(localized: "分享评论"), image: UIImage(systemName: "square.and.arrow.up")) { _ in
                    self?.onShare?(comment)
                },
                UIAction(title: String(localized: "复制评论"), image: UIImage(systemName: "doc.on.doc")) { _ in
                    Platform.copyToPasteboard(string: comment.content)
                    ToastCenter.shared.show(String(localized: "评论已复制"))
                },
            ])
        }
    }
}

// MARK: - Rows

/// One comment (SwiftUI `SongCommentRow`): avatar, name and when/where,
/// the like button, the text, the quoted comment it answers, and the way
/// into its replies.
final class SongCommentCell: UICollectionViewCell {
    var onLike: (() -> Void)?
    var onReplies: (() -> Void)?
    var onShare: (() -> Void)?

    private let avatar = CommentAvatarView()
    private let nameLabel = UILabel()
    private let metaLabel = UILabel()
    private let likeButton = CommentLikeButton()
    private let bodyLabel = UILabel()
    private let quoteBox = UIView()
    private let quoteLabel = UILabel()
    private let repliesButton = UIButton(type: .system)
    private let divider = UIView()
    private static let avatarSize: CGFloat = 36

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "songCommentRow"
        nameLabel.font = UIFont.preferredFont(forTextStyle: .footnote).withWeight(.medium)
        metaLabel.font = .preferredFont(forTextStyle: .caption2)
        metaLabel.textColor = .tertiaryLabel
        bodyLabel.font = .preferredFont(forTextStyle: .subheadline)
        bodyLabel.numberOfLines = 0
        quoteLabel.font = .preferredFont(forTextStyle: .footnote)
        quoteLabel.textColor = .secondaryLabel
        quoteLabel.numberOfLines = 0
        for label in [nameLabel, metaLabel, bodyLabel, quoteLabel] { label.adjustsFontForContentSizeCategory = true }
        quoteBox.backgroundColor = UIColor.quaternaryLabel.withAlphaComponent(0.45)
        quoteBox.layer.cornerRadius = Theme.Radius.small
        quoteBox.layer.cornerCurve = .continuous
        quoteBox.addPinnedSubview(quoteLabel, insets: UIEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))

        var replies = UIButton.Configuration.plain()
        replies.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0)
        replies.imagePlacement = .trailing
        replies.imagePadding = 2
        replies.image = UIImage(systemName: "chevron.right",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        repliesButton.configuration = replies
        repliesButton.tintColor = .secondaryLabel
        repliesButton.contentHorizontalAlignment = .leading
        repliesButton.addAction(UIAction { [weak self] _ in self?.onReplies?() }, for: .touchUpInside)
        repliesButton.accessibilityIdentifier = "songCommentRepliesButton"
        likeButton.addAction(UIAction { [weak self] _ in self?.onLike?() }, for: .touchUpInside)

        let names = UIStackView(arrangedSubviews: [nameLabel, metaLabel])
        names.axis = .vertical
        names.spacing = 2
        names.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let top = UIStackView(arrangedSubviews: [names, likeButton])
        top.spacing = 8
        top.alignment = .top
        let column = UIStackView(arrangedSubviews: [top, bodyLabel, quoteBox, repliesButton])
        column.axis = .vertical
        column.spacing = 6
        column.alignment = .fill
        let row = UIStackView(arrangedSubviews: [avatar, column])
        row.spacing = 10
        row.alignment = .top
        contentView.addPinnedSubview(row, insets: UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0))
        likeButton.setContentHuggingPriority(.required, for: .horizontal)
        likeButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        divider.backgroundColor = UIColor.separator.withAlphaComponent(0.5)
        divider.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(divider)
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: Self.avatarSize),
            avatar.heightAnchor.constraint(equalToConstant: Self.avatarSize),
            divider.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.avatarSize + 10),
            divider.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ comment: SongComment, canLike: Bool, isPending: Bool, showsReplies: Bool, hidesQuote: Bool) {
        avatar.setURL(comment.avatarURL?.resizedImageURL(96))
        nameLabel.text = comment.nickname.isEmpty ? String(localized: "匿名用户") : comment.nickname
        var meta: [String] = []
        if let time = comment.time { meta.append(time.formatted(.relative(presentation: .named))) }
        if let location = comment.ipLocation { meta.append(String(localized: "来自 \(location)")) }
        metaLabel.text = meta.joined(separator: " · ")
        metaLabel.isHidden = meta.isEmpty
        bodyLabel.text = comment.content
        if let reply = comment.reply, !hidesQuote {
            quoteLabel.text = reply.content.map { String(localized: "回复 @\(reply.nickname)：\($0)") }
                ?? String(localized: "回复 @\(reply.nickname)")
            quoteBox.isHidden = false
        } else {
            quoteBox.isHidden = true
        }
        repliesButton.isHidden = !(showsReplies && comment.replyCount > 0)
        if comment.replyCount > 0 {
            repliesButton.configuration?.attributedTitle = AttributedString(
                String(localized: "\(comment.replyCount) 条回复"),
                attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .footnote).withWeight(.medium)]))
        }
        likeButton.configure(liked: comment.liked, count: comment.likedCount, canLike: canLike, isPending: isPending)
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "分享评论")) { [weak self] _ in
                self?.onShare?()
                return true
            },
        ]
    }
}

/// 👍 and the count: the accent once liked, dimmed while signed out.
private final class CommentLikeButton: UIControl {
    private let icon = UIImageView()
    private let countLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        for view in [icon, countLabel] as [UIView] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        icon.contentMode = .center
        let stack = UIStackView(arrangedSubviews: [icon, countLabel])
        stack.spacing = 3
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        addPinnedSubview(stack, insets: UIEdgeInsets(top: 4, left: 2, bottom: 4, right: 2))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "songCommentLikeButton"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -10, dy: -8).contains(point)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
            }
        }
    }

    func configure(liked: Bool, count: Int, canLike: Bool, isPending: Bool) {
        icon.image = UIImage(systemName: liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .medium))
        let color: UIColor = liked ? NativeTheme.accent : .secondaryLabel
        icon.tintColor = color
        countLabel.textColor = color
        countLabel.text = count > 0 ? Formatters.playCount(count) : nil
        countLabel.isHidden = count <= 0
        isEnabled = !isPending
        alpha = canLike ? 1 : 0.7
        accessibilityLabel = liked ? String(localized: "取消点赞") : String(localized: "点赞")
        accessibilityValue = String(count)
    }
}

/// A round avatar with the person placeholder (SwiftUI's fallback).
private final class CommentAvatarView: UIView {
    private let placeholder = UIImageView()
    private let imageView = UIImageView()
    private var url: URL?
    private var task: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = UIColor { traits in
            UIColor.quaternaryLabel.resolvedColor(with: traits).withAlphaComponent(
                UIColor.quaternaryLabel.resolvedColor(with: traits).cgColor.alpha * 0.5)
        }
        placeholder.image = UIImage(systemName: "person.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14))
        placeholder.tintColor = .tertiaryLabel
        placeholder.contentMode = .center
        imageView.contentMode = .scaleAspectFill
        for view in [placeholder, imageView] {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(view)
        }
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { task?.cancel() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width / 2
    }

    func setURL(_ url: URL?) {
        guard url != self.url else { return }
        task?.cancel()
        self.url = url
        imageView.image = url.flatMap { ImageCache.shared.cachedImage(for: $0) }
        placeholder.isHidden = imageView.image != nil
        guard let url, imageView.image == nil else { return }
        task = Task { [weak self] in
            let image = await ImageCache.shared.image(for: url)
            guard !Task.isCancelled, let self, self.url == url, let image else { return }
            self.imageView.image = image
            self.placeholder.isHidden = true
        }
    }
}

/// 热门评论 / 最新评论.
private final class CommentSectionTitleCell: UICollectionViewCell {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .secondaryLabel
        label.accessibilityTraits = .header
        contentView.addPinnedSubview(label, insets: UIEdgeInsets(top: 14, left: 0, bottom: 2, right: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ title: String) { label.text = title }
}

/// Paging footer: a spinner, the error with 重试, or 没有更多评论了.
private final class CommentFooterCell: UICollectionViewCell {
    var onRetry: (() -> Void)?
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let messageLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        spinner.color = .secondaryLabel
        messageLabel.font = .preferredFont(forTextStyle: .footnote)
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        var retry = UIButton.Configuration.gray()
        retry.title = String(localized: "重试")
        retry.buttonSize = .small
        retryButton.configuration = retry
        retryButton.addAction(UIAction { [weak self] _ in self?.onRetry?() }, for: .touchUpInside)
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 6
        [spinner, messageLabel, retryButton].forEach(stack.addArrangedSubview)
        contentView.addPinnedSubview(stack, insets: UIEdgeInsets(top: 14, left: 0, bottom: 14, right: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(loading: Bool, error: String?, showsEnd: Bool) {
        spinner.isHidden = !loading
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        retryButton.isHidden = loading || error == nil
        if !loading, let error {
            messageLabel.text = error
            messageLabel.textColor = .secondaryLabel
            messageLabel.isHidden = false
        } else if !loading, showsEnd {
            messageLabel.text = String(localized: "没有更多评论了")
            messageLabel.textColor = .tertiaryLabel
            messageLabel.isHidden = false
        } else {
            messageLabel.isHidden = true
        }
    }
}

/// The empty and error states (`EmptyStateView` / `ErrorStateView`).
private final class CommentStateView: UIStackView {
    var retry: (() -> Void)?
    private let icon = UIImageView()
    private let title = UILabel()
    private let message = UILabel()
    private let button = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .vertical
        alignment = .center
        spacing = 12
        icon.tintColor = .tertiaryLabel
        title.font = .preferredFont(forTextStyle: .headline)
        message.font = .preferredFont(forTextStyle: .subheadline)
        message.textColor = .secondaryLabel
        message.numberOfLines = 0
        message.textAlignment = .center
        var configuration = UIButton.Configuration.filled()
        configuration.title = String(localized: "重试")
        configuration.baseBackgroundColor = NativeTheme.accent
        configuration.cornerStyle = .medium
        button.configuration = configuration
        button.addAction(UIAction { [weak self] _ in self?.retry?() }, for: .touchUpInside)
        [icon, title, message, button].forEach(addArrangedSubview)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func configureEmpty() {
        icon.image = UIImage(systemName: "text.bubble", withConfiguration: UIImage.SymbolConfiguration(pointSize: 40))
        title.text = String(localized: "还没有评论")
        message.isHidden = true
        button.isHidden = true
    }

    func configureError(_ text: String) {
        icon.image = UIImage(systemName: "wifi.exclamationmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 40))
        title.text = String(localized: "加载失败")
        message.text = text
        message.isHidden = false
        button.isHidden = false
    }
}

/// The sheets' close button: an xmark in a 28pt quaternary circle.
final class CircleCloseButton: UIButton {
    override init(frame: CGRect) {
        super.init(frame: frame)
        setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)),
                 for: .normal)
        tintColor = .secondaryLabel
        backgroundColor = UIColor.quaternaryLabel.withAlphaComponent(0.6)
        layer.cornerRadius = 14
        accessibilityLabel = String(localized: "关闭")
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28),
            heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
                self.alpha = self.isHighlighted ? 0.7 : 1
            }
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: -8).contains(point)
    }
}
/// The list's container, whose edge fade (embedded) follows its own size.
/// Sized from the controller's `viewDidLayoutSubviews` the mask stayed at
/// the zero size the stack view had not yet replaced, and hid the whole
/// list (#257).
private final class MaskedBodyView: UIView {
    var fade: CAGradientLayer? {
        didSet {
            layer.mask = fade
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let fade else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        CATransaction.commit()
    }
}
#endif
