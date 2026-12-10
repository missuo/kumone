#if os(iOS)
// MARK: - TrackListController (iOS)
//
// The reusable song list for native pages: a `UICollectionView` with a
// compositional list layout and a diffable data source. The page's header
// (cover, title, actions, states) is the first section and its footer the
// last, both self-sizing; songs are fixed-height rows in between — the
// layout `TrackListScrollView` had. Same API as the macOS controller:
//
//     let list = TrackListController(style: .full)
//     list.source = .playlist(id); list.context = .playlist(id: id, name: name)
//     list.setHeader(headerView, insets: UIEdgeInsets(top: 12, left: 16, bottom: 16, right: 16))
//     list.setTracks(tracks, queue: wholePlaylist)
//     list.privileges = model.privileges
//     embed(list)
//
// Rows (`TrackRowCell`): tap plays (a toast when the song needs the
// network), long-press opens the song menu (`TrackMenuBuilder`), the
// download button and heart follow the song's state. `.episode` rows
// (podcast episodes, #133) show `detailTexts` instead of the artists. `isSelecting` turns on
// the 选择 mode (check circles, taps toggle; `selectedTrackIDs`,
// `onSelectionChange`). `onPullDownAtTop` / `onScrollUpWhileSearching` +
// `isSearchActive` port `PlaylistSearchScrollGesture` (pull down at the top to
// reveal an in-list search, scroll up to put it away). The bottom keeps the
// `PlayerClearanceSpacer` margin above the tab bar / player chrome, which the
// shells already inset through the safe area.
import Combine
import UIKit

enum TrackListRowID: Hashable {
    case header
    case track(id: Int, occurrence: Int)
    case footer
}

@MainActor
final class TrackListController: UIViewController, UICollectionViewDelegate {
    private enum Section: Int, Hashable { case header, tracks, footer }

    // MARK: Configuration

    let style: TrackRowStyle
    var source: PlaySource = .none
    var context: PlayContext?
    var privileges: [Int: TrackPrivilege] = [:] {
        didSet { if privileges != oldValue { reconfigureVisibleRows() } }
    }
    var removableFromPlaylistID: Int?
    var onRemoved: (([Track]) -> Void)?
    var onRecommendationReplaced: ((Track, Track) -> Void)?
    var trailingTexts: [Int: String] = [:]
    /// Text per song id shown under the title instead of the artists (an
    /// episode's date and plays, `.episode`).
    var detailTexts: [Int: String] = [:]
    var isInteractionEnabled = true { didSet { collectionView?.isUserInteractionEnabled = isInteractionEnabled } }

    /// Pull-to-search (`PlaylistSearchScrollGesture`).
    var onPullDownAtTop: (() -> Void)?
    var onScrollUpWhileSearching: (() -> Void)?
    var isSearchActive = false

    // MARK: Selection mode

    var isSelecting = false {
        didSet {
            guard isSelecting != oldValue else { return }
            selectedIDs = []
            reconfigureVisibleRows()
            onSelectionChange?(selectedIDs)
        }
    }
    var onSelectionChange: ((Set<Int>) -> Void)?
    private(set) var selectedIDs: Set<Int> = []
    var selectedTrackIDs: Set<Int> { selectedIDs }

    func setSelectedTrackIDs(_ ids: Set<Int>) {
        let valid = ids.intersection(tracks.map(\.id))
        guard valid != selectedIDs else { return }
        selectedIDs = valid
        reconfigureVisibleRows()
        onSelectionChange?(selectedIDs)
    }

    // MARK: State

    private(set) var tracks: [Track] = []
    private var queue: [Track]?
    private var rowTrackIndex: [TrackListRowID: Int] = [:]
    private(set) var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, TrackListRowID>!
    private var headerView: UIView?
    private var headerInsets = UIEdgeInsets.zero
    private var footerView: UIView?
    private var footerInsets = UIEdgeInsets.zero
    /// Measured chrome heights: absolute in the layout, so a header that
    /// shrinks (search revealed, loading finished) never keeps a stale
    /// self-sized height.
    private var headerHeight: CGFloat = 1
    private var footerHeight: CGFloat = 1
    private var measuredWidth: CGFloat = 0
    private var currentTrackID: Int?
    private var bag = CancellableBag()
    private let panObserver = PullToSearchObserver()

