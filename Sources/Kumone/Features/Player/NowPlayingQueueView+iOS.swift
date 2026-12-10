#if os(iOS)
import Combine
import UIKit

/// The play queue as a native list, in the three looks the SwiftUI app had:
///
/// - `.compact` (`CompactQueueContent`): on the now-playing page, white on
///   the artwork, upcoming songs only, with the order buttons above.
/// - `.sheet` (`IOSPlaybackQueueView`): the minimal page's half-height sheet
///   and the queue button on the lyrics pages (#187): 正在播放 / 即将播放.
/// - `.panel` (`QueuePanel`): the iPad side panel, following the appearance.
///
/// A diffable data source keyed by position + song keeps reloads to the rows
/// that changed; a tap jumps to the song.
final class NowPlayingQueueListView: UIView, UICollectionViewDelegate {
    enum Kind { case compact, sheet, panel }

    private enum Item: Hashable {
        case handoff
        case label(String)
        case current(Int)
        case upcoming(index: Int, trackID: Int)
        case empty
    }

    let kind: Kind
    private let player = PlayerService.shared
    private var bag = CancellableBag()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private var tracks: [Int: Track] = [:]
    private var currentTrack: Track?
    private var upcoming: [Track] = []
    private let handoff = NowPlayingHandoffListView()
    private var lastHandoffVisible = false

