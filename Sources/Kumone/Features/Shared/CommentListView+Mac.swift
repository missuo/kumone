#if os(macOS)
import AppKit

@MainActor
protocol CommentListViewDelegate: AnyObject {
    func commentList(_ list: CommentListView, like comment: SongComment)
    func commentList(_ list: CommentListView, share comment: SongComment)
    func commentList(_ list: CommentListView, openReplies comment: SongComment)
    func commentListNeedsMore(_ list: CommentListView)
    func commentListRetry(_ list: CommentListView)
}

/// The scrolling list of comments (`SongCommentsList`): section titles,
/// comment rows and a footer, plus the loading, error and empty states.
/// Rows self-size; a new page inserts rows and a like reloads only its row.
@MainActor
final class CommentListView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    enum Footer: Equatable {
        case none, loading, end
        case error(String)
        case text(String)
    }

    enum Row: Equatable {
        case title(String)
        case comment(SongComment, section: Int)
        case footer(Footer)

        var id: String {
            switch self {
            case .title(let text): return "t:" + text
            case .comment(let comment, let section): return "c:\(section):\(comment.id)"
            case .footer: return "f"
            }
        }
    }

    enum State: Equatable {
        case loading
        case failed(String)
        case empty
        case rows([Row], pending: Set<Int>)
    }

    weak var delegate: CommentListViewDelegate?
    var track: Track?
    var canLike = false {
        didSet { if canLike != oldValue { tableView.reloadData() } }
    }
    var horizontalInset: CGFloat = 16
    /// The now-playing column fades the list into its top and bottom edges.
    var fadesEdges = false { didSet { needsLayout = true } }
    /// Replies inside a thread need no "回复 @…" quote for the thread's comment.
    var hidesReplyQuote: ((SongComment) -> Bool)?
    /// Inside a thread the "N 条回复" links are not shown.
    var showsReplyLinks = true

    var state: State = .loading {
        didSet { apply(old: oldValue) }
    }

    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let spinner = NSProgressIndicator()
    private let placeholder = StatePlaceholderView()
    private let fade = CAGradientLayer()
    private var rows: [Row] = []
    private var pending: Set<Int> = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let column = NSTableColumn(identifier: .init("comment"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.usesAutomaticRowHeights = true
        tableView.intercellSpacing = .zero
        tableView.selectionHighlightStyle = .none
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.style = .plain
        tableView.gridStyleMask = []
        tableView.dataSource = self
        tableView.delegate = self
        tableView.setAccessibilityIdentifier("songCommentsList")
        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        addPinned(scrollView)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.onRetry = { [weak self] in
            guard let self else { return }
            self.delegate?.commentListRetry(self)
        }
        addSubview(placeholder)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            placeholder.centerXAnchor.constraint(equalTo: centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: centerYAnchor),
            placeholder.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -80),
        ])
        apply(old: .empty)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard fadesEdges else {
            layer?.mask = nil
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        // Bottom-up layer coordinates: 0 is the bottom edge.
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.locations = [0, 0.06, 0.97, 1]
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.mask = fade
        CATransaction.commit()
    }

    func scrollToTop() {
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: Updates

    private func apply(old: State) {
        switch state {
        case .loading:
            spinner.startAnimation(nil)
            placeholder.isHidden = true
            scrollView.isHidden = true
            setRows([], pending: [])
        case .failed(let message):
            spinner.stopAnimation(nil)
            placeholder.showError(message)
            placeholder.isHidden = false
            scrollView.isHidden = true
            setRows([], pending: [])
        case .empty:
            spinner.stopAnimation(nil)
            placeholder.showEmpty(icon: "text.bubble", title: String(localized: "还没有评论"))
            placeholder.isHidden = false
            scrollView.isHidden = true
            setRows([], pending: [])
        case .rows(let newRows, let newPending):
            spinner.stopAnimation(nil)
            placeholder.isHidden = true
            scrollView.isHidden = false
            setRows(newRows, pending: newPending)
        }
    }

    private func setRows(_ newRows: [Row], pending newPending: Set<Int>) {
        let oldRows = rows
        let oldPending = pending
        rows = newRows
        pending = newPending
        guard !oldRows.isEmpty, !newRows.isEmpty else {
            tableView.reloadData()
            return
        }
        // Common prefix by identity: reload what changed there, then swap the tail.
        var prefix = 0
        while prefix < oldRows.count, prefix < newRows.count, oldRows[prefix].id == newRows[prefix].id { prefix += 1 }
        if prefix == 0 {
            tableView.reloadData()
            return
        }
        tableView.beginUpdates()
        if prefix < oldRows.count {
            tableView.removeRows(at: IndexSet(prefix..<oldRows.count), withAnimation: [])
        }
        if prefix < newRows.count {
            tableView.insertRows(at: IndexSet(prefix..<newRows.count), withAnimation: [])
        }
        tableView.endUpdates()
        let changed = IndexSet((0..<prefix).filter { index in
            if oldRows[index] != newRows[index] { return true }
            if case .comment(let comment, _) = newRows[index] {
                return oldPending.contains(comment.id) != newPending.contains(comment.id)
            }
            return false
        })
        if !changed.isEmpty {
            tableView.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: 0))
            tableView.noteHeightOfRows(withIndexesChanged: changed)
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        if row >= rows.count - 3, case .footer(.none) = rows.last {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.delegate?.commentListNeedsMore(self)
            }
        }
        switch rows[row] {
        case .title(let text):
            let cell = tableView.makeView(withIdentifier: CommentTitleCell.identifier, owner: nil) as? CommentTitleCell
                ?? CommentTitleCell()
            cell.configure(text, inset: horizontalInset)
            return cell
        case .comment(let comment, _):
            let cell = tableView.makeView(withIdentifier: CommentRowCell.identifier, owner: nil) as? CommentRowCell
                ?? CommentRowCell()
            cell.configure(comment, canLike: canLike, isPending: pending.contains(comment.id),
                           hidesQuote: hidesReplyQuote?(comment) ?? false, showsReplies: showsReplyLinks,
                           inset: horizontalInset)
            cell.onLike = { [weak self] in
                guard let self else { return }
                self.delegate?.commentList(self, like: comment)
            }
            cell.onShare = { [weak self] in
                guard let self else { return }
                self.delegate?.commentList(self, share: comment)
            }
            cell.onReplies = { [weak self] in
                guard let self else { return }
                self.delegate?.commentList(self, openReplies: comment)
            }
            return cell
        case .footer(let footer):
            let cell = tableView.makeView(withIdentifier: CommentFooterCell.identifier, owner: nil) as? CommentFooterCell
                ?? CommentFooterCell()
            cell.configure(footer)
            cell.onRetry = { [weak self] in
                guard let self else { return }
                self.delegate?.commentListRetry(self)
            }
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
}

