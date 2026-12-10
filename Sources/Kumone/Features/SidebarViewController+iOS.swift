#if os(iOS)
import Combine
import SwiftUI
import UIKit

/// The iPad sidebar: browse entries, the user's library and playlists, and a
/// footer with the account plus Search and Settings (iPad has no tab bar to
/// carry them, #59/#67).
final class SidebarViewController: UIViewController, UICollectionViewDelegate {
    private enum Section: Hashable {
        case browse, mine, created, subscribed
    }

    private enum Item: Hashable {
        case entry(SidebarItem)
        case playlist(id: Int, section: Section)
    }

    /// Reports a new selection (also when the same item is picked again).
    var onSelect: ((SidebarItem) -> Void)?

    private(set) var selection: SidebarItem
    private let account = AccountStore.shared
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var playlists: [Int: PlaylistSummary] = [:]
    private let footer = SidebarFooterView()
    private var bag = CancellableBag()

    init(selection: SidebarItem) {
        self.selection = selection
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = UICollectionLayoutListConfiguration(appearance: .sidebar)
            config.backgroundColor = .clear
            config.showsSeparators = false
            let section = self?.dataSource?.sectionIdentifier(for: index)
            config.headerMode = section == .browse || section == nil ? .none : .supplementary
            let layoutSection = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            layoutSection.contentInsets.leading = 12
            layoutSection.contentInsets.trailing = 12
            return layoutSection
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.showsVerticalScrollIndicator = false
        view.addPinnedSubview(collectionView)

        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.onSearch = { [weak self] in self?.select(.search) }
        footer.onSettings = { AppRouter.shared.presentSettings() }
        footer.presenter = self
        view.addSubview(footer)
        NSLayoutConstraint.activate([
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        configureDataSource()
        applySnapshot(animated: false)
        coalescedChanges(of: account) { [weak self] in self?.applySnapshot(animated: true) }.store(in: &bag)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Rows scroll under the material footer like the SwiftUI safe-area inset.
        let footerHeight = view.bounds.maxY - footer.frame.minY - view.safeAreaInsets.bottom
        if collectionView.contentInset.bottom != footerHeight {
            collectionView.contentInset.bottom = footerHeight
            collectionView.verticalScrollIndicatorInsets.bottom = footerHeight
        }
    }

    func select(_ item: SidebarItem) {
        selection = item
        updateSelectionHighlight()
        onSelect?(item)
    }

    // MARK: Data

    private func applySnapshot(animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.browse, .mine])
        snapshot.appendItems([.entry(.home), .entry(.explore), .entry(.fm)], toSection: .browse)
        var lookup: [Int: PlaylistSummary] = [:]
        if account.hasAuthCookie {
            snapshot.appendItems([.entry(.likedSongs), .entry(.downloaded), .entry(.daily), .entry(.recents),
                                  .entry(.collections), .entry(.podcasts), .entry(.cloud)], toSection: .mine)
            let created = account.createdPlaylists
            if !created.isEmpty {
                snapshot.appendSections([.created])
                snapshot.appendItems(created.map { .playlist(id: $0.id, section: .created) }, toSection: .created)
            }
            let subscribed = account.subscribedPlaylists
            if !subscribed.isEmpty {
                snapshot.appendSections([.subscribed])
                snapshot.appendItems(subscribed.map { .playlist(id: $0.id, section: .subscribed) }, toSection: .subscribed)
            }
            for playlist in created + subscribed { lookup[playlist.id] = playlist }
        } else {
            snapshot.appendItems([.entry(.downloaded), .entry(.podcasts)], toSection: .mine)
        }
        let previous = dataSource.snapshot()
        let changed = lookup.filter { playlists[$0.key] != nil && playlists[$0.key] != $0.value }.keys
        playlists = lookup
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { item in
            guard previous.indexOfItem(item) != nil, case .playlist(let id, _) = item else { return false }
            return changed.contains(id)
        })
        dataSource.apply(snapshot, animatingDifferences: animated && view.window != nil)
        updateSelectionHighlight()
    }

    private func sidebarItem(for item: Item) -> SidebarItem {
        switch item {
        case .entry(let entry): return entry
        case .playlist(let id, _): return .playlist(id)
        }
    }

    private func updateSelectionHighlight() {
        guard let collectionView else { return }
        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell),
                  let item = dataSource.itemIdentifier(for: indexPath) else { continue }
            (cell as? SidebarRowCell)?.isCurrent = sidebarItem(for: item) == selection
        }
    }

    private func configureDataSource() {
        let entryRow = UICollectionView.CellRegistration<SidebarRowCell, Item> { [weak self] cell, _, item in
            guard let self, case .entry(let entry) = item else { return }
            let (title, icon) = Self.entryRow(entry)
            cell.showEntry(title: title, icon: icon)
            cell.isCurrent = entry == selection
        }
        let playlistRow = UICollectionView.CellRegistration<SidebarRowCell, Item> { [weak self] cell, _, item in
            guard let self, case .playlist(let id, _) = item, let playlist = playlists[id] else { return }
            cell.showPlaylist(playlist)
            cell.isCurrent = selection == .playlist(id)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .entry:
                return collectionView.dequeueConfiguredReusableCell(using: entryRow, for: indexPath, item: item)
            case .playlist:
                return collectionView.dequeueConfiguredReusableCell(using: playlistRow, for: indexPath, item: item)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] cell, _, indexPath in
            guard let self, let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.sidebarHeader()
            switch section {
            case .mine: content.text = String(localized: "我的")
            case .created: content.text = String(localized: "创建的歌单")
            case .subscribed: content.text = String(localized: "收藏的歌单")
            case .browse: content.text = nil
            }
            cell.contentConfiguration = content
            if section == .created {
                let button = UIButton(type: .system)
                button.setImage(UIImage(systemName: "plus",
                                        withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)),
                                for: .normal)
                button.tintColor = .secondaryLabel
                button.accessibilityLabel = String(localized: "新建歌单")
                button.frame = CGRect(x: 0, y: 0, width: 28, height: 28)
                button.addAction(UIAction { [weak self] _ in self?.promptNewPlaylist() }, for: .touchUpInside)
                cell.accessories = [.customView(configuration: .init(customView: button, placement: .trailing()))]
            } else {
                cell.accessories = []
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private static func entryRow(_ item: SidebarItem) -> (String, String) {
        switch item {
        case .home: return (String(localized: "推荐"), "house.fill")
        case .explore: return (String(localized: "精选"), "square.grid.2x2.fill")
        case .fm: return (String(localized: "漫游"), "wave.3.right.circle.fill")
        case .likedSongs: return (String(localized: "我喜欢的音乐"), "heart.fill")
        case .downloaded: return (String(localized: "已下载"), "arrow.down.circle.fill")
        case .daily: return (String(localized: "每日推荐"), "calendar")
        case .recents: return (String(localized: "最近播放"), "clock.fill")
        case .collections: return (String(localized: "我的收藏"), "star.fill")
        case .podcasts: return (String(localized: "播客"), "mic.fill")
        case .cloud: return (String(localized: "音乐云盘"), "icloud.fill")
        case .search: return (String(localized: "搜索"), "magnifyingglass")
        case .playlist: return ("", "music.note.list")
        }
    }

    // MARK: Interaction

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool { true }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        select(sidebarItem(for: item))
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              case .playlist(let id, _) = dataSource.itemIdentifier(for: indexPath),
              let playlist = playlists[id] else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let play = UIAction(title: String(localized: "播放")) { _ in
                Task {
                    if let detail = try? await MusicAPI.playlistDetail(id: playlist.id) {
                        await Self.play(detail)
                    }
                }
            }
            let manage: UIAction
            if playlist.creator?.userId == account.profile?.userId {
                manage = UIAction(title: String(localized: "删除歌单"), attributes: .destructive) { [weak self] _ in
                    Task {
                        try? await MusicAPI.deletePlaylist(id: playlist.id)
                        await self?.account.refreshLibrary()
                    }
                }
            } else {
                manage = UIAction(title: String(localized: "取消收藏")) { [weak self] _ in
                    Task {
                        try? await MusicAPI.subscribePlaylist(id: playlist.id, subscribe: false)
                        await self?.account.refreshLibrary()
                    }
                }
            }
            return UIMenu(children: [play, UIMenu(options: .displayInline, children: [manage])])
        }
    }

    private static func play(_ detail: MusicAPI.PlaylistDetailResponse) async {
        var tracks = detail.playlist.tracks
        if tracks.count < detail.playlist.trackCount {
            let ids = detail.playlist.trackIds.map(\.id)
            if let full = try? await MusicAPI.songDetails(ids: Array(ids.prefix(1000))) {
                tracks = full.songs
            }
        }
        PlayerService.shared.play(tracks: tracks, source: .playlist(detail.playlist.id))
    }

    private func promptNewPlaylist() {
        let alert = UIAlertController(title: String(localized: "新建歌单"), message: nil, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = String(localized: "歌单名称") }
        alert.addAction(UIAlertAction(title: String(localized: "创建"), style: .default) { [weak alert, weak self] _ in
            let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !name.isEmpty, let self else { return }
            Task {
                do {
                    try await MusicAPI.createPlaylist(name: name, isPrivate: false)
                    await self.account.refreshLibrary()
                    ToastCenter.shared.show(String(localized: "歌单已创建"))
                } catch {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            }
        })
        alert.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel))
        present(alert, animated: true)
    }
}

