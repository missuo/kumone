#if os(macOS)
// 全部歌曲 — every song by an artist, paged as it scrolls (#208), in 热门 or
// 最新 order (`ArtistSongsModel`), as the shared native song list
// (`TrackListController`). The 热门/最新 picker, the song count and 播放全部
// head the list; the next page loads as the list's end comes into view, with
// a retry when a page fails.
import AppKit
import Combine

@MainActor
final class ArtistSongsViewController: NSViewController {
    private let model: ArtistSongsModel
    private let artistName: String
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?

    private let list = TrackListController(style: .compact)
    private let header = NSStackView()
    private let picker: NSSegmentedControl
    private let countLabel = NSTextField.label(font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let playAll = GradientCapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill",
                                               fontSize: 12.5, horizontalPadding: 14, verticalPadding: 7,
                                               shadowOpacity: 0)
    private let stateSlot = FlippedView()
    private var stateView: NSView?
    private var stateKey: String?
    private let footer = PagingFooterView()

    init(artistID: Int, name: String) {
        model = ArtistSongsModel(artistID: artistID)
        artistName = name
        picker = NSSegmentedControl(labels: MusicAPI.ArtistSongOrder.allCases.map(\.displayName),
                                    trackingMode: .selectOne, target: nil, action: nil)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    override func loadView() {
        view = FlippedView()
        title = artistName.isEmpty ? String(localized: "全部歌曲")
                                   : "\(artistName) · \(String(localized: "全部歌曲"))"
        addChild(list)
        list.view.translatesAutoresizingMaskIntoConstraints = false
        view.addPinned(list.view)
        list.source = .artist(model.artistID)
        list.context = artistName.isEmpty ? nil : .artist(id: model.artistID, name: artistName)

        picker.selectedSegment = 0
        picker.target = self
        picker.action = #selector(orderChanged)
        picker.setAccessibilityIdentifier("artistSongsOrder")
        playAll.onPress = { [weak self] in self?.playAllSongs() }
        playAll.setAccessibilityIdentifier("artistSongsPlayAll")
        let bar = NSStackView(views: [picker, countLabel, NSView(), playAll])
        bar.orientation = .horizontal
        bar.spacing = 12
        bar.alignment = .centerY
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 16
        header.detachesHiddenViews = true
        for section in [bar, stateSlot] as [NSView] {
            section.translatesAutoresizingMaskIntoConstraints = false
            header.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
        }
        let inset = Theme.Layout.contentInset
        list.setHeader(header, insets: NSEdgeInsets(top: 12, left: inset, bottom: 16, right: inset))
        footer.onRetry = { [weak self] in self?.loadMore() }
        footer.onVisible = { [weak self] in self?.loadMore() }
        list.setFooter(footer)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: model) { [weak self] in self?.render() }.store(in: &bag)
        render()
        loadTask = Task { [weak self] in await self?.model.load() }
    }

    @objc private func orderChanged() {
        let order = MusicAPI.ArtistSongOrder.allCases[max(0, picker.selectedSegment)]
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.model.setOrder(order) }
        list.scrollToTop()
    }

    private func playAllSongs() {
        let queue = list.playableQueue
        guard !queue.isEmpty else { return }
        PlayerService.shared.play(tracks: queue, source: list.source, context: list.context)
    }

    private func loadMore() {
        guard model.hasMore, !model.isLoadingMore, !model.isLoading else { return }
        Task { [weak self] in await self?.model.loadMore() }
    }

    private func render() {
        let tracks = model.tracks
        if let total = model.total, total > 0 {
            countLabel.stringValue = String(localized: "共 \(total) 首")
        } else {
            countLabel.stringValue = ""
        }
        playAll.isEnabled = !tracks.isEmpty
        list.setTracks(tracks)
        footer.update(isLoadingMore: model.isLoadingMore,
                      failed: model.errorMessage != nil && model.hasMore && !tracks.isEmpty)
        setState()
        list.headerDidChange()
        // The end may still be in view after a short page.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.footer.isVisibleInWindow else { return }
            self.loadMore()
        }
    }

    private func setState() {
        let tracks = model.tracks
        let kind: StateMessageView.Kind?
        let key: String?
        if tracks.isEmpty, model.isLoading || !model.hasLoaded && model.errorMessage == nil {
            kind = .loading
            key = "loading"
        } else if tracks.isEmpty, let message = model.errorMessage {
            kind = .error(message: message) { [weak self] in
                self?.loadTask = Task { [weak self] in await self?.model.load() }
            }
            key = "error-" + message
        } else if tracks.isEmpty {
            kind = .empty(symbol: "music.note.list", title: String(localized: "这位歌手还没有歌曲"), subtitle: nil)
            key = "empty"
        } else {
            kind = nil
            key = nil
        }
        guard key != stateKey else { return }
        stateKey = key
        stateView?.removeFromSuperview()
        stateView = nil
        stateSlot.isHidden = kind == nil
        guard let kind else { return }
        let state = StateMessageView(kind)
        stateSlot.addPinned(state)
        state.heightAnchor.constraint(equalToConstant: 300).isActive = true
        stateView = state
    }
}

/// The next page's spinner, or a retry when it failed; reports when it comes
/// into view (the list's end).
private final class PagingFooterView: FlippedView {
    var onRetry: (() -> Void)?
    var onVisible: (() -> Void)?
    private let spinner = NSProgressIndicator()
    private let retry = NSButton(title: String(localized: "重试"), target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        retry.bezelStyle = .push
        retry.target = self
        retry.action = #selector(retryPressed)
        retry.isHidden = true
        addSubview(spinner)
        addSubview(retry)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 52).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isVisibleInWindow: Bool { window != nil && !visibleRect.isEmpty }

    func update(isLoadingMore: Bool, failed: Bool) {
        if isLoadingMore { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        retry.isHidden = !failed || isLoadingMore
    }

    @objc private func retryPressed() { onRetry?() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { DispatchQueue.main.async { [weak self] in self?.onVisible?() } }
    }

    override func layout() {
        super.layout()
        spinner.frame = NSRect(x: (bounds.width - 16) / 2, y: 18, width: 16, height: 16)
        let size = retry.fittingSize
        retry.frame = NSRect(x: (bounds.width - size.width) / 2, y: 12, width: size.width, height: size.height)
    }
}
#endif
