#if os(iOS)
// 音乐云盘 (iOS): storage use and 播放全部, an in-list search (bar button or
// pull down at the top; 取消 or scrolling up puts it away), the paging status
// so a search is never mistaken for the whole cloud, and a partial load's
// retry. A search result plays the whole cloud from that song.
import Combine
import UIKit

final class CloudViewController: UIViewController {
    private let model = CloudLibraryContent()
    private let list = TrackListController(style: .compact)
    private let headerStack = UIStackView()
    private let topSlot = UIView()
    private let stateSlot = UIView()
    private let footerSlot = UIView()
    private let searchRow = ListSearchBarView(placeholder: String(localized: "搜索云盘歌曲"),
                                              hint: String(localized: "按歌名、歌手、专辑或文件名搜索"),
                                              identifier: "cloudSearch")
    private var showSearch = false
    private var topSignature: AnyHashable?
    private var stateSignature: AnyHashable?
    private var footerSignature: AnyHashable?
    private var navSignature: AnyHashable?
    private var lastTracks: [Track]?
    private var bag = CancellableBag()

    private var isFiltering: Bool { TrackSearch.query(model.filter) != nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .automatic
        // SwiftUI padded these library lists `contentInset - 10` on phones too.
        list.rowInsetOverride = Theme.Layout.contentInset - 10
        list.source = .cloud
        list.context = .cloud
        list.onPullDownAtTop = { [weak self] in self?.setSearch(true) }
        list.onScrollUpWhileSearching = { [weak self] in self?.setSearch(false, keepFilter: true) }
        embed(list)
        headerStack.axis = .vertical
        headerStack.spacing = 16
        headerStack.addArrangedSubview(topSlot)
        headerStack.addArrangedSubview(stateSlot)
        list.setHeader(headerStack, insets: UIEdgeInsets(top: 0, left: 0, bottom: 16, right: 0))
        list.setFooter(footerSlot)
        searchRow.onTextChange = { [weak self] text in self?.model.filter = text }
        searchRow.onCancel = { [weak self] in self?.setSearch(false) }
        coalescedChanges(of: model) { [weak self] in self?.render() }.store(in: &bag)
        #if DEBUG
        NotificationCenter.default.addObserver(forName: .kumoneDebugSearch, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, self.view.window != nil, let text = note.object as? String else { return }
                self.setSearch(true)
                self.searchRow.text = text
                self.model.filter = text
            }
        }
        #endif
        render()
        if !model.isComplete { Task { await model.load() } }
    }

    // MARK: Render

    private func render() {
        let tracks = model.filteredTracks
        if tracks != lastTracks {
            lastTracks = tracks
            list.setTracks(tracks, queue: model.tracks)
        }
        var changed = renderTop()
        changed = renderState(matchCount: tracks.count) || changed
        if changed { list.headerDidChange() }
        if renderFooter() { list.footerDidChange() }
        renderNavigation()
    }

    private enum TopState: Hashable {
        case search
        case actions(size: String?, playable: Bool)
    }

    private func renderTop() -> Bool {
        let state: TopState = showSearch ? .search : .actions(size: model.sizeInfo, playable: !model.items.isEmpty)
        guard AnyHashable(state) != topSignature else { return false }
        topSignature = AnyHashable(state)
        topSlot.subviews.forEach { $0.removeFromSuperview() }
        switch state {
        case .search:
            topSlot.addPinnedSubview(searchRow.padded(UIEdgeInsets(
                top: 8, left: Theme.Layout.contentInset - 8, bottom: 0, right: Theme.Layout.contentInset - 8)))
        case .actions(let size, let playable):
            let sizeLabel = UILabel()
            sizeLabel.text = size
            sizeLabel.font = .systemFont(ofSize: 12)
            sizeLabel.textColor = .secondaryLabel
            sizeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let play = CapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill", kind: .accent,
                                     fontSize: 12.5, horizontalPadding: 14, verticalPadding: 7)
            play.isEnabled = playable
            play.setContentCompressionResistancePriority(.required, for: .horizontal)
            play.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                PlayerService.shared.play(tracks: self.model.tracks, source: .cloud, context: .cloud)
            }, for: .touchUpInside)
            let spacer = UIView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [sizeLabel, spacer, play])
            row.alignment = .center
            row.spacing = 8
            topSlot.addPinnedSubview(row.padded(horizontal: Theme.Layout.contentInset, top: 12))
        }
        return true
    }

    private enum StateKind: Hashable {
        case loading, error(String), empty, summary(count: Int, settled: Bool, searching: Bool), none
    }

    private func renderState(matchCount: Int) -> Bool {
        let state: StateKind
        if model.isLoading { state = .loading }
        else if model.items.isEmpty, let message = model.errorMessage { state = .error(message) }
        else if model.items.isEmpty { state = .empty }
        else if isFiltering {
            state = .summary(count: matchCount, settled: !model.isLoadingMore && model.errorMessage == nil,
                             searching: showSearch)
        } else { state = .none }
        guard AnyHashable(state) != stateSignature else { return false }
        stateSignature = AnyHashable(state)
        stateSlot.subviews.forEach { $0.removeFromSuperview() }
        switch state {
        case .loading:
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            stateSlot.addPinnedSubview(spinner)
            spinner.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        case .error(let message):
            stateSlot.addPinnedSubview(PageStateView.error(message) { [weak self] in
                guard let self else { return }
                Task { await self.model.load() }
            })
        case .empty:
            stateSlot.addPinnedSubview(PageStateView(symbol: "icloud", title: String(localized: "云盘还没有歌曲"),
                                                     subtitle: String(localized: "在官方客户端上传的歌曲会出现在这里")))
        case .summary(let count, let settled, let searching):
            stateSlot.addPinnedSubview(SongSearchSummaryView(
                count: count, isSettled: settled, emptySubtitle: String(localized: "试试其他歌名、歌手、专辑或文件名"),
                horizontalPadding: Theme.Layout.contentInset,
                onClear: searching ? nil : { [weak self] in self?.model.filter = "" }))
        case .none:
            break
        }
        stateSlot.isHidden = state == .none
        return true
    }

    private enum FooterState: Hashable { case none, loadingMore(filtering: Bool), partial(String) }

    private func renderFooter() -> Bool {
        let state: FooterState
        if model.items.isEmpty { state = .none }
        else if model.isLoadingMore { state = .loadingMore(filtering: isFiltering) }
        else if !model.isComplete, let message = model.errorMessage { state = .partial(message) }
        else { state = .none }
        guard AnyHashable(state) != footerSignature else { return false }
        footerSignature = AnyHashable(state)
        footerSlot.subviews.forEach { $0.removeFromSuperview() }
        switch state {
        case .none: break
        case .loadingMore(let filtering):
            footerSlot.addPinnedSubview(LoadingStatusView(note: filtering
                ? String(localized: "正在加载云盘，搜索结果会继续更新…") : String(localized: "正在加载云盘…")),
                insets: UIEdgeInsets(top: 12, left: 0, bottom: 0, right: 0))
        case .partial(let message):
            footerSlot.addPinnedSubview(IncompleteLoadView(
                title: String(localized: "云盘未完整加载，搜索结果可能不完整"), message: message) { [weak self] in
                guard let self else { return }
                Task { await self.model.load() }
            }, insets: UIEdgeInsets(top: 12, left: Theme.Layout.contentInset, bottom: 0, right: Theme.Layout.contentInset))
        }
        return true
    }

    private func renderNavigation() {
        let state = [showSearch, model.items.isEmpty]
        guard AnyHashable(state) != navSignature else { return }
        navSignature = AnyHashable(state)
        title = showSearch ? String(localized: "搜索云盘歌曲") : String(localized: "音乐云盘")
        if !showSearch && !model.items.isEmpty {
            let search = UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"),
                                         primaryAction: UIAction { [weak self] _ in self?.setSearch(true) })
            search.accessibilityLabel = String(localized: "在云盘内查找")
            search.accessibilityIdentifier = "cloudSearchButton"
            navigationItem.rightBarButtonItem = search
        } else {
            navigationItem.rightBarButtonItem = nil
        }
    }

    private func setSearch(_ active: Bool, keepFilter: Bool = false) {
        guard active != showSearch, !model.items.isEmpty || !active else { return }
        showSearch = active
        list.isSearchActive = active
        if active {
            list.scrollToTop(animated: false)
            searchRow.text = model.filter
        } else {
            searchRow.searchBar.searchTextField.resignFirstResponder()
            if !keepFilter { model.filter = "" }
        }
        if UIAccessibility.isReduceMotionEnabled || view.window == nil {
            render()
        } else {
            UIView.transition(with: topSlot, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.render()
            }
        }
        if active { searchRow.focus() }
    }
}
#endif
