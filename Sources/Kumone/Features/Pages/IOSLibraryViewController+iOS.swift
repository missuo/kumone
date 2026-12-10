#if os(iOS)
import Combine
import UIKit

/// The iPhone 我的 tab: account header, downloads, the signed-in library
/// shortcuts and the user's playlists, as an inset-grouped collection list.
final class IOSLibraryViewController: UIViewController, UICollectionViewDelegate {
    private enum Section: Hashable {
        case account, downloads, music, created, subscribed
    }

    private enum Item: Hashable {
        case syncedLogins
        case profile
        case login
        case downloaded
        case liked(Int)
        case daily, recents, collections, cloud
        case podcasts
        case playlist(id: Int, section: Section)
    }

    private let account = AccountStore.shared
    private let sync = SyncService.shared
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var playlists: [Int: PlaylistSummary] = [:]
    private var bag = CancellableBag()

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "我的")
        navigationItem.largeTitleDisplayMode = .always
        let settings = UIBarButtonItem(image: UIImage(systemName: "gearshape"), style: .plain,
                                       target: self, action: #selector(openSettings))
        settings.accessibilityLabel = String(localized: "设置")
        navigationItem.rightBarButtonItem = settings

        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.headerMode = .supplementary
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = configuration
            let section = self?.dataSource?.sectionIdentifier(for: index)
            config.headerMode = (section == .music || section == .created || section == .subscribed)
                ? .supplementary : .none
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = self
        collectionView.backgroundColor = .systemGroupedBackground
        // The last row keeps the breathing margin above the player chrome.
        collectionView.contentInset.bottom = Theme.Layout.scrollBreathingMargin
        view.addSubview(collectionView)
        adoptContentScrollView(collectionView)

        configureDataSource()
        applySnapshot(animated: false)

        coalescedChanges(of: account, sync) { [weak self] in self?.applySnapshot(animated: true) }
            .store(in: &bag)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let selected = collectionView.indexPathsForSelectedItems?.first {
            if let coordinator = transitionCoordinator {
                coordinator.animate { _ in
                    self.collectionView.deselectItem(at: selected, animated: true)
                } completion: { context in
                    if context.isCancelled {
                        self.collectionView.selectItem(at: selected, animated: false, scrollPosition: [])
                    }
                }
            } else {
                collectionView.deselectItem(at: selected, animated: animated)
            }
        }
    }

    // MARK: Data

    private var showsSyncedLogins: Bool {
        sync.enabled && sync.connected && account.isBootstrapped
            && account.authenticatedAccountID == nil && !sync.logins.isEmpty
    }

    private func applySnapshot(animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.account])
        if showsSyncedLogins { snapshot.appendItems([.syncedLogins], toSection: .account) }
        snapshot.appendItems([account.profile == nil ? .login : .profile], toSection: .account)

        snapshot.appendSections([.downloads])
        snapshot.appendItems([.downloaded, .podcasts], toSection: .downloads)

        var lookup: [Int: PlaylistSummary] = [:]
        if account.hasAuthCookie {
            snapshot.appendSections([.music])
            var music: [Item] = []
            if let liked = account.likedSongsPlaylist { music.append(.liked(liked.id)) }
            music += [.daily, .recents, .collections, .cloud]
            snapshot.appendItems(music, toSection: .music)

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
        }

        // Rows whose identity stayed but whose content may have changed.
        let previous = dataSource.snapshot()
        let changedPlaylists = lookup.filter { playlists[$0.key] != nil && playlists[$0.key] != $0.value }.keys
        playlists = lookup
        let reconfigure = snapshot.itemIdentifiers.filter { item in
            guard previous.indexOfItem(item) != nil else { return false }
            switch item {
            case .profile, .syncedLogins: return true
            case .playlist(let id, _): return changedPlaylists.contains(id)
            default: return false
            }
        }
        snapshot.reconfigureItems(reconfigure)
        dataSource.apply(snapshot, animatingDifferences: animated && view.window != nil)
    }

    private func configureDataSource() {
        let navigationRow = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
            var content = cell.defaultContentConfiguration()
            let (title, symbol) = Self.navigationRow(for: item)
            content.text = title
            content.image = UIImage(systemName: symbol)
            content.imageProperties.tintColor = NativeTheme.accent
            content.textProperties.font = .preferredFont(forTextStyle: .body)
            if case .liked = item { content.textProperties.color = NativeTheme.accent }
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }
        let playlistRow = UICollectionView.CellRegistration<PlaylistRowCell, Item> { [weak self] cell, _, item in
            guard case .playlist(let id, _) = item, let playlist = self?.playlists[id] else { return }
            cell.show(playlist)
            cell.accessories = [.disclosureIndicator()]
        }
        let profileRow = UICollectionView.CellRegistration<ProfileRowCell, Item> { [weak self] cell, _, _ in
            cell.show(self?.account.profile)
        }
        let loginRow = UICollectionView.CellRegistration<LoginRowCell, Item> { _, _, _ in }
        let syncedLoginsRow = UICollectionView.CellRegistration<SyncedLoginsCell, Item> { _, _, _ in }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .syncedLogins:
                return collectionView.dequeueConfiguredReusableCell(using: syncedLoginsRow, for: indexPath, item: item)
            case .profile:
                return collectionView.dequeueConfiguredReusableCell(using: profileRow, for: indexPath, item: item)
            case .login:
                return collectionView.dequeueConfiguredReusableCell(using: loginRow, for: indexPath, item: item)
            case .playlist:
                return collectionView.dequeueConfiguredReusableCell(using: playlistRow, for: indexPath, item: item)
            default:
                return collectionView.dequeueConfiguredReusableCell(using: navigationRow, for: indexPath, item: item)
            }
        }

        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] cell, _, indexPath in
            guard let self, let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.groupedHeader()
            switch section {
            case .music: content.text = String(localized: "我的音乐")
            case .created: content.text = String(localized: "创建的歌单")
            case .subscribed: content.text = String(localized: "收藏的歌单")
            default: content.text = nil
            }
            cell.contentConfiguration = content
            if section == .created {
                let button = UIButton(type: .system)
                button.setImage(UIImage(systemName: "plus",
                                        withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)),
                                for: .normal)
                button.tintColor = NativeTheme.accent
                button.accessibilityLabel = String(localized: "新建歌单")
                button.addAction(UIAction { [weak self] _ in self?.promptNewPlaylist() }, for: .touchUpInside)
                button.frame = CGRect(x: 0, y: 0, width: 32, height: 28)
                cell.accessories = [.customView(configuration: .init(customView: button, placement: .trailing()))]
            } else {
                cell.accessories = []
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private static func navigationRow(for item: Item) -> (String, String) {
        switch item {
        case .downloaded: return (String(localized: "已下载"), "arrow.down.circle.fill")
        case .liked: return (String(localized: "我喜欢的音乐"), "heart.fill")
        case .daily: return (String(localized: "每日推荐"), "calendar")
        case .recents: return (String(localized: "最近播放"), "clock.fill")
        case .collections: return (String(localized: "我的收藏"), "star.fill")
        case .podcasts: return (String(localized: "播客"), "mic.fill")
        case .cloud: return (String(localized: "音乐云盘"), "icloud.fill")
        default: return ("", "circle")
        }
    }

    // MARK: Actions

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath).map { $0 != .profile && $0 != .syncedLogins } ?? false
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        let destination: Destination?
        switch item {
        case .login:
            collectionView.deselectItem(at: indexPath, animated: true)
            AppRouter.shared.openLogin()
            return
        case .downloaded: destination = .downloaded
        case .liked(let id): destination = .playlist(id)
        case .daily: destination = .daily
        case .recents: destination = .recents
        case .collections: destination = .collections
        case .podcasts: destination = .podcasts
        case .cloud: destination = .cloud
        case .playlist(let id, _): destination = .playlist(id)
        case .profile, .syncedLogins: destination = nil
        }
        guard let destination else { return }
        if let navigationController {
            navigationController.pushDestination(destination)
        } else {
            AppRouter.shared.open(destination)
        }
    }

    @objc private func openSettings() {
        AppRouter.shared.presentSettings()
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

// MARK: - Cells

/// Playlist row: 32pt rounded cover, 14pt name, track count caption.
private final class PlaylistRowCell: UICollectionViewListCell {
    private let cover = ArtworkImageView()
    private let nameLabel = UILabel()
    private let countLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        cover.shape = .rounded(6)
        cover.placeholderSymbolPointSize = 12
        cover.animatesReveal = false
        nameLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 14))
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = .label
        countLabel.font = .preferredFont(forTextStyle: .caption1)
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = .secondaryLabel
        let labels = UIStackView(arrangedSubviews: [nameLabel, countLabel])
        labels.axis = .vertical
        labels.spacing = 1
        let row = UIStackView(arrangedSubviews: [cover, labels])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: 32),
            cover.heightAnchor.constraint(equalToConstant: 32),
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
        ])
        separatorLayoutGuide.leadingAnchor.constraint(equalTo: labels.leadingAnchor).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ playlist: PlaylistSummary) {
        nameLabel.text = playlist.name
        countLabel.text = String(localized: "\(playlist.trackCount) 首")
        cover.setURL(playlist.coverURL?.resizedImageURL(80))
        accessibilityLabel = "\(playlist.name)，\(countLabel.text ?? "")"
    }
}

