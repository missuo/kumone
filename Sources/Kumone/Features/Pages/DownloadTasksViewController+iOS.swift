#if os(iOS)
// 下载任务 (iOS): 任务：N, 全部暂停 / 继续全部 and a 更多下载操作 menu (重试失败任务,
// 取消未完成任务), then each unfinished job — artwork, song, controls, a
// progress bar and status / bytes — working jobs first. Progress ticks only
// refresh the visible rows' bars and byte counts.
import Combine
import UIKit

final class DownloadTasksViewController: UIViewController, UICollectionViewDelegate {
    private enum Section: Hashable { case header, jobs }
    private enum Item: Hashable { case header, job(UUID) }

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var jobs: [UUID: DownloadJob] = [:]
    private var bag = CancellableBag()
    private let header = TasksHeaderView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = String(localized: "下载任务")
        navigationItem.largeTitleDisplayMode = .automatic

        let layout = UICollectionViewCompositionalLayout { index, _ in
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(80))
            let item = NSCollectionLayoutItem(layoutSize: size)
            let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            if index == 1 {
                section.interGroupSpacing = 8
                let inset = Theme.Layout.contentInset - 10
                section.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: inset, bottom: Self.bottomClearance,
                                                                trailing: inset)
            }
            return section
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        view.addSubview(collectionView)
        adoptContentScrollView(collectionView)

        let headerRegistration = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            if self.header.superview !== cell.contentView {
                self.header.removeFromSuperview()
                cell.contentView.addPinnedSubview(self.header)
            }
        }
        let jobRegistration = UICollectionView.CellRegistration<DownloadTaskCell, Item> { [weak self] cell, _, item in
            guard case .job(let id) = item, let job = self?.jobs[id] else { return }
            cell.show(job)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .header:
                return collectionView.dequeueConfiguredReusableCell(using: headerRegistration, for: indexPath, item: item)
            case .job:
                return collectionView.dequeueConfiguredReusableCell(using: jobRegistration, for: indexPath, item: item)
            }
        }
        header.onCancelAll = { [weak self] in self?.presentRemovalPrompt(DownloadTaskActions.cancelAllPrompt) }

        coalescedChanges(of: DownloadManager.shared) { [weak self] in self?.applyJobs() }.store(in: &bag)
        DownloadManager.shared.progress.$values
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.refreshProgress() } }
            .store(in: &bag)
        applyJobs()
        Task { await DownloadManager.shared.start() }
    }

    private static var bottomClearance: CGFloat {
        if #available(iOS 26.0, *) { return Theme.Layout.scrollBreathingMargin }
        return Theme.Layout.FloatingChrome.extraPadding
    }

    private func applyJobs() {
        let displayed = DownloadTaskActions.displayedJobs
        let previous = jobs
        jobs = Dictionary(displayed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        header.update(count: DownloadManager.shared.pendingJobs.count)
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.header, .jobs])
        snapshot.appendItems([.header], toSection: .header)
        var seen = Set<UUID>()
        let ids = displayed.compactMap { seen.insert($0.id).inserted ? Item.job($0.id) : nil }
        snapshot.appendItems(ids, toSection: .jobs)
        let changed = ids.filter { item in
            guard case .job(let id) = item, let old = previous[id], let new = jobs[id] else { return false }
            return Self.rowKey(old) != Self.rowKey(new)
        }
        snapshot.reconfigureItems(changed)
        snapshot.reconfigureItems([.header])
        dataSource.apply(snapshot, animatingDifferences: view.window != nil && !UIAccessibility.isReduceMotionEnabled)
    }

    /// What a row shows besides live progress.
    private static func rowKey(_ job: DownloadJob) -> String {
        "\(job.status.label)|\(job.errorMessage ?? "")|\(job.allowsMetered)|\(job.track.name)"
    }

    private func refreshProgress() {
        for cell in collectionView.visibleCells {
            (cell as? DownloadTaskCell)?.refreshProgress()
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool { false }
}

/// 任务：N, the two capsules and the ellipsis menu; the empty state below
/// while there is nothing to show.
private final class TasksHeaderView: UIView {
    var onCancelAll: (() -> Void)?
    private let countLabel = UILabel()
    private let pause = CapsuleButton(title: String(localized: "全部暂停"), symbol: "pause.fill", kind: .secondary,
                                      fontSize: 12.5, horizontalPadding: 14, verticalPadding: 7)
    private let resume = CapsuleButton(title: String(localized: "继续全部"), symbol: "play.fill", kind: .secondary,
                                       fontSize: 12.5, horizontalPadding: 14, verticalPadding: 7)
    private let more = UIButton(type: .system)
    private let empty = PageStateView(symbol: "arrow.down.circle", title: String(localized: "暂无下载任务"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        countLabel.font = .systemFont(ofSize: 12)
        countLabel.textColor = .secondaryLabel
        countLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pause.addAction(UIAction { _ in DownloadTaskActions.pauseAll() }, for: .touchUpInside)
        resume.addAction(UIAction { _ in DownloadTaskActions.resumeAll() }, for: .touchUpInside)
        for button in [pause, resume] { button.setContentCompressionResistancePriority(.required, for: .horizontal) }
        more.setImage(UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)),
                      for: .normal)
        more.tintColor = .label
        more.backgroundColor = .primary(0.06)
        more.layer.cornerRadius = 15
        more.showsMenuAsPrimaryAction = true
        more.accessibilityLabel = String(localized: "更多下载操作")
        more.menu = UIMenu(children: [
            UIAction(title: String(localized: "重试失败任务")) { _ in DownloadTaskActions.retryFailed() },
            UIAction(title: String(localized: "取消未完成任务"), attributes: .destructive) { [weak self] _ in self?.onCancelAll?() },
        ])
        NSLayoutConstraint.activate([
            more.widthAnchor.constraint(equalToConstant: 30),
            more.heightAnchor.constraint(equalToConstant: 30),
        ])
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [countLabel, spacer, pause, resume, more])
        row.spacing = 10
        row.alignment = .center
        let stack = UIStackView(arrangedSubviews: [row.padded(horizontal: Theme.Layout.contentInset, top: 12), empty])
        stack.axis = .vertical
        stack.spacing = 16
        addPinnedSubview(stack)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(count: Int) {
        countLabel.text = String(localized: "任务：\(count)")
        pause.isEnabled = DownloadTaskActions.canPauseAll
        resume.isEnabled = DownloadTaskActions.canResumeAll
        more.isEnabled = count > 0
        more.alpha = count > 0 ? 1 : 0.5
        empty.isHidden = count > 0
    }
}