    /// The scroll view, for the card's pull-to-dismiss coordination.
    var scrollView: UIScrollView { collectionView }

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        handoff.style = kind == .panel ? .standard : .onDark
        let layout = UICollectionViewCompositionalLayout { [weak self] _, _ in
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(56))
            let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
            let section = NSCollectionLayoutSection(group: group)
            switch self?.kind ?? .compact {
            case .compact:
                section.interGroupSpacing = 4
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 24, trailing: 0)
            case .sheet, .panel:
                section.interGroupSpacing = 2
                section.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
            }
            return section
        }
        collectionView = UICollectionView(frame: bounds, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.showsVerticalScrollIndicator = false
        collectionView.alwaysBounceVertical = true
        collectionView.delegate = self
        collectionView.accessibilityIdentifier = "nowPlayingQueue"
        addPinnedSubview(collectionView)

        let rowRegistration = UICollectionView.CellRegistration<QueueRowCell, Item> { [weak self] cell, _, item in
            guard let self else { return }
            cell.kind = self.kind
            switch item {
            case .current(let id):
                cell.show(self.tracks[id] ?? self.currentTrack, isCurrent: true, playing: self.player.isPlaying)
            case .upcoming(let index, _):
                cell.show(self.upcoming.indices.contains(index) ? self.upcoming[index] : nil, isCurrent: false, playing: false)
            default:
                break
            }
        }
        let labelRegistration = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard case .label(let text) = item else { return }
            var content = UIListContentConfiguration.plainHeader()
            content.text = text
            content.textProperties.font = .systemFont(ofSize: 11, weight: .semibold)
            content.textProperties.color = self?.kind == .panel ? .tertiaryLabel : .secondaryLabel
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
            cell.contentConfiguration = content
            cell.backgroundConfiguration = .clear()
        }
        let handoffRegistration = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.backgroundConfiguration = .clear()
            if self.handoff.superview !== cell.contentView {
                self.handoff.removeFromSuperview()
                cell.contentView.addPinnedSubview(self.handoff, insets: UIEdgeInsets(top: 0, left: self.kind == .compact ? 0 : 8,
                                                                                    bottom: 4, right: self.kind == .compact ? 0 : 8))
            }
        }
        let emptyRegistration = UICollectionView.CellRegistration<QueueEmptyCell, Item> { [weak self] cell, _, _ in
            cell.kind = self?.kind ?? .compact
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .current, .upcoming:
                return collectionView.dequeueConfiguredReusableCell(using: rowRegistration, for: indexPath, item: item)
            case .label:
                return collectionView.dequeueConfiguredReusableCell(using: labelRegistration, for: indexPath, item: item)
            case .handoff:
                return collectionView.dequeueConfiguredReusableCell(using: handoffRegistration, for: indexPath, item: item)
            case .empty:
                return collectionView.dequeueConfiguredReusableCell(using: emptyRegistration, for: indexPath, item: item)
            }
        }

        if kind == .compact {
            let fade = CAGradientLayer()
            fade.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            fade.locations = [0, 0.5, 1]
            layer.mask = fade
        }

        handoff.onChange = { [weak self] visible in
            guard let self, visible != self.lastHandoffVisible else { return }
            self.lastHandoffVisible = visible
            self.reload()
        }
        lastHandoffVisible = handoff.hasSessions

        coalescedChanges(of: player) { [weak self] in self?.reload() }
            .store(in: &bag)
        player.$isPlaying
            .sinkDistinctOnMain { [weak self] _ in DispatchQueue.main.async { self?.refreshCurrent() } }
            .store(in: &bag)
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.mask?.frame = bounds
        CATransaction.commit()
    }

    /// Rebuilds the snapshot when the queue changed (the coalesced player
    /// change also fires for progress-free state like `isPlaying`; an equal
    /// queue leaves the list alone).
    private func reload() {
        let current = player.currentTrack
        let next = Array(player.upcomingTracks.prefix(100))
        let sameQueue = current?.id == currentTrack?.id && next.map(\.id) == upcoming.map(\.id)
        if sameQueue, dataSource.snapshot().numberOfItems > 0, handoff.hasSessions == lastHandoffVisible { return }
        currentTrack = current
        upcoming = next
        tracks = [:]
        if let current { tracks[current.id] = current }

        var items: [Item] = []
        if handoff.hasSessions { items.append(.handoff) }
        switch kind {
        case .compact:
            if next.isEmpty {
                items.append(.empty)
            } else {
                items += next.enumerated().map { .upcoming(index: $0.offset, trackID: $0.element.id) }
            }
        case .sheet, .panel:
            if let current {
                items.append(.label(String(localized: "正在播放")))
                items.append(.current(current.id))
                if !next.isEmpty {
                    items.append(.label(String(localized: "即将播放")))
                    items += next.enumerated().map { .upcoming(index: $0.offset, trackID: $0.element.id) }
                }
            } else {
                items.append(.empty)
            }
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(items)
        dataSource.apply(snapshot, animatingDifferences: window != nil && !UIAccessibility.isReduceMotionEnabled)
    }

    private func refreshCurrent() {
        guard let current = currentTrack else { return }
        var snapshot = dataSource.snapshot()
        let item = Item.current(current.id)
        guard snapshot.indexOfItem(item) != nil else { return }
        snapshot.reconfigureItems([item])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .upcoming: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case .upcoming(let index, let trackID) = dataSource.itemIdentifier(for: indexPath) else { return }
        NowPlayingFeedback.tap()
        player.jumpToUpcoming(at: index, matching: trackID)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              case .upcoming(let index, let trackID) = dataSource.itemIdentifier(for: indexPath),
              upcoming.indices.contains(index) else { return nil }
        let track = upcoming[index]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [
                UIAction(title: String(localized: "下一首播放"),
                         image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")) { _ in
                    PlayerService.shared.addToPlayNext(track)
                },
                UIAction(title: String(localized: "移除"), image: UIImage(systemName: "xmark"), attributes: .destructive) { _ in
                    PlayerService.shared.removeUpcoming(at: index, matching: trackID)
                },
            ])
        }
    }
}

// MARK: - Row