// MARK: - Cells

private final class CommentTitleCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("CommentTitleCell")
    private let label = NSTextField.label(font: .systemFont(ofSize: 13, weight: .semibold), color: .secondaryLabelColor)
    private var leading: NSLayoutConstraint!

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        addSubview(label)
        leading = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)
        NSLayoutConstraint.activate([
            leading,
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        label.setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ text: String, inset: CGFloat) {
        label.stringValue = text
        leading.constant = inset
    }
}

/// `SongCommentRow`: avatar, name and time/location, like button, the
/// comment (selectable), the quoted reply, and the thread's reply count.
private final class CommentRowCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("CommentRowCell")
    static let avatarSize: CGFloat = 34

    var onLike: (() -> Void)?
    var onShare: (() -> Void)?
    var onReplies: (() -> Void)?

    private let avatar = ArtworkImageView(frame: .zero)
    private let nameLabel = NSTextField.label(font: .systemFont(ofSize: 12.5, weight: .medium))
    private let metaLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .tertiaryLabelColor)
    private let likeButton = PressableControl()
    private let likeIcon = NSImageView()
    private let likeCount = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium))
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let replyBox = NSView()
    private let replyLabel = NSTextField(wrappingLabelWithString: "")
    private let repliesButton = PressableControl()
    private let repliesLabel = NSTextField.label(font: .systemFont(ofSize: 12, weight: .medium), color: NativeTheme.accent)
    private let divider = NSBox()
    private let content = NSStackView()
    private var leading: NSLayoutConstraint!
    private var trailing: NSLayoutConstraint!
    private var comment: SongComment?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        avatar.isCircular = true
        avatar.animatesReveal = false
        avatar.placeholderSymbol = "person.fill"
        avatar.placeholderSymbolSize = 14
        avatar.translatesAutoresizingMaskIntoConstraints = false

        bodyLabel.font = .systemFont(ofSize: 13.5)
        bodyLabel.textColor = .labelColor
        bodyLabel.isSelectable = true
        bodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        replyLabel.font = .systemFont(ofSize: 12.5)
        replyLabel.textColor = .secondaryLabelColor
        replyLabel.isSelectable = true
        replyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        replyBox.wantsLayer = true
        replyBox.layer?.cornerRadius = Theme.Radius.small
        replyBox.layer?.cornerCurve = .continuous
        replyLabel.translatesAutoresizingMaskIntoConstraints = false
        replyBox.addSubview(replyLabel)
        NSLayoutConstraint.activate([
            replyLabel.leadingAnchor.constraint(equalTo: replyBox.leadingAnchor, constant: 10),
            replyLabel.trailingAnchor.constraint(equalTo: replyBox.trailingAnchor, constant: -10),
            replyLabel.topAnchor.constraint(equalTo: replyBox.topAnchor, constant: 7),
            replyLabel.bottomAnchor.constraint(equalTo: replyBox.bottomAnchor, constant: -7),
        ])

        likeIcon.imageScaling = .scaleNone
        let likeStack = NSStackView(views: [likeIcon, likeCount])
        likeStack.spacing = 3
        likeStack.translatesAutoresizingMaskIntoConstraints = false
        likeButton.addSubview(likeStack)
        likeButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            likeStack.leadingAnchor.constraint(equalTo: likeButton.leadingAnchor, constant: 2),
            likeStack.trailingAnchor.constraint(equalTo: likeButton.trailingAnchor, constant: -2),
            likeStack.topAnchor.constraint(equalTo: likeButton.topAnchor, constant: 4),
            likeStack.bottomAnchor.constraint(equalTo: likeButton.bottomAnchor, constant: -4),
        ])
        likeButton.onPress = { [weak self] in self?.onLike?() }
        likeButton.setAccessibilityIdentifier("songCommentLikeButton")

        let chevron = NSImageView(image: NSImage.symbol("chevron.right", pointSize: 10, weight: .semibold) ?? NSImage())
        chevron.contentTintColor = NativeTheme.accent
        let repliesStack = NSStackView(views: [repliesLabel, chevron])
        repliesStack.spacing = 2
        repliesStack.translatesAutoresizingMaskIntoConstraints = false
        repliesButton.addSubview(repliesStack)
        NSLayoutConstraint.activate([
            repliesStack.leadingAnchor.constraint(equalTo: repliesButton.leadingAnchor),
            repliesStack.trailingAnchor.constraint(equalTo: repliesButton.trailingAnchor),
            repliesStack.topAnchor.constraint(equalTo: repliesButton.topAnchor, constant: 1),
            repliesStack.bottomAnchor.constraint(equalTo: repliesButton.bottomAnchor, constant: -1),
        ])
        repliesButton.pressScale = 1
        repliesButton.onPress = { [weak self] in self?.onReplies?() }

        let names = NSStackView(views: [nameLabel, metaLabel])
        names.orientation = .vertical
        names.alignment = .leading
        names.spacing = 2
        names.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let top = NSStackView(views: [names, spacer, likeButton])
        top.alignment = .top
        top.spacing = 8
        top.distribution = .fill
        names.setHuggingPriority(.defaultLow, for: .horizontal)
        likeButton.setContentHuggingPriority(.required, for: .horizontal)
        likeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        top.setHuggingPriority(.defaultLow, for: .horizontal)

        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 6
        content.setViews([top, bodyLabel, replyBox, repliesButton], in: .top)
        content.translatesAutoresizingMaskIntoConstraints = false
        divider.boxType = .separator
        divider.alphaValue = 0.5
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(avatar)
        addSubview(content)
        addSubview(divider)
        leading = avatar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)
        trailing = content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        NSLayoutConstraint.activate([
            leading,
            avatar.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            avatar.widthAnchor.constraint(equalToConstant: Self.avatarSize),
            avatar.heightAnchor.constraint(equalToConstant: Self.avatarSize),
            content.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            trailing,
            content.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            bottomAnchor.constraint(greaterThanOrEqualTo: avatar.bottomAnchor, constant: 10),
            top.widthAnchor.constraint(equalTo: content.widthAnchor),
            bodyLabel.widthAnchor.constraint(equalTo: content.widthAnchor),
            replyBox.widthAnchor.constraint(equalTo: content.widthAnchor),
            divider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityIdentifier("songCommentRow")
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ comment: SongComment, canLike: Bool, isPending: Bool, hidesQuote: Bool, showsReplies: Bool,
                   inset: CGFloat) {
        self.comment = comment
        leading.constant = inset
        trailing.constant = -inset
        avatar.url = comment.avatarURL?.resizedImageURL(96)
        nameLabel.stringValue = comment.nickname.isEmpty ? String(localized: "匿名用户") : comment.nickname
        let meta = Self.metadata(comment)
        metaLabel.stringValue = meta
        metaLabel.isHidden = meta.isEmpty
        bodyLabel.stringValue = comment.content
        if let reply = comment.reply, !hidesQuote {
            replyLabel.stringValue = reply.content.map { String(localized: "回复 @\(reply.nickname)：\($0)") }
                ?? String(localized: "回复 @\(reply.nickname)")
            replyBox.isHidden = false
        } else {
            replyBox.isHidden = true
        }
        repliesLabel.stringValue = String(localized: "\(comment.replyCount) 条回复")
        repliesButton.isHidden = comment.replyCount <= 0 || !showsReplies
        let liked = comment.liked
        likeIcon.image = NSImage.symbol(liked ? "hand.thumbsup.fill" : "hand.thumbsup", pointSize: 11.5, weight: .medium)
        let tint: NSColor = liked ? NativeTheme.accent : .secondaryLabelColor
        likeIcon.contentTintColor = tint
        likeCount.textColor = tint
        likeCount.stringValue = comment.likedCount > 0 ? Formatters.playCount(comment.likedCount) : ""
        likeCount.isHidden = comment.likedCount <= 0
        likeButton.isEnabled = canLike && !isPending
        likeButton.alphaValue = canLike ? 1 : 0.7
        likeButton.setAccessibilityLabel(liked ? String(localized: "取消点赞") : String(localized: "点赞"))
        likeButton.setAccessibilityValue(String(comment.likedCount))
        setAccessibilityLabel("\(nameLabel.stringValue): \(comment.content)")
    }

    /// Signed-out rows still show the like count; the button explains itself
    /// with a toast instead of staying silent.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === likeButton || hit?.isDescendant(of: likeButton) == true, !likeButton.isEnabled,
           AccountStore.shared.authenticatedAccountID == nil {
            return self
        }
        return hit
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if likeButton.frame.contains(likeButton.superview?.convert(point, from: self) ?? point), !likeButton.isEnabled,
           AccountStore.shared.authenticatedAccountID == nil {
            ToastCenter.shared.show(String(localized: "登录后可点赞评论"))
            return
        }
        super.mouseDown(with: event)
    }

    static func metadata(_ comment: SongComment) -> String {
        var parts: [String] = []
        if let time = comment.time {
            parts.append(time.formatted(.relative(presentation: .named)))
        }
        if let location = comment.ipLocation {
            parts.append(String(localized: "来自 \(location)"))
        }
        return parts.joined(separator: " · ")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let quaternary = NSColor.quaternaryLabelColor
        replyBox.layer?.backgroundColor = resolvedCGColor(quaternary.withAlphaComponent(quaternary.alphaComponent * 0.45))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let comment else { return nil }
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: String(localized: "分享评论")) { [weak self] in self?.onShare?() })
        menu.addItem(ClosureMenuItem(title: String(localized: "复制评论")) { CommentActions.copy(comment) })
        if comment.replyCount > 0, !repliesButton.isHidden {
            menu.addItem(ClosureMenuItem(title: String(localized: "查看回复")) { [weak self] in self?.onReplies?() })
        }
        return menu
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [NSAccessibilityCustomAction(name: String(localized: "分享评论")) { [weak self] in
            self?.onShare?()
            return true
        }]
    }
}

