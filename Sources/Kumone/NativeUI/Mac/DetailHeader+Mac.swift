#if os(macOS)
// `DetailHeaderView` — the desktop header of playlist and album pages
// (`regularHeader`): a 200pt cover (12pt radius, soft shadow) beside a
// 210pt-high column of kicker (歌单 / 专辑, uppercase), title (title, bold,
// two lines), creator (avatar + name) or artist link (accent), meta line,
// a two-line description that opens the full text in a popover, and the
// action row pinned to the bottom (`actionRow`; `setTrailingAccessory` puts
// the in-list search at its far end).
//
// `DetailHeaderSkeleton` is the loading header.
import AppKit

final class DetailHeaderView: NSView {
    let cover = ArtworkImageView(cornerRadius: Theme.Radius.large)
    let kickerLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    let titleLabel = NSTextField.label(font: .systemFont(ofSize: 22, weight: .bold), lines: 2)
    let metaLabel = NSTextField.label(font: .systemFont(ofSize: 11.5), color: .tertiaryLabelColor)
    let actionRow = NSStackView()
    private let coverShadow = NSView()
    private let creatorRow = NSStackView()
    private let creatorAvatar = ArtworkImageView(cornerRadius: 0)
    private let creatorLabel = NSTextField.label(font: .systemFont(ofSize: 12.5, weight: .medium), color: .secondaryLabelColor)
    private let artistLink = InlineLinksLabel()
    private let descriptionButton = DescriptionButton()
    private let topStack = NSStackView()
    private let bottomRow = NSStackView()
    private var trailingAccessory: NSView?
    private var popover: NSPopover?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        coverShadow.wantsLayer = true
        coverShadow.shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
            shadow.shadowBlurRadius = 16
            shadow.shadowOffset = NSSize(width: 0, height: -8)
            return shadow
        }()
        cover.translatesAutoresizingMaskIntoConstraints = false
        coverShadow.addPinned(cover)

        creatorAvatar.isCircular = true
        creatorAvatar.showsPlaceholderGlyph = false
        creatorAvatar.fixedSize(18, 18)
        creatorRow.setViews([creatorAvatar, creatorLabel], in: .leading)
        creatorRow.spacing = 6
        creatorRow.isHidden = true
        artistLink.font = .systemFont(ofSize: 14, weight: .medium)
        artistLink.textColor = NativeTheme.accent
        artistLink.fixedHeight(18)
        artistLink.isHidden = true
        descriptionButton.isHidden = true
        descriptionButton.onPress = { [weak self] in self?.showDescription() }

        topStack.orientation = .vertical
        topStack.alignment = .leading
        topStack.spacing = 8
        topStack.setViews([kickerLabel, titleLabel, creatorRow, artistLink, metaLabel, descriptionButton], in: .top)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actionRow.orientation = .horizontal
        actionRow.spacing = 10
        actionRow.alignment = .centerY
        bottomRow.orientation = .horizontal
        bottomRow.alignment = .centerY
        bottomRow.setViews([actionRow], in: .leading)

        for view in [coverShadow, topStack, bottomRow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 210),
            coverShadow.leadingAnchor.constraint(equalTo: leadingAnchor),
            coverShadow.bottomAnchor.constraint(equalTo: bottomAnchor),
            coverShadow.widthAnchor.constraint(equalToConstant: 200),
            coverShadow.heightAnchor.constraint(equalToConstant: 200),
            topStack.leadingAnchor.constraint(equalTo: coverShadow.trailingAnchor, constant: 24),
            topStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            topStack.topAnchor.constraint(equalTo: topAnchor),
            bottomRow.leadingAnchor.constraint(equalTo: topStack.leadingAnchor),
            bottomRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomRow.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomRow.topAnchor.constraint(greaterThanOrEqualTo: topStack.bottomAnchor, constant: 4),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -224),
            metaLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -224),
            descriptionButton.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -224),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func setCreator(name: String?, avatarURL: URL?) {
        creatorRow.isHidden = name == nil
        creatorLabel.stringValue = name ?? ""
        creatorAvatar.url = avatarURL
    }

    func setArtist(name: String?, action: (() -> Void)?) {
        artistLink.isHidden = name == nil
        artistLink.segments = name.map { [.init(text: $0, accessibilityLabel: String(localized: "打开歌手：\($0)"), action: action)] } ?? []
    }

    func setDescription(_ text: String?) {
        let text = text?.isEmpty == false ? text : nil
        descriptionButton.isHidden = text == nil
        descriptionButton.fullText = text ?? ""
    }

    /// Put at the far end of the action row (the in-list search field).
    func setTrailingAccessory(_ view: NSView?) {
        trailingAccessory?.removeFromSuperview()
        trailingAccessory = view
        guard let view else { return }
        bottomRow.addView(view, in: .trailing)
    }

    private func showDescription() {
        guard !descriptionButton.fullText.isEmpty else { return }
        let controller = NSViewController()
        let text = NSTextField(wrappingLabelWithString: descriptionButton.fullText)
        text.font = .systemFont(ofSize: 13)
        text.isSelectable = true
        text.preferredMaxLayoutWidth = 348
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let document = FlippedView()
        document.addSubview(text)
        text.frame = NSRect(x: 16, y: 16, width: 348, height: text.fittingSize.height)
        let height = text.frame.height + 32
        document.frame = NSRect(x: 0, y: 0, width: 380, height: height)
        scroll.documentView = document
        scroll.frame = NSRect(x: 0, y: 0, width: 380, height: min(400, height))
        controller.view = scroll
        controller.preferredContentSize = scroll.frame.size
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.show(relativeTo: descriptionButton.bounds, of: descriptionButton, preferredEdge: .maxY)
        self.popover = popover
    }
}

/// The two-line description excerpt: a plain button opening the full text.
private final class DescriptionButton: PressableControl {
    private let label = NSTextField.label(font: .systemFont(ofSize: 12), color: .secondaryLabelColor, lines: 2)
    var fullText = "" {
        didSet {
            label.stringValue = fullText.replacingOccurrences(of: "\n", with: " ")
            setAccessibilityLabel(label.stringValue)
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 1
        pressedOpacity = 0.7
        label.cell?.wraps = true
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addPinned(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        label.preferredMaxLayoutWidth = bounds.width
        super.layout()
    }
}

/// The loading header: a skeleton cover and three skeleton lines.
final class DetailHeaderSkeleton: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        let cover = SkeletonBlock(cornerRadius: Theme.Radius.large).fixedSize(200, 200)
        let first = SkeletonBlock(cornerRadius: 4).fixedSize(80, 14)
        let second = SkeletonBlock(cornerRadius: 4).fixedSize(220, 14)
        let third = SkeletonBlock(cornerRadius: 4).fixedSize(120, 14)
        let lines = NSStackView(views: [first, second, third])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = 10
        lines.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cover)
        addSubview(lines)
        NSLayoutConstraint.activate([
            cover.leadingAnchor.constraint(equalTo: leadingAnchor),
            cover.topAnchor.constraint(equalTo: topAnchor),
            bottomAnchor.constraint(equalTo: cover.bottomAnchor),
            lines.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: 24),
            lines.topAnchor.constraint(equalTo: topAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
#endif