private final class QueueRowCell: UICollectionViewCell {
    var kind: NowPlayingQueueListView.Kind = .compact { didSet { if kind != oldValue { applyKind() } } }
    private let artwork = ArtworkImageView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let durationLabel = UILabel()
    private let bars = SpectrumBarsView()
    private var artworkSize: NSLayoutConstraint!
    private var artworkLeading: NSLayoutConstraint!
    private var verticalInsets: [NSLayoutConstraint] = []
    private var durationTrailing: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        artwork.animatesReveal = false
        let labels = UIStackView(arrangedSubviews: [titleLabel, artistLabel])
        labels.axis = .vertical
        labels.spacing = 2
        for label in [titleLabel, artistLabel] {
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.adjustsFontForContentSizeCategory = true
        }
        durationLabel.setContentHuggingPriority(.required, for: .horizontal)
        durationLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        bars.translatesAutoresizingMaskIntoConstraints = false
        for view in [artwork, labels, durationLabel, bars] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        artworkSize = artwork.widthAnchor.constraint(equalToConstant: 46)
        artworkLeading = artwork.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
        let top = artwork.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4)
        let bottom = artwork.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4)
        bottom.priority = .defaultHigh
        verticalInsets = [top, bottom]
        durationTrailing = durationLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        NSLayoutConstraint.activate([
            durationTrailing,
            artworkSize, artworkLeading, top, bottom,
            artwork.heightAnchor.constraint(equalTo: artwork.widthAnchor),
            labels.leadingAnchor.constraint(equalTo: artwork.trailingAnchor, constant: 11),
            labels.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            labels.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 2),
            durationLabel.leadingAnchor.constraint(greaterThanOrEqualTo: labels.trailingAnchor, constant: 4),
            durationLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            bars.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            bars.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            bars.widthAnchor.constraint(equalToConstant: SpectrumBarsView.width),
            bars.heightAnchor.constraint(equalToConstant: SpectrumBarsView.maxHeight),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: bars.leadingAnchor, constant: -4),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyKind()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func applyKind() {
        switch kind {
        case .compact:
            artworkSize.constant = 46
            artwork.shape = .rounded(8)
            artworkLeading.constant = 0
            verticalInsets[0].constant = 4
            verticalInsets[1].constant = -4
            titleLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
            artistLabel.font = .preferredFont(forTextStyle: .caption1)
            durationLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .regular))
            durationLabel.adjustsFontForContentSizeCategory = true
            titleLabel.textColor = UIColor.white.withAlphaComponent(0.9)
            artistLabel.textColor = UIColor.white.withAlphaComponent(0.48)
            durationLabel.textColor = UIColor.white.withAlphaComponent(0.36)
            durationLabel.isHidden = false
        case .sheet, .panel:
            artworkSize.constant = 36
            artwork.shape = .rounded(6)
            artworkLeading.constant = 8
            verticalInsets[0].constant = 5
            verticalInsets[1].constant = -5
            titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
            artistLabel.font = .systemFont(ofSize: 11)
            durationLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            artistLabel.textColor = .secondaryLabel
            durationLabel.textColor = kind == .panel ? .quaternaryLabel : .tertiaryLabel
        }
        durationTrailing.constant = kind == .compact ? 0 : -8
        setNeedsLayout()
    }

    func show(_ track: Track?, isCurrent: Bool, playing: Bool) {
        titleLabel.text = track?.name
        artistLabel.text = track?.artistNames
        durationLabel.text = track.map { Formatters.duration($0.duration) }
        artwork.setURL(track?.album.picUrl?.resizedImageURL(kind == .compact ? 120 : 96))
        if kind != .compact {
            titleLabel.textColor = isCurrent ? NativeTheme.accent : .label
        }
        durationLabel.isHidden = isCurrent
        bars.isHidden = !isCurrent
        bars.animating = isCurrent && playing
        if let track {
            accessibilityLabel = "\(track.name)，\(track.artistNames)"
        }
        accessibilityTraits = isCurrent ? [.staticText, .selected] : .button
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        bars.animating = false
    }

    override var isHighlighted: Bool {
        didSet { contentView.alpha = isHighlighted ? 0.6 : 1 }
    }
}