    private var player: PlayerService { .shared }
    private var account: AccountStore { .shared }

    init(style: TrackRowStyle = .full) {
        self.style = style
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: makeLayout())
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .interactive
        collectionView.allowsMultipleSelection = false
        collectionView.accessibilityIdentifier = "trackList"
        view.addSubview(collectionView)
        configureDataSource()
        panObserver.attach(to: self)
        observe()
        apply(animated: false)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard let previousTraitCollection else { return }
        if previousTraitCollection.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection.verticalSizeClass != traitCollection.verticalSizeClass
            || previousTraitCollection.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            collectionView.setCollectionViewLayout(makeLayout(), animated: false)
            reconfigureVisibleRows()
        }
    }

    // MARK: Public API

    func setTracks(_ tracks: [Track], queue: [Track]? = nil, animated: Bool = false) {
        self.tracks = tracks
        self.queue = queue
        if isSelecting {
            let kept = selectedIDs.intersection(tracks.map(\.id))
            if kept != selectedIDs {
                selectedIDs = kept
                onSelectionChange?(kept)
            }
        }
        guard isViewLoaded else { return }
        apply(animated: animated)
    }

    func setHeader(_ header: UIView?, insets: UIEdgeInsets = .zero) {
        headerView = header
        headerInsets = insets
        headerDidChange()
    }

    func setFooter(_ footer: UIView?, insets: UIEdgeInsets = .zero) {
        footerView = footer
        footerInsets = insets
        footerDidChange()
    }

    /// Re-sizes the header after its content changed.
    func headerDidChange() {
        guard isViewLoaded else { return }
        reconfigure(.header)
        remeasure()
    }

    func footerDidChange() {
        guard isViewLoaded else { return }
        reconfigure(.footer)
        remeasure()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if abs(collectionView.bounds.width - measuredWidth) > 0.5 { remeasure() }
    }

    private func remeasure() {
        let width = collectionView.bounds.width
        guard width > 0 else { return }
        measuredWidth = width
        let header = max(1, Self.measure(headerView, insets: headerInsets, width: width))
        let footer = max(1, Self.measure(footerView, insets: footerInsets, width: width) + Self.bottomClearance)
        guard header != headerHeight || footer != footerHeight else { return }
        headerHeight = header
        footerHeight = footer
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private static func measure(_ view: UIView?, insets: UIEdgeInsets, width: CGFloat) -> CGFloat {
        guard let view else { return 0 }
        let size = view.systemLayoutSizeFitting(
            CGSize(width: max(1, width - insets.left - insets.right), height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        return ceil(size.height + insets.top + insets.bottom)
    }

    func scrollToTop(animated: Bool = true) {
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: animated)
    }

    var playableQueue: [Track] { TrackPlayabilityResolver.playable(queue ?? tracks, privileges: privileges) }

    var isCompact: Bool {
        let traits = traitCollection
        if traits.horizontalSizeClass == .unspecified || traits.verticalSizeClass == .unspecified {
            return UIDevice.current.userInterfaceIdiom == .phone
        }
        return traits.horizontalSizeClass == .compact || traits.verticalSizeClass == .compact
    }

    // MARK: Layout

    private var rowHeight: CGFloat {
        guard isCompact else { return style.desktopRowHeight }
        let base: CGFloat = style == .albumTrack ? 50 : 64
        return UIFontMetrics(forTextStyle: .body).scaledValue(for: base)
    }

    /// From the list's edges to a row (default: 6pt on phones, 14pt on iPad).
    var rowInsetOverride: CGFloat? {
        didSet { if isViewLoaded { collectionView.setCollectionViewLayout(makeLayout(), animated: false) } }
    }

    private var rowInset: CGFloat { rowInsetOverride ?? (isCompact ? 6 : Theme.Layout.contentInset - 10) }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self else { return nil }
            switch Section(rawValue: index) {
            case .tracks:
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                    heightDimension: .fractionalHeight(1)))
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(self.rowHeight)),
                    subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 1
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: self.rowInset,
                                                                bottom: 0, trailing: self.rowInset)
                return section
            default:
                let height = index == Section.header.rawValue ? self.headerHeight : self.footerHeight
                let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height))
                let item = NSCollectionLayoutItem(layoutSize: size)
                let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
                return NSCollectionLayoutSection(group: group)
            }
        }
    }

    // MARK: Data

    private func configureDataSource() {
        let rowRegistration = UICollectionView.CellRegistration<TrackRowCell, TrackListRowID> { [weak self] cell, _, item in
            self?.configure(cell, item: item)
        }
        let chromeRegistration = UICollectionView.CellRegistration<ChromeCell, TrackListRowID> { [weak self] cell, _, item in
            guard let self else { return }
            if item == .header {
                cell.setContent(self.headerView, insets: self.headerInsets, bottomExtra: 0)
            } else {
                cell.setContent(self.footerView, insets: self.footerInsets, bottomExtra: Self.bottomClearance)
            }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .track:
                return collectionView.dequeueConfiguredReusableCell(using: rowRegistration, for: indexPath, item: item)
            case .header, .footer:
                return collectionView.dequeueConfiguredReusableCell(using: chromeRegistration, for: indexPath, item: item)
            }
        }
    }

    /// `PlayerClearanceSpacer`: the shells inset the safe area for the tab
    /// bar / mini player / iPad bar; keep the breathing margin above them.
    private static var bottomClearance: CGFloat {
        if #available(iOS 26.0, *) { return Theme.Layout.scrollBreathingMargin }
        return Theme.Layout.FloatingChrome.extraPadding
    }

    private func apply(animated: Bool) {
        var rows: [TrackListRowID] = []
        var seen: [Int: Int] = [:]
        rowTrackIndex.removeAll(keepingCapacity: true)
        rows.reserveCapacity(tracks.count)
        for (index, track) in tracks.enumerated() {
            let occurrence = seen[track.id, default: 0]
            seen[track.id] = occurrence + 1
            let id = TrackListRowID.track(id: track.id, occurrence: occurrence)
            rows.append(id)
            rowTrackIndex[id] = index
        }
        var snapshot = NSDiffableDataSourceSnapshot<Section, TrackListRowID>()
        snapshot.appendSections([.header, .tracks, .footer])
        snapshot.appendItems([.header], toSection: .header)
        snapshot.appendItems(rows, toSection: .tracks)
        snapshot.appendItems([.footer], toSection: .footer)
        let animate = animated && view.window != nil && !UIAccessibility.isReduceMotionEnabled && tracks.count < 300
        dataSource.apply(snapshot, animatingDifferences: animate)
        reconfigureVisibleRows()
    }

    private func reconfigure(_ item: TrackListRowID) {
        guard isViewLoaded, var snapshot = dataSource?.snapshot(), snapshot.indexOfItem(item) != nil else { return }
        snapshot.reconfigureItems([item])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func track(for item: TrackListRowID) -> (index: Int, track: Track)? {
        guard let index = rowTrackIndex[item], tracks.indices.contains(index) else { return nil }
        return (index, tracks[index])
    }

    private func track(at indexPath: IndexPath) -> Track? {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return track(for: item)?.track
    }

    private func configure(_ cell: TrackRowCell, item: TrackListRowID) {
        guard let (index, track) = track(for: item) else { return }
        let numbered = style == .albumTrack || style == .episode
        let displayIndex = numbered ? (track.trackNo > 0 ? track.trackNo : index + 1) : index + 1
        let isCurrent = currentTrackID == track.id
        cell.configure(TrackRowContent(
            track: track, index: displayIndex,
            playability: TrackPlayabilityResolver.playability(of: track, privileges: privileges),
            trailingText: trailingTexts[track.id], detailText: detailTexts[track.id], isCurrent: isCurrent,
            isAnimating: player.isPlaying && !player.showNowPlaying,
            isLiked: account.isLiked(track.id),
            selection: isSelecting ? selectedIDs.contains(track.id) : nil,
            isCompact: isCompact), style: style)
    }

    private func reconfigureVisibleRows() {
        guard isViewLoaded else { return }
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: indexPath),
                  let cell = collectionView.cellForItem(at: indexPath) as? TrackRowCell else { continue }
            configure(cell, item: item)
        }
    }

    private func forEachVisibleRow(_ body: (TrackRowCell, TrackListRowID) -> Void) {
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: indexPath),
                  let cell = collectionView.cellForItem(at: indexPath) as? TrackRowCell else { continue }
            body(cell, item)
        }
    }

    // MARK: Observation

    private func observe() {
        currentTrackID = player.currentTrack?.id
        player.$currentTrack.map { $0?.id }
            .sinkDistinctOnMain { [weak self] id in self?.currentTrackChanged(id) }
            .store(in: &bag)
        player.$isPlaying.combineLatest(player.$showNowPlaying)
            .map { $0 && !$1 }
            .sinkDistinctOnMain { [weak self] animating in
                self?.forEachVisibleRow { cell, _ in cell.setIndicatorAnimating(animating) }
            }
            .store(in: &bag)
        account.$likedTrackIDs
            .sinkOnMain { [weak self] liked in
                self?.forEachVisibleRow { cell, _ in cell.setLiked(cell.trackID.map(liked.contains) ?? false) }
            }
            .store(in: &bag)
        account.$profile.map { $0.map { "\($0.userId):\($0.vipType ?? 0)" } }
            .dropFirst()
            .sinkDistinctOnMain { [weak self] _ in
                DispatchQueue.main.async { self?.reconfigureVisibleRows() }
            }
            .store(in: &bag)
    }

    private func currentTrackChanged(_ id: Int?) {
        let previous = currentTrackID
        currentTrackID = id
        guard isViewLoaded else { return }
        forEachVisibleRow { cell, item in
            guard case .track(let trackID, _) = item, trackID == id || trackID == previous else { return }
            configure(cell, item: item)
        }
    }

    // MARK: Interaction

    private func play(_ track: Track) {
        let state = DownloadManager.shared.trackState(for: track.id)
        let playable = TrackPlayabilityResolver.playability(of: track, privileges: privileges) == .playable || state.isOffline
        TrackActions.play(track, needsNetwork: state.needsNetwork, isPlayable: playable) {
            player.play(tracks: playableQueue, source: source, startAt: track, context: context)
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        isInteractionEnabled && track(at: indexPath) != nil
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        isInteractionEnabled && track(at: indexPath) != nil
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let track = track(at: indexPath) else { return }
        if isSelecting {
            if selectedIDs.contains(track.id) { selectedIDs.remove(track.id) } else { selectedIDs.insert(track.id) }
            if let item = dataSource.itemIdentifier(for: indexPath),
               let cell = collectionView.cellForItem(at: indexPath) as? TrackRowCell {
                configure(cell, item: item)
            }
            Haptics.selection()
            onSelectionChange?(selectedIDs)
            return
        }
        play(track)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard !isSelecting, isInteractionEnabled, let indexPath = indexPaths.first,
              let track = track(at: indexPath) else { return nil }
        let context = menuContext(anchor: indexPath)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(trackEntries: TrackMenuBuilder.entries(for: [track], context: context))
        }
    }

    private func menuContext(anchor indexPath: IndexPath) -> TrackMenuContext {
        TrackMenuContext(
            play: { [weak self] track in self?.play(track) },
            removableFromPlaylistID: removableFromPlaylistID,
            onRemoved: { [weak self] removed in self?.onRemoved?(removed) },
            onRecommendationReplaced: onRecommendationReplaced.map { handler in { handler($0, $1) } },
            presentAddToPlaylist: { [weak self] tracks in
                guard let self else { return }
                AddToPlaylistController.present(tracks: tracks, from: self)
            },
            presentComments: { [weak self] track in
                SongCommentsPresenter.present(track: track, from: self)
            },
            share: { [weak self] track in
                guard let self else { return }
                self.presentShare(ShareLinks.url(for: track), from: self.collectionView.cellForItem(at: indexPath))
            })
    }
}

