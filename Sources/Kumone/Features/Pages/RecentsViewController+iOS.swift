#if os(iOS)
// 最近播放 (iOS): 最近播放 / 本周排行 / 总排行 and 播放全部 above compact rows
// whose trailing column shows when the song was played or how often.
import UIKit

final class RecentsViewController: UIViewController {
    private let model = RecentsModel()
    private let list = TrackListController(style: .compact)
    private let headerStack = UIStackView()
    private let segmented = UISegmentedControl(items: RecentsModel.Mode.allCases.map(\.title))
    private let playAll = CapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill", kind: .accent,
                                        fontSize: 12.5, horizontalPadding: 14, verticalPadding: 7)
    private let stateSlot = UIView()
    private var stateSignature: AnyHashable?
    private var lastTracks: [Track]?
    private var lastTexts: [Int: String] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = String(localized: "最近播放")
        // SwiftUI padded these library lists `contentInset - 10` on phones too.
        list.rowInsetOverride = Theme.Layout.contentInset - 10
        list.context = .recents
        embed(list)

        segmented.selectedSegmentIndex = model.mode.rawValue
        segmented.addAction(UIAction { [weak self] _ in
            guard let self, let mode = RecentsModel.Mode(rawValue: self.segmented.selectedSegmentIndex) else { return }
            self.model.select(mode)
        }, for: .valueChanged)
        // Gives way on a narrow phone rather than pushing 播放全部 out.
        let segmentWidth = segmented.widthAnchor.constraint(equalToConstant: 270)
        segmentWidth.priority = .defaultHigh
        segmentWidth.isActive = true
        segmented.widthAnchor.constraint(lessThanOrEqualToConstant: 270).isActive = true
        segmented.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        playAll.setContentCompressionResistancePriority(.required, for: .horizontal)
        playAll.addAction(UIAction { [weak self] _ in self?.model.playAll() }, for: .touchUpInside)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 12).isActive = true
        let row = UIStackView(arrangedSubviews: [segmented, spacer, playAll])
        row.alignment = .center
        headerStack.axis = .vertical
        headerStack.spacing = 16
        headerStack.addArrangedSubview(row.padded(horizontal: Theme.Layout.contentInset, top: 12))
        headerStack.addArrangedSubview(stateSlot)
        list.setHeader(headerStack, insets: UIEdgeInsets(top: 0, left: 0, bottom: 16, right: 0))

        model.onChange = { [weak self] in self?.render() }
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // A revisit refreshes in place (the SwiftUI `.task(id: mode)`).
        model.load()
    }

    private enum State: Hashable { case loading, empty, list }

    private func render() {
        let tracks = model.tracks
        let texts = model.trailingTexts
        if tracks != lastTracks || texts != lastTexts {
            lastTracks = tracks
            lastTexts = texts
            list.trailingTexts = texts
            list.setTracks(tracks)
        }
        playAll.isEnabled = !tracks.isEmpty
        let state: State = model.isLoading ? .loading : (tracks.isEmpty ? .empty : .list)
        guard AnyHashable(state) != stateSignature else { return }
        stateSignature = AnyHashable(state)
        stateSlot.subviews.forEach { $0.removeFromSuperview() }
        switch state {
        case .loading:
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            stateSlot.addPinnedSubview(spinner)
            spinner.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        case .empty:
            stateSlot.addPinnedSubview(PageStateView(symbol: "clock", title: String(localized: "暂无播放记录")))
        case .list:
            break
        }
        stateSlot.isHidden = state == .list
        list.headerDidChange()
    }
}
#endif