private final class QueueEmptyCell: UICollectionViewCell {
    var kind: NowPlayingQueueListView.Kind = .compact { didSet { apply() } }
    private let icon = UIImageView()
    private let title = UILabel()
    private let subtitle = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let stack = UIStackView(arrangedSubviews: [icon, title, subtitle])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        icon.image = UIImage(systemName: "list.bullet", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .light))
        title.text = String(localized: "播放队列是空的")
        title.adjustsFontForContentSizeCategory = true
        subtitle.text = String(localized: "播放一些音乐吧")
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let height = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 240)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 24),
            height,
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        switch kind {
        case .compact:
            icon.tintColor = UIColor.white.withAlphaComponent(0.5)
            title.textColor = UIColor.white.withAlphaComponent(0.5)
            title.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
            subtitle.isHidden = true
        case .sheet:
            icon.tintColor = .secondaryLabel
            title.textColor = .secondaryLabel
            title.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
            subtitle.isHidden = true
        case .panel:
            icon.tintColor = .tertiaryLabel
            title.textColor = .secondaryLabel
            title.font = .preferredFont(forTextStyle: .headline)
            subtitle.isHidden = false
            subtitle.font = .preferredFont(forTextStyle: .subheadline)
            subtitle.textColor = .tertiaryLabel
        }
    }
}

// MARK: - Order buttons (compact)

/// 顺序播放 / 随机播放 / 列表循环 / 单曲循环 capsules above the compact queue.
final class NowPlayingQueueModeBar: UIStackView {
    private let player = PlayerService.shared
    private var bag = CancellableBag()
    private let sequential = ModeButton(symbol: "arrow.right")
    private let shuffle = ModeButton(symbol: "shuffle")
    private let repeatAll = ModeButton(symbol: "repeat")
    private let repeatOne = ModeButton(symbol: "repeat.1")

    init() {
        super.init(frame: .zero)
        axis = .horizontal
        spacing = 10
        distribution = .fillEqually
        for button in [sequential, shuffle, repeatAll, repeatOne] { addArrangedSubview(button) }
        sequential.accessibilityLabel = String(localized: "顺序播放")
        repeatAll.accessibilityLabel = String(localized: "列表循环")
        repeatOne.accessibilityLabel = String(localized: "单曲循环")
        sequential.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.player.shuffleEnabled { self.player.toggleShuffle() }
            self.player.repeatMode = .off
        }, for: .touchUpInside)
        shuffle.addAction(UIAction { [weak self] _ in self?.player.toggleShuffle() }, for: .touchUpInside)
        repeatAll.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.player.repeatMode = self.player.repeatMode == .all ? .off : .all
        }, for: .touchUpInside)
        repeatOne.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.player.repeatMode = self.player.repeatMode == .one ? .off : .one
        }, for: .touchUpInside)
        coalescedChanges(of: player) { [weak self] in self?.apply() }.store(in: &bag)
        apply()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func apply() {
        let shuffled = player.shuffleEnabled
        let mode = player.repeatMode
        sequential.isActive = !shuffled && mode == .off
        shuffle.isActive = shuffled
        shuffle.accessibilityLabel = shuffled ? String(localized: "关闭随机播放") : String(localized: "随机播放")
        repeatAll.isActive = mode == .all
        repeatOne.isActive = mode == .one
    }

    private final class ModeButton: UIControl {
        private let glyph = UIImageView()
        var isActive = false {
            didSet {
                guard isActive != oldValue else { return }
                apply()
            }
        }

        init(symbol: String) {
            super.init(frame: .zero)
            glyph.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
            glyph.contentMode = .center
            glyph.isUserInteractionEnabled = false
            addPinnedSubview(glyph)
            layer.cornerCurve = .continuous
            isAccessibilityElement = true
            heightAnchor.constraint(equalToConstant: 42).isActive = true
            apply()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = bounds.height / 2
        }

        private func apply() {
            backgroundColor = UIColor.white.withAlphaComponent(isActive ? 0.66 : 0.1)
            glyph.tintColor = isActive ? UIColor.black.withAlphaComponent(0.76) : UIColor.white.withAlphaComponent(0.76)
            accessibilityTraits = isActive ? [.button, .selected] : .button
        }

        override var isHighlighted: Bool {
            didSet {
                guard isHighlighted != oldValue else { return }
                NowPlayingPress.animate(self, pressed: isHighlighted)
            }
        }
    }
}

