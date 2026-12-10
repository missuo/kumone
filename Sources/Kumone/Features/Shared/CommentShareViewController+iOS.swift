#if os(iOS)
import LinkPresentation
import Photos
import UIKit

/// Previews a comment as a picture (`CommentShareCard`) and shares or saves
/// it (SwiftUI `CommentShareSheet`).
final class CommentShareViewController: UIViewController {
    private enum SaveState: Equatable {
        case idle, saving, saved
        case failed(String)
    }

    private let track: Track
    private let comment: SongComment
    private var image: UIImage?
    private var saveState = SaveState.idle { didSet { updateSaveButton() } }

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let shadowHost = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let shareButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let messageLabel = UILabel()
    private let actions = UIStackView()
    private var renderTask: Task<Void, Never>?

    init(track: Track, comment: SongComment) {
        self.track = track
        self.comment = comment
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { renderTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.tintColor = NativeTheme.accent
        view.accessibilityIdentifier = "commentShareSheet"

        let title = UILabel()
        title.text = String(localized: "分享评论")
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        let close = CircleCloseButton()
        close.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let header = UIStackView(arrangedSubviews: [title, UIView(), close])
        header.alignment = .center

        imageView.contentMode = .scaleAspectFit
        imageView.layer.cornerRadius = 18
        imageView.layer.cornerCurve = .continuous
        imageView.clipsToBounds = true
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = String(localized: "评论卡片：\(comment.content)")
        imageView.translatesAutoresizingMaskIntoConstraints = false
        shadowHost.layer.shadowColor = UIColor.black.cgColor
        shadowHost.layer.shadowOpacity = 0.22
        shadowHost.layer.shadowRadius = 18
        shadowHost.layer.shadowOffset = CGSize(width: 0, height: 8)
        shadowHost.translatesAutoresizingMaskIntoConstraints = false
        shadowHost.addSubview(imageView)
        scrollView.addSubview(shadowHost)
        scrollView.alwaysBounceVertical = true

        var share = UIButton.Configuration.filled()
        share.title = String(localized: "分享")
        share.image = UIImage(systemName: "square.and.arrow.up")
        share.imagePadding = 6
        share.buttonSize = .large
        share.baseBackgroundColor = NativeTheme.accent
        share.titleLineBreakMode = .byTruncatingTail
        shareButton.configuration = share
        shareButton.addAction(UIAction { [weak self] _ in self?.shareImage() }, for: .touchUpInside)
        saveButton.addAction(UIAction { [weak self] _ in self?.saveImage() }, for: .touchUpInside)
        updateSaveButton()
        let buttons = UIStackView(arrangedSubviews: [shareButton, saveButton])
        buttons.spacing = 12
        buttons.distribution = .fillEqually
        messageLabel.font = .preferredFont(forTextStyle: .footnote)
        messageLabel.textColor = .secondaryLabel
        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        messageLabel.isHidden = true
        actions.axis = .vertical
        actions.spacing = 8
        actions.addArrangedSubview(buttons)
        actions.addArrangedSubview(messageLabel)
        actions.isHidden = true

        for subview in [header, scrollView, actions, spinner] as [UIView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        let guide = view.safeAreaLayoutGuide
        let maxWidth = imageView.widthAnchor.constraint(equalToConstant: CommentShareCard.width)
        maxWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -8),
            actions.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            actions.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            actions.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -16),
            spinner.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),

            shadowHost.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            shadowHost.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
            shadowHost.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            shadowHost.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.leadingAnchor,
                                                constant: 24),
            imageView.topAnchor.constraint(equalTo: shadowHost.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: shadowHost.bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: shadowHost.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: shadowHost.trailingAnchor),
            imageView.widthAnchor.constraint(lessThanOrEqualToConstant: CommentShareCard.width),
            maxWidth,
        ])
        spinner.startAnimating()
        renderTask = Task { [weak self] in await self?.render() }
    }

    /// The artwork and avatar are fetched first: the renderer draws what it
    /// is given and does not wait for images to load.
    private func render() async {
        let content = await CommentShareCard.Content.load(track: track, comment: comment)
        guard !Task.isCancelled, let image = CommentShareCard.renderImage(content) else { return }
        self.image = image
        imageView.image = image
        imageView.heightAnchor.constraint(equalTo: imageView.widthAnchor,
                                          multiplier: image.size.height / max(image.size.width, 1)).isActive = true
        spinner.stopAnimating()
        actions.isHidden = false
    }

    private func shareImage() {
        guard let image else { return }
        let item = CommentShareItem(image: image, title: String(localized: "\(track.name) 的评论"))
        let activity = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = shareButton
        activity.popoverPresentationController?.sourceRect = shareButton.bounds
        present(activity, animated: true)
    }

    private func saveImage() {
        guard let image, saveState != .saving, saveState != .saved else { return }
        saveState = .saving
        Task {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                saveState = .saved
            } catch {
                let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
                saveState = .failed(status == .denied || status == .restricted
                    ? String(localized: "没有相册权限，请在系统设置中允许 Kumone 添加照片")
                    : error.localizedDescription)
            }
        }
    }

    private func updateSaveButton() {
        var configuration = UIButton.Configuration.gray()
        configuration.buttonSize = .large
        configuration.imagePadding = 6
        configuration.baseForegroundColor = NativeTheme.accent
        configuration.titleLineBreakMode = .byTruncatingTail
        switch saveState {
        case .saved:
            configuration.title = String(localized: "已保存")
            configuration.image = UIImage(systemName: "checkmark")
        case .saving:
            configuration.showsActivityIndicator = true
        default:
            configuration.title = String(localized: "保存")
            configuration.image = UIImage(systemName: "square.and.arrow.down")
        }
        saveButton.configuration = configuration
        saveButton.isEnabled = saveState != .saving && saveState != .saved
        if case .failed(let message) = saveState {
            messageLabel.text = message
            messageLabel.isHidden = false
        } else {
            messageLabel.isHidden = true
        }
    }
}

/// The picture for the share sheet, with the preview title "<song> 的评论".
private final class CommentShareItem: NSObject, UIActivityItemSource {
    let image: UIImage
    let title: String

    init(image: UIImage, title: String) {
        self.image = image
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { image }

    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { image }

    func activityViewController(_ controller: UIActivityViewController,
                                subjectForActivityType activityType: UIActivity.ActivityType?) -> String { title }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.imageProvider = NSItemProvider(object: image)
        return metadata
    }
}

/// Presents the share sheet for a comment.
@MainActor
enum CommentSharePresenter {
    static func present(track: Track, comment: SongComment, from source: UIViewController?) {
        let controller = CommentShareViewController(track: track, comment: comment)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        controller.modalPresentationStyle = isPad ? .formSheet : .pageSheet
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        SongCommentsPresenter.presenter(for: source)?.present(controller, animated: true)
    }
}
#endif
