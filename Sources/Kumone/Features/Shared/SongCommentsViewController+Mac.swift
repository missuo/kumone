#if os(macOS)
import AppKit
import Combine

/// A song's comments, natively: 推荐 (hot, then latest), 最热 or 最新, paged,
/// with likes, a comment's replies (楼层) and the share card.
///
/// - `.sheet`: the comments sheet (`SongCommentsPresenter.present`): the
///   song's header with a close button (Esc), the sort control and the list,
///   with its own toasts since the sheet covers the window's (#182).
/// - `.embedded`: for the now-playing column: no header, clear background,
///   dark appearance, faded top/bottom edges. Add it as a child controller;
///   set `isActive` when it comes on screen (it loads the first page then).
@MainActor
final class SongCommentsViewController: NSViewController {
    enum Style { case sheet, embedded }

    let track: Track
    let style: Style
    let content: SongCommentsContent
    /// Presents the share card for a comment; nil presents it as a sheet from here.
    var onShare: ((SongComment) -> Void)?
    /// Embedded: whether the list is on screen. The first page loads when it
    /// first becomes true (a sheet loads when it appears).
    var isActive = false {
        didSet { if isActive { loadIfNeeded() } }
    }

    private let list = CommentListView()
    private lazy var sortControl = GlassSegmentedControl(titles: SongCommentsContent.Sort.allCases.map(\.title),
                                                         controlSize: .small)
    private let subtitleLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    private let toasts = ToastOverlayView()
    private var floor: CommentFloorViewController?
    private var bag = CancellableBag()

    init(track: Track, style: Style = .sheet, content: SongCommentsContent? = nil) {
        self.track = track
        self.style = style
        self.content = content ?? SongCommentsContent(track: track)
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "查看评论")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = FlippedView()
        root.setAccessibilityIdentifier(style == .sheet ? "songCommentsSheet" : "regularNowPlayingComments")
        if style == .embedded {
            root.appearance = NSAppearance(named: .darkAqua)
        }

        let header = style == .sheet ? makeHeader() : nil
        let divider = NSBox()
        divider.boxType = .separator
        divider.alphaValue = 0.4

        sortControl.selectedSegment = content.sort.rawValue
        sortControl.target = self
        sortControl.action = #selector(sortChanged)
        sortControl.setAccessibilityIdentifier("songCommentsSort")

        list.track = track
        list.fadesEdges = style == .embedded
        list.horizontalInset = 16
        list.delegate = self

