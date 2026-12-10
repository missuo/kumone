#if os(macOS)
import AppKit
import Combine
import SwiftUI // TRANSITIONAL: `SyncedLoginButtons` is still SwiftUI.

/// The sidebar list (`SidebarView` on macOS): 推荐 / 精选 / 漫游; 我的 (已下载
/// only while signed out); the created playlists with a + to make a new one;
/// the subscribed playlists; and the account chip (or sign-in entries) in a
/// material footer the list scrolls under. Rows are a view-based table with
/// the selection drawn as a rounded fill; playlists have a context menu
/// (播放, 删除歌单 / 取消收藏).
@MainActor
final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var onSelect: ((SidebarItem) -> Void)?

    fileprivate enum Row: Equatable {
        case item(SidebarItem, title: String, icon: String)
        case header(String, showsAdd: Bool)
        case playlist(PlaylistSummary)

        var item: SidebarItem? {
            switch self {
            case .item(let item, _, _): return item
            case .playlist(let playlist): return .playlist(playlist.id)
            case .header: return nil
            }
        }
    }

    private let scrollView = NSScrollView()
    private let tableView = SidebarTableView()
    private let footer = SidebarAccountFooter()
    private var rows: [Row] = []
    private var selection: SidebarItem?
    private var bag = CancellableBag()
    private var account: AccountStore { .shared }

    override func loadView() {
        let view = FlippedView()
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = .zero
        tableView.gridStyleMask = []
        tableView.focusRingType = .none
        tableView.style = .plain
        tableView.usesAutomaticRowHeights = false
        tableView.allowsEmptySelection = true
        let column = NSTableColumn(identifier: .init("main"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu
        tableView.setAccessibilityLabel(String(localized: "边栏"))

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        // Unlike an overlay scroller, never shown (even with a mouse).
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.drawsBackground = false
        view.addSubview(scrollView)
        view.addSubview(footer)
        footer.onLogin = { AppRouter.shared.openLogin() }
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        reloadRows()
        coalescedChanges(of: account) { [weak self] in self?.reloadRows() }
            .store(in: &bag)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let bounds = view.bounds
        let footerHeight = footer.fittingSize.height
        footer.frame = NSRect(x: 0, y: bounds.height - footerHeight, width: bounds.width, height: footerHeight)
        scrollView.frame = bounds
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: footerHeight, right: 0)
        tableView.sizeLastColumnToFit()
    }

    func setSelection(_ item: SidebarItem) {
        selection = item
        tableView.enumerateAvailableRowViews { rowView, row in
            (rowView as? SidebarRowView)?.isChosen = rows.indices.contains(row) && rows[row].item == item
        }
    }

    // MARK: Rows

    private func makeRows() -> [Row] {
        var rows: [Row] = [
            .item(.home, title: String(localized: "推荐"), icon: "house.fill"),
            .item(.explore, title: String(localized: "精选"), icon: "square.grid.2x2.fill"),
            .item(.fm, title: String(localized: "漫游"), icon: "wave.3.right.circle.fill"),
        ]
        let downloaded = Row.item(.downloaded, title: String(localized: "已下载"), icon: "arrow.down.circle.fill")
        let podcasts = Row.item(.podcasts, title: String(localized: "播客"), icon: "mic.fill")
        guard account.hasAuthCookie else {
            rows += [.header(String(localized: "我的"), showsAdd: false), downloaded, podcasts]
            return rows
        }
        rows += [
            .header(String(localized: "我的"), showsAdd: false),
            .item(.likedSongs, title: String(localized: "我喜欢的音乐"), icon: "heart.fill"),
            downloaded,
            .item(.daily, title: String(localized: "每日推荐"), icon: "calendar"),
            .item(.recents, title: String(localized: "最近播放"), icon: "clock.fill"),
            .item(.collections, title: String(localized: "我的收藏"), icon: "star.fill"),
            podcasts,
            .item(.cloud, title: String(localized: "音乐云盘"), icon: "icloud.fill"),
        ]
        let created = account.createdPlaylists
        if !created.isEmpty {
            rows.append(.header(String(localized: "创建的歌单"), showsAdd: true))
            rows += created.map(Row.playlist)
        }
        let subscribed = account.subscribedPlaylists
        if !subscribed.isEmpty {
            rows.append(.header(String(localized: "收藏的歌单"), showsAdd: false))
            rows += subscribed.map(Row.playlist)
        }
        return rows
    }

    private func reloadRows() {
        footer.update(profile: account.profile)
        view.needsLayout = true
        let next = makeRows()
        guard next != rows else { return }
        rows = next
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return 33 }
        return 32
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rowView = SidebarRowView()
        rowView.isPlaylist = { if case .playlist = rows[row] { return true }; return false }()
        rowView.isChosen = rows[row].item != nil && rows[row].item == selection
        return rowView
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .item(_, let title, let icon):
            let cell = tableView.makeView(withIdentifier: SidebarItemCell.identifier, owner: nil) as? SidebarItemCell
                ?? SidebarItemCell()
            cell.configure(title: title, icon: icon)
            return cell
        case .playlist(let playlist):
            let cell = tableView.makeView(withIdentifier: SidebarPlaylistCell.identifier, owner: nil) as? SidebarPlaylistCell
                ?? SidebarPlaylistCell()
            cell.configure(playlist)
            return cell
        case .header(let title, let showsAdd):
            let cell = SidebarHeaderCell()
            cell.configure(title: title, showsAdd: showsAdd)
            cell.onAdd = { [weak self] in self?.createPlaylist() }
            return cell
        }
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard rows.indices.contains(row), let item = rows[row].item else { return }
        onSelect?(item)
    }

    // MARK: Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard rows.indices.contains(row), case .playlist(let playlist) = rows[row] else { return }
        let play = NSMenuItem(title: String(localized: "播放"), action: #selector(playPlaylist(_:)), keyEquivalent: "")
        play.target = self
        play.representedObject = playlist.id
        menu.addItem(play)
        menu.addItem(.separator())
        if playlist.creator?.userId == account.profile?.userId {
            let delete = NSMenuItem(title: String(localized: "删除歌单"), action: #selector(deletePlaylist(_:)), keyEquivalent: "")
            delete.target = self
            delete.representedObject = playlist.id
            menu.addItem(delete)
        } else {
            let unsubscribe = NSMenuItem(title: String(localized: "取消收藏"), action: #selector(unsubscribe(_:)), keyEquivalent: "")
            unsubscribe.target = self
            unsubscribe.representedObject = playlist.id
            menu.addItem(unsubscribe)
        }
    }

    @objc private func playPlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int else { return }
        Task {
            guard let detail = try? await MusicAPI.playlistDetail(id: id) else { return }
            var tracks = detail.playlist.tracks
            if tracks.count < detail.playlist.trackCount {
                let ids = detail.playlist.trackIds.map(\.id)
                if let full = try? await MusicAPI.songDetails(ids: Array(ids.prefix(1000))) {
                    tracks = full.songs
                }
            }
            PlayerService.shared.play(tracks: tracks, source: .playlist(detail.playlist.id))
        }
    }

    @objc private func deletePlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int else { return }
        Task {
            try? await MusicAPI.deletePlaylist(id: id)
            await AccountStore.shared.refreshLibrary()
        }
    }

    @objc private func unsubscribe(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int else { return }
        Task {
            try? await MusicAPI.subscribePlaylist(id: id, subscribe: false)
            await AccountStore.shared.refreshLibrary()
        }
    }

    // MARK: New playlist

    private func createPlaylist() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "新建歌单")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = String(localized: "歌单名称")
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "创建"))
        alert.addButton(withTitle: String(localized: "取消"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return }
            Task {
                do {
                    try await MusicAPI.createPlaylist(name: name, isPrivate: false)
                    await AccountStore.shared.refreshLibrary()
                    ToastCenter.shared.show(String(localized: "歌单已创建"))
                } catch {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            }
        }
    }
}