private final class CommentFooterCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("CommentFooterCell")
    var onRetry: (() -> Void)?

    private let spinner = NSProgressIndicator()
    private let label = NSTextField(wrappingLabelWithString: "")
    private let retry = NSButton(title: String(localized: "重试"), target: nil, action: nil)
    private let stack = NSStackView()
    private var height: NSLayoutConstraint!

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        spinner.style = .spinning
        spinner.controlSize = .small
        label.font = .preferredFont(forTextStyle: .footnote)
        label.alignment = .center
        label.isSelectable = false
        retry.controlSize = .small
        retry.bezelStyle = .push
        retry.target = self
        retry.action = #selector(retryPressed)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.setViews([spinner, label, retry], in: .top)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        height = heightAnchor.constraint(greaterThanOrEqualToConstant: 1)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            height,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ footer: CommentListView.Footer) {
        spinner.isHidden = footer != .loading
        if footer == .loading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        retry.isHidden = true
        label.isHidden = false
        switch footer {
        case .none, .loading:
            label.isHidden = true
        case .end:
            label.stringValue = String(localized: "没有更多评论了")
            label.textColor = .tertiaryLabelColor
        case .text(let text):
            label.stringValue = text
            label.textColor = .tertiaryLabelColor
        case .error(let message):
            label.stringValue = message
            label.textColor = .secondaryLabelColor
            retry.isHidden = false
        }
        stack.isHidden = footer == .none
    }

    @objc private func retryPressed() { onRetry?() }
}

