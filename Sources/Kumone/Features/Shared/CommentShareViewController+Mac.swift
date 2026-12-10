#if os(macOS)
import AppKit

/// Previews a comment as its share card and shares it or copies the picture
/// (`CommentShareSheet`).
@MainActor
final class CommentShareViewController: NSViewController {
    let track: Track
    let comment: SongComment

    private let preview = NSImageView()
    private let previewHost = FlippedView()
    private let scrollView = NSScrollView()
    private let spinner = NSProgressIndicator()
    private let shareButton = NSButton(title: String(localized: "分享"), target: nil, action: nil)
    private let copyButton = NSButton(title: String(localized: "拷贝图片"), target: nil, action: nil)
    private var image: NSImage?
    private var renderTask: Task<Void, Never>?

    init(track: Track, comment: SongComment) {
        self.track = track
        self.comment = comment
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "分享评论")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { renderTask?.cancel() }

    override func loadView() {
        let root = NSView()
        root.setAccessibilityIdentifier("commentShareSheet")
        let titleLabel = NSTextField.label(String(localized: "分享评论"), font: .systemFont(ofSize: 13, weight: .bold))
        let close = CircleCloseButton()
        close.onPress = { [weak self] in self?.close() }

        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 18
        preview.layer?.cornerCurve = .continuous
        preview.layer?.masksToBounds = true
        preview.setAccessibilityLabel(String(localized: "评论卡片：\(comment.content)"))
        // The shadow lives on a holder: the image clips to its corners.
        let shadowHolder = NSView()
        shadowHolder.wantsLayer = true
        shadowHolder.shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
            shadow.shadowBlurRadius = 18
            shadow.shadowOffset = NSSize(width: 0, height: -8)
            return shadow
        }()
        shadowHolder.addPinned(preview)
        previewHost.addSubview(shadowHolder)
        scrollView.documentView = previewHost
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        shareButton.image = NSImage.symbol("square.and.arrow.up", pointSize: 13)
        shareButton.imagePosition = .imageLeading
        shareButton.bezelStyle = .push
        shareButton.controlSize = .large
        shareButton.bezelColor = NativeTheme.accent
        shareButton.keyEquivalent = "\r"
        shareButton.target = self
        shareButton.action = #selector(share)
        copyButton.image = NSImage.symbol("doc.on.doc", pointSize: 13)
        copyButton.imagePosition = .imageLeading
        copyButton.bezelStyle = .push
        copyButton.controlSize = .large
        copyButton.target = self
        copyButton.action = #selector(copyImage)
        let buttons = NSStackView(views: [shareButton, copyButton])
        buttons.distribution = .fillEqually
        buttons.spacing = 12

        for view in [titleLabel, close, scrollView, spinner, buttons] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            close.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            scrollView.topAnchor.constraint(equalTo: close.bottomAnchor, constant: 16),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),
            spinner.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            buttons.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 440),
            root.heightAnchor.constraint(greaterThanOrEqualToConstant: 620),
        ])
        preferredContentSize = NSSize(width: 460, height: 720)
        view = root
        setActionsEnabled(false)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        spinner.startAnimation(nil)
        renderTask = Task { [weak self, track, comment] in
            let content = await CommentShareCard.Content.load(track: track, comment: comment)
            guard !Task.isCancelled else { return }
            let image = CommentShareCard.renderImage(content)
            self?.show(image)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutPreview()
    }

    private func show(_ image: NSImage?) {
        spinner.stopAnimation(nil)
        self.image = image
        preview.image = image
        setActionsEnabled(image != nil)
        layoutPreview()
    }

    private func layoutPreview() {
        let width = scrollView.contentSize.width
        guard let image, image.size.width > 0, let holder = preview.superview else {
            previewHost.frame = NSRect(x: 0, y: 0, width: width, height: 0)
            return
        }
        let shown = min(CommentShareCard.width, width - 48)
        let height = (image.size.height * shown / image.size.width).rounded()
        holder.frame = NSRect(x: ((width - shown) / 2).rounded(), y: 16, width: shown, height: height)
        previewHost.frame = NSRect(x: 0, y: 0, width: width, height: height + 32)
    }

    private func setActionsEnabled(_ enabled: Bool) {
        shareButton.isEnabled = enabled
        copyButton.isEnabled = enabled
    }

    @objc private func share() {
        guard let image else { return }
        let picker = NSSharingServicePicker(items: [image])
        picker.show(relativeTo: shareButton.bounds, of: shareButton, preferredEdge: .minY)
    }

    @objc private func copyImage() {
        guard let image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        copyButton.title = String(localized: "已拷贝")
        copyButton.image = NSImage.symbol("checkmark", pointSize: 13)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    private func close() {
        presentingViewController?.dismiss(self)
    }
}

@MainActor
enum CommentSharePresenter {
    static func present(track: Track, comment: SongComment, from controller: NSViewController? = nil) {
        guard let host = controller ?? AppDelegate.shared?.mainWindowController?.shell else { return }
        host.presentAsSheet(CommentShareViewController(track: track, comment: comment))
    }
}
#endif
