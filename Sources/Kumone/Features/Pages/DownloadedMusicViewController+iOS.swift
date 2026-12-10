#if os(iOS)
// 已下载 (iOS): saved songs (or one saved album / playlist) with 下载任务 and
// 播放全部; 选择 turns on multi-selection for 全选 / 移除下载. The header's
// count and buttons share a row while they fit, then stack (ViewThatFits).
import Combine
import UIKit

final class DownloadedMusicViewController: UIViewController {
    private let model: DownloadedMusicModel
    private let list = TrackListController(style: .full)
    private let headerStack = UIStackView()
    private let topSlot = UIView()
    private let stateSlot = UIView()
    private var topSignature: AnyHashable?
    private var stateSignature: AnyHashable?
    private var lastTracks: [Track]?
    private var selectButton: UIBarButtonItem?

    init(collectionID: String? = nil) {
        model = DownloadedMusicModel(collectionID: collectionID)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        // A surface of its own: a saved-collection page must not show the
        // previous list through it.
        view.backgroundColor = .systemBackground
        navigationItem.title = model.title
        navigationItem.largeTitleDisplayMode = model.collectionID == nil ? .always : .never
        let select = UIBarButtonItem(title: String(localized: "选择"), primaryAction: UIAction { [weak self] _ in
            self?.model.toggleSelecting()
        })
        select.accessibilityIdentifier = "select-downloads"
        navigationItem.rightBarButtonItem = select
        selectButton = select

        // SwiftUI padded these library lists `contentInset - 10` on phones too.

        list.rowInsetOverride = Theme.Layout.contentInset - 10

        list.source = .none
        list.onSelectionChange = { [weak self] ids in self?.model.selectedIDs = ids }
        embed(list)
        headerStack.axis = .vertical
        headerStack.spacing = 16
        headerStack.addArrangedSubview(topSlot)
        headerStack.addArrangedSubview(stateSlot)
        list.setHeader(headerStack, insets: UIEdgeInsets(top: 0, left: 0, bottom: 16, right: 0))
        model.onChange = { [weak self] in self?.render() }
        render()
        model.start()
    }

    private func render() {
        guard isViewLoaded else { return }
        let tracks = model.visibleTracks
        if tracks != lastTracks {
            lastTracks = tracks
            list.setTracks(tracks)
        }
        if list.isSelecting != model.isSelecting { list.isSelecting = model.isSelecting }
        if list.selectedTrackIDs != model.selectedIDs { list.setSelectedTrackIDs(model.selectedIDs) }
        list.isInteractionEnabled = !model.isRemoving
        navigationItem.title = model.title
        selectButton?.title = model.isSelecting ? String(localized: "完成") : String(localized: "选择")
        selectButton?.isEnabled = !model.isRemoving && (model.isSelecting || !model.tracks.isEmpty)
        selectButton?.style = model.isSelecting ? .done : .plain

        var changed = renderTop()
        changed = renderState() || changed
        if changed { list.headerDidChange() }
    }

    private enum TopState: Hashable {
        case selecting(count: Int, allSelected: Bool, removing: Bool)
        case header(count: Int, pending: Int)
    }

    private func renderTop() -> Bool {
        let state: TopState = model.isSelecting
            ? .selecting(count: model.selectedIDs.count, allSelected: model.allSelected, removing: model.isRemoving)
            : .header(count: model.tracks.count, pending: model.pendingCount)
        guard AnyHashable(state) != topSignature else { return false }
        topSignature = AnyHashable(state)
        topSlot.subviews.forEach { $0.removeFromSuperview() }
        let content: UIView
        switch state {
        case .selecting(let count, let allSelected, let removing):
            content = selectionHeader(count: count, allSelected: allSelected, removing: removing)
        case .header(let count, let pending):
            content = AdaptiveActionHeader(count: count, pending: pending, playEnabled: count > 0,
                                           onTasks: { AppRouter.shared.open(.downloadTasks) },
                                           onPlay: { [weak self] in self?.model.playAll() })
        }
        topSlot.addPinnedSubview(content.padded(horizontal: Theme.Layout.contentInset, top: 12))
        return true
    }