/// `ErrorStateView` / `EmptyStateView`: a 40pt symbol, a headline, a line
/// of text, and 重试 for errors.
final class StatePlaceholderView: NSView {
    var onRetry: (() -> Void)?

    private let icon = NSImageView()
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 13, weight: .bold))
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let retry = NSButton(title: String(localized: "重试"), target: nil, action: nil)
    private let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.contentTintColor = .tertiaryLabelColor
        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.alignment = .center
        messageLabel.isSelectable = false
        retry.bezelStyle = .push
        retry.bezelColor = NativeTheme.accent
        retry.keyEquivalent = "\r"
        retry.target = self
        retry.action = #selector(retryPressed)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setViews([icon, titleLabel, messageLabel, retry], in: .top)
        addPinned(stack)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func showError(_ message: String) {
        icon.image = NSImage.symbol("wifi.exclamationmark", pointSize: 40)
        titleLabel.stringValue = String(localized: "加载失败")
        messageLabel.stringValue = message
        messageLabel.isHidden = false
        retry.isHidden = false
    }

    func showEmpty(icon symbol: String, title: String, subtitle: String? = nil) {
        icon.image = NSImage.symbol(symbol, pointSize: 40)
        titleLabel.stringValue = title
        messageLabel.stringValue = subtitle ?? ""
        messageLabel.isHidden = subtitle == nil
        retry.isHidden = true
    }

    @objc private func retryPressed() { onRetry?() }
}
#endif
