#if os(iOS)
// The playlist page (iOS): `PlaylistDetailView` on `TrackListController`.
// Phone: the compact header; iPad: the regular one. The in-list search is
// revealed by the bar button (更多 › 在歌单内查找 on the own liked list), or by
// pulling down at the top, and put away by 取消 or scrolling up; a search
// plays the whole playlist from the chosen song. Share link in the bar (#160).
import Combine
import UIKit

final class PlaylistDetailViewController: UIViewController {
    private let model: PlaylistPageModel
    private let list = TrackListController(style: .full)
    private let download: CollectionDownloadControl
    private let headerStack = UIStackView()
    private let topSlot = UIView()
    private let summarySlot = UIView()
    private let footerStack = UIStackView()
    private let searchRow = ListSearchBarView(placeholder: String(localized: "搜索歌单内歌曲"),
                                              hint: String(localized: "按歌名、歌手或专辑搜索"),
                                              identifier: "likedSongsSearch")
    private var showSearch = false
    private var topSignature: AnyHashable?
    private var summarySignature: AnyHashable?
    private var footerSignature: AnyHashable?
    private var navSignature: AnyHashable?
    private var lastTracks: [Track]?
    private var lastDownloadIDs: [Int] = []

    init(playlistID: Int, isLikedList: Bool = false, recommendationContext: RecommendationContext? = nil) {
        model = PlaylistPageModel(playlistID: playlistID, isLikedList: isLikedList,
                                  recommendationContext: recommendationContext)
        download = CollectionDownloadControl(owner: "playlist:\(playlistID)", name: "", compact: true)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var isCompact: Bool { list.isViewLoaded ? list.isCompact : UIDevice.current.userInterfaceIdiom == .phone }
    private var content: PlaylistContent { model.content }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.title = ""

        headerStack.axis = .vertical
        headerStack.addArrangedSubview(topSlot)
        headerStack.addArrangedSubview(summarySlot)
        footerStack.axis = .vertical
        footerStack.spacing = 20

        list.source = .playlist(model.playlistID)
        list.onRemoved = { [weak self] tracks in self?.model.remove(tracks) }
        if model.recommendationContext != nil {
            list.onRecommendationReplaced = { [weak self] rejected, replacement in
                self?.content.replaceRecommendation(rejected, with: replacement)
            }
        }
        list.onPullDownAtTop = { [weak self] in self?.setSearch(true) }
        list.onScrollUpWhileSearching = { [weak self] in self?.setSearch(false, keepFilter: true) }
        embed(list)
        list.setHeader(headerStack)
        list.setFooter(footerStack)

        searchRow.onTextChange = { [weak self] text in self?.content.filter = text }
        searchRow.onCancel = { [weak self] in self?.setSearch(false) }
        download.accessibilityHint = String(localized: "等待歌单完整加载后下载全部歌曲")

        model.onChange = { [weak self] in self?.render() }
        #if DEBUG
        NotificationCenter.default.addObserver(forName: .kumoneDebugSearch, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, self.view.window != nil, let text = note.object as? String else { return }
                self.setSearch(true)
                self.searchRow.text = text
                self.content.filter = text
            }
        }
        #endif
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.reloadIfNeeded()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass {
            topSignature = nil
            render()
        }
    }

    // MARK: Render

    private func render() {
        guard isViewLoaded else { return }
        let detail = model.detail
        let tracks = detail == nil ? [] : content.filteredTracks
        if tracks != lastTracks {
            lastTracks = tracks
            list.setTracks(tracks, queue: content.orderedTracks)
        }
        list.privileges = content.privileges
        list.context = model.playContext
        list.removableFromPlaylistID = model.isOwnPlaylist ? model.playlistID : nil

        let ids = content.tracks.map(\.id)
        if ids != lastDownloadIDs {
            lastDownloadIDs = ids
            download.model.tracks = content.tracks
        }
        download.model.name = detail?.name ?? ""
        download.model.enabled = content.canDownloadAll

        var headerChanged = renderTop(detail)
        headerChanged = renderSummary(detail) || headerChanged
        if headerChanged { list.headerDidChange() }
        if renderFooter(detail) { list.footerDidChange() }
        renderNavigation(detail)
    }

    private enum TopState: Hashable {
        case header(DetailHeaderContent, compact: Bool)
        case search
        case loading(compact: Bool)
        case error(String)
        case empty
    }

    /// Returns whether the header's height may have changed.
    private func renderTop(_ detail: PlaylistDetail?) -> Bool {
        let compact = isCompact
        let state: TopState
        if let detail {
            state = showSearch ? .search : .header(headerContent(detail), compact: compact)
        } else if content.isLoading {
            state = .loading(compact: compact)
        } else if let message = content.errorMessage {
            state = .error(message)
        } else {
            state = .empty
        }
        guard AnyHashable(state) != topSignature else { return false }
        topSignature = AnyHashable(state)
        let horizontal: CGFloat = compact ? 16 : Theme.Layout.contentInset
        let spacing: CGFloat = compact ? 16 : 20
        let view: UIView
        switch state {
        case .header(let headerContent, let compact):
            let header = DetailHeaderView(content: headerContent, compact: compact, download: download)
            header.onPlay = { [weak self] in self?.model.playAll() }
            header.onSecondary = { [weak self] in
                guard let self else { return }
                if self.model.isLikedList { self.model.startHeartbeat() } else { self.model.toggleSubscribe() }
            }
            view = header.padded(UIEdgeInsets(top: compact ? 12 : 16, left: horizontal, bottom: spacing, right: horizontal))
        case .search:
            view = searchRow.padded(UIEdgeInsets(top: 8, left: compact ? 8 : Theme.Layout.contentInset - 8,
                                                 bottom: spacing, right: compact ? 8 : Theme.Layout.contentInset - 8))
        case .loading(let compact):
            view = DetailHeaderSkeletonView(compact: compact)
                .padded(UIEdgeInsets(top: compact ? 12 : 16, left: horizontal, bottom: spacing, right: horizontal))
        case .error(let message):
            view = PageStateView.error(message, minHeight: 400) { [weak self] in self?.model.load() }
        case .empty:
            view = PageStateView(symbol: "music.note.list", title: String(localized: "联网后载入歌曲"), minHeight: 400)
        }
        topSlot.subviews.forEach { $0.removeFromSuperview() }
        topSlot.addPinnedSubview(view)
        return true
    }

    private func headerContent(_ detail: PlaylistDetail) -> DetailHeaderContent {
        let liked = model.isLikedList
        let playable = model.playable.count
        let creator = detail.creator.map { DetailHeaderContent.Byline.creator(name: $0.nickname, avatarURL: $0.avatarUrl) }
            ?? .none
        let secondary: DetailHeaderContent.Secondary
        if liked { secondary = .heartbeat }
        else if !model.isOwnPlaylist, AccountStore.shared.isLoggedIn { secondary = .subscribe(isSubscribed: detail.subscribed) }
        else { secondary = .none }
        return DetailHeaderContent(
            coverURL: detail.coverImgUrl,
            kicker: liked ? String(localized: "我喜欢的音乐") : String(localized: "歌单"),
            title: detail.name,
            compactTitle: liked ? String(localized: "我喜欢的音乐") : detail.name,
            byline: creator,
            compactByline: liked ? .none : creator,
            meta: model.metaLine,
            compactMeta: model.compactMetaLine,
            description: detail.description,
            descriptionTitle: String(localized: "歌单简介"),
            playTitle: String(localized: "播放全部"),
            compactPlayTitle: String(localized: "播放全部 (\(playable))"),
            playEnabled: playable > 0,
            secondary: secondary)
    }

    private struct SummaryState: Hashable {
        let count: Int
        let settled: Bool
        let searching: Bool
        let compact: Bool
    }

    private func renderSummary(_ detail: PlaylistDetail?) -> Bool {
        let state: SummaryState? = detail != nil && model.isFiltering
            ? SummaryState(count: content.filteredTracks.count,
                           settled: !content.isLoadingMore && content.errorMessage == nil,
                           searching: showSearch, compact: isCompact)
            : nil
        guard AnyHashable(state) != summarySignature else { return false }
        summarySignature = AnyHashable(state)
        summarySlot.subviews.forEach { $0.removeFromSuperview() }
        if let state {
            let summary = SongSearchSummaryView(
                count: state.count, isSettled: state.settled,
                horizontalPadding: state.compact ? 16 : Theme.Layout.contentInset,
                onClear: state.searching ? nil : { [weak self] in self?.content.filter = "" })
            summarySlot.addPinnedSubview(summary, insets: UIEdgeInsets(top: 0, left: 0, bottom: state.compact ? 16 : 20, right: 0))
        }
        return true
    }

    private enum FooterStatus: Hashable {
        case none, loading(Bool), empty(String), partial(String)
    }

    private struct FooterState: Hashable {
        let status: FooterStatus
        let note: Bool
        let incomplete: String?
        let compact: Bool
    }

    private func renderFooter(_ detail: PlaylistDetail?) -> Bool {
        let notes = model.isOwnLikedSongs || showSearch || model.isFiltering
        let status: FooterStatus
        switch model.status(searchNotes: true) {
        case .none: status = .none
        case .loading: status = .loading(notes)
        case .empty(let text): status = .empty(text)
        case .partial(let text): status = .partial(text)
        }
        let state = FooterState(status: status, note: notes,
                                incomplete: notes ? model.incompleteSearchError : nil, compact: isCompact)
        guard AnyHashable(state) != footerSignature else { return false }
        footerSignature = AnyHashable(state)
        footerStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let horizontal: CGFloat = state.compact ? 16 : Theme.Layout.contentInset
        switch state.status {
        case .none: break
        case .loading(let note):
            footerStack.addArrangedSubview(LoadingStatusView(
                note: note ? String(localized: "正在加载歌单，搜索结果会继续更新…") : nil))
        case .empty(let text):
            let label = UILabel()
            label.text = text
            label.textColor = .secondaryLabel
            label.font = .preferredFont(forTextStyle: .body)
            label.textAlignment = .center
            footerStack.addArrangedSubview(label.padded(horizontal: horizontal, top: 32, bottom: 32))
        case .partial(let text):
            let label = UILabel()
            label.text = text
            label.font = .preferredFont(forTextStyle: .caption1)
            label.textColor = .secondaryLabel
            footerStack.addArrangedSubview(label.padded(horizontal: horizontal))
        }
        if let message = state.incomplete {
            footerStack.addArrangedSubview(IncompleteLoadView(
                title: String(localized: "歌单未完整加载，搜索结果可能不完整"), message: message) { [weak self] in
                self?.model.load()
            }.padded(horizontal: horizontal))
        }
        footerStack.layoutMargins = UIEdgeInsets(top: footerStack.arrangedSubviews.isEmpty ? 0 : (state.compact ? 16 : 20),
                                                 left: 0, bottom: 0, right: 0)
        footerStack.isLayoutMarginsRelativeArrangement = true
        return true
    }

    private struct NavState: Hashable {
        let retry: Bool
        let share: Bool
        let search: Bool
        let more: Bool
        let sort: PlaylistTrackSort
        let searching: Bool
    }

    private func renderNavigation(_ detail: PlaylistDetail?) {
        let state = NavState(
            retry: content.errorMessage != nil && DownloadManager.shared.network.connected && detail != nil,
            share: detail != nil && model.shareURL != nil,
            search: detail != nil && !showSearch && !model.isOwnLikedSongs,
            more: detail != nil && !showSearch && model.isOwnLikedSongs,
            sort: content.sortOrder, searching: showSearch)
        guard AnyHashable(state) != navSignature else { return }
        navSignature = AnyHashable(state)
        navigationItem.title = state.searching ? String(localized: "搜索歌单内歌曲") : ""
        var items: [UIBarButtonItem] = []
        if state.more {
            let find = UIAction(title: String(localized: "在歌单内查找"), image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
                self?.setSearch(true)
            }
            let sorts = PlaylistTrackSort.allCases.map { order in
                UIAction(title: String(localized: String.LocalizationValue(order.rawValue)),
                         state: order == state.sort ? .on : .off) { [weak self] _ in
                    self?.content.sortOrder = order
                }
            }
            let sortMenu = UIMenu(title: String(localized: "排序方式"), image: UIImage(systemName: "arrow.up.arrow.down"),
                                  options: .singleSelection, children: sorts)
            let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [find, sortMenu]))
            more.accessibilityLabel = String(localized: "更多")
            more.accessibilityIdentifier = "likedSongsMenu"
            items.append(more)
        } else if state.search {
            let search = UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"),
                                         primaryAction: UIAction { [weak self] _ in self?.setSearch(true) })
            search.accessibilityLabel = String(localized: "在歌单内查找")
            search.accessibilityIdentifier = "playlistSearchButton"
            items.append(search)
        }
        if state.share {
            let share = UIBarButtonItem.shareButton(identifier: "playlistShareButton") { [weak self] in self?.model.shareURL }
            items.append(share)
        }
        if state.retry {
            let retry = UIBarButtonItem(image: UIImage(systemName: "arrow.clockwise"),
                                        primaryAction: UIAction { [weak self] _ in self?.model.load() })
            retry.accessibilityLabel = String(localized: "重试")
            items.append(retry)
        }
        navigationItem.rightBarButtonItems = items
    }

    // MARK: Search

    private func setSearch(_ active: Bool, keepFilter: Bool = false) {
        guard active != showSearch else { return }
        showSearch = active
        list.isSearchActive = active
        if active {
            list.scrollToTop(animated: false)
            searchRow.text = content.filter
        } else {
            searchRow.searchBar.searchTextField.resignFirstResponder()
            if !keepFilter { content.filter = "" }
        }
        let animations = { self.render() }
        if UIAccessibility.isReduceMotionEnabled || view.window == nil {
            animations()
        } else {
            UIView.transition(with: topSlot, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: animations)
        }
        if active { searchRow.focus() }
    }
}
#endif
