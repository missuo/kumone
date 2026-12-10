#if os(macOS)
// The native playlist page (macOS), replacing `PlaylistDetailView`: also the
// 我喜欢的音乐 root (`isLikedList`) and 私人雷达 (`recommendationContext`).
// Header: cover, kicker, title, creator, meta, description, and the action
// row — 播放全部, 心动模式 (liked list) or 收藏 (someone else's playlist),
// 下载全部, 分享 (#160), and at the far end 排序 (own liked songs) and the
// in-list search. Rows are removable in one's own playlists. The footer
// reports loading / empty / partially loaded, with 重试 after an error.
import AppKit
import Combine

final class PlaylistDetailViewController: NSViewController, StackPageRevealing {
    private let model: PlaylistPageModel
    private let list = TrackListController(style: .full)
    private var header: DetailHeaderView?
    private var downloadControl: CollectionDownloadControl?
    private var subscribeButton: CapsuleButton?
    private var sortButton: IconButton?
    private let searchField = ListSearchField(placeholder: String(localized: "搜索歌单内歌曲"))
    private var headerKind: HeaderKind?
    private var footerStatus: PlaylistPageModel.Status?
    private var footerError: String?
    private var shownTracks: [Track] = []

    private enum HeaderKind: Equatable {
        case loaded(subscribedButton: Bool, heartbeat: Bool)
        case loading
        case error(String)
        case empty
    }