// MARK: - Pull to search

/// `PlaylistSearchScrollGesture`: a pull down that starts and ends at the top
/// reveals the search; a scroll up while it is open puts it away.
@MainActor
private final class PullToSearchObserver: NSObject {
    private weak var owner: TrackListController?
    private var startedAtTop = false
    private var searchWasActive = false
    private var didTrigger = false

    func attach(to owner: TrackListController) {
        self.owner = owner
        owner.collectionView.panGestureRecognizer.addTarget(self, action: #selector(panChanged(_:)))
    }

    @objc private func panChanged(_ pan: UIPanGestureRecognizer) {
        guard let owner, let scrollView = owner.collectionView,
              owner.onPullDownAtTop != nil || owner.onScrollUpWhileSearching != nil else { return }
        let atTop = scrollView.contentOffset.y + scrollView.adjustedContentInset.top <= 1
        switch pan.state {
        case .began:
            startedAtTop = atTop
            searchWasActive = owner.isSearchActive
            didTrigger = false
        case .changed:
            guard !didTrigger else { return }
            let translation = pan.translation(in: scrollView)
            guard abs(translation.y) > abs(translation.x) else { return }
            if searchWasActive, translation.y < -20 {
                didTrigger = true
                owner.onScrollUpWhileSearching?()
            }
        case .ended:
            let translation = pan.translation(in: scrollView)
            // Let the scroll view finish releasing the pan before changing layout or focus.
            if !didTrigger, !searchWasActive, startedAtTop, atTop,
               translation.y > 36, abs(translation.y) > abs(translation.x) {
                didTrigger = true
                DispatchQueue.main.async { [weak owner, weak scrollView] in
                    guard let owner, let scrollView, owner.view.window != nil, !owner.isSearchActive,
                          !scrollView.isDragging else { return }
                    // End the overscroll before the header-to-search animation moves the list.
                    scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x,
                                                        y: -scrollView.adjustedContentInset.top), animated: false)
                    owner.onPullDownAtTop?()
                }
            }
        default:
            break
        }
    }
}