/// Signed-in header: 52pt avatar, nickname (+ VIP), signature.
private final class ProfileRowCell: UICollectionViewListCell {
    private let avatar = ArtworkImageView()
    private let nameLabel = UILabel()
    private let vipBadge = VIPBadgeView()
    private let signatureLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        avatar.shape = .circle
        nameLabel.font = .preferredFont(forTextStyle: .headline)
        nameLabel.adjustsFontForContentSizeCategory = true
        signatureLabel.font = .preferredFont(forTextStyle: .caption1)
        signatureLabel.adjustsFontForContentSizeCategory = true
        signatureLabel.textColor = .secondaryLabel
        let nameRow = UIStackView(arrangedSubviews: [nameLabel, vipBadge])
        nameRow.spacing = 6
        nameRow.alignment = .center
        let labels = UIStackView(arrangedSubviews: [nameRow, signatureLabel])
        labels.axis = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        let row = UIStackView(arrangedSubviews: [avatar, labels])
        row.spacing = 14
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 52),
            avatar.heightAnchor.constraint(equalToConstant: 52),
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentView.layoutMarginsGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor, constant: -4),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ profile: UserProfile?) {
        nameLabel.text = profile?.nickname
        vipBadge.isHidden = (profile?.vipType ?? 0) <= 0
        let signature = profile?.signature ?? ""
        signatureLabel.text = signature
        signatureLabel.isHidden = signature.isEmpty
        avatar.setURL(profile?.avatarUrl?.resizedImageURL(128))
        accessibilityLabel = [profile?.nickname, vipBadge.isHidden ? nil : "VIP", signature.isEmpty ? nil : signature]
            .compactMap { $0 }.joined(separator: "，")
    }
}

