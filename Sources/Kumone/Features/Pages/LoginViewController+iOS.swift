#if os(iOS)
import Combine
import CoreImage
import UIKit

/// The login sheet (port of `LoginSheet`): 扫码登录 / 手机验证码 / Cookie 登录
/// over `LoginModel`, the synced-login offers, 取消, and its own toasts (the
/// root's toast layer sits under the sheet).
final class LoginViewController: UIViewController, UITextFieldDelegate {
    var onDismiss: (() -> Void)?

    private let model = LoginModel()
    private var bag = CancellableBag()

    private let scrollView = UIScrollView()
    private let content = UIStackView()
    private let modePicker = UISegmentedControl(items: LoginModel.Mode.allCases.map(\.title))
    private let syncedLogins = SyncedLoginButtonsView()
    private let syncedSlot = UIView()
    private let qrSection = UIStackView()
    private let smsSection = UIStackView()
    private let cookieSection = UIStackView()
    private let toasts = ToastOverlayView()

    // QR
    private let qrImageView = UIImageView()
    private let qrSpinner = UIActivityIndicatorView(style: .medium)
    private let qrOverlay = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let overlayIcon = UIImageView()
    private let overlayTitle = UILabel()
    private let overlayDetail = UILabel()
    private let refreshButton = UIButton(type: .system)
    private let qrStatus = UILabel()
    private var shownQRImage: UIImage?
    private var blurredQRImage: UIImage?

    // SMS
    private let phoneField = UITextField()
    private let codeField = UITextField()
    private let sendCodeButton = UIButton(type: .system)
    private let sendSpinner = UIActivityIndicatorView(style: .medium)
    private let smsMessage = UILabel()
    private let smsLoginButton = GradientCapsuleButton(title: String(localized: "登录"))