/// One job: 42pt artwork, title / artists, controls, progress and status.
private final class DownloadTaskCell: UICollectionViewCell {
    private let artwork = ArtworkImageView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let controls = UIStackView()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let statusLabel = UILabel()
    private let bytesLabel = UILabel()
    private let wifiButton = UIButton(type: .system)
    private var job: DownloadJob?

    override init(frame: CGRect) {
        super.init(frame: frame)
        artwork.shape = .rounded(Theme.Radius.small)
        artwork.animatesReveal = false
        let side = UIFontMetrics(forTextStyle: .body).scaledValue(for: 42)
        artwork.widthAnchor.constraint(equalToConstant: side).isActive = true
        artwork.heightAnchor.constraint(equalToConstant: side).isActive = true
        titleLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17, weight: .medium))
        titleLabel.adjustsFontForContentSizeCategory = true
        artistLabel.font = .preferredFont(forTextStyle: .caption1)
        artistLabel.adjustsFontForContentSizeCategory = true
        artistLabel.textColor = .secondaryLabel
        let names = UIStackView(arrangedSubviews: [titleLabel, artistLabel])
        names.axis = .vertical
        names.spacing = 2
        controls.spacing = 0
        controls.setContentHuggingPriority(.required, for: .horizontal)
        let top = UIStackView(arrangedSubviews: [names, controls])
        top.spacing = 10
        top.alignment = .center
        progressView.progressTintColor = NativeTheme.accent
        for label in [statusLabel, bytesLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabel
        }
        statusLabel.numberOfLines = 2
        bytesLabel.setContentHuggingPriority(.required, for: .horizontal)
        bytesLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let statusRow = UIStackView(arrangedSubviews: [statusLabel, bytesLabel])
        statusRow.spacing = 8
        wifiButton.setTitle(String(localized: "使用当前网络下载"), for: .normal)
        wifiButton.titleLabel?.font = .systemFont(ofSize: 11.5)
        wifiButton.tintColor = NativeTheme.accent
        wifiButton.contentHorizontalAlignment = .leading
        wifiButton.addAction(UIAction { [weak self] _ in
            if let job = self?.job { DownloadTaskActions.useCurrentNetwork(job) }
        }, for: .touchUpInside)
        let details = UIStackView(arrangedSubviews: [top, progressView, statusRow, wifiButton])
        details.axis = .vertical
        details.spacing = 6
        let row = UIStackView(arrangedSubviews: [artwork, details])
        row.spacing = 12
        row.alignment = .top
        contentView.addPinnedSubview(row, insets: UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ job: DownloadJob) {
        let sameJob = self.job?.id == job.id
        self.job = job
        if !sameJob { artwork.setURL(job.track.album.picUrl?.resizedImageURL(160)) }
        titleLabel.text = job.track.name
        artistLabel.text = job.track.artistNames
        controls.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if job.status.canResume {
            controls.addArrangedSubview(control(job.status == .paused ? "play.fill" : "arrow.clockwise",
                                                title: String(localized: "继续下载")) { DownloadTaskActions.resume(job) })
        } else if [.queued, .resolving, .downloading].contains(job.status) {
            controls.addArrangedSubview(control("pause.fill", title: String(localized: "暂停下载")) {
                DownloadTaskActions.pause(job)
            })
        }
        controls.addArrangedSubview(control("xmark", title: String(localized: "取消下载")) { DownloadTaskActions.cancel(job) })
        statusLabel.text = DownloadTaskActions.statusText(job)
        wifiButton.isHidden = !DownloadTaskActions.waitsForWiFi(job)
        refreshProgress()
    }

    func refreshProgress() {
        guard let job else { return }
        let showsProgress = DownloadTaskActions.showsProgress(job)
        progressView.isHidden = !showsProgress
        if showsProgress {
            let (received, expected) = DownloadTaskActions.bytes(job)
            progressView.progress = Float(min(1, Double(received) / Double(max(1, expected))))
        }
        let bytes = DownloadTaskActions.byteText(job)
        bytesLabel.text = bytes
        bytesLabel.isHidden = bytes == nil
        accessibilityLabel = [job.track.name, job.track.artistNames, statusLabel.text, bytes].compactMap { $0 }
            .joined(separator: "，")
    }

    private func control(_ symbol: String, title: String, action: @escaping () -> Void) -> UIView {
        let button = IconButton(symbol: symbol, pointSize: UIFont.preferredFont(forTextStyle: .callout).pointSize,
                                weight: .medium, tint: .secondaryLabel, hitSize: 44)
        button.accessibilityLabel = title
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }
}
#endif
