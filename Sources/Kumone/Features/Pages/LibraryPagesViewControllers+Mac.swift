#if os(macOS)
// Native macOS library pages built on `TrackListController`, replacing
// `DailySongsView`, `RecentsView` and `CloudView`:
//
// - `DailySongsViewController`: the 每日推荐 banner (first cover, date,
//   title, 播放全部) and the day's songs with 不感兴趣.
// - `RecentsViewController`: 最近播放 / 本周排行 / 总排行 with the time or
//   play count at each row's end.
// - `CloudViewController`: 音乐云盘 with its usage, in-list search over
//   names, artists, albums and file names, and paging status.
import AppKit
import Combine

// MARK: - 每日推荐

final class DailySongsViewController: NSViewController {
    private let model = DailySongsModel()
    private let list = TrackListController(style: .full)
    private let headerStack = PageStack(spacing: 20)
    private let banner = DailyBanner()
    private var stateKey: String?
    private var shownTracks: [Track] = []

    override func loadView() {
        view = NSView()
        addChild(list)
        list.view.frame = view.bounds
        list.view.autoresizingMask = [.width, .height]
        view.addSubview(list.view)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "每日推荐")
        list.source = .daily
        list.context = .daily
        list.onRecommendationReplaced = { [weak self] rejected, replacement in
            self?.model.replace(rejected, with: replacement)
        }
        banner.playAll.onPress = { [weak self] in self?.model.playAll() }
        list.setHeader(headerStack, insets: NSEdgeInsets(top: 16, left: 0, bottom: 20, right: 0))
        model.onChange = { [weak self] in PageTransition.whenIdle(self) { self?.refresh() } }
        // Signing in (from the prompt below) loads the songs.
        AccountStore.shared.$profile.map { $0 != nil }.removeDuplicates().dropFirst()
            .sinkOnMain { [weak self] signedIn in
                guard signedIn else { return }
                DispatchQueue.main.async { self?.model.load() }
            }
            .store(in: &bag)
        refresh()
        model.loadIfNeeded()
    }
    private var bag = CancellableBag()

    private func refresh() {
        banner.coverURL = model.tracks.first?.album.picUrl?.resizedImageURL(1024)
        banner.playAll.isEnabled = !model.tracks.isEmpty
        let displayed = model.displayed
        if displayed != shownTracks {
            shownTracks = displayed
            list.setTracks(displayed)
        }
        let key: String
        let signedOut = !AccountStore.shared.isLoggedIn
        if model.isLoading { key = "loading" }
        else if model.errorMessage != nil, signedOut { key = "signin" }
        else if let error = model.errorMessage { key = "error:\(error)" }
        else if model.tracks.isEmpty { key = "empty" }
        else { key = "list" }
        guard key != stateKey else { return }
        stateKey = key
        let bannerBox = NSView()
        bannerBox.addPinned(banner, insets: NSEdgeInsets(top: 0, left: Theme.Layout.contentInset, bottom: 0,
                                                          right: Theme.Layout.contentInset))
        var views: [NSView] = [bannerBox]
        if model.isLoading {
            views.append(SpinnerRow(verticalPadding: 140, large: true))
        } else if model.errorMessage != nil, signedOut {
            // A sign-in requirement, not a failure: the login prompt the FM
            // and liked pages show.
            let prompt = StateMessageView(.prompt(
                symbol: "calendar.circle", symbolSize: 52, title: String(localized: "登录后才能查看每日推荐"),
                subtitle: String(localized: "根据你的口味生成"), button: String(localized: "登录")) {
                AppRouter.shared.openLogin()
            })
            prompt.heightAnchor.constraint(equalToConstant: 300).isActive = true
            views.append(prompt)
        } else if let error = model.errorMessage {
            views.append(PageStateView.error(error, minHeight: 300) { [weak self] in self?.model.load() })
        } else if model.tracks.isEmpty {
            views.append(PageStateView(icon: "calendar.badge.clock", title: String(localized: "暂无每日推荐"),
                                       subtitle: String(localized: "多听几首歌培养口味，每天 6:00 更新")))
        }
        headerStack.replaceAll(views)
        list.headerDidChange()
    }
}