    // Cookie
    private let cookieField = UITextField()
    private let cookieMessage = UILabel()
    private let cookieLoginButton = UIButton(type: .system)

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = UIDevice.current.userInterfaceIdiom == .pad ? .formSheet : .pageSheet
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.tintColor = NativeTheme.accent
        model.onDismiss = { [weak self] in self?.dismiss(animated: true) }
        buildLayout()
        bind()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        model.appeared()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        model.disappeared()
        if isBeingDismissed || presentingViewController == nil {
            onDismiss?()
            onDismiss = nil
        }
    }

    // MARK: Layout

    private func buildLayout() {
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        view.addPinnedSubview(scrollView)

        content.axis = .vertical
        content.alignment = .center
        content.spacing = 20
        content.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(content)
        let frame = scrollView.frameLayoutGuide, contentGuide = scrollView.contentLayoutGuide
        // Vertically centred when it fits (the SwiftUI sheet's VStack), with
        // 28pt above the title and 20pt below 取消; scrolls when it does not.
        let tight = contentGuide.heightAnchor.constraint(equalTo: frame.heightAnchor)
        tight.priority = UILayoutPriority(230)
        // Hug the content: without this the stack stretches to the page.
        let hug = content.heightAnchor.constraint(equalToConstant: 0)
        hug.priority = UILayoutPriority(240)
        NSLayoutConstraint.activate([
            hug,
            contentGuide.widthAnchor.constraint(equalTo: frame.widthAnchor),
            contentGuide.heightAnchor.constraint(greaterThanOrEqualTo: frame.heightAnchor),
            tight,
            content.topAnchor.constraint(greaterThanOrEqualTo: contentGuide.topAnchor, constant: 28),
            content.bottomAnchor.constraint(lessThanOrEqualTo: contentGuide.bottomAnchor, constant: -20),
            content.centerYAnchor.constraint(equalTo: contentGuide.centerYAnchor),
            content.centerXAnchor.constraint(equalTo: contentGuide.centerXAnchor),
            content.widthAnchor.constraint(equalToConstant: 320),
        ])

        let header = UIStackView()
        header.axis = .vertical
        header.alignment = .center
        header.spacing = 6
        let title = UILabel()
        title.text = String(localized: "登录账号")
        title.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .title3).pointSize, weight: .semibold)
        title.accessibilityTraits = .header
        header.addArrangedSubview(title)
        header.setCustomSpacing(12, after: title)
        modePicker.selectedSegmentIndex = 0
        modePicker.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            model.setMode(LoginModel.Mode.allCases[modePicker.selectedSegmentIndex])
        }, for: .valueChanged)
        modePicker.widthAnchor.constraint(equalToConstant: 280).isActive = true
        header.addArrangedSubview(modePicker)

        syncedLogins.onStart = { [weak self] in self?.model.syncedLoginStarted() }
        syncedLogins.onFinished = { [weak self] signedIn in self?.model.syncedLoginFinished(signedIn: signedIn) }
        syncedSlot.addPinnedSubview(syncedLogins, insets: UIEdgeInsets(top: 0, left: 24, bottom: 0, right: 24))
        syncedSlot.isHidden = syncedLogins.isEmpty
        syncedLogins.onContentChange = { [weak self] empty in self?.syncedSlot.isHidden = empty }

        buildQRSection()
        buildSMSSection()
        buildCookieSection()

        let cancel = UIButton(type: .system)
        cancel.setTitle(String(localized: "取消"), for: .normal)
        cancel.titleLabel?.font = .systemFont(ofSize: 12.5)
        cancel.tintColor = .secondaryLabel
        cancel.addAction(UIAction { [weak self] _ in self?.model.cancel() }, for: .touchUpInside)

        for view in [header, syncedSlot, qrSection, smsSection, cookieSection, cancel] {
            content.addArrangedSubview(view)
        }
        for view in [syncedSlot, qrSection, smsSection, cookieSection] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        // The sheet's own toast layer.
        view.addPinnedSubview(toasts)
    }

    private func buildQRSection() {
        qrSection.axis = .vertical
        qrSection.alignment = .center
        qrSection.spacing = 20
        let hint = label(String(localized: "使用官方 App 扫码登录"), size: 12.5, color: .secondaryLabel)

        let card = UIView()
        card.backgroundColor = .white
        card.layer.cornerRadius = 14
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.12
        card.layer.shadowRadius = 12
        card.layer.shadowOffset = CGSize(width: 0, height: 4)
        card.translatesAutoresizingMaskIntoConstraints = false
        qrImageView.layer.magnificationFilter = .nearest
        qrImageView.contentMode = .scaleToFill
        qrImageView.translatesAutoresizingMaskIntoConstraints = false
        qrImageView.isAccessibilityElement = true
        qrImageView.accessibilityLabel = String(localized: "登录二维码")
        qrSpinner.color = .gray
        qrSpinner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(qrImageView)
        card.addSubview(qrSpinner)

        qrOverlay.layer.cornerRadius = 10
        qrOverlay.layer.cornerCurve = .continuous
        qrOverlay.clipsToBounds = true
        qrOverlay.translatesAutoresizingMaskIntoConstraints = false
        overlayIcon.preferredSymbolConfiguration = .init(pointSize: 34)
        overlayIcon.contentMode = .center
        overlayDetail.font = .systemFont(ofSize: 11)
        overlayDetail.textColor = .secondaryLabel
        overlayDetail.numberOfLines = 2
        overlayDetail.textAlignment = .center
        overlayTitle.textAlignment = .center
        var refresh = UIButton.Configuration.filled()
        refresh.title = String(localized: "刷新")
        refresh.baseBackgroundColor = NativeTheme.accent
        refresh.buttonSize = .small
        refreshButton.configuration = refresh
        refreshButton.addAction(UIAction { [weak self] _ in self?.model.refreshQR() }, for: .touchUpInside)
        let overlayStack = UIStackView(arrangedSubviews: [overlayIcon, overlayTitle, overlayDetail, refreshButton])
        overlayStack.axis = .vertical
        overlayStack.alignment = .center
        overlayStack.spacing = 10
        qrOverlay.contentView.addPinnedSubview(overlayStack, insets: UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
        card.addSubview(qrOverlay)

        NSLayoutConstraint.activate([
            card.widthAnchor.constraint(equalToConstant: 208),
            card.heightAnchor.constraint(equalToConstant: 208),
            qrImageView.widthAnchor.constraint(equalToConstant: 180),
            qrImageView.heightAnchor.constraint(equalToConstant: 180),
            qrImageView.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            qrImageView.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            qrSpinner.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            qrSpinner.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            qrOverlay.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            qrOverlay.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            qrOverlay.widthAnchor.constraint(lessThanOrEqualTo: card.widthAnchor, constant: -16),
        ])

        qrStatus.font = .systemFont(ofSize: 12)
        qrStatus.numberOfLines = 0
        qrStatus.textAlignment = .center

        let single = label(String(localized: "只有一台设备？截图二维码，到官方 App 的扫一扫里选择相册识别，然后回到这里即可"),
                           size: 11, color: .tertiaryLabel)
        single.textAlignment = .center
        let singleBox = UIView()
        singleBox.addPinnedSubview(single, insets: UIEdgeInsets(top: 0, left: 24, bottom: 0, right: 24))

        for view in [hint, card, qrStatus, singleBox] { qrSection.addArrangedSubview(view) }
        singleBox.widthAnchor.constraint(equalTo: qrSection.widthAnchor).isActive = true
        qrStatus.widthAnchor.constraint(lessThanOrEqualTo: qrSection.widthAnchor, constant: -48).isActive = true
    }

    private func buildSMSSection() {
        smsSection.axis = .vertical
        smsSection.alignment = .fill
        smsSection.spacing = 16

        let warning = UIStackView()
        warning.alignment = .top
        warning.spacing = 6
        let warningIcon = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill",
                                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 11)))
        warningIcon.tintColor = NativeTheme.accent
        warningIcon.setContentHuggingPriority(.required, for: .horizontal)
        let warningText = label(String(localized: "可能被风控拦截而不可用，推荐使用扫码登录"), size: 11.5, color: NativeTheme.accent)
        warning.addArrangedSubview(warningIcon)
        warning.addArrangedSubview(warningText)
        let warningBox = UIView()
        warningBox.backgroundColor = NativeTheme.accent.withAlphaComponent(0.1)
        warningBox.layer.cornerRadius = 10
        warningBox.layer.cornerCurve = .continuous
        warningBox.addPinnedSubview(warning, insets: UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14))

        // Phone: icon, +86, divider, field.
        let phoneIcon = UIImageView(image: UIImage(systemName: "iphone", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)))
        phoneIcon.tintColor = .secondaryLabel
        phoneIcon.contentMode = .center
        phoneIcon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        let prefix = UILabel()
        prefix.text = "+86"
        prefix.font = .systemFont(ofSize: 15, weight: .medium)
        prefix.setContentHuggingPriority(.required, for: .horizontal)
        let divider = UIView()
        divider.backgroundColor = .quaternaryLabel
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 20).isActive = true
        configureField(phoneField, placeholder: String(localized: "手机号"))
        phoneField.keyboardType = .phonePad
        phoneField.textContentType = .telephoneNumber
        let phoneRow = UIStackView(arrangedSubviews: [phoneIcon, prefix, divider, phoneField])
        phoneRow.alignment = .center
        phoneRow.spacing = 10

        configureField(codeField, placeholder: String(localized: "验证码"))
        codeField.keyboardType = .numberPad
        codeField.textContentType = .oneTimeCode
        sendCodeButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        sendCodeButton.setContentHuggingPriority(.required, for: .horizontal)
        sendCodeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        sendCodeButton.addAction(UIAction { [weak self] _ in self?.model.sendCode() }, for: .touchUpInside)
        sendSpinner.hidesWhenStopped = true
        let codeRow = UIStackView(arrangedSubviews: [codeField, sendSpinner, sendCodeButton])
        codeRow.alignment = .center
        codeRow.spacing = 10

        let fields = UIStackView(arrangedSubviews: [fieldChrome(phoneRow), fieldChrome(codeRow)])
        fields.axis = .vertical
        fields.spacing = 12

        smsMessage.font = .systemFont(ofSize: 12)
        smsMessage.textColor = NativeTheme.accent
        smsMessage.numberOfLines = 0
        smsMessage.textAlignment = .center

        smsLoginButton.addAction(UIAction { [weak self] _ in self?.model.loginWithCode() }, for: .touchUpInside)

        for view in [inset(warningBox, 28), inset(fields, 28), inset(smsMessage, 24), inset(smsLoginButton, 28)] {
            smsSection.addArrangedSubview(view)
        }
        smsSection.setCustomSpacing(18, after: smsSection.arrangedSubviews[2])
        smsSection.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        smsSection.addArrangedSubview(UIView())
    }

    private func buildCookieSection() {
        cookieSection.axis = .vertical
        cookieSection.alignment = .fill
        cookieSection.spacing = 16
        let description = label(String(localized: "在浏览器登录网易云音乐后，粘贴包含 MUSIC_U 的 Cookie；可同时包含 __csrf。请勿分享 Cookie。"),
                                size: 12, color: .secondaryLabel)
        configureField(cookieField, placeholder: String(localized: "Cookie 内容"))
        cookieField.isSecureTextEntry = true
        cookieField.autocapitalizationType = .none
        cookieField.autocorrectionType = .no
        cookieField.returnKeyType = .go
        cookieMessage.font = .systemFont(ofSize: 12)
        cookieMessage.textColor = NativeTheme.accent
        cookieMessage.numberOfLines = 0
        cookieMessage.textAlignment = .center
        var configuration = UIButton.Configuration.filled()
        configuration.title = String(localized: "登录")
        configuration.baseBackgroundColor = NativeTheme.accent
        cookieLoginButton.configuration = configuration
        cookieLoginButton.addAction(UIAction { [weak self] _ in self?.model.loginWithCookie() }, for: .touchUpInside)
        let buttonRow = UIStackView(arrangedSubviews: [cookieLoginButton])
        buttonRow.alignment = .center
        buttonRow.axis = .vertical
        for view in [description, fieldChrome(cookieField), cookieMessage, buttonRow, UIView()] {
            cookieSection.addArrangedSubview(view)
        }
        cookieSection.isLayoutMarginsRelativeArrangement = true
        cookieSection.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28)
        cookieSection.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
    }

    private func label(_ text: String, size: CGFloat, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: size)
        label.textColor = color
        label.numberOfLines = 0
        return label
    }

    private func inset(_ view: UIView, _ horizontal: CGFloat) -> UIView {
        let box = UIView()
        box.addPinnedSubview(view, insets: UIEdgeInsets(top: 0, left: horizontal, bottom: 0, right: horizontal))
        return box
    }

    private func configureField(_ field: UITextField, placeholder: String) {
        field.placeholder = placeholder
        field.font = .systemFont(ofSize: 15)
        field.borderStyle = .none
        field.delegate = self
        field.addAction(UIAction { [weak self] _ in self?.fieldChanged(field) }, for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    /// `fieldChrome()`: 14/12 padding, a faint fill and hairline in a 12pt
    /// continuous rounded rect.
    private func fieldChrome(_ view: UIView) -> UIView {
        let box = UIView()
        box.backgroundColor = UIColor.label.withAlphaComponent(0.07)
        box.layer.cornerRadius = 12
        box.layer.cornerCurve = .continuous
        box.layer.borderWidth = 1
        box.layer.borderColor = UIColor.label.withAlphaComponent(0.06).cgColor
        box.addPinnedSubview(view, insets: UIEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
        box.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return box
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        for field in [phoneField, codeField, cookieField] {
            field.superview?.superview?.layer.borderColor = UIColor.label.withAlphaComponent(0.06).resolvedColor(with: traitCollection).cgColor
            field.superview?.layer.borderColor = UIColor.label.withAlphaComponent(0.06).resolvedColor(with: traitCollection).cgColor
        }
    }

    private func fieldChanged(_ field: UITextField) {
        switch field {
        case phoneField: model.phone = field.text ?? ""
        case codeField: model.code = field.text ?? ""
        case cookieField: model.cookieHeader = field.text ?? ""
        default: break
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === cookieField { model.loginWithCookie() }
        textField.resignFirstResponder()
        return true
    }

    // MARK: State

    private func bind() {
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sinkOnMain { [weak self] _ in self?.model.sceneBecameActive() }
            .store(in: &bag)
        model.objectWillChange
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.render() } }
            .store(in: &bag)
        render()
    }

    private func render() {
        let mode = model.mode
        if let index = LoginModel.Mode.allCases.firstIndex(of: mode), modePicker.selectedSegmentIndex != index {
            modePicker.selectedSegmentIndex = index
        }
        modePicker.isEnabled = model.canChangeMode
        syncedLogins.isLocked = !model.canStartSyncedLogin
        qrSection.isHidden = mode != .qr
        smsSection.isHidden = mode != .sms
        cookieSection.isHidden = mode != .cookie
        renderQR()
        renderSMS()
        renderCookie()
    }

    private func renderQR() {
        let overlay = model.qrOverlayVisible
        if model.qrImage !== shownQRImage {
            shownQRImage = model.qrImage
            blurredQRImage = model.qrImage.flatMap(Self.blurred)
        }
        qrImageView.image = overlay ? (blurredQRImage ?? shownQRImage) : shownQRImage
        qrImageView.isHidden = shownQRImage == nil
        if shownQRImage == nil { qrSpinner.startAnimating() } else { qrSpinner.stopAnimating() }
        qrOverlay.isHidden = !overlay
        switch model.phase {
        case .expired:
            overlayIcon.image = UIImage(systemName: "arrow.clockwise.circle.fill")
            overlayIcon.tintColor = NativeTheme.accent
            overlayTitle.text = String(localized: "二维码已失效")
            overlayTitle.font = .systemFont(ofSize: 12, weight: .medium)
            overlayDetail.isHidden = true
            refreshButton.isHidden = false
        case .scanned(let nickname):
            overlayIcon.image = UIImage(systemName: "checkmark.circle.fill")
            overlayIcon.tintColor = .systemGreen
            overlayTitle.text = String(localized: "已扫码")
            overlayTitle.font = .systemFont(ofSize: 13, weight: .semibold)
            overlayDetail.text = String(localized: "\(nickname)，请在手机上确认")
            overlayDetail.isHidden = false
            refreshButton.isHidden = true
        default:
            break
        }
        qrStatus.text = model.qrStatusText
        if case .failed = model.phase { qrStatus.textColor = NativeTheme.accent } else { qrStatus.textColor = .secondaryLabel }
    }

    private func renderSMS() {
        if model.smsSending {
            sendSpinner.startAnimating()
            sendCodeButton.isHidden = true
        } else {
            sendSpinner.stopAnimating()
            sendCodeButton.isHidden = false
            let title = model.smsCooldown > 0 ? "\(model.smsCooldown)s" : String(localized: "获取验证码")
            UIView.performWithoutAnimation {
                sendCodeButton.setTitle(title, for: .normal)
                sendCodeButton.layoutIfNeeded()
            }
        }
        sendCodeButton.isEnabled = model.canSendCode
        sendCodeButton.tintColor = model.canSendCode ? NativeTheme.accent : .secondaryLabel
        sendCodeButton.setTitleColor(.secondaryLabel, for: .disabled)
        smsMessage.text = model.smsMessage
        smsMessage.superview?.isHidden = model.smsMessage == nil
        smsLoginButton.isEnabled = model.canLoginWithCode
        smsLoginButton.isBusy = model.smsLoggingIn
        if model.smsLoggingIn { smsLoginButton.isEnabled = false; smsLoginButton.dimsWhenDisabled = false }
        else { smsLoginButton.dimsWhenDisabled = true }
    }

    private func renderCookie() {
        if cookieField.text != model.cookieHeader { cookieField.text = model.cookieHeader }
        cookieField.isEnabled = model.cookieAttempt == nil
        cookieMessage.text = model.cookieMessage
        cookieMessage.isHidden = model.cookieMessage == nil
        var configuration = cookieLoginButton.configuration ?? .filled()
        configuration.showsActivityIndicator = model.cookieAttempt != nil
        configuration.title = model.cookieAttempt != nil ? nil : String(localized: "登录")
        cookieLoginButton.configuration = configuration
        cookieLoginButton.isEnabled = model.canLoginWithCookie
    }

    #if DEBUG
    func debugSetMode(_ mode: LoginModel.Mode) { model.setMode(mode) }
    #endif

    private static func blurred(_ image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let input = CIImage(cgImage: cgImage)
        // 3pt of blur on a 180pt image drawn from this bitmap.
        let radius = 3 * CGFloat(cgImage.width) / 180
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let blurred = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: blurred)
    }
}
#endif
