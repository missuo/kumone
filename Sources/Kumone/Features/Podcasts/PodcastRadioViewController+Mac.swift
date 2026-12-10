#if os(macOS)
// A podcast (电台) on macOS (#133): the header (cover, name, host, category
// and counts, the description with a popover for all of it, 播放全部 / 订阅 /
// ⋯), then 节目 with the 正序 / 倒序 picker over the episodes as the shared
// native song list (`TrackListController`, `.episode` rows: number, cover,
// date and plays, duration; the now-playing bars; the episode menu). The
// next page loads as the list's end comes into view. Data:
// `PodcastRadioPageModel`.
import AppKit
import Combine

@MainActor
final class PodcastRadioViewController: NSViewController {
    private let model: PodcastRadioPageModel
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private var loadTask: Task<Void, Never>?

    private let list = TrackListController(style: .episode)
    private let headerStack = NSStackView()
    private let headerSlot = FlippedView()
    private var headerContent: NSView?
    private let header = PodcastRadioHeaderView()
    private var errorView: StateMessageView?
    private let episodesBar = NSStackView()
    private let episodesTitle = NSTextField.label(String(localized: "节目"), font: SectionHeaderView.titleFont)
    private let countLabel = NSTextField.label(font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let orderPicker = NSSegmentedControl(labels: PodcastText.orderTitles, trackingMode: .selectOne,
                                                 target: nil, action: nil)
    private let stateSlot = FlippedView()
    private var stateView: NSView?
    private var stateKey: String?
    private let footer = PagingFooterView()

    init(radioID: Int, seed: PodcastRadio? = nil) {
        model = PodcastRadioPageModel(radioID: radioID, seed: seed)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    override func loadView() {
        view = FlippedView()
        title = String(localized: "播客")
        addChild(list)
        list.view.translatesAutoresizingMaskIntoConstraints = false
        view.addPinned(list.view)

        orderPicker.selectedSegment = model.content.ascending ? 0 : 1
        orderPicker.target = self
        orderPicker.action = #selector(orderChanged)
        orderPicker.setAccessibilityIdentifier("radioOrder")
        episodesTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [episodesTitle, countLabel, NSView(), orderPicker] { episodesBar.addArrangedSubview(view) }
        episodesBar.orientation = .horizontal
        episodesBar.spacing = 10
        episodesBar.alignment = .firstBaseline
        episodesBar.setCustomSpacing(8, after: episodesTitle)

        headerStack.orientation = .vertical
        headerStack.alignment = .leading
        headerStack.spacing = 26
        headerStack.detachesHiddenViews = true
        let inset = Theme.Layout.contentInset
        for (section, horizontal) in [(headerSlot, 0), (episodesBar, inset), (stateSlot, 0)] as [(NSView, CGFloat)] {
            let row = horizontal > 0 ? InsetContainerView(section, horizontal: horizontal) : section
            row.translatesAutoresizingMaskIntoConstraints = false
            headerStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: headerStack.widthAnchor).isActive = true
        }
        headerStack.setCustomSpacing(12, after: headerStack.arrangedSubviews[1])
        list.setHeader(headerStack, insets: NSEdgeInsets(top: 16, left: 0, bottom: 12, right: 0))
        footer.onRetry = { [weak self] in self?.loadMore() }
        footer.onVisible = { [weak self] in self?.loadMore() }
        list.setFooter(footer)

        header.onPlay = { [weak self] in self?.playAll() }
        header.onSubscribe = { [weak self] in self?.model.toggleSubscription() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        coalescedChanges(of: model, model.content) { [weak self] in self?.render() }.store(in: &bag)
        coalescedChanges(of: account) { [weak self] in self?.renderHeader() }.store(in: &bag)
        render()
        loadTask = Task { [weak self] in await self?.model.content.load() }
        #if DEBUG
        Self.debugCurrent = self
        #endif
    }

    #if DEBUG
    static weak var debugCurrent: PodcastRadioViewController?

    /// `radio-order:asc|desc` (`MacShellDebugHooks`).
    func debugSetAscending(_ ascending: Bool) {
        orderPicker.selectedSegment = ascending ? 0 : 1
        orderChanged()
    }
    #endif

    @objc private func orderChanged() {
        let ascending = orderPicker.selectedSegment == 0
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.model.content.setAscending(ascending) }
        list.scrollToTop()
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
        title = model.radio?.name ?? String(localized: "播客")
        renderHeader()
        let tracks = content.tracks
        let total = content.total ?? model.radio?.programCount ?? 0
        countLabel.stringValue = total > 0 ? String(localized: "共 \(total) 期") : ""
        episodesBar.superview?.isHidden = model.radio == nil
        list.detailTexts = model.episodeDetails
        list.setTracks(model.radio == nil ? [] : tracks)
        footer.update(isLoadingMore: content.isLoadingMore,
                      failed: content.errorMessage != nil && content.hasMore && !tracks.isEmpty)
        setState()
        list.headerDidChange()
        // The end may still be in view after a short page.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.footer.isVisibleInWindow else { return }
            self.loadMore()
        }
    }