// MARK: - Rows

/// A sidebar row: accent icon + label, or a 22pt playlist cover + 12.5pt
/// name; the current page gets a soft rounded highlight (not the system tint).
private final class SidebarRowCell: UICollectionViewListCell {
    private let cover = ArtworkImageView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var iconWidth: NSLayoutConstraint!

    var isCurrent = false {
        didSet { if isCurrent != oldValue { setNeedsUpdateConfiguration() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        iconView.contentMode = .center
        iconView.tintColor = NativeTheme.accent
        cover.shape = .rounded(5)
        cover.placeholderSymbolPointSize = 9
        cover.animatesReveal = false
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        let row = UIStackView(arrangedSubviews: [iconView, cover, titleLabel])
        row.alignment = .center
        row.spacing = 7
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        iconWidth = iconView.widthAnchor.constraint(equalToConstant: 22)
        NSLayoutConstraint.activate([
            iconWidth,
            cover.widthAnchor.constraint(equalToConstant: 22),
            cover.heightAnchor.constraint(equalToConstant: 22),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            contentView.heightAnchor.constraint(greaterThanOrEqualTo: row.heightAnchor, constant: 10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func showEntry(title: String, icon: String) {
        iconView.isHidden = false
        cover.isHidden = true
        iconView.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .large))
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.text = title
        accessibilityLabel = title
    }

    func showPlaylist(_ playlist: PlaylistSummary) {
        iconView.isHidden = true
        cover.isHidden = false
        cover.setURL(playlist.coverURL?.resizedImageURL(64))
        titleLabel.font = .systemFont(ofSize: 12.5)
        titleLabel.adjustsFontForContentSizeCategory = false
        titleLabel.text = playlist.name
        accessibilityLabel = playlist.name
    }

    override func updateConfiguration(using state: UICellConfigurationState) {
        var background = UIBackgroundConfiguration.clear()
        background.cornerRadius = Theme.Radius.standard
        // The SwiftUI rows drew a text-height highlight (5pt vertical padding),
        // not a full-height cell.
        background.backgroundInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)
        if isCurrent {
            background.backgroundColor = UIColor.secondaryLabel.withAlphaComponent(0.22)
        } else if state.isHighlighted {
            background.backgroundColor = UIColor.label.withAlphaComponent(0.06)
        }
        backgroundConfiguration = background
        accessibilityTraits = isCurrent ? [.button, .selected] : .button
    }
}

// MARK: - Footer

/// Account chip (or login entry), Search and Settings over a material bar.
private final class SidebarFooterView: UIView {
    var onSearch: (() -> Void)?
    var onSettings: (() -> Void)?
    weak var presenter: UIViewController?

    private let account = AccountStore.shared
    private let sync = SyncService.shared
    private let accountSlot = UIStackView()
    private let chip = AccountChipButton()
    private let loginButton = UIButton(type: .custom)
    private var syncedLoginsHost: UIHostingController<AnyView>?
    private var bag = CancellableBag()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        addPinnedSubview(blur)
        let divider = UIView()
        divider.backgroundColor = UIColor.separator.withAlphaComponent(0.35)
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)

        var login = UIButton.Configuration.plain()
        login.image = UIImage(systemName: "person.crop.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
        login.imagePadding = 8
        login.baseForegroundColor = .label
        login.attributedTitle = AttributedString(String(localized: "登录账号"),
                                                 attributes: .init([.font: UIFont.systemFont(ofSize: 12.5, weight: .medium)]))
        login.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        loginButton.configuration = login
        loginButton.configurationUpdateHandler = { button in
            button.configuration?.imageColorTransformer = UIConfigurationColorTransformer { _ in .secondaryLabel }
        }
        loginButton.contentHorizontalAlignment = .leading
        loginButton.addAction(UIAction { _ in AppRouter.shared.openLogin() }, for: .touchUpInside)
        chip.addAction(UIAction { [weak self] _ in self?.showAccountCard() }, for: .touchUpInside)

        accountSlot.axis = .vertical
        accountSlot.spacing = 8
        accountSlot.alignment = .fill

        let search = Self.iconButton("magnifyingglass", label: String(localized: "搜索"))
        search.addAction(UIAction { [weak self] _ in self?.onSearch?() }, for: .touchUpInside)
        let settings = Self.iconButton("gearshape", label: String(localized: "设置"))
        settings.addAction(UIAction { [weak self] _ in self?.onSettings?() }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [accountSlot, search, settings])
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
            search.widthAnchor.constraint(equalToConstant: 40),
            search.heightAnchor.constraint(equalToConstant: 40),
            settings.widthAnchor.constraint(equalToConstant: 40),
            settings.heightAnchor.constraint(equalToConstant: 40),
        ])

        coalescedChanges(of: account, sync) { [weak self] in self?.refresh() }.store(in: &bag)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func iconButton(_ symbol: String, label: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)), for: .normal)
        button.tintColor = .secondaryLabel
        button.accessibilityLabel = label
        return button
    }

    private var showsSyncedLogins: Bool {
        sync.enabled && sync.connected && account.isBootstrapped
            && account.authenticatedAccountID == nil && !sync.logins.isEmpty
    }

    private func refresh() {
        for view in accountSlot.arrangedSubviews { view.removeFromSuperview() }
        if let profile = account.profile {
            chip.show(profile)
            let wrapper = UIView()
            wrapper.addPinnedSubview(chip, insets: UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
            accountSlot.addArrangedSubview(wrapper)
            syncedLoginsHost = nil
        } else {
            if showsSyncedLogins {
                let host = syncedLoginsHost ?? UIHostingController(rootView: AnyView(
                    VStack(alignment: .leading, spacing: 8) { SyncedLoginButtons() }
                        .tint(Theme.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                ))
                host.view.backgroundColor = .clear
                host.sizingOptions = .intrinsicContentSize
                syncedLoginsHost = host
                let wrapper = UIView()
                wrapper.addPinnedSubview(host.view, insets: UIEdgeInsets(top: 8, left: 14, bottom: 0, right: 14))
                accountSlot.addArrangedSubview(wrapper)
            } else {
                syncedLoginsHost = nil
            }
            accountSlot.addArrangedSubview(loginButton)
        }
    }

    private func showAccountCard() {
        guard let profile = account.profile, let presenter else { return }
        let card = AccountCardViewController(profile: profile, avatar: chip.avatarImage)
        card.modalPresentationStyle = .popover
        card.popoverPresentationController?.sourceView = chip
        card.popoverPresentationController?.sourceRect = chip.bounds
        card.popoverPresentationController?.permittedArrowDirections = [.down, .up]
        presenter.present(card, animated: true)
    }
}

/// Avatar, nickname / 黑胶 VIP and the up-down chevron; opens the account card.
private final class AccountChipButton: UIControl {
    private let avatar = ArtworkImageView()
    private let nameLabel = UILabel()
    private let vipLabel = UILabel()
    var avatarImage: UIImage? { avatar.image }

    override init(frame: CGRect) {
        super.init(frame: frame)
        avatar.shape = .circle
        avatar.placeholderSymbolPointSize = 12
        nameLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        vipLabel.font = .systemFont(ofSize: 9.5, weight: .medium)
        vipLabel.textColor = NativeTheme.accent
        vipLabel.text = String(localized: "黑胶 VIP")
        let labels = UIStackView(arrangedSubviews: [nameLabel, vipLabel])
        labels.axis = .vertical
        labels.spacing = 1
        let chevron = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down",
                                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)))
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [avatar, labels, spacer, chevron])
        row.alignment = .center
        row.spacing = 8
        row.isUserInteractionEnabled = false
        addPinnedSubview(row, insets: UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 26),
            avatar.heightAnchor.constraint(equalToConstant: 26),
        ])
        layer.cornerRadius = Theme.Radius.standard
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ profile: UserProfile) {
        nameLabel.text = profile.nickname
        vipLabel.isHidden = profile.vipType <= 0
        avatar.setURL(profile.avatarUrl?.resizedImageURL(96))
        accessibilityLabel = profile.nickname
    }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? UIColor.label.withAlphaComponent(0.06) : .clear }
    }
}

