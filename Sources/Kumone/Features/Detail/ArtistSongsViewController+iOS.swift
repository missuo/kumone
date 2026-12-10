#if os(iOS)
// 全部歌曲 — every song by an artist, paged as it scrolls (#208), in 热门 or
// 最新 order (`ArtistSongsModel`), as the shared native song list
// (`TrackListController`): a 热门/最新 picker and 播放全部 head the list, a
// spinner (or retry) ends it while the next page loads.
import Combine
import UIKit

@MainActor
final class ArtistSongsViewController: UIViewController {
    private let model: ArtistSongsModel
    private let artistName: String
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?

    private let list = TrackListController(style: .compact)
    private let header = UIStackView()
    private let picker: UISegmentedControl
    private let playAll = GradientCapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill",
                                               fontSize: 12.5, horizontalPadding: 14, verticalPadding: 7,
                                               shadowOpacity: 0)
    private let stateSlot = UIView()
    private var stateKey: String?
    private let footer = PagingFooterView()

    init(artistID: Int, name: String) {
        model = ArtistSongsModel(artistID: artistID)
        artistName = name
        picker = UISegmentedControl(items: MusicAPI.ArtistSongOrder.allCases.map(\.displayName))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = artistName.isEmpty ? String(localized: "全部歌曲")
                                                  : "\(artistName) · \(String(localized: "全部歌曲"))"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemBackground
        addChild(list)
        list.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(list.view)
        NSLayoutConstraint.activate([
            list.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            list.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            list.view.topAnchor.constraint(equalTo: view.topAnchor),
            list.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        list.didMove(toParent: self)
        list.source = .artist(model.artistID)
        list.context = artistName.isEmpty ? nil : .artist(id: model.artistID, name: artistName)

        picker.selectedSegmentIndex = 0
        picker.accessibilityIdentifier = "artistSongsOrder"
        picker.addAction(UIAction { [weak self] _ in self?.orderChanged() }, for: .valueChanged)
        playAll.accessibilityIdentifier = "artistSongsPlayAll"
        playAll.addAction(UIAction { [weak self] _ in self?.playAllSongs() }, for: .primaryActionTriggered)
        let bar = UIStackView(arrangedSubviews: [picker, UIView(), playAll])
        bar.alignment = .center
        bar.spacing = 12
        header.axis = .vertical
        header.spacing = 16
        header.addArrangedSubview(bar)
        header.addArrangedSubview(stateSlot)
        let inset: CGFloat = BrowseLayout.isCompact(traitCollection) ? 16 : Theme.Layout.contentInset
        list.setHeader(header, insets: UIEdgeInsets(top: 12, left: inset, bottom: 16, right: inset))
        footer.onRetry = { [weak self] in self?.loadMore() }
        footer.onVisible = { [weak self] in self?.loadMore() }
        list.setFooter(footer)

        coalescedChanges(of: model) { [weak self] in self?.render() }.store(in: &bag)
        render()
        loadTask = Task { [weak self] in await self?.model.load() }
    }

    private func orderChanged() {
        let order = MusicAPI.ArtistSongOrder.allCases[max(0, picker.selectedSegmentIndex)]
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.model.setOrder(order) }
        list.scrollToTop(animated: false)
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
        playAll.isEnabled = !tracks.isEmpty
        list.setTracks(tracks)
        footer.update(isLoading: model.isLoadingMore,
                      failed: model.errorMessage != nil && model.hasMore && !tracks.isEmpty)
        if updateState() { list.headerDidChange() }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.footer.isOnScreen else { return }
            self.loadMore()
        }
    }

    /// Returns whether the state view changed.
    private func updateState() -> Bool {
        let tracks = model.tracks
        let kind: StateMessageView.Kind?
        let key: String?
        if tracks.isEmpty, model.isLoading || !model.hasLoaded && model.errorMessage == nil {
            (kind, key) = (.loading, "loading")
        } else if tracks.isEmpty, let message = model.errorMessage {
            kind = .error(message: message) { [weak self] in
                self?.loadTask = Task { [weak self] in await self?.model.load() }
            }
            key = "error-" + message
        } else if tracks.isEmpty {
            kind = .empty(symbol: "music.note.list", title: String(localized: "这位歌手还没有歌曲"), subtitle: nil)
            key = "empty"
        } else {
            (kind, key) = (nil, nil)
        }
        guard key != stateKey else { return false }
        stateKey = key
        stateSlot.subviews.forEach { $0.removeFromSuperview() }
        stateSlot.isHidden = kind == nil
        if let kind {
            let state = StateMessageView(kind)
            stateSlot.addPinnedSubview(state)
            state.heightAnchor.constraint(equalToConstant: 300).isActive = true
        }
        return true
    }
}

/// The next page's spinner, or a retry when it failed; reports when it
/// comes on screen (the list's end).
private final class PagingFooterView: UIView {
    var onRetry: (() -> Void)?
    var onVisible: (() -> Void)?
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var retry = UIButton(configuration: .bordered(), primaryAction: UIAction(title: String(localized: "重试")) {
        [weak self] _ in self?.onRetry?()
    })

    override init(frame: CGRect) {
        super.init(frame: frame)
        spinner.hidesWhenStopped = true
        addSubview(spinner)
        addSubview(retry)
        retry.isHidden = true
        heightAnchor.constraint(equalToConstant: 56).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isOnScreen: Bool {
        guard let window else { return false }
        return convert(bounds, to: window).intersects(window.bounds)
    }

    func update(isLoading: Bool, failed: Bool) {
        if isLoading { spinner.startAnimating() } else { spinner.stopAnimating() }
        retry.isHidden = !failed || isLoading
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { DispatchQueue.main.async { [weak self] in self?.onVisible?() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        retry.sizeToFit()
        retry.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}
#endif