    private func renderHeader() {
        let content: NSView
        if let radio = model.radio {
            header.configure(radio: radio, isSubscribed: model.isSubscribed, busy: model.isChangingSubscription,
                             canPlay: !model.content.tracks.isEmpty)
            content = header
        } else if let message = model.content.errorMessage, !model.content.isLoading {
            if errorView == nil {
                errorView = StateMessageView(.error(message: message) { [weak self] in
                    guard let self else { return }
                    self.loadTask = Task { [weak self] in await self?.model.content.load() }
                })
            }
            content = errorView!
        } else {
            content = headerContent is PodcastRadioHeaderSkeleton ? headerContent! : PodcastRadioHeaderSkeleton()
        }
        if model.content.errorMessage == nil { errorView = nil }
        guard content !== headerContent else { return }
        headerContent?.removeFromSuperview()
        headerContent = content
        let insets: NSEdgeInsets = content is StateMessageView
            ? NSEdgeInsets()
            : NSEdgeInsets(top: 0, left: Theme.Layout.contentInset, bottom: 0, right: Theme.Layout.contentInset)
        headerSlot.addPinned(content, insets: insets)
        if content is StateMessageView {
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 400).isActive = true
        }
        list.headerDidChange()
    }

    /// The episodes' own loading / empty / error states under the picker.
    private func setState() {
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
        stateView?.removeFromSuperview()
        stateView = nil
        stateSlot.isHidden = kind == nil
        guard let kind else { return }
        let state = StateMessageView(kind)
        stateSlot.addPinned(state)
        state.heightAnchor.constraint(equalToConstant: 260).isActive = true
        stateView = state
    }
}

// MARK: - Header

/// The playlist page's desktop header for a podcast: a 200pt cover beside
/// 播客, the name, the host, the counts, two lines of description (all of it
/// in a popover) and the actions, bottom-aligned with the cover.
private final class PodcastRadioHeaderView: FlippedView {
    var onPlay: (() -> Void)?
    var onSubscribe: (() -> Void)?