/// The account popover: avatar, nickname (+ VIP), signature and 退出登录.
private final class AccountCardViewController: UIViewController {
    private let profile: UserProfile
    private let avatarImage: UIImage?

    init(profile: UserProfile, avatar: UIImage?) {
        self.profile = profile
        self.avatarImage = avatar
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let avatar = ArtworkImageView()
        avatar.shape = .circle
        avatar.setURL(profile.avatarUrl?.resizedImageURL(96))
        let avatarShadow = UIView()
        avatarShadow.layer.shadowColor = UIColor.black.cgColor
        avatarShadow.layer.shadowOpacity = 0.15
        avatarShadow.layer.shadowRadius = 3
        avatarShadow.layer.shadowOffset = CGSize(width: 0, height: 2)
        avatarShadow.addPinnedSubview(avatar)

        let name = UILabel()
        name.text = profile.nickname
        name.font = .systemFont(ofSize: 14, weight: .semibold)
        let nameRow = UIStackView(arrangedSubviews: [name])
        nameRow.spacing = 6
        nameRow.alignment = .center
        if profile.vipType > 0 { nameRow.addArrangedSubview(VIPBadgeView()) }

        let texts = UIStackView(arrangedSubviews: [nameRow])
        texts.axis = .vertical
        texts.alignment = .center
        texts.spacing = 3
        if let signature = profile.signature, !signature.isEmpty {
            let label = UILabel()
            label.text = signature
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabel
            label.numberOfLines = 2
            label.textAlignment = .center
            texts.addArrangedSubview(label)
        }

        let divider = UIView()
        divider.backgroundColor = UIColor.separator.withAlphaComponent(0.4)

        var logout = UIButton.Configuration.filled()
        logout.baseBackgroundColor = NativeTheme.accent.withAlphaComponent(0.1)
        logout.baseForegroundColor = NativeTheme.accent
        logout.cornerStyle = .capsule
        logout.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
        logout.attributedTitle = AttributedString(String(localized: "退出登录"),
                                                  attributes: .init([.font: UIFont.systemFont(ofSize: 12.5, weight: .medium)]))
        let logoutButton = UIButton(configuration: logout)
        logoutButton.addAction(UIAction { [weak self] _ in
            Task {
                do {
                    try await AccountStore.shared.logout()
                    self?.dismiss(animated: true)
                } catch {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            }
        }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [avatarShadow, texts, divider, logoutButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        view.addPinnedSubview(stack, to: view.safeAreaLayoutGuide, insets: UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
        NSLayoutConstraint.activate([
            avatarShadow.widthAnchor.constraint(equalToConstant: 56),
            avatarShadow.heightAnchor.constraint(equalToConstant: 56),
            divider.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            logoutButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.widthAnchor.constraint(equalToConstant: 188),
        ])
        let size = view.systemLayoutSizeFitting(CGSize(width: 220, height: UIView.layoutFittingCompressedSize.height),
                                                withHorizontalFittingPriority: .required,
                                                verticalFittingPriority: .fittingSizeLevel)
        preferredContentSize = CGSize(width: 220, height: size.height)
    }
}
#endif
