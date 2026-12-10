#if os(iOS)
// The album page (iOS): `AlbumDetailView` on `TrackListController` (album
// track numbers, no artwork). Compact / regular headers, 该歌手的其他专辑 as a
// horizontal shelf in the footer, and — offline or failed with songs saved —
// the album's downloads (`DownloadedMusicViewController`) instead. Share
// link in the bar (#160).
import Combine
import UIKit

final class AlbumDetailViewController: UIViewController {
    private let model: AlbumPageModel
    private let list = TrackListController(style: .albumTrack)
    private let download: CollectionDownloadControl
    private let headerSlot = UIView()
    private let footerSlot = UIView()
    private var saved: DownloadedMusicViewController?
    private var headerSignature: AnyHashable?
    private var footerSignature: AnyHashable?
    private var navSignature: AnyHashable?
    private var lastTracks: [Track]?

    init(albumID: Int) {
        model = AlbumPageModel(albumID: albumID)
        download = CollectionDownloadControl(owner: "album:\(albumID)", name: "", compact: true)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var isCompact: Bool { list.isViewLoaded ? list.isCompact : UIDevice.current.userInterfaceIdiom == .phone }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.title = ""
        list.source = .album(model.albumID)
        embed(list)
        list.setHeader(headerSlot)
        list.setFooter(footerSlot)
        model.onChange = { [weak self] in self?.render() }
        render()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass {
            headerSignature = nil
            footerSignature = nil
            render()
        }
    }

    // MARK: Render

    private func render() {
        guard isViewLoaded else { return }
        renderSavedFallback()
        if model.tracks != lastTracks {
            lastTracks = model.tracks
            list.setTracks(model.tracks)
            download.model.tracks = model.tracks
        }
        list.context = model.playContext
        download.model.name = model.album?.name ?? ""
        if renderHeader() { list.headerDidChange() }
        if renderFooter() { list.footerDidChange() }
        renderNavigation()
    }

    private func renderSavedFallback() {
        if model.showsSavedCollection, let id = model.savedCollectionID {
            guard saved == nil else { return }
            let controller = DownloadedMusicViewController(collectionID: id)
            saved = controller
            list.view.isHidden = true
            embed(controller)
            // The downloads page names the album and carries its 选择 button.
            navigationItem.title = controller.navigationItem.title
            navigationItem.rightBarButtonItems = controller.navigationItem.rightBarButtonItems
            navSignature = nil
        } else if let saved {
            unembed(saved)
            self.saved = nil
            list.view.isHidden = false
            navigationItem.title = ""
            navSignature = nil
        }
    }

    private enum HeaderState: Hashable {
        case header(DetailHeaderContent, compact: Bool)
        case loading(compact: Bool)
        case error(String)
        case none
    }

    private func renderHeader() -> Bool {
        let compact = isCompact
        let state: HeaderState
        if let album = model.album {
            state = .header(headerContent(album), compact: compact)
        } else if model.isLoading {
            state = .loading(compact: compact)
        } else if let message = model.errorMessage {
            state = .error(message)
        } else {
            state = .none
        }
        guard AnyHashable(state) != headerSignature else { return false }
        headerSignature = AnyHashable(state)
        let horizontal: CGFloat = compact ? 16 : Theme.Layout.contentInset
        let spacing: CGFloat = compact ? 16 : 20
        var view: UIView?
        switch state {
        case .header(let content, let compact):
            let header = DetailHeaderView(content: content, compact: compact, download: download)
            header.onPlay = { [weak self] in self?.model.playAll() }
            header.onSecondary = { [weak self] in self?.model.toggleSubscribe() }
            view = header.padded(UIEdgeInsets(top: compact ? 12 : 16, left: horizontal, bottom: spacing, right: horizontal))
        case .loading(let compact):
            view = DetailHeaderSkeletonView(compact: compact)
                .padded(UIEdgeInsets(top: compact ? 12 : 16, left: horizontal, bottom: spacing, right: horizontal))
        case .error(let message):
            view = PageStateView.error(message, minHeight: 400) { [weak self] in self?.model.load() }
        case .none:
            view = nil
        }
        headerSlot.subviews.forEach { $0.removeFromSuperview() }
        if let view { headerSlot.addPinnedSubview(view) }
        return true
    }

    private func headerContent(_ album: AlbumDetail) -> DetailHeaderContent {
        let artist = album.artist.map { DetailHeaderContent.Byline.artist(name: $0.name, id: $0.id) } ?? .none
        return DetailHeaderContent(
            coverURL: album.picUrl,
            kicker: model.kicker,
            title: album.name,
            compactTitle: album.name,
            byline: artist,
            compactByline: artist,
            meta: model.metaLine,
            compactMeta: model.compactMetaLine,
            description: album.description,
            descriptionTitle: String(localized: "专辑简介"),
            playTitle: String(localized: "播放"),
            compactPlayTitle: String(localized: "播放全部 (\(model.tracks.count))"),
            playEnabled: true,
            secondary: AccountStore.shared.isLoggedIn ? .subscribe(isSubscribed: model.isSubscribed) : .none)
    }