/// Holds the page's header or footer view (self-sizing).
private final class ChromeCell: UICollectionViewCell {
    private weak var content: UIView?
    private var constraintsInUse: [NSLayoutConstraint] = []
    private let spacer = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        spacer.translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setContent(_ view: UIView?, insets: UIEdgeInsets, bottomExtra: CGFloat) {
        NSLayoutConstraint.deactivate(constraintsInUse)
        constraintsInUse = []
        if content !== view { content?.removeFromSuperview() }
        content = view
        spacer.removeFromSuperview()
        guard let view else {
            contentView.addSubview(spacer)
            constraintsInUse = [
                spacer.topAnchor.constraint(equalTo: contentView.topAnchor),
                spacer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                spacer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                spacer.heightAnchor.constraint(equalToConstant: 1),
            ]
            NSLayoutConstraint.activate(constraintsInUse)
            invalidateIntrinsicContentSize()
            return
        }
        view.translatesAutoresizingMaskIntoConstraints = false
        if view.superview !== contentView {
            view.removeFromSuperview()
            contentView.addSubview(view)
        }
        constraintsInUse = [
            view.topAnchor.constraint(equalTo: contentView.topAnchor, constant: insets.top),
            view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: insets.left),
            contentView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: insets.right),
            {
                // The list sizes the cell; content that measures a point
                // off must not fight it.
                let bottom = contentView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: insets.bottom + bottomExtra)
                bottom.priority = .defaultHigh
                return bottom
            }(),
        ]
        NSLayoutConstraint.activate(constraintsInUse)
        invalidateIntrinsicContentSize()
    }
}
#endif
