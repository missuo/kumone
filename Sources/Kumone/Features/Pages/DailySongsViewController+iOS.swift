#if os(iOS)
// 每日推荐 (iOS): the plain header (date, 每日推荐, its note and 播放全部 —
// on a phone the desktop banner art took a third of the screen), then the
// songs with 不感兴趣 replacing a recommendation in place.
import UIKit

final class DailySongsViewController: UIViewController {
    private let model = DailySongsModel()
    private let list = TrackListController(style: .full)
    private let headerSlot = UIView()
    private var signature: AnyHashable?
    private var lastTracks: [Track]?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = String(localized: "每日推荐")
        // SwiftUI padded these library lists `contentInset - 10` on phones too.
        list.rowInsetOverride = Theme.Layout.contentInset - 10
        list.source = .daily
        list.context = .daily
        list.onRecommendationReplaced = { [weak self] rejected, replacement in
            self?.model.replace(rejected, with: replacement)
        }
        embed(list)
        list.setHeader(headerSlot)
        model.onChange = { [weak self] in self?.render() }
        render()
        model.loadIfNeeded()
    }

    private enum State: Hashable {
        case loading, error(String), empty, list(playable: Bool)
    }

    private func render() {
        let tracks = model.displayed
        if tracks != lastTracks {
            lastTracks = tracks
            list.setTracks(tracks)
        }
        let state: State
        if model.isLoading { state = .loading }
        else if let message = model.errorMessage { state = .error(message) }
        else if model.tracks.isEmpty { state = .empty }
        else { state = .list(playable: !model.tracks.isEmpty) }
        guard AnyHashable(state) != signature else { return }
        signature = AnyHashable(state)

        let stack = UIStackView(arrangedSubviews: [plainHeader(playEnabled: !model.tracks.isEmpty)
            .padded(horizontal: Theme.Layout.contentInset, top: 16)])
        stack.axis = .vertical
        stack.spacing = 20
        switch state {
        case .loading:
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            spinner.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
            stack.addArrangedSubview(spinner)
        case .error(let message):
            stack.addArrangedSubview(PageStateView.error(message) { [weak self] in self?.model.load() })
        case .empty:
            stack.addArrangedSubview(PageStateView(symbol: "calendar.badge.clock", title: String(localized: "暂无每日推荐"),
                                                   subtitle: String(localized: "多听几首歌培养口味，每天 6:00 更新")))
        case .list:
            break
        }
        headerSlot.subviews.forEach { $0.removeFromSuperview() }
        headerSlot.addPinnedSubview(stack, insets: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0))
        list.headerDidChange()
    }

    private func plainHeader(playEnabled: Bool) -> UIView {
        let calendar = UIImageView(image: UIImage(systemName: "calendar",
                                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
        calendar.tintColor = .secondaryLabel
        let date = UILabel()
        date.text = DailySongsModel.dateString
        date.font = .systemFont(ofSize: 13, weight: .medium)
        date.textColor = .secondaryLabel
        let dateRow = UIStackView(arrangedSubviews: [calendar, date])
        dateRow.spacing = 6
        dateRow.alignment = .center
        let title = UILabel()
        title.text = String(localized: "每日推荐")
        title.font = .systemFont(ofSize: 26, weight: .bold)
        title.accessibilityTraits = .header
        let note = UILabel()
        note.text = String(localized: "根据你的音乐口味 · 每天 6:00 更新")
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabel
        note.numberOfLines = 2
        let info = UIStackView(arrangedSubviews: [dateRow, title, note])
        info.axis = .vertical
        info.alignment = .leading
        info.spacing = 4
        let play = CapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill", kind: .accent, verticalPadding: 9)
        play.isEnabled = playEnabled
        play.setContentCompressionResistancePriority(.required, for: .horizontal)
        play.setContentHuggingPriority(.required, for: .horizontal)
        play.addAction(UIAction { [weak self] _ in self?.model.playAll() }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [info, play])
        row.alignment = .bottom
        row.spacing = 12
        return row
    }
}
#endif
