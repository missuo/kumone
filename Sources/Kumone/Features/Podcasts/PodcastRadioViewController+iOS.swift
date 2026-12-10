#if os(iOS)
// A podcast (电台) on iOS (#133): the header (cover, name, host, category
// and counts, two lines of description that open all of it in a sheet,
// 播放全部 / 订阅 / ⋯), then 节目 with the 正序 / 倒序 picker over the
// episodes as the shared native song list (`TrackListController`,
// `.episode` rows). Phones use the compact header (120pt cover, a
// full-width play button); iPad the desktop one. The next page loads as the
// list's end comes on screen. Data: `PodcastRadioPageModel`.
import Combine
import UIKit

@MainActor
final class PodcastRadioViewController: UIViewController {
    private let model: PodcastRadioPageModel
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?

    private let list = TrackListController(style: .episode)
    private let headerStack = UIStackView()
    private let headerSlot = UIView()
    private var headerKey: String?
    private var shownHeader: PodcastRadioHeaderContent?
    private let episodesBar = UIStackView()
    private let episodesTitle = UILabel()
    private let countLabel = UILabel()
    private let orderPicker = UISegmentedControl(items: PodcastText.orderTitles)
    private let stateSlot = UIView()
    private var stateKey: String?
    private let footer = PagingFooterView()

    init(radioID: Int, seed: PodcastRadio? = nil) {
        model = PodcastRadioPageModel(radioID: radioID, seed: seed)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    private var isCompact: Bool { BrowseLayout.isCompact(traitCollection) }
    private var inset: CGFloat { isCompact ? 16 : Theme.Layout.contentInset }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "播客")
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

        episodesTitle.text = String(localized: "节目")
        episodesTitle.adjustsFontForContentSizeCategory = true
        episodesTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.font = .preferredFont(forTextStyle: .footnote)
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = .secondaryLabel
        countLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        orderPicker.selectedSegmentIndex = model.content.ascending ? 0 : 1
        orderPicker.accessibilityIdentifier = "radioOrder"
        orderPicker.setContentHuggingPriority(.required, for: .horizontal)
        orderPicker.addAction(UIAction { [weak self] _ in self?.orderChanged() }, for: .valueChanged)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for view in [episodesTitle, countLabel, spacer, orderPicker] { episodesBar.addArrangedSubview(view) }
        episodesBar.alignment = .center
        episodesBar.spacing = 8
        episodesBar.isLayoutMarginsRelativeArrangement = true

        headerStack.axis = .vertical
        headerStack.alignment = .fill
        for view in [headerSlot, episodesBar, stateSlot] { headerStack.addArrangedSubview(view) }
        footer.onRetry = { [weak self] in self?.loadMore() }
        footer.onVisible = { [weak self] in self?.loadMore() }
        list.setFooter(footer)
        applyMetrics()

        coalescedChanges(of: model, model.content) { [weak self] in self?.render() }.store(in: &bag)
        coalescedChanges(of: account) { [weak self] in self?.renderHeader() }.store(in: &bag)
        render()
        loadTask = Task { [weak self] in await self?.model.content.load() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass else { return }
        applyMetrics()
        render()
    }