    private struct FooterState: Hashable {
        let albums: [Int]
        let compact: Bool
    }

    private func renderFooter() -> Bool {
        let state = FooterState(albums: model.otherAlbums.map(\.id), compact: isCompact)
        guard AnyHashable(state) != footerSignature else { return false }
        footerSignature = AnyHashable(state)
        footerSlot.subviews.forEach { $0.removeFromSuperview() }
        guard !model.otherAlbums.isEmpty else { return true }
        let inset: CGFloat = state.compact ? 16 : Theme.Layout.contentInset
        let title = UILabel()
        title.text = String(localized: "该歌手的其他专辑")
        title.font = .preferredFont(forTextStyle: .title2).withWeight(.semibold)
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityTraits = .header
        let shelf = CoverShelfView(albums: model.otherAlbums, inset: inset)
        let stack = UIStackView(arrangedSubviews: [title.padded(horizontal: inset, top: 12), shelf])
        stack.axis = .vertical
        stack.spacing = state.compact ? 16 : 20
        footerSlot.addPinnedSubview(stack, insets: UIEdgeInsets(top: state.compact ? 16 : 20, left: 0, bottom: 0, right: 0))
        return true
    }

    private struct NavState: Hashable {
        let retry: Bool
        let share: Bool
    }

    private func renderNavigation() {
        // Offline with the album saved, the downloads page owns the bar.
        guard saved == nil else { return }
        let state = NavState(
            retry: model.errorMessage != nil && DownloadManager.shared.network.connected
                && (model.album != nil || model.savedCollectionID != nil),
            share: model.album != nil && model.shareURL != nil)
        guard AnyHashable(state) != navSignature else { return }
        navSignature = AnyHashable(state)
        var items: [UIBarButtonItem] = []
        if state.share {
            items.append(.shareButton(identifier: "albumShareButton") { [weak self] in self?.model.shareURL })
        }
        if state.retry {
            let retry = UIBarButtonItem(image: UIImage(systemName: "arrow.clockwise"),
                                        primaryAction: UIAction { [weak self] _ in self?.model.load() })
            retry.accessibilityLabel = String(localized: "重试")
            items.append(retry)
        }
        navigationItem.rightBarButtonItems = items
    }
}

extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

/// A horizontal shelf of album cover cards (`CoverCardBody`): 160pt cover,
/// 2-line 13pt title, release date; tapping opens the album.
final class CoverShelfView: UIView {
    init(albums: [AlbumSummary], inset: CGFloat) {
        super.init(frame: .zero)
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        let stack = UIStackView(arrangedSubviews: albums.map { album in
            CoverCardView(coverURL: album.picUrl?.resizedImageURL(384), title: album.name,
                          subtitle: Formatters.date(fromMS: album.publishTime)) {
                AppRouter.shared.open(.album(album.id))
            }
        })
        stack.spacing = 16
        stack.alignment = .top
        scroll.addPinnedSubview(stack, insets: UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset))
        stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor).isActive = true
        addPinnedSubview(scroll)
        heightAnchor.constraint(equalToConstant: Theme.Layout.coverShelfHeight + 20).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

final class CoverCardView: UIControl {
    private let action: () -> Void

    init(coverURL: URL?, title: String, subtitle: String?, size: CGFloat = Theme.Layout.cardSize,
         action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        let cover = ArtworkImageView()
        cover.shape = .rounded(Theme.Radius.standard)
        cover.layer.borderWidth = 0.5
        cover.layer.borderColor = UIColor.primary(0.08).resolvedColor(with: traitCollection).cgColor
        cover.setURL(coverURL)
        cover.widthAnchor.constraint(equalToConstant: size).isActive = true
        cover.heightAnchor.constraint(equalToConstant: size).isActive = true
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.numberOfLines = Theme.Layout.shelfTitleLineLimit
        let stack = UIStackView(arrangedSubviews: [cover, titleLabel])
        if let subtitle, !subtitle.isEmpty {
            let label = UILabel()
            label.text = subtitle
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabel
            stack.addArrangedSubview(label)
        }
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(2, after: titleLabel)
        stack.isUserInteractionEnabled = false
        stack.widthAnchor.constraint(equalToConstant: size).isActive = true
        addPinnedSubview(stack)
        addAction(UIAction { [weak self] _ in self?.action() }, for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = [title, subtitle].compactMap { $0 }.joined(separator: "，")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            let pressed = isHighlighted
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = pressed ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
                self.alpha = pressed ? 0.85 : 1
            }
        }
    }
}
#endif