// MARK: - Table pieces

private final class SidebarTableView: NSTableView {
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }
    // Rows are buttons, not a focusable list.
    override var acceptsFirstResponder: Bool { false }
}

/// Draws the selection: a rounded `.secondary.opacity(0.22)` fill inset like
/// the SwiftUI row (list insets + the row's own padding).
private final class SidebarRowView: NSTableRowView {
    var isChosen = false { didSet { if isChosen != oldValue { needsDisplay = true } } }
    var isPlaylist = false

    override func drawBackground(in dirtyRect: NSRect) {
        guard isChosen else { return }
        let height: CGFloat = isPlaylist ? 30 : 26
        let rect = NSRect(x: 15, y: (bounds.height - height) / 2, width: bounds.width - 15 - 21, height: height)
        NSColor.secondary(0.22).setFill()
        NSBezierPath(roundedRect: rect, xRadius: Theme.Radius.standard, yRadius: Theme.Radius.standard).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {}
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

private final class SidebarItemCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("SidebarItemCell")
    private let icon = NSImageView()
    private let label = NSTextField.label(font: .systemFont(ofSize: 13))

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        icon.contentTintColor = NativeTheme.accent
        icon.imageScaling = .scaleNone
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        addSubview(label)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 52),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -27),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, icon name: String) {
        label.stringValue = title
        icon.image = NSImage.symbol(name, pointSize: 13.5, weight: .regular)
        setAccessibilityLabel(title)
    }
}