    init(playlistID: Int, isLikedList: Bool = false, recommendationContext: RecommendationContext? = nil) {
        model = PlaylistPageModel(playlistID: playlistID, isLikedList: isLikedList,
                                  recommendationContext: recommendationContext)
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "歌单")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        addChild(list)
        list.view.frame = view.bounds
        list.view.autoresizingMask = [.width, .height]
        view.addSubview(list.view)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        list.source = .playlist(model.playlistID)
        list.onRemoved = { [weak self] tracks in self?.model.remove(tracks) }
        if model.recommendationContext != nil {
            list.onRecommendationReplaced = { [weak self] rejected, replacement in
                self?.model.content.replaceRecommendation(rejected, with: replacement)
            }
        }
        searchField.onChange = { [weak self] text in self?.model.content.filter = text }
        model.onChange = { [weak self] in PageTransition.whenIdle(self) { self?.refresh() } }
        refresh()
        model.reloadIfNeeded()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        model.reloadIfNeeded()
    }

    func pageWillReveal() { model.reloadIfNeeded() }

    // MARK: Refresh

    private func refresh() {
        let content = model.content
        title = content.detail?.name ?? String(localized: "歌单")
        list.context = model.playContext
        list.removableFromPlaylistID = model.isOwnPlaylist ? model.playlistID : nil
        list.privileges = content.privileges
        refreshHeader()
        let tracks = model.detail == nil ? [] : content.filteredTracks
        if tracks != shownTracks {
            shownTracks = tracks
            list.setTracks(tracks, queue: content.orderedTracks)
        }
        refreshFooter()
    }

    private func refreshHeader() {
        let content = model.content
        let kind: HeaderKind
        if model.detail != nil {
            let account = AccountStore.shared
            kind = .loaded(subscribedButton: !model.isLikedList && !model.isOwnPlaylist && account.isLoggedIn,
                           heartbeat: model.isLikedList)
        } else if content.isLoading {
            kind = .loading
        } else if let message = content.errorMessage {
            kind = .error(message)
        } else {
            kind = .empty
        }
        if kind != headerKind {
            headerKind = kind
            switch kind {
            case .loaded(let subscribe, let heartbeat):
                list.setHeader(makeHeader(subscribe: subscribe, heartbeat: heartbeat),
                               insets: NSEdgeInsets(top: 16, left: 24, bottom: 20, right: 24))
            case .loading:
                list.setHeader(DetailHeaderSkeleton(), insets: NSEdgeInsets(top: 16, left: 24, bottom: 20, right: 24))
                header = nil
            case .error(let message):
                list.setHeader(PageStateView.error(message) { [weak self] in self?.model.load() })
                header = nil
            case .empty:
                list.setHeader(PageStateView(icon: "music.note.list", title: String(localized: "联网后载入歌曲"),
                                             minHeight: 400))
                header = nil
            }
        }
        updateHeaderContent()
    }

    private func makeHeader(subscribe: Bool, heartbeat: Bool) -> DetailHeaderView {
        let header = DetailHeaderView()
        let playAll = GradientCapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill")
        playAll.onPress = { [weak self] in self?.model.playAll() }
        playAll.setAccessibilityIdentifier("playlist-play-all")
        header.actionRow.addArrangedSubview(playAll)
        subscribeButton = nil
        if heartbeat {
            let button = CapsuleButton(title: String(localized: "心动模式"), symbol: "heart.circle")
            button.onPress = { [weak self] in self?.model.startHeartbeat() }
            header.actionRow.addArrangedSubview(button)
        } else if subscribe {
            let button = CapsuleButton(title: String(localized: "收藏"), symbol: "plus")
            button.onPress = { [weak self] in self?.model.toggleSubscribe() }
            header.actionRow.addArrangedSubview(button)
            subscribeButton = button
        }
        let download = CollectionDownloadControl(owner: "playlist:\(model.playlistID)", name: "")
        header.actionRow.addArrangedSubview(download)
        downloadControl = download
        let share = CircleIconButton(symbol: "square.and.arrow.up", help: String(localized: "分享"))
        share.onPress = { [weak self, weak share] in share?.presentShare(self?.model.shareURL) }
        share.setAccessibilityIdentifier("playlist-share")
        header.actionRow.addArrangedSubview(share)

        let trailing = NSStackView()
        trailing.spacing = 8
        if model.isOwnLikedSongs {
            let sort = IconButton(symbol: "arrow.up.arrow.down", size: 12, side: 28, help: String(localized: "排序方式"))
            sort.onPress = { [weak self, weak sort] in
                guard let self, let sort else { return }
                self.sortMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sort.bounds.height + 4), in: sort)
            }
            trailing.addArrangedSubview(sort)
            sortButton = sort
        }
        searchField.text = model.content.filter
        trailing.addArrangedSubview(searchField)
        header.setTrailingAccessory(trailing)
        self.header = header
        return header
    }

    private func sortMenu() -> NSMenu {
        let menu = NSMenu()
        for order in PlaylistTrackSort.allCases {
            let item = ClosureMenuItem(title: String(localized: String.LocalizationValue(order.rawValue))) { [weak self] in
                self?.model.content.sortOrder = order
            }
            item.state = model.content.sortOrder == order ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    private func updateHeaderContent() {
        guard let header, let detail = model.detail else { return }
        header.kickerLabel.stringValue = (model.isLikedList ? String(localized: "我喜欢的音乐") : String(localized: "歌单"))
            .uppercased()
        header.titleLabel.stringValue = detail.name
        header.cover.url = detail.coverImgUrl?.resizedImageURL(512)
        header.setCreator(name: detail.creator?.nickname, avatarURL: detail.creator?.avatarUrl?.resizedImageURL(48))
        header.metaLabel.stringValue = model.metaLine
        header.setDescription(detail.description)
        if let subscribeButton {
            subscribeButton.set(title: detail.subscribed ? String(localized: "已收藏") : String(localized: "收藏"),
                                symbol: detail.subscribed ? "checkmark" : "plus")
        }
        if let downloadControl {
            downloadControl.model.name = detail.name
            downloadControl.model.enabled = model.content.canDownloadAll
            if downloadControl.model.tracks != model.content.tracks { downloadControl.model.tracks = model.content.tracks }
        }
        let playAll = header.actionRow.arrangedSubviews.first as? GradientCapsuleButton
        playAll?.isEnabled = !model.playable.isEmpty
    }

    private func refreshFooter() {
        let status = model.status(searchNotes: false)
        let error = model.detail != nil ? model.content.errorMessage : nil
        guard status != footerStatus || error != footerError else { return }
        footerStatus = status
        footerError = error
        var views: [NSView] = []
        switch status {
        case .none: break
        case .loading: views.append(SpinnerRow())
        case .empty(let text):
            let label = NSTextField.label(text, font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
            label.alignment = .center
            let box = NSView()
            box.addPinned(label, insets: NSEdgeInsets(top: 32, left: 0, bottom: 32, right: 0))
            views.append(box)
        case .partial(let text):
            let label = NSTextField.label(text, font: .systemFont(ofSize: 10), color: .secondaryLabelColor)
            let box = NSView()
            box.addPinned(label, insets: NSEdgeInsets(top: 0, left: 24, bottom: 0, right: 24))
            views.append(box)
        }
        if let error, status != .loading(searchNote: false) {
            // The SwiftUI page offered 重试 in the toolbar after a failed refresh.
            let row = NSStackView()
            let label = NSTextField.label(error, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
            let retry = CapsuleButton(title: String(localized: "重试"), symbol: "arrow.clockwise", fontSize: 12)
            retry.onPress = { [weak self] in self?.model.load() }
            row.setViews([label, retry], in: .leading)
            row.spacing = 10
            let box = NSView()
            box.addPinned(row, insets: NSEdgeInsets(top: 0, left: 24, bottom: 0, right: 24))
            views.append(box)
        }
        if views.isEmpty {
            list.setFooter(nil)
        } else {
            list.setFooter(PageStack(views, spacing: 12), insets: NSEdgeInsets(top: 20, left: 0, bottom: 0, right: 0))
        }
    }
}
#endif