    /// Phone vs desktop spacing, like the artist page.
    private func applyMetrics() {
        let compact = isCompact
        headerStack.spacing = compact ? 16 : 26
        headerStack.setCustomSpacing(8, after: episodesBar)
        episodesBar.layoutMargins = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        episodesTitle.font = compact
            ? UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(
                ofSize: UIFont.preferredFont(forTextStyle: .title3).pointSize, weight: .semibold))
            : SectionHeaderView.titleFont
        list.setHeader(headerStack, insets: UIEdgeInsets(top: compact ? 12 : 16, left: 0, bottom: 8, right: 0))
    }

    private func orderChanged() {
        let ascending = orderPicker.selectedSegmentIndex == 0
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.model.content.setAscending(ascending) }
        list.scrollToTop(animated: false)
    }

    private func playAll() {
        let queue = list.playableQueue
        guard !queue.isEmpty else { return }
        PlayerService.shared.play(tracks: queue, source: .none)
    }

    private func loadMore() {
        let content = model.content
        guard content.hasMore, !content.isLoadingMore, !content.isLoading else { return }
        Task { [weak self] in await self?.model.content.loadMore() }
    }

    // MARK: Rendering

    private func render() {
        let content = model.content
        navigationItem.title = model.radio?.name ?? String(localized: "播客")
        renderHeader()
        let tracks = content.tracks
        let total = content.total ?? model.radio?.programCount ?? 0
        countLabel.text = total > 0 ? String(localized: "共 \(total) 期") : nil
        // Phones: the header's counts already say it, and the picker needs the room.
        countLabel.isHidden = isCompact
        episodesBar.isHidden = model.radio == nil
        list.detailTexts = model.episodeDetails
        list.setTracks(model.radio == nil ? [] : tracks)
        footer.update(isLoading: content.isLoadingMore,
                      failed: content.errorMessage != nil && content.hasMore && !tracks.isEmpty)
        updateState()
        list.headerDidChange()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.footer.isOnScreen else { return }
            self.loadMore()
        }
    }

    private func renderHeader() {
        if let radio = model.radio {
            let key = "radio-\(isCompact)"
            if key != headerKey || shownHeader == nil {
                let header = PodcastRadioHeaderContent(compact: isCompact)
                header.onPlay = { [weak self] in self?.playAll() }
                header.onSubscribe = { [weak self] in self?.model.toggleSubscription() }
                header.onShowDescription = { [weak self] in self?.showDescription() }
                header.onShare = { [weak self, weak header] in
                    self?.presentShare(ShareLinks.url(.radio(radio.id)), from: header?.moreAnchor)
                }
                shownHeader = header
                install(header, key: key, inset: inset)
            }
            shownHeader?.configure(radio: radio, isSubscribed: model.isSubscribed,
                                   busy: model.isChangingSubscription, canPlay: !model.content.tracks.isEmpty)
        } else if let message = model.content.errorMessage, !model.content.isLoading {
            let key = "error-" + message
            guard key != headerKey else { return }
            shownHeader = nil
            let state = StateMessageView(.error(message: message) { [weak self] in
                self?.loadTask = Task { [weak self] in await self?.model.content.load() }
            })
            state.heightAnchor.constraint(greaterThanOrEqualToConstant: 400).isActive = true
            install(state, key: key, inset: 0)
        } else {
            let key = "loading-\(isCompact)"
            guard key != headerKey else { return }
            shownHeader = nil
            install(PodcastRadioHeaderSkeleton(compact: isCompact), key: key, inset: inset, trailingFlexible: true)
        }
        list.headerDidChange()
    }

    private func install(_ view: UIView, key: String, inset: CGFloat, trailingFlexible: Bool = false) {
        headerKey = key
        headerSlot.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        headerSlot.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: headerSlot.topAnchor),
            view.bottomAnchor.constraint(equalTo: headerSlot.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: headerSlot.leadingAnchor, constant: inset),
            trailingFlexible
                ? view.trailingAnchor.constraint(lessThanOrEqualTo: headerSlot.trailingAnchor, constant: -inset)
                : view.trailingAnchor.constraint(equalTo: headerSlot.trailingAnchor, constant: -inset),
        ])
    }

    /// The episodes' own loading / empty / error states under the picker.
    private func updateState() {
        let content = model.content
        let kind: StateMessageView.Kind?
        let key: String?
        if model.radio == nil {
            (kind, key) = (nil, nil)
        } else if content.items.isEmpty, content.isLoading || !content.hasLoaded && content.errorMessage == nil {
            (kind, key) = (.loading, "loading")
        } else if content.items.isEmpty, let message = content.errorMessage {
            kind = .error(message: message) { [weak self] in
                self?.loadTask = Task { [weak self] in await self?.model.content.load() }
            }
            key = "error-" + message
        } else if content.items.isEmpty {
            kind = .empty(symbol: "mic", title: String(localized: "这个播客还没有节目"), subtitle: nil)
            key = "empty"
        } else {
            (kind, key) = (nil, nil)
        }
        guard key != stateKey else { return }
        stateKey = key
        stateSlot.subviews.forEach { $0.removeFromSuperview() }
        stateSlot.isHidden = kind == nil
        guard let kind else { return }
        let state = StateMessageView(kind)
        stateSlot.addPinnedSubview(state)
        state.heightAnchor.constraint(equalToConstant: 260).isActive = true
    }

    private func showDescription() {
        guard let radio = model.radio,
              let text = radio.description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return }
        let controller = PodcastDescriptionViewController(text: text)
        let navigation = UINavigationController(rootViewController: controller)
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        topmostPresented.present(navigation, animated: true)
    }
}

// MARK: - Header

/// The playlist header for a podcast. Compact: a 120pt cover beside the
/// name, host and counts, the description, then 播放全部 across the width with
/// the 订阅 and ⋯ circles. Regular: a 200pt cover beside 播客, the name, host,
/// counts, description and the actions.
private final class PodcastRadioHeaderContent: UIView {
    var onPlay: (() -> Void)?
    var onSubscribe: (() -> Void)?
    var onShowDescription: (() -> Void)?
    var onShare: (() -> Void)?