    private var radio: PodcastRadio?
    private let coverShadow = NSView()
    private let cover = ArtworkImageView(cornerRadius: Theme.Radius.large)
    private let kindLabel = NSTextField.label(PodcastText.kind.uppercased(),
                                              font: .preferredFont(forTextStyle: .subheadline),
                                              color: .secondaryLabelColor)
    private let nameLabel = NSTextField.label(font: {
        let base = NSFont.preferredFont(forTextStyle: .title1)
        return NSFont.systemFont(ofSize: base.pointSize, weight: .bold)
    }(), lines: 2)
    private let hostAvatar = ArtworkImageView(frame: .zero)
    private let hostLabel = NSTextField.label(font: .systemFont(ofSize: 12.5, weight: .medium),
                                              color: .secondaryLabelColor)
    private let hostRow = NSStackView()
    private let statsLabel = NSTextField.label(font: .systemFont(ofSize: 11.5), color: .tertiaryLabelColor)
    private let descriptionButton = DescriptionButton()
    private let playButton = GradientCapsuleButton(title: String(localized: "播放全部"), symbol: "play.fill")
    private let subscribeButton = SoftCapsuleButton(title: String(localized: "订阅"), symbol: "plus")
    private let moreButton = SoftCapsuleButton(symbol: "ellipsis", side: 38, symbolSize: 14,
                                               help: String(localized: "更多操作"))
    private let textColumn = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        coverShadow.wantsLayer = true
        coverShadow.layer?.shadowColor = NSColor.black.cgColor
        coverShadow.layer?.shadowOpacity = 0.25
        coverShadow.layer?.shadowRadius = 16
        coverShadow.layer?.shadowOffset = CGSize(width: 0, height: -8)
        cover.placeholderSymbol = "mic"
        coverShadow.addSubview(cover)
        coverShadow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(coverShadow)

        nameLabel.cell?.wraps = true
        nameLabel.lineBreakMode = .byWordWrapping
        nameLabel.cell?.truncatesLastVisibleLine = true
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statsLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hostLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hostAvatar.isCircular = true
        hostAvatar.placeholderSymbol = "person.fill"
        hostAvatar.placeholderSymbolSize = 9
        hostAvatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hostAvatar.widthAnchor.constraint(equalToConstant: 18),
            hostAvatar.heightAnchor.constraint(equalToConstant: 18),
        ])
        hostRow.orientation = .horizontal
        hostRow.spacing = 6
        hostRow.alignment = .centerY
        hostRow.addArrangedSubview(hostAvatar)
        hostRow.addArrangedSubview(hostLabel)
        descriptionButton.onPress = { [weak self] in self?.showDescription() }
        descriptionButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        playButton.onPress = { [weak self] in self?.onPlay?() }
        playButton.setAccessibilityIdentifier("radioPlayAll")
        subscribeButton.onPress = { [weak self] in self?.onSubscribe?() }
        subscribeButton.setAccessibilityIdentifier("radioSubscribe")
        moreButton.onPress = { [weak self] in self?.showMoreMenu() }
        let buttons = NSStackView(views: [playButton, subscribeButton, moreButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10

        textColumn.orientation = .vertical
        textColumn.alignment = .leading
        textColumn.spacing = 8
        textColumn.detachesHiddenViews = true
        for view in [kindLabel, nameLabel, hostRow, statsLabel, descriptionButton] as [NSView] {
            textColumn.addArrangedSubview(view)
        }
        textColumn.setCustomSpacing(14, after: descriptionButton)
        textColumn.setCustomSpacing(14, after: statsLabel)
        textColumn.addArrangedSubview(buttons)
        descriptionButton.widthAnchor.constraint(lessThanOrEqualTo: textColumn.widthAnchor).isActive = true
        textColumn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textColumn)

        NSLayoutConstraint.activate([
            coverShadow.leadingAnchor.constraint(equalTo: leadingAnchor),
            coverShadow.widthAnchor.constraint(equalToConstant: 200),
            coverShadow.heightAnchor.constraint(equalToConstant: 200),
            coverShadow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            coverShadow.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 5),
            textColumn.leadingAnchor.constraint(equalTo: coverShadow.trailingAnchor, constant: 24),
            textColumn.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            textColumn.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            textColumn.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 210),
        ])
        let fit = heightAnchor.constraint(equalToConstant: 210)
        fit.priority = .defaultLow
        fit.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        cover.frame = coverShadow.bounds
        coverShadow.layer?.shadowPath = CGPath(roundedRect: coverShadow.bounds, cornerWidth: Theme.Radius.large,
                                               cornerHeight: Theme.Radius.large, transform: nil)
    }

    func configure(radio: PodcastRadio, isSubscribed: Bool, busy: Bool, canPlay: Bool) {
        self.radio = radio
        cover.url = radio.picUrl?.resizedImageURL(512)
        nameLabel.stringValue = radio.name
        if let dj = radio.dj, !dj.nickname.isEmpty {
            hostLabel.stringValue = dj.nickname
            hostAvatar.url = dj.avatarUrl?.resizedImageURL(48)
            hostRow.isHidden = false
        } else {
            hostRow.isHidden = true
        }
        statsLabel.stringValue = PodcastText.stats(radio)
        statsLabel.isHidden = statsLabel.stringValue.isEmpty
        let preview = PodcastText.descriptionPreview(radio)
        descriptionButton.text = preview ?? ""
        descriptionButton.isHidden = preview == nil
        playButton.isEnabled = canPlay
        subscribeButton.set(title: isSubscribed ? String(localized: "已订阅") : String(localized: "订阅"),
                            symbol: isSubscribed ? "checkmark" : "plus")
        subscribeButton.isEnabled = !busy
    }

    private func showDescription() {
        guard let text = radio?.description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = DescriptionPopoverController(text: text)
        popover.show(relativeTo: descriptionButton.bounds, of: descriptionButton, preferredEdge: .maxY)
    }

    private func showMoreMenu() {
        guard let radio else { return }
        let url = ShareLinks.url(.radio(radio.id))
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: String(localized: "复制链接")) { ShareLinks.copy(url) })
        menu.addItem(ClosureMenuItem(title: String(localized: "分享")) { [weak self] in
            self?.moreButton.presentShare(url)
        })
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
    }
}