private final class SidebarPlaylistCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("SidebarPlaylistCell")
    private let artwork = ArtworkImageView(cornerRadius: 5, glyph: false)
    private let label = NSTextField.label(font: .systemFont(ofSize: 12.5))

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        artwork.animatesReveal = false
        artwork.translatesAutoresizingMaskIntoConstraints = false
        addSubview(artwork)
        addSubview(label)
        NSLayoutConstraint.activate([
            artwork.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 23),
            artwork.centerYAnchor.constraint(equalTo: centerYAnchor),
            artwork.widthAnchor.constraint(equalToConstant: 22),
            artwork.heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: artwork.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -27),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ playlist: PlaylistSummary) {
        label.stringValue = playlist.name
        artwork.url = playlist.coverURL?.resizedImageURL(64)
        setAccessibilityLabel(playlist.name)
    }
}

private final class SidebarHeaderCell: NSTableCellView {
    var onAdd: (() -> Void)?
    private let label = NSTextField.label(font: .systemFont(ofSize: 11, weight: .semibold),
                                          color: .secondaryLabelColor)
    private let addButton = IconButton(symbol: "plus", size: 10, side: 16,
                                       help: String(localized: "新建歌单"))

    init() {
        super.init(frame: .zero)
        addSubview(label)
        addButton.symbolWeight = .semibold
        addButton.tint = .secondaryLabelColor
        addButton.hoverFill = .clear
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.onPress = { [weak self] in self?.onAdd?() }
        addSubview(addButton)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            label.centerYAnchor.constraint(equalTo: topAnchor, constant: 22.5),
            addButton.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            addButton.centerYAnchor.constraint(equalTo: label.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, showsAdd: Bool) {
        label.stringValue = title
        addButton.isHidden = !showsAdd
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }
}

// MARK: - Account footer

/// The material footer: the account chip, or sign-in entries while signed out.
private final class SidebarAccountFooter: NSView {
    var onLogin: (() -> Void)?

    private let material = NSVisualEffectView()
    private let divider = NSBox()
    private let chip = AccountChip()
    private let syncedLogins = CollapsingHostingView(rootView: AnyView(
        SwiftUIBridge.environment(SyncedLoginButtons().frame(maxWidth: .infinity, alignment: .leading))))
    private let loginButton = SidebarLoginButton()
    private var profile: UserProfile?