/// The 220pt banner: the first song's cover under a dark gradient, the date,
/// 每日推荐, its explanation and 播放全部, in a 12pt rounded rect.
private final class DailyBanner: NSView {
    let playAll = GradientCapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill", verticalPadding: 9,
                                        shadowColor: .black)
    private let image = ArtworkImageView(cornerRadius: Theme.Radius.large, glyph: false)
    private let gradient = CAGradientLayer()

    var coverURL: URL? {
        get { image.url }
        set { image.url = newValue }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Theme.Radius.large
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        image.translatesAutoresizingMaskIntoConstraints = false
        addPinned(image)
        let overlay = NSView()
        overlay.wantsLayer = true
        gradient.colors = [NSColor.black.withAlphaComponent(0.15).cgColor, NSColor.black.withAlphaComponent(0.72).cgColor]
        // Flipped layer geometry: start at the top.
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        overlay.layer?.addSublayer(gradient)
        addPinned(overlay)

        let calendar = NSImageView(image: NSImage.symbol("calendar", pointSize: 26, weight: .medium) ?? NSImage())
        calendar.contentTintColor = .white
        let date = NSTextField.label(DailySongsModel.dateString, font: .systemFont(ofSize: 14, weight: .medium),
                                     color: NSColor.white.withAlphaComponent(0.85))
        let dateRow = NSStackView(views: [calendar, date])
        dateRow.spacing = 8
        let title = NSTextField.label(String(localized: "每日推荐"), font: .systemFont(ofSize: 30, weight: .bold), color: .white)
        let subtitle = NSTextField.label(String(localized: "根据你的音乐口味 · 每天 6:00 更新"), font: .systemFont(ofSize: 12),
                                         color: NSColor.white.withAlphaComponent(0.7))
        let texts = NSStackView(views: [dateRow, title, subtitle])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 6
        texts.setDropShadow(opacity: 0.4, radius: 3, y: 1)
        for view in [texts, playAll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 220),
            texts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            texts.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            playAll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            playAll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: playAll.leadingAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - 最近播放

final class RecentsViewController: NSViewController, StackPageRevealing {
    private let model = RecentsModel()
    private let list = TrackListController(style: .compact)
    private let headerStack = PageStack(spacing: 16)
    private let picker = NSSegmentedControl()
    private let playAll = GradientCapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill", fontSize: 12.5,
                                                horizontalPadding: 14, verticalPadding: 7, shadowOpacity: 0)
    private var stateKey: String?
    private var shownTracks: [Track] = []

    override func loadView() {
        view = NSView()
        addChild(list)
        list.view.frame = view.bounds
        list.view.autoresizingMask = [.width, .height]
        view.addSubview(list.view)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "最近播放")
        list.source = .none
        list.context = .recents
        picker.segmentCount = RecentsModel.Mode.allCases.count
        for mode in RecentsModel.Mode.allCases {
            picker.setLabel(mode.title, forSegment: mode.rawValue)
        }
        picker.trackingMode = .selectOne
        picker.selectedSegment = model.mode.rawValue
        picker.target = self
        picker.action = #selector(modeChanged)
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.widthAnchor.constraint(lessThanOrEqualToConstant: 270).isActive = true
        playAll.onPress = { [weak self] in self?.model.playAll() }
        list.setHeader(headerStack, insets: NSEdgeInsets(top: 12, left: 0, bottom: 16, right: 0))
        model.onChange = { [weak self] in PageTransition.whenIdle(self) { self?.refresh() } }
        refresh()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // A revisit refreshes in place (the SwiftUI `.task(id: mode)`).
        model.load()
    }

    func pageWillReveal() { model.load() }

    @objc private func modeChanged() {
        guard let mode = RecentsModel.Mode(rawValue: picker.selectedSegment) else { return }
        model.select(mode)
    }

    private func refresh() {
        playAll.isEnabled = !model.records.isEmpty
        list.trailingTexts = model.trailingTexts
        let tracks = model.tracks
        if tracks != shownTracks {
            shownTracks = tracks
            list.setTracks(tracks)
        }
        let key = model.isLoading ? "loading" : (model.records.isEmpty ? "empty" : "list")
        guard key != stateKey else { return }
        stateKey = key
        let row = NSStackView()
        row.setViews([picker], in: .leading)
        row.setViews([playAll], in: .trailing)
        row.edgeInsets = NSEdgeInsets(top: 0, left: Theme.Layout.contentInset, bottom: 0, right: Theme.Layout.contentInset)
        var views: [NSView] = [row]
        if model.isLoading {
            views.append(SpinnerRow(verticalPadding: 140, large: true))
        } else if model.records.isEmpty {
            views.append(PageStateView(icon: "clock", title: String(localized: "暂无播放记录")))
        }
        headerStack.replaceAll(views)
        list.headerDidChange()
    }
}

// MARK: - 音乐云盘

final class CloudViewController: NSViewController {
    private let model = CloudLibraryContent()
    private let list = TrackListController(style: .compact)
    private let headerStack = PageStack(spacing: 16)
    private let sizeLabel = NSTextField.label(font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let playAll = GradientCapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill", fontSize: 12.5,
                                                horizontalPadding: 14, verticalPadding: 7, shadowOpacity: 0)
    private let searchField = ListSearchField(placeholder: String(localized: "搜索云盘歌曲"))
    private let summaryLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    private var stateKey: String?
    private var footerKey: String?
    private var shownTracks: [Track] = []
    private var bag = CancellableBag()