    private let compact: Bool
    private let coverShadow = UIView()
    private let cover = ArtworkImageView()
    private let kindLabel = UILabel()
    private let nameLabel = UILabel()
    private let hostAvatar = ArtworkImageView()
    private let hostLabel = UILabel()
    private let hostRow = UIStackView()
    private let statsLabel = UILabel()
    private let descriptionButton = UIButton(type: .system)
    private let descriptionLabel = UILabel()
    private let playButton: GradientCapsuleButton
    private let subscribeCircle = SoftCapsuleButton(symbol: "plus", side: 38, symbolSize: 14)
    private let subscribeCapsule = SoftCapsuleButton(title: String(localized: "订阅"), symbol: "plus")
    private let moreButton: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "ellipsis",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        configuration.baseForegroundColor = .label
        configuration.background.backgroundColor = UIColor.label.withAlphaComponent(0.06)
        configuration.background.cornerRadius = 19
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = String(localized: "更多操作")
        return button
    }()

    var moreAnchor: UIView { moreButton }

    init(compact: Bool) {
        self.compact = compact
        playButton = GradientCapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill",
                                           verticalPadding: compact ? 9 : 8)
        super.init(frame: .zero)
        let side: CGFloat = compact ? 120 : 200
        let radius = compact ? Theme.Radius.standard : Theme.Radius.large
        cover.shape = .rounded(radius)
        coverShadow.layer.shadowColor = UIColor.black.cgColor
        coverShadow.layer.shadowOpacity = compact ? 0.2 : 0.25
        coverShadow.layer.shadowRadius = compact ? 10 : 16
        coverShadow.layer.shadowOffset = CGSize(width: 0, height: compact ? 4 : 8)
        coverShadow.layer.shadowPath = UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: side, height: side),
                                                    cornerRadius: radius).cgPath
        coverShadow.addPinnedSubview(cover)
        coverShadow.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            coverShadow.widthAnchor.constraint(equalToConstant: side),
            coverShadow.heightAnchor.constraint(equalToConstant: side),
        ])

        kindLabel.text = PodcastText.kind.uppercased()
        kindLabel.font = .preferredFont(forTextStyle: .subheadline)
        kindLabel.textColor = .secondaryLabel
        nameLabel.numberOfLines = compact ? 3 : 2
        nameLabel.font = compact ? .systemFont(ofSize: 16, weight: .bold)
            : UIFontMetrics(forTextStyle: .title1).scaledFont(for: .systemFont(
                ofSize: UIFont.preferredFont(forTextStyle: .title1).pointSize, weight: .bold))
        hostAvatar.shape = .circle
        hostAvatar.placeholderSymbolPointSize = 9
        hostAvatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hostAvatar.widthAnchor.constraint(equalToConstant: 18),
            hostAvatar.heightAnchor.constraint(equalToConstant: 18),
        ])
        hostLabel.font = .systemFont(ofSize: compact ? 12 : 12.5, weight: .medium)
        hostLabel.textColor = .secondaryLabel
        hostRow.addArrangedSubview(hostAvatar)
        hostRow.addArrangedSubview(hostLabel)
        hostRow.spacing = 6
        hostRow.alignment = .center
        statsLabel.font = .systemFont(ofSize: compact ? 11 : 11.5)
        statsLabel.textColor = compact ? .secondaryLabel : .tertiaryLabel
        statsLabel.numberOfLines = 2
        descriptionLabel.font = .systemFont(ofSize: compact ? 11.5 : 12)
        descriptionLabel.textColor = .secondaryLabel
        descriptionLabel.numberOfLines = 2
        descriptionLabel.isUserInteractionEnabled = false
        descriptionButton.addPinnedSubview(descriptionLabel)
        descriptionButton.accessibilityHint = String(localized: "播客简介")
        descriptionButton.addAction(UIAction { [weak self] _ in self?.onShowDescription?() }, for: .primaryActionTriggered)

        playButton.addAction(UIAction { [weak self] _ in self?.onPlay?() }, for: .primaryActionTriggered)
        playButton.accessibilityIdentifier = "radioPlayAll"
        for button in [subscribeCircle, subscribeCapsule] {
            button.addAction(UIAction { [weak self] _ in self?.onSubscribe?() }, for: .primaryActionTriggered)
            button.accessibilityIdentifier = "radioSubscribe"
        }
        moreButton.showsMenuAsPrimaryAction = true

        if compact {
            let text = UIStackView(arrangedSubviews: [nameLabel, hostRow, statsLabel])
            text.axis = .vertical
            text.alignment = .leading
            text.spacing = 6
            let top = UIStackView(arrangedSubviews: [coverShadow, text])
            top.alignment = .top
            top.spacing = 14
            playButton.fillsWidth = true
            let actions = UIStackView(arrangedSubviews: [playButton, subscribeCircle, moreButton])
            actions.spacing = 10
            actions.alignment = .center
            NSLayoutConstraint.activate([
                subscribeCircle.widthAnchor.constraint(equalToConstant: 38),
                subscribeCircle.heightAnchor.constraint(equalToConstant: 38),
                moreButton.widthAnchor.constraint(equalToConstant: 38),
                moreButton.heightAnchor.constraint(equalToConstant: 38),
            ])
            let column = UIStackView(arrangedSubviews: [top, descriptionButton, actions])
            column.axis = .vertical
            column.spacing = 14
            column.alignment = .fill
            addPinnedSubview(column)
        } else {
            let actions = UIStackView(arrangedSubviews: [playButton, subscribeCapsule, moreButton])
            actions.spacing = 10
            actions.alignment = .center
            moreButton.widthAnchor.constraint(equalToConstant: 38).isActive = true
            moreButton.heightAnchor.constraint(equalToConstant: 38).isActive = true
            let text = UIStackView(arrangedSubviews: [kindLabel, nameLabel, hostRow, statsLabel, descriptionButton,
                                                      actions])
            text.axis = .vertical
            text.alignment = .leading
            text.spacing = 8
            text.setCustomSpacing(14, after: descriptionButton)
            text.setCustomSpacing(14, after: statsLabel)
            descriptionButton.widthAnchor.constraint(lessThanOrEqualToConstant: 520).isActive = true
            let row = UIStackView(arrangedSubviews: [coverShadow, text])
            row.alignment = .bottom
            row.spacing = 24
            addPinnedSubview(row)
        }
        subscribeCircle.isHidden = !compact
        subscribeCapsule.isHidden = compact
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(radio: PodcastRadio, isSubscribed: Bool, busy: Bool, canPlay: Bool) {
        cover.setURL(radio.picUrl?.resizedImageURL(compact ? 384 : 512))
        nameLabel.text = radio.name
        if let dj = radio.dj, !dj.nickname.isEmpty {
            hostLabel.text = dj.nickname
            hostAvatar.setURL(dj.avatarUrl?.resizedImageURL(48))
            hostRow.isHidden = false
        } else {
            hostRow.isHidden = true
        }
        statsLabel.text = PodcastText.stats(radio)
        statsLabel.isHidden = statsLabel.text?.isEmpty ?? true
        let preview = PodcastText.descriptionPreview(radio)
        descriptionLabel.text = preview
        descriptionButton.isHidden = preview == nil
        descriptionButton.accessibilityLabel = preview
        playButton.isEnabled = canPlay
        let title = isSubscribed ? String(localized: "已订阅") : String(localized: "订阅")
        let symbol = isSubscribed ? "checkmark" : "plus"
        subscribeCircle.set(symbol: symbol)
        subscribeCircle.tint = isSubscribed ? NativeTheme.accent : .label
        subscribeCircle.accessibilityLabel = title
        subscribeCapsule.set(title: title, symbol: symbol)
        subscribeCircle.isEnabled = !busy
        subscribeCapsule.isEnabled = !busy
        let url = ShareLinks.url(.radio(radio.id))
        moreButton.menu = UIMenu(children: [
            UIAction(title: String(localized: "复制链接"), image: UIImage(systemName: "link")) { _ in
                ShareLinks.copy(url)
            },
            UIAction(title: String(localized: "分享"), image: UIImage(systemName: "square.and.arrow.up")) {
                [weak self] _ in self?.onShare?()
            },
        ])
    }
}