    init() {
        super.init(frame: .zero)
        material.material = .hudWindow
        material.blendingMode = .withinWindow
        material.state = .active
        addSubview(material)
        divider.boxType = .separator
        divider.alphaValue = 0.35
        addSubview(divider)
        addSubview(chip)

        addSubview(syncedLogins)
        addSubview(loginButton)
        loginButton.onPress = { [weak self] in self?.onLogin?() }
        update(profile: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func update(profile: UserProfile?) {
        self.profile = profile
        chip.isHidden = profile == nil
        loginButton.isHidden = profile != nil
        syncedLogins.alphaValue = profile == nil ? 1 : 0
        if let profile { chip.configure(profile) }
        needsLayout = true
    }

    override var fittingSize: NSSize {
        let content: CGFloat
        if profile != nil {
            content = 6 + AccountChip.height + 6
        } else {
            let synced = syncedLogins.isHidden ? 0 : syncedLogins.fittingSize.height + 8 + 6
            content = synced + loginButton.height
        }
        return NSSize(width: Theme.Layout.sidebarWidth, height: 1 + content)
    }

    override func layout() {
        super.layout()
        material.frame = bounds
        divider.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        chip.frame = NSRect(x: 10, y: 1 + 6, width: bounds.width - 20, height: AccountChip.height)
        let synced = syncedLogins.isHidden || profile != nil ? 0 : syncedLogins.fittingSize.height
        syncedLogins.frame = NSRect(x: 14, y: 1 + 6, width: bounds.width - 28, height: synced)
        let buttonY = 1 + (synced > 0 ? 6 + synced + 8 : 0)
        loginButton.frame = NSRect(x: 0, y: buttonY, width: bounds.width, height: loginButton.height)
    }
}

/// Hides itself while its SwiftUI content is empty (no synced logins), so
/// it takes no spacing in the footer.
private final class CollapsingHostingView: NSHostingView<AnyView> {
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let empty = self.fittingSize.height < 1
            if self.isHidden != empty {
                self.isHidden = empty
                self.superview?.superview?.needsLayout = true
                self.window?.contentViewController?.view.needsLayout = true
            }
        }
    }
}

/// 登录账号: person icon + label, the full footer width.
private final class SidebarLoginButton: PressableControl {
    let height: CGFloat = 10 + 22 + 10
    private let icon = NSImageView()
    private let label = NSTextField.label(String(localized: "登录账号"), font: .systemFont(ofSize: 12.5, weight: .medium))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 0.97
        icon.image = NSImage.symbol("person.crop.circle", pointSize: 18)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        addSubview(label)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityLabel(String(localized: "登录账号"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// Avatar, nickname, 黑胶 VIP and a chevron; hover fill; opens the account card.
private final class AccountChip: PressableControl {
    static let height: CGFloat = 6 + 28 + 6
    private let avatar = AvatarView()
    private let name = NSTextField.label(font: .systemFont(ofSize: 12.5, weight: .medium))
    private let vip = NSTextField.label(String(localized: "黑胶 VIP"), font: .systemFont(ofSize: 9.5, weight: .medium),
                                        color: NativeTheme.accent)
    private let chevron = NSImageView()
    private var profile: UserProfile?
    private var popover: NSPopover?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 1
        pressedOpacity = 1
        layer?.cornerRadius = Theme.Radius.standard
        layer?.cornerCurve = .continuous
        chevron.image = NSImage.symbol("chevron.up.chevron.down", pointSize: 9, weight: .semibold)
        chevron.contentTintColor = .tertiaryLabelColor
        let texts = NSStackView(views: [name, vip])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        for view in [avatar, texts, chevron] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            avatar.centerYAnchor.constraint(equalTo: centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 26),
            avatar.heightAnchor.constraint(equalToConstant: 26),
            texts.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 8),
            texts.centerYAnchor.constraint(equalTo: centerYAnchor),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -8),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        onPress = { [weak self] in self?.togglePopover() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ profile: UserProfile) {
        self.profile = profile
        name.stringValue = profile.nickname
        vip.isHidden = profile.vipType <= 0
        avatar.url = profile.avatarUrl?.resizedImageURL(96)
        setAccessibilityLabel(profile.nickname)
    }

    override func hoverDidChange() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(MacMotion.quick.duration)
        layer?.backgroundColor = resolvedCGColor(isHovering ? .primary(0.06) : .clear)
        CATransaction.commit()
    }