    override func loadView() {
        view = NSView()
        addChild(list)
        list.view.frame = view.bounds
        list.view.autoresizingMask = [.width, .height]
        view.addSubview(list.view)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "音乐云盘")
        list.source = .cloud
        list.context = .cloud
        playAll.onPress = { [weak self] in
            guard let self else { return }
            PlayerService.shared.play(tracks: self.model.tracks, source: .cloud, context: .cloud)
        }
        searchField.onChange = { [weak self] text in self?.model.filter = text }
        list.setHeader(headerStack, insets: NSEdgeInsets(top: 12, left: 0, bottom: 16, right: 0))
        coalescedChanges(of: model) { [weak self] in PageTransition.whenIdle(self) { self?.refresh() } }.store(in: &bag)
        refresh()
        if !model.isComplete { Task { await model.load() } }
    }

    private var isFiltering: Bool { TrackSearch.query(model.filter) != nil }

    private func refresh() {
        sizeLabel.stringValue = model.sizeInfo ?? ""
        sizeLabel.isHidden = model.sizeInfo == nil
        playAll.isEnabled = !model.items.isEmpty
        let displayed = model.filteredTracks
        if displayed != shownTracks {
            shownTracks = displayed
            // A search result plays the whole cloud list from that song.
            list.setTracks(displayed, queue: model.tracks)
        }
        summaryLabel.stringValue = String(localized: "找到 \(displayed.count) 首匹配歌曲")
        refreshHeader(matchCount: displayed.count)
        refreshFooter()
    }

    private func refreshHeader(matchCount: Int) {
        let key: String
        if model.isLoading { key = "loading" }
        else if model.items.isEmpty, let message = model.errorMessage { key = "error:\(message)" }
        else if model.items.isEmpty { key = "empty" }
        else if isFiltering { key = matchCount == 0 && !model.isLoadingMore && model.errorMessage == nil ? "nomatch" : "summary" }
        else { key = "list" }
        guard key != stateKey else { return }
        stateKey = key
        let row = NSStackView()
        row.setViews([sizeLabel], in: .leading)
        row.setViews([playAll, searchField], in: .trailing)
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: Theme.Layout.contentInset, bottom: 0, right: Theme.Layout.contentInset)
        var views: [NSView] = [row]
        switch key {
        case "loading": views.append(SpinnerRow(verticalPadding: 140, large: true))
        case "empty":
            views.append(PageStateView(icon: "icloud", title: String(localized: "云盘还没有歌曲"),
                                       subtitle: String(localized: "在官方客户端上传的歌曲会出现在这里")))
        case "list": break
        case "summary", "nomatch":
            let summary = NSView()
            summary.addPinned(summaryLabel, insets: NSEdgeInsets(top: 0, left: Theme.Layout.contentInset, bottom: 0,
                                                                  right: Theme.Layout.contentInset))
            views.append(summary)
            if key == "nomatch" {
                views.append(PageStateView(icon: "magnifyingglass", title: String(localized: "没有匹配的歌曲"),
                                           subtitle: String(localized: "试试其他歌名、歌手、专辑或文件名"), minHeight: 180))
            }
        default:
            views.append(PageStateView.error(model.errorMessage ?? "", minHeight: 300) { [weak self] in
                Task { await self?.model.load() }
            })
        }
        headerStack.replaceAll(views)
        list.headerDidChange()
    }

    /// Paging progress and a partial load's retry, so a search's results are
    /// never mistaken for the whole cloud.
    private func refreshFooter() {
        let key: String
        if model.items.isEmpty { key = "none" }
        else if model.isLoadingMore { key = isFiltering ? "loading-search" : "loading" }
        else if !model.isComplete, let message = model.errorMessage { key = "partial:\(message)" }
        else { key = "none" }
        guard key != footerKey else { return }
        footerKey = key
        switch key {
        case "loading", "loading-search":
            list.setFooter(SpinnerRow(note: key == "loading" ? String(localized: "正在加载云盘…")
                                                             : String(localized: "正在加载云盘，搜索结果会继续更新…")))
        case "none":
            list.setFooter(nil)
        default:
            let title = NSTextField.label(String(localized: "云盘未完整加载，搜索结果可能不完整"), font: .systemFont(ofSize: 11))
            let message = NSTextField.label(model.errorMessage ?? "", font: .systemFont(ofSize: 10),
                                            color: .secondaryLabelColor, lines: 0)
            message.alignment = .center
            let retry = ClosureButton(title: String(localized: "重试")) { [weak self] in Task { await self?.model.load() } }
            let stack = NSStackView(views: [title, message, retry])
            stack.orientation = .vertical
            stack.spacing = 8
            list.setFooter(stack, insets: NSEdgeInsets(top: 12, left: Theme.Layout.contentInset, bottom: 0,
                                                       right: Theme.Layout.contentInset))
        }
    }
}
#endif