/// The cover and a few bars while the podcast loads.
private final class PodcastRadioHeaderSkeleton: UIView {
    init(compact: Bool) {
        super.init(frame: .zero)
        let side: CGFloat = compact ? 120 : 200
        let cover = ShimmerView(cornerRadius: compact ? Theme.Radius.standard : Theme.Radius.large)
        let lines = (0..<3).map { _ in ShimmerView(cornerRadius: 4) }
        let column = UIStackView(arrangedSubviews: lines)
        column.axis = .vertical
        column.alignment = .leading
        column.spacing = 10
        let row = UIStackView(arrangedSubviews: [cover, column])
        row.alignment = .center
        row.spacing = compact ? 14 : 24
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: side),
            cover.heightAnchor.constraint(equalToConstant: side),
            lines[0].widthAnchor.constraint(equalToConstant: 80),
            lines[0].heightAnchor.constraint(equalToConstant: 14),
            lines[1].widthAnchor.constraint(equalToConstant: compact ? 150 : 220),
            lines[1].heightAnchor.constraint(equalToConstant: 20),
            lines[2].widthAnchor.constraint(equalToConstant: 120),
            lines[2].heightAnchor.constraint(equalToConstant: 14),
        ])
        addPinnedSubview(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// 播客简介: the whole description in a sheet.
private final class PodcastDescriptionViewController: UIViewController {
    private let text: String

    init(text: String) {
        self.text = text
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "播客简介")
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        view.backgroundColor = .systemBackground
        let textView = UITextView()
        textView.text = text
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.isEditable = false
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)
        textView.backgroundColor = .clear
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
}
#endif