        // Embedded (Now Playing), the order is a menu behind the host's sort
        // button (`showSortMenu(from:)`), so only the comments show.
        var views: [NSView] = style == .sheet ? [sortControl, list] : [list]
        if let header { views += [header, divider] }
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        var constraints: [NSLayoutConstraint] = [
            list.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ]
        if let header {
            constraints += [
                header.topAnchor.constraint(equalTo: root.topAnchor),
                header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                divider.topAnchor.constraint(equalTo: header.bottomAnchor),
                divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                sortControl.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 10),
                sortControl.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
                list.topAnchor.constraint(equalTo: sortControl.bottomAnchor, constant: 8),
                root.widthAnchor.constraint(greaterThanOrEqualToConstant: 420),
                root.heightAnchor.constraint(greaterThanOrEqualToConstant: 420),
            ]
        } else {
            constraints.append(list.topAnchor.constraint(equalTo: root.topAnchor, constant: 4))
        }
        NSLayoutConstraint.activate(constraints)
        if style == .sheet {
            root.addSubview(toasts)
            preferredContentSize = NSSize(width: 520, height: 640)
        }
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: content) { [weak self] in self?.reload() }.store(in: &bag)
        AccountStore.shared.$profile.map { $0 != nil }.removeDuplicates().dropFirst()
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.reload() } }
            .store(in: &bag)
        reload()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if style == .sheet {
            loadIfNeeded()
            view.window?.minSize = NSSize(width: 420, height: 420)
            view.window?.maxSize = NSSize(width: 760, height: 960)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        toasts.layout(in: view.bounds, top: 12)
        floor?.view.frame = view.bounds
    }

    private func loadIfNeeded() {
        guard content.phase == .idle else { return }
        // Unstructured: leaving the page mid-load must not cancel it into an error.
        Task { await content.loadFirstPage() }
    }

    // MARK: Header

    private func makeHeader() -> NSView {
        let header = NSView()
        let artwork = ArtworkImageView(cornerRadius: Theme.Radius.small)
        artwork.animatesReveal = false
        artwork.url = track.album.picUrl?.resizedImageURL(96)
        artwork.setAccessibilityElement(false)
        let titleLabel = NSTextField.label(track.name, font: .systemFont(ofSize: 13, weight: .bold))
        let close = CircleCloseButton()
        close.onPress = { [weak self] in self?.close() }
        let text = NSStackView(views: [titleLabel, subtitleLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        for view in [artwork, text, close] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(view)
        }
        NSLayoutConstraint.activate([
            artwork.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            artwork.topAnchor.constraint(equalTo: header.topAnchor, constant: 16),
            artwork.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -16),
            artwork.widthAnchor.constraint(equalToConstant: 44),
            artwork.heightAnchor.constraint(equalToConstant: 44),
            text.leadingAnchor.constraint(equalTo: artwork.trailingAnchor, constant: 12),
            text.centerYAnchor.constraint(equalTo: artwork.centerYAnchor),
            close.leadingAnchor.constraint(greaterThanOrEqualTo: text.trailingAnchor, constant: 12),
            close.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            close.centerYAnchor.constraint(equalTo: artwork.centerYAnchor),
        ])
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return header
    }

    private var subtitle: String {
        var parts: [String] = []
        if !track.artistNames.isEmpty { parts.append(track.artistNames) }
        if content.phase == .loaded, content.total > 0 {
            parts.append(String(localized: "\(content.total) 条评论"))
        }
        return parts.joined(separator: " · ")
    }

    override func cancelOperation(_ sender: Any?) {
        if floor != nil { closeFloor() } else { close() }
    }

    private func close() {
        guard style == .sheet else { return }
        if let presenting = presentingViewController {
            presenting.dismiss(self)
        } else {
            view.window?.sheetParent?.endSheet(view.window!)
        }
    }

    // MARK: Content

    @objc private func sortChanged() {
        guard let sort = SongCommentsContent.Sort(rawValue: sortControl.selectedSegment) else { return }
        select(sort)
    }

    private func select(_ sort: SongCommentsContent.Sort) {
        guard sort != content.sort else { return }
        list.scrollToTop()
        Task { await content.setSort(sort) }
    }

    /// The comment order as a menu under `view` (the embedded style's sort
    /// button in Now Playing), the current order checked.
    func showSortMenu(from view: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for sort in SongCommentsContent.Sort.allCases {
            let item = ClosureMenuItem(title: sort.title) { [weak self] in self?.select(sort) }
            item.state = sort == content.sort ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    private func reload() {
        subtitleLabel.stringValue = subtitle
        sortControl.selectedSegment = content.sort.rawValue
        list.canLike = AccountStore.shared.authenticatedAccountID != nil
        switch content.phase {
        case .idle, .loading:
            list.state = .loading
        case .failed(let message):
            list.state = .failed(message)
        case .loaded:
            if content.isEmpty {
                list.state = .empty
            } else {
                var rows: [CommentListView.Row] = []
                // No title over the first group: the order (menu or segment)
                // already says what it is. 推荐 lists 热门 then 最新, so the
                // second group keeps its title as the divider.
                rows += content.hot.map { .comment($0, section: 0) }
                if !content.latest.isEmpty {
                    if !content.hot.isEmpty { rows.append(.title(String(localized: "最新评论"))) }
                    rows += content.latest.map { .comment($0, section: 1) }
                }
                rows.append(.footer(footer))
                list.state = .rows(rows, pending: content.pendingLikes)
            }
        }
    }

    private var footer: CommentListView.Footer {
        if content.isLoadingMore { return .loading }
        if let error = content.loadMoreError { return .error(error) }
        if !content.hasMore, !content.isEmpty { return .end }
        return .none
    }

    // MARK: Floor

    private func openFloor(_ comment: SongComment) {
        guard floor == nil else { return }
        let floorContent = CommentFloorContent(threadID: content.threadID, parent: comment)
        let controller = CommentFloorViewController(track: track, content: floorContent, embedded: style == .embedded)
        controller.onBack = { [weak self] in self?.closeFloor() }
        controller.onShare = { [weak self] comment in self?.share(comment) }
        addChild(controller)
        controller.view.frame = view.bounds
        controller.view.autoresizingMask = [.width, .height]
        if toasts.superview === view {
            view.addSubview(controller.view, positioned: .below, relativeTo: toasts)
        } else {
            view.addSubview(controller.view)
        }
        floor = controller
        slide(controller.view, in: true)
        Task { await floorContent.loadFirstPage() }
    }

    private func closeFloor() {
        guard let floor else { return }
        self.floor = nil
        slide(floor.view, in: false) {
            floor.view.removeFromSuperview()
            floor.removeFromParent()
        }
    }

    private func slide(_ view: NSView, in appearing: Bool, completion: (() -> Void)? = nil) {
        view.wantsLayer = true
        guard let layer = view.layer, !MacMotion.reduceMotion else {
            completion?()
            return
        }
        let width = self.view.bounds.width
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let move = CABasicAnimation(keyPath: "transform.translation.x")
        move.fromValue = appearing ? width : 0
        move.toValue = appearing ? 0 : width
        move.duration = 0.3
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        move.fillMode = .forwards
        move.isRemovedOnCompletion = appearing
        layer.add(move, forKey: "slide")
        CATransaction.commit()
    }

    #if DEBUG
    func debugOpenFirstFloor() {
        if let comment = (content.hot + content.latest).first(where: { $0.replyCount > 0 }) { openFloor(comment) }
    }

    func debugShareFirst() {
        if let comment = (content.hot + content.latest).first { share(comment) }
    }
    #endif

    fileprivate func share(_ comment: SongComment) {
        if let onShare {
            onShare(comment)
        } else {
            CommentSharePresenter.present(track: track, comment: comment, from: self)
        }
    }
}

extension SongCommentsViewController: CommentListViewDelegate {
    func commentList(_ list: CommentListView, like comment: SongComment) {
        CommentActions.toggleLike(comment) { try await self.content.toggleLike(commentID: $0) }
    }

    func commentList(_ list: CommentListView, share comment: SongComment) { share(comment) }

    func commentList(_ list: CommentListView, openReplies comment: SongComment) { openFloor(comment) }

    func commentListNeedsMore(_ list: CommentListView) {
        Task { await content.loadMore() }
    }

    func commentListRetry(_ list: CommentListView) {
        Task { await content.retry() }
    }
}

/// What a comment's like and copy do, wherever it is listed.
@MainActor
enum CommentActions {
    static func toggleLike(_ comment: SongComment, perform: @escaping (Int) async throws -> Void) {
        guard AccountStore.shared.authenticatedAccountID != nil else {
            ToastCenter.shared.show(String(localized: "登录后可点赞评论"))
            return
        }
        Task {
            do {
                try await perform(comment.id)
            } catch is CancellationError {
                return
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    static func copy(_ comment: SongComment) {
        Platform.copyToPasteboard(string: comment.content)
        ToastCenter.shared.show(String(localized: "评论已复制"))
    }
}

// MARK: - Floor

/// One comment and its replies, oldest first, over the comments list.
@MainActor
final class CommentFloorViewController: NSViewController, CommentListViewDelegate {
    let track: Track
    let content: CommentFloorContent
    var onBack: (() -> Void)?
    var onShare: ((SongComment) -> Void)?

    private let embedded: Bool
    private let list = CommentListView()
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 13, weight: .semibold))
    private var bag = CancellableBag()

    init(track: Track, content: CommentFloorContent, embedded: Bool) {
        self.track = track
        self.content = content
        self.embedded = embedded
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = FlippedView()
        root.wantsLayer = true
        root.setAccessibilityIdentifier("songCommentFloor")
        let background: NSView
        if embedded {
            // The now-playing backdrop shows through; a tint keeps the list
            // beneath from reading through it.
            background = NSView()
            background.wantsLayer = true
            background.layer?.backgroundColor = NSColor(white: 0, alpha: 0.55).cgColor
        } else {
            let effect = NSVisualEffectView()
            effect.material = .windowBackground
            effect.blendingMode = .withinWindow
            effect.state = .active
            background = effect
        }
        let back = IconButton(symbol: "chevron.left", size: 13, side: 28, help: String(localized: "返回"))
        back.symbolWeight = .semibold
        back.tint = .secondaryLabelColor
        back.onPress = { [weak self] in self?.onBack?() }
        list.track = track
        list.fadesEdges = embedded
        list.horizontalInset = 16
        list.hidesReplyQuote = { [weak self] comment in comment.reply?.commentID == self?.content.parent.id }
        list.showsReplyLinks = false
        list.delegate = self
        let divider = NSBox()
        divider.boxType = .separator
        divider.alphaValue = 0.4
        for view in [background, back, titleLabel, divider, list] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            back.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            back.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 4),
            titleLabel.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -16),
            divider.topAnchor.constraint(equalTo: back.bottomAnchor, constant: 10),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            list.topAnchor.constraint(equalTo: divider.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: content) { [weak self] in self?.reload() }.store(in: &bag)
        reload()
    }

    override func cancelOperation(_ sender: Any?) { onBack?() }

    private func reload() {
        titleLabel.stringValue = content.total > 0
            ? String(localized: "回复 (\(content.total))") : String(localized: "回复")
        list.canLike = AccountStore.shared.authenticatedAccountID != nil
        var rows: [CommentListView.Row] = [.comment(content.parent, section: 0)]
        switch content.phase {
        case .idle, .loading:
            rows.append(.footer(.loading))
        case .failed(let message):
            rows.append(.footer(.error(message)))
        case .loaded:
            if content.replies.isEmpty {
                rows.append(.footer(.text(String(localized: "还没有回复"))))
            } else {
                rows.append(.title(String(localized: "全部回复")))
                rows += content.replies.map { .comment($0, section: 1) }
                if content.isLoadingMore {
                    rows.append(.footer(.loading))
                } else if let error = content.loadMoreError {
                    rows.append(.footer(.error(error)))
                } else if !content.hasMore {
                    rows.append(.footer(.end))
                } else {
                    rows.append(.footer(.none))
                }
            }
        }
        list.state = .rows(rows, pending: content.pendingLikes)
    }

    func commentList(_ list: CommentListView, like comment: SongComment) {
        CommentActions.toggleLike(comment) { try await self.content.toggleLike(commentID: $0) }
    }

    func commentList(_ list: CommentListView, share comment: SongComment) { onShare?(comment) }
    func commentList(_ list: CommentListView, openReplies comment: SongComment) {}

    func commentListNeedsMore(_ list: CommentListView) {
        Task { await content.loadMore() }
    }

    func commentListRetry(_ list: CommentListView) {
        Task { await content.retry() }
    }
}