/// Signed-out header: accent badge icon, 登录账号 and its explanation.
private final class LoginRowCell: UICollectionViewListCell {
    override init(frame: CGRect) {
        super.init(frame: frame)
        let icon = UIImageView(image: UIImage(systemName: "person.crop.circle.badge.plus",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 32)))
        icon.tintColor = NativeTheme.accent
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let title = UILabel()
        title.text = String(localized: "登录账号")
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        let subtitle = UILabel()
        subtitle.text = String(localized: "同步我喜欢的音乐、歌单与每日推荐")
        subtitle.font = .preferredFont(forTextStyle: .caption1)
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        let labels = UIStackView(arrangedSubviews: [title, subtitle])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [icon, labels])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentView.layoutMarginsGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor, constant: -6),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(title.text ?? "")，\(subtitle.text ?? "")"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// The small outlined accent "VIP" tag (SwiftUI `VIPBadge`).
final class VIPBadgeView: UIView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.text = "VIP"
        label.font = .systemFont(ofSize: 8.5, weight: .bold)
        label.textColor = NativeTheme.accent
        addPinnedSubview(label, insets: UIEdgeInsets(top: 1, left: 4, bottom: 1, right: 4))
        layer.cornerRadius = 3
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = NativeTheme.accent.withAlphaComponent(0.8).cgColor
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
/// The synced-login offers (「以…登录」) as a list row.
private final class SyncedLoginsCell: UICollectionViewListCell {
    private let buttons = SyncedLoginButtonsView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addPinnedSubview(buttons, to: contentView.layoutMarginsGuide)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
#endif