    private func togglePopover() {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let profile else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        let card = AccountCardViewController(profile: profile, avatarURL: avatar.url)
        card.onDone = { [weak popover] in popover?.performClose(nil) }
        popover.contentViewController = card
        popover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
        self.popover = popover
    }
}

/// A circular avatar from `ImageCache`, or the person glyph.
final class AvatarView: NSView {
    var url: URL? {
        didSet { if url != oldValue { load() } }
    }
    private let imageView = ArtworkImageView(frame: .zero)
    private let glyph = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageView.isCircular = true
        imageView.showsPlaceholderGlyph = false
        imageView.animatesReveal = false
        glyph.contentTintColor = .tertiaryLabelColor
        glyph.imageScaling = .scaleProportionallyUpOrDown
        addSubview(glyph)
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        imageView.frame = bounds
        glyph.frame = bounds
        glyph.image = NSImage.symbol("person.crop.circle.fill", pointSize: max(8, bounds.height - 2))
    }

    private func load() {
        imageView.url = url
        imageView.isHidden = url == nil
        glyph.isHidden = url != nil
    }
}

/// The account popover: avatar, name, VIP, signature and 退出登录.
private final class AccountCardViewController: NSViewController {
    var onDone: (() -> Void)?
    private let profile: UserProfile
    private let avatarURL: URL?

    init(profile: UserProfile, avatarURL: URL?) {
        self.profile = profile
        self.avatarURL = avatarURL
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let avatar = AvatarView()
        avatar.url = avatarURL
        avatar.wantsLayer = true
        avatar.shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.15)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            return shadow
        }()
        avatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 56),
            avatar.heightAnchor.constraint(equalToConstant: 56),
        ])

        let name = NSTextField.label(profile.nickname, font: .systemFont(ofSize: 14, weight: .semibold))
        let nameRow = NSStackView(views: [name])
        nameRow.spacing = 6
        if profile.vipType > 0 { nameRow.addArrangedSubview(BadgeLabel(.vip)) }
        let texts = NSStackView(views: [nameRow])
        texts.orientation = .vertical
        texts.spacing = 3
        if let signature = profile.signature, !signature.isEmpty {
            let label = NSTextField.label(signature, font: .systemFont(ofSize: 11), color: .secondaryLabelColor, lines: 2)
            label.alignment = .center
            label.preferredMaxLayoutWidth = 188
            texts.addArrangedSubview(label)
        }
        let divider = NSBox()
        divider.boxType = .separator
        divider.alphaValue = 0.4
        let logout = LogoutButton()
        logout.onPress = { [weak self] in
            Task { @MainActor in
                do {
                    try await AccountStore.shared.logout()
                    self?.onDone?()
                } catch {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            }
        }

        let stack = NSStackView(views: [avatar, texts, divider, logout])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: 220),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            logout.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
        ])
        view = stack
    }
}

/// 退出登录: accent text on a 0.1 accent capsule.
private final class LogoutButton: PressableControl {
    private let label = NSTextField.label(String(localized: "退出登录"),
                                          font: .systemFont(ofSize: 12.5, weight: .medium),
                                          color: NativeTheme.accent)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.backgroundColor = NativeTheme.accent.withAlphaComponent(0.1).cgColor
        layer?.cornerCurve = .continuous
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalTo: label.heightAnchor, constant: 14),
        ])
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityLabel(String(localized: "退出登录"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }
}
#endif