// MARK: - Presenting

@MainActor
enum SongCommentsPresenter {
    static func isAvailable(for track: Track) -> Bool { track.hasPublicComments }

    /// Shows a song's comments as a sheet on `controller` (the main window's
    /// page column by default).
    static func present(track: Track, from controller: NSViewController? = nil) {
        guard isAvailable(for: track) else { return }
        guard let host = controller ?? AppDelegate.shared?.mainWindowController?.shell else { return }
        AppDelegate.shared?.reopenMainWindow()
        host.presentAsSheet(SongCommentsViewController(track: track))
    }
}

/// The SwiftUI sheet's 28pt circular close button (`xmark` on quaternary).
final class CircleCloseButton: PressableControl {
    private let icon = NSImageView()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        icon.image = NSImage.symbol("xmark", pointSize: 12, weight: .semibold)
        icon.contentTintColor = .secondaryLabelColor
        icon.frame = bounds
        icon.imageScaling = .scaleNone
        addSubview(icon)
        layer?.cornerRadius = 14
        setAccessibilityLabel(String(localized: "关闭"))
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28),
            heightAnchor.constraint(equalToConstant: 28),
        ])
        updateFill()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() {
        let quaternary = NSColor.quaternaryLabelColor
        layer?.backgroundColor = resolvedCGColor(quaternary.withAlphaComponent(quaternary.alphaComponent * 0.6))
    }

    override func layout() {
        super.layout()
        icon.frame = bounds
    }
}
#endif