/// `CompactQueueContent`: order buttons, 继续播放 with its count, the list.
final class NowPlayingCompactQueueView: UIView {
    let list = NowPlayingQueueListView(kind: .compact)
    private let countLabel = UILabel()
    private var bag = CancellableBag()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let modes = NowPlayingQueueModeBar()
        let title = UILabel()
        title.text = String(localized: "继续播放")
        title.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .white
        countLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .regular))
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = UIColor.white.withAlphaComponent(0.46)
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [title, countLabel])
        header.alignment = .firstBaseline
        let stack = UIStackView(arrangedSubviews: [modes, header, list])
        stack.axis = .vertical
        stack.spacing = 15
        addPinnedSubview(stack, insets: UIEdgeInsets(top: 6, left: 0, bottom: 0, right: 0))
        coalescedChanges(of: PlayerService.shared) { [weak self] in self?.updateCount() }.store(in: &bag)
        updateCount()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateCount() {
        let count = PlayerService.shared.upcomingTracks.count
        countLabel.text = String(localized: "\(count) 首")
    }
}

// MARK: - Handoff sessions (`PlaybackHandoffList`)

/// Other devices of this account with a session to continue (接续).
final class NowPlayingHandoffListView: UIStackView {
    enum Style { case standard, onDark }
    var style: Style = .standard { didSet { rebuild() } }
    /// Called when the list gains or loses its last row.
    var onChange: ((Bool) -> Void)?
    private let sync = SyncService.shared
    private let account = AccountStore.shared
    private var bag = CancellableBag()

    var hasSessions: Bool { !sessions.isEmpty }

    private var sessions: [SyncRecord<PlaybackCheckpoint>] {
        guard let accountID = account.authenticatedAccountID else { return [] }
        return sync.sessions.filter { $0.payload?.accountID == accountID }
    }

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 6
        coalescedChanges(of: sync, account) { [weak self] in
            guard let self else { return }
            self.rebuild()
            self.onChange?(self.hasSessions)
        }
        .store(in: &bag)
        rebuild()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func rebuild() {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for record in sessions {
            guard let session = record.payload else { continue }
            addArrangedSubview(row(record: record, trackName: session.currentTrack.name))
        }
    }

    private func row(record: SyncRecord<PlaybackCheckpoint>, trackName: String) -> UIView {
        let onDark = style == .onDark
        let container = UIView()
        container.backgroundColor = (onDark ? UIColor.white : UIColor.label).withAlphaComponent(onDark ? 0.08 : 0.04)
        container.layer.cornerRadius = 8
        container.layer.cornerCurve = .continuous

        let badge = UIView()
        badge.backgroundColor = NativeTheme.accent.withAlphaComponent(0.12)
        badge.layer.cornerRadius = 14
        let icon = UIImageView(image: UIImage(systemName: record.deviceSymbolName,
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)))
        icon.tintColor = NativeTheme.accent
        icon.contentMode = .center
        badge.addPinnedSubview(icon)

        let device = UILabel()
        device.text = record.deviceName
        device.font = .systemFont(ofSize: 12.5, weight: .medium)
        device.textColor = onDark ? .white : .label
        let track = UILabel()
        track.text = trackName
        track.font = .systemFont(ofSize: 11)
        track.textColor = onDark ? UIColor.white.withAlphaComponent(0.6) : .secondaryLabel
        let labels = UIStackView(arrangedSubviews: [device, track])
        labels.axis = .vertical
        labels.spacing = 2

        let resuming = sync.resumingDeviceID == record.id
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = NativeTheme.accent.withAlphaComponent(0.12)
        config.baseForegroundColor = NativeTheme.accent
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
        config.attributedTitle = AttributedString(String(localized: "接续"),
                                                  attributes: .init([.font: UIFont.systemFont(ofSize: 11.5, weight: .semibold)]))
        config.showsActivityIndicator = resuming
        let button = UIButton(configuration: config)
        button.isEnabled = !resuming
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Task {
                do { try await self.sync.resume(record) }
                catch is CancellationError {}
                catch { ToastCenter.shared.show(error.localizedDescription) }
            }
        }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [badge, labels, button])
        row.alignment = .center
        row.spacing = 10
        container.addPinnedSubview(row, insets: UIEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 28),
            badge.heightAnchor.constraint(equalToConstant: 28),
        ])
        return container
    }
}
#endif