    private func selectionHeader(count: Int, allSelected: Bool, removing: Bool) -> UIView {
        let label = UILabel()
        label.text = String(localized: "已选择 \(count) 首")
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabel
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let toggle = Self.borderless(allSelected ? String(localized: "取消全选") : String(localized: "全选"),
                                     color: NativeTheme.accent) { [weak self] in self?.model.toggleSelectAll() }
        toggle.accessibilityIdentifier = "select-all-downloads"
        let remove = Self.borderless(String(localized: "移除下载"), color: .systemRed) { [weak self] in
            guard let self, let prompt = self.model.removalPrompt() else { return }
            self.presentRemovalPrompt(prompt)
        }
        remove.accessibilityIdentifier = "remove-selected-downloads"
        remove.isEnabled = count > 0 && !removing
        toggle.isEnabled = !removing
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, spacer, toggle, remove])
        row.spacing = 12
        row.alignment = .center
        return row
    }

    private static func borderless(_ title: String, color: UIColor, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.borderless()
        config.title = title
        config.baseForegroundColor = color
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 12.5, weight: .medium)
            return attributes
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    private enum StateKind: Hashable { case loading, error(String), empty, none }

    private func renderState() -> Bool {
        let state: StateKind
        if !model.isReady { state = .loading }
        else if let error = model.errorMessage, model.tracks.isEmpty { state = .error(error) }
        else if model.tracks.isEmpty { state = .empty }
        else { state = .none }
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
            stateSlot.addPinnedSubview(PageStateView(symbol: "exclamationmark.triangle",
                                                     title: String(localized: "无法读取下载"), subtitle: message))
        case .empty:
            stateSlot.addPinnedSubview(PageStateView(symbol: "arrow.down.circle", title: String(localized: "还没有下载歌曲"),
                                                     subtitle: String(localized: "在歌曲菜单或歌单页面选择下载，即可离线收听")))
        case .none:
            break
        }
        stateSlot.isHidden = state == .none
        return true
    }
}

/// 已下载 N 首 with 下载任务 and 播放全部: one row while it fits, else the
/// count above the buttons, else everything stacked (`ViewThatFits`).
private final class AdaptiveActionHeader: UIView {
    private let countLabel = UILabel()
    private let tasks: CapsuleButton
    private let play: CapsuleButton
    private let outer = UIStackView()
    private let actions = UIStackView()

    init(count: Int, pending: Int, playEnabled: Bool, onTasks: @escaping () -> Void, onPlay: @escaping () -> Void) {
        let tasksTitle = pending > 0 ? String(localized: "下载任务") + " \(pending)" : String(localized: "下载任务")
        tasks = CapsuleButton(title: tasksTitle, symbol: "arrow.down.circle", kind: .secondary, fontSize: 12.5,
                              horizontalPadding: 14, verticalPadding: 7)
        play = CapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill", kind: .accent, fontSize: 12.5,
                             horizontalPadding: 14, verticalPadding: 7)
        super.init(frame: .zero)
        tasks.accessibilityLabel = pending > 0 ? "\(String(localized: "下载任务")) \(pending)" : String(localized: "下载任务")
        countLabel.text = String(localized: "已下载 \(count) 首")
        countLabel.font = .systemFont(ofSize: 12)
        countLabel.textColor = .secondaryLabel
        play.isEnabled = playEnabled
        tasks.addAction(UIAction { _ in onTasks() }, for: .touchUpInside)
        play.addAction(UIAction { _ in onPlay() }, for: .touchUpInside)
        actions.spacing = 10
        actions.alignment = .center
        actions.addArrangedSubview(tasks)
        actions.addArrangedSubview(play)
        outer.addArrangedSubview(countLabel)
        outer.addArrangedSubview(actions)
        addPinnedSubview(outer)
        apply(level: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var level = -1

    override func layoutSubviews() {
        let width = bounds.width
        let count = countLabel.intrinsicContentSize.width
        let tasksWidth = tasks.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        let playWidth = play.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        let row = tasksWidth + 10 + playWidth
        let next = count + 12 + row <= width ? 0 : (row <= width ? 1 : 2)
        if width > 0 { apply(level: next) }
        super.layoutSubviews()
    }

    private func apply(level next: Int) {
        guard next != level else { return }
        level = next
        switch next {
        case 0:
            outer.axis = .horizontal
            outer.alignment = .center
            outer.distribution = .equalSpacing
            outer.spacing = 12
            actions.axis = .horizontal
            actions.alignment = .center
        case 1:
            outer.axis = .vertical
            outer.alignment = .leading
            outer.distribution = .fill
            outer.spacing = 12
            actions.axis = .horizontal
            actions.alignment = .center
        default:
            outer.axis = .vertical
            outer.alignment = .leading
            outer.distribution = .fill
            outer.spacing = 12
            actions.axis = .vertical
            actions.alignment = .leading
            actions.spacing = 8
        }
        invalidateIntrinsicContentSize()
        // The list re-measures its header on the next pass.
        DispatchQueue.main.async { [weak self] in
            (self?.owningViewController as? TrackListController)?.headerDidChange()
        }
    }
}
#endif