/// Two lines of the description; a click shows all of it.
private final class DescriptionButton: PressableControl {
    private let label = NSTextField.label(font: .systemFont(ofSize: 12), color: .secondaryLabelColor, lines: 2)

    var text: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            setAccessibilityLabel(newValue)
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 1
        pressedOpacity = 0.7
        label.cell?.wraps = true
        label.lineBreakMode = .byWordWrapping
        label.cell?.truncatesLastVisibleLine = true
        label.preferredMaxLayoutWidth = 520
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addPinned(label)
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 520).isActive = true
        setAccessibilityRole(.button)
        toolTip = String(localized: "播客简介")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if label.preferredMaxLayoutWidth != bounds.width, bounds.width > 0 {
            label.preferredMaxLayoutWidth = bounds.width
            label.invalidateIntrinsicContentSize()
        }
    }

    override func hoverDidChange() {
        label.textColor = isHovering ? .labelColor : .secondaryLabelColor
    }
}

/// The whole description, 13pt in a 380pt column, scrolling past 400pt.
private final class DescriptionPopoverController: NSViewController {
    private let text: String

    init(text: String) {
        self.text = text
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let textView = NSTextView()
        textView.string = text
        textView.font = .systemFont(ofSize: 13)
        textView.isEditable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 12, height: 14)
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        let width: CGFloat = 380 + 24
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 10)
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let used = textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? 100
        let height = min(400, ceil(used) + 28)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = textView
        view = scroll
        preferredContentSize = NSSize(width: width, height: height)
    }
}

/// A 200pt cover and three bars while the podcast loads.
private final class PodcastRadioHeaderSkeleton: FlippedView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let cover = ShimmerView(width: 200, height: 200, cornerRadius: Theme.Radius.large)
        let line1 = ShimmerView(width: 80, height: 14, cornerRadius: 4)
        let line2 = ShimmerView(width: 220, height: 22, cornerRadius: 4)
        let line3 = ShimmerView(width: 140, height: 14, cornerRadius: 4)
        let lines = NSStackView(views: [line1, line2, line3])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = 10
        let row = NSStackView(views: [cover, lines])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 24
        addPinned(row, insets: NSEdgeInsets(top: 5, left: 0, bottom: 5, right: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
#endif
