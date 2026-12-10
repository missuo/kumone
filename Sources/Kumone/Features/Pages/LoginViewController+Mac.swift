#if os(macOS)
import AppKit
import Combine

/// The login sheet (`LoginSheet`): 扫码登录 / 手机验证码 / Cookie 登录, synced
/// logins from other devices, and 取消. 320pt wide; the sheet resizes to the
/// mode's content. The flows live in `LoginModel`.
@MainActor
final class LoginViewController: NSViewController {
    private let model = LoginModel()
    private var bag = CancellableBag()
    private let root = FlippedView()
    private let stack = NSStackView()
    private let toasts = ToastOverlayView()
    private let modePicker = NSSegmentedControl()
    private let synced = SyncedLoginButtonsView()

    // QR
    private let qrSection = NSStackView()
    private let qrCard = NSView()
    private let qrImage = NSImageView()
    private let qrSpinner = NSProgressIndicator()
    private let qrOverlay = GlassBackgroundView(shape: .rounded(10), material: .hudWindow)
    private let overlayStack = NSStackView()
    private let qrStatus = NSTextField.wrapping(font: .systemFont(ofSize: 12), color: .secondaryLabelColor)

    // SMS
    private let smsSection = NSStackView()
    private let phoneField = NSTextField()
    private let codeField = NSTextField()
    private let sendCodeButton = SendCodeButton()
    private let smsMessage = NSTextField.wrapping(font: .systemFont(ofSize: 12), color: NativeTheme.accent)
    private let smsLogin = GradientCapsuleButton(title: String(localized: "登录"))

    // `.frame(minHeight: 300)`: the form centred in at least 300pt.
    private lazy var smsContainer = MinHeightCenteringView(content: smsSection, minHeight: 300)
    private lazy var cookieContainer = MinHeightCenteringView(content: cookieSection, minHeight: 300)

    // Cookie
    private let cookieSection = NSStackView()
    private let cookieField = NSSecureTextField()
    private let cookieMessage = NSTextField.wrapping(font: .systemFont(ofSize: 12), color: NativeTheme.accent)
    private let cookieLogin = NSButton()
    private let cookieSpinner = makeSmallSpinner()

    static let width: CGFloat = 320

    override func loadView() {
        root.frame = NSRect(x: 0, y: 0, width: Self.width, height: 480)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            root.widthAnchor.constraint(equalToConstant: Self.width),
        ])

        // Title and mode picker.
        let title = NSTextField.label(String(localized: "登录账号"),
                                      font: .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title3).pointSize, weight: .semibold))
        modePicker.segmentCount = LoginModel.Mode.allCases.count
        for (index, mode) in LoginModel.Mode.allCases.enumerated() {
            modePicker.setLabel(mode.title, forSegment: index)
            modePicker.setWidth(0, forSegment: index)
        }
        modePicker.segmentDistribution = .fillEqually
        modePicker.trackingMode = .selectOne
        modePicker.selectedSegment = 0
        modePicker.target = self
        modePicker.action = #selector(modeChanged)
        modePicker.translatesAutoresizingMaskIntoConstraints = false
        modePicker.widthAnchor.constraint(equalToConstant: 280).isActive = true
        let header = NSStackView(views: [title, modePicker])
        header.orientation = .vertical
        header.spacing = 6
        header.setCustomSpacing(12, after: title)
        stack.addArrangedSubview(header)

        // Synced logins.
        synced.onStart = { [weak self] in self?.model.syncedLoginStarted() }
        synced.onFinished = { [weak self] in self?.model.syncedLoginFinished(signedIn: $0) }
        synced.onContentChange = { [weak self] in self?.updateSize() }
        synced.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(synced)
        synced.widthAnchor.constraint(equalToConstant: Self.width - 48).isActive = true

        buildQR()
        buildSMS()
        buildCookie()
        stack.addArrangedSubview(qrSection)
        stack.addArrangedSubview(smsContainer)
        stack.addArrangedSubview(cookieContainer)

        let cancel = NSButton(title: String(localized: "取消"), target: self, action: #selector(cancel))
        cancel.isBordered = false
        cancel.font = .systemFont(ofSize: 12.5)
        cancel.contentTintColor = .secondaryLabelColor
        cancel.keyEquivalent = "\u{1b}"
        stack.addArrangedSubview(cancel)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)

        root.addSubview(toasts)
        view = root

        model.onDismiss = { [weak self] in self?.close() }
        observe()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        toasts.layout(in: view.bounds, top: 8)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        model.appeared()
        updateSize(animated: false)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model.disappeared()
    }

    @objc private func cancel() { model.cancel() }

    #if DEBUG
    func debugSetMode(_ name: String) {
        model.setMode(name == "sms" ? .sms : name == "cookie" ? .cookie : .qr)
    }
    #endif

    private func close() {
        guard presentingViewController != nil else { return }
        dismiss(nil)
    }

    // MARK: Observation

    private func observe() {
        coalescedChanges(of: model) { [weak self] in self?.apply() }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sinkOnMain { [weak self] _ in self?.model.sceneBecameActive() }
            .store(in: &bag)
        apply()
    }

    private var shownMode: LoginModel.Mode?

    private func apply() {
        modePicker.selectedSegment = LoginModel.Mode.allCases.firstIndex(of: model.mode) ?? 0
        modePicker.isEnabled = model.canChangeMode
        synced.allowsStart = model.canStartSyncedLogin
        qrSection.isHidden = model.mode != .qr
        smsContainer.isHidden = model.mode != .sms
        cookieContainer.isHidden = model.mode != .cookie
        switch model.mode {
        case .qr: applyQR()
        case .sms: applySMS()
        case .cookie: applyCookie()
        }
        // Messages and modes change the height; the sheet follows.
        updateSize()
        if shownMode != model.mode {
            shownMode = model.mode
            switch model.mode {
            case .sms: view.window?.makeFirstResponder(phoneField)
            case .cookie: view.window?.makeFirstResponder(cookieField)
            case .qr: view.window?.makeFirstResponder(nil)
            }
        }
    }

    @objc private func modeChanged() {
        let modes = LoginModel.Mode.allCases
        guard modes.indices.contains(modePicker.selectedSegment) else { return }
        model.setMode(modes[modePicker.selectedSegment])
    }

    /// The sheet follows the content's height, keeping its top edge.
    private func updateSize(animated: Bool = true) {
        view.layoutSubtreeIfNeeded()
        let height = ceil(stack.fittingSize.height) + 28
        let size = NSSize(width: Self.width, height: height)
        preferredContentSize = size
        guard let window = view.window, abs(window.contentLayoutRect.height - height) > 0.5 else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin.x = window.frame.midX - frame.width / 2
        frame.origin.y = window.frame.maxY - frame.height
        window.setFrame(frame, display: true, animate: animated && !MacMotion.reduceMotion)
    }

    // MARK: QR

    private func buildQR() {
        qrSection.orientation = .vertical
        qrSection.alignment = .centerX
        qrSection.spacing = 20
        let hint = NSTextField.label(String(localized: "使用官方 App 扫码登录"), font: .systemFont(ofSize: 12.5),
                                     color: .secondaryLabelColor)

        qrCard.wantsLayer = true
        qrCard.layer?.backgroundColor = NSColor.white.cgColor
        qrCard.layer?.cornerRadius = 14
        qrCard.layer?.cornerCurve = .continuous
        qrCard.shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.12)
            shadow.shadowBlurRadius = 12
            shadow.shadowOffset = NSSize(width: 0, height: -4)
            return shadow
        }()
        qrCard.translatesAutoresizingMaskIntoConstraints = false
        qrImage.imageScaling = .scaleAxesIndependently
        qrImage.wantsLayer = true
        qrImage.layer?.magnificationFilter = .nearest
        qrImage.translatesAutoresizingMaskIntoConstraints = false
        qrImage.setAccessibilityLabel(String(localized: "登录二维码"))
        qrSpinner.style = .spinning
        qrSpinner.controlSize = .regular
        qrSpinner.translatesAutoresizingMaskIntoConstraints = false
        qrSpinner.appearance = NSAppearance(named: .aqua)
        qrCard.addSubview(qrImage)
        qrCard.addSubview(qrSpinner)

        overlayStack.orientation = .vertical
        overlayStack.alignment = .centerX
        overlayStack.spacing = 10
        qrOverlay.contentView.addPinned(overlayStack, insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
        qrOverlay.translatesAutoresizingMaskIntoConstraints = false
        qrCard.addSubview(qrOverlay)

        NSLayoutConstraint.activate([
            qrCard.widthAnchor.constraint(equalToConstant: 208),
            qrCard.heightAnchor.constraint(equalToConstant: 208),
            qrImage.widthAnchor.constraint(equalToConstant: 180),
            qrImage.heightAnchor.constraint(equalToConstant: 180),
            qrImage.centerXAnchor.constraint(equalTo: qrCard.centerXAnchor),
            qrImage.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            qrSpinner.centerXAnchor.constraint(equalTo: qrCard.centerXAnchor),
            qrSpinner.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            qrOverlay.centerXAnchor.constraint(equalTo: qrCard.centerXAnchor),
            qrOverlay.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            qrOverlay.widthAnchor.constraint(lessThanOrEqualTo: qrCard.widthAnchor, constant: -16),
        ])

        qrStatus.alignment = .center
        qrStatus.translatesAutoresizingMaskIntoConstraints = false
        qrStatus.preferredMaxLayoutWidth = Self.width - 48
        qrSection.addArrangedSubview(hint)
        qrSection.addArrangedSubview(qrCard)
        qrSection.addArrangedSubview(qrStatus)
    }

    private var shownOverlayPhase: LoginModel.Phase?

    private func applyQR() {
        qrImage.image = model.qrImage
        if model.qrImage == nil { qrSpinner.startAnimation(nil) } else { qrSpinner.stopAnimation(nil) }
        qrSpinner.isHidden = model.qrImage != nil
        // `.blur(radius: 3)` under the overlay.
        if model.qrOverlayVisible, let filter = CIFilter(name: "CIGaussianBlur", parameters: ["inputRadius": 3]) {
            qrImage.layer?.filters = [filter]
            qrImage.layerUsesCoreImageFilters = true
        } else {
            qrImage.layer?.filters = nil
        }
        qrOverlay.isHidden = !model.qrOverlayVisible
        if model.qrOverlayVisible, shownOverlayPhase != model.phase {
            shownOverlayPhase = model.phase
            overlayStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            switch model.phase {
            case .expired:
                overlayStack.addArrangedSubview(symbol("arrow.clockwise.circle.fill", color: NativeTheme.accent))
                overlayStack.addArrangedSubview(NSTextField.label(String(localized: "二维码已失效"),
                                                                  font: .systemFont(ofSize: 12, weight: .medium)))
                let refresh = NSButton(title: String(localized: "刷新"), target: self, action: #selector(refreshQR))
                refresh.bezelStyle = .push
                refresh.controlSize = .small
                refresh.bezelColor = NativeTheme.accent
                refresh.keyEquivalent = "\r"
                overlayStack.addArrangedSubview(refresh)
            case .scanned(let nickname):
                overlayStack.addArrangedSubview(symbol("checkmark.circle.fill", color: .systemGreen))
                overlayStack.addArrangedSubview(NSTextField.label(String(localized: "已扫码"),
                                                                  font: .systemFont(ofSize: 13, weight: .semibold)))
                let line = NSTextField.wrapping(String(localized: "\(nickname)，请在手机上确认"),
                                                font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
                line.alignment = .center
                line.preferredMaxLayoutWidth = 160
                overlayStack.addArrangedSubview(line)
            default:
                break
            }
        } else if !model.qrOverlayVisible {
            shownOverlayPhase = nil
        }
        qrStatus.stringValue = model.qrStatusText
        if case .failed = model.phase { qrStatus.textColor = NativeTheme.accent } else { qrStatus.textColor = .secondaryLabelColor }
    }

    private func symbol(_ name: String, color: NSColor) -> NSImageView {
        let view = NSImageView()
        view.image = NSImage.symbol(name, pointSize: 34)
        view.contentTintColor = color
        return view
    }

    @objc private func refreshQR() { model.refreshQR() }

    // MARK: SMS

    private func buildSMS() {
        smsSection.orientation = .vertical
        smsSection.alignment = .centerX
        smsSection.spacing = 16

        let warningIcon = NSImageView()
        warningIcon.image = NSImage.symbol("exclamationmark.triangle.fill", pointSize: 11)
        warningIcon.contentTintColor = NativeTheme.accent
        let warningText = NSTextField.wrapping(String(localized: "可能被风控拦截而不可用，推荐使用扫码登录"),
                                               font: .systemFont(ofSize: 11.5), color: NativeTheme.accent)
        warningText.preferredMaxLayoutWidth = Self.width - 56 - 28 - 17
        let warningLine = NSStackView(views: [warningIcon, warningText])
        warningLine.alignment = .firstBaseline
        warningLine.spacing = 6
        let warning = TintedBox(radius: 10, color: NativeTheme.accent.withAlphaComponent(0.1))
        warning.addPinned(warningLine, insets: NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14))
        smsSection.addArrangedSubview(warning)

        let phoneIcon = NSImageView()
        phoneIcon.image = NSImage.symbol("iphone", pointSize: 15)
        phoneIcon.contentTintColor = .secondaryLabelColor
        phoneIcon.translatesAutoresizingMaskIntoConstraints = false
        phoneIcon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        let prefix = NSTextField.label("+86", font: .systemFont(ofSize: 15, weight: .medium))
        let divider = TintedBox(radius: 0, color: .quaternaryLabelColor)
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 20).isActive = true
        configurePlain(phoneField, placeholder: String(localized: "手机号"))
        let phoneLine = NSStackView(views: [phoneIcon, prefix, divider, phoneField])
        phoneLine.spacing = 10
        phoneLine.alignment = .centerY
        let phone = FieldChrome(content: phoneLine)

        configurePlain(codeField, placeholder: String(localized: "验证码"))
        sendCodeButton.onPress = { [weak self] in self?.model.sendCode() }
        let codeLine = NSStackView(views: [codeField, sendCodeButton])
        codeLine.spacing = 10
        codeLine.alignment = .centerY
        let code = FieldChrome(content: codeLine)

        let fields = NSStackView(views: [phone, code])
        fields.orientation = .vertical
        fields.spacing = 12
        smsSection.addArrangedSubview(fields)

        smsMessage.alignment = .center
        smsMessage.preferredMaxLayoutWidth = Self.width - 48
        smsSection.addArrangedSubview(smsMessage)

        smsLogin.onPress = { [weak self] in self?.model.loginWithCode() }
        smsSection.addArrangedSubview(smsLogin)
        smsSection.setCustomSpacing(18, after: smsMessage)

        for view in [warning, fields, smsLogin] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalToConstant: Self.width - 56).isActive = true
        }
    }

    private func applySMS() {
        if phoneField.stringValue != model.phone { phoneField.stringValue = model.phone }
        if codeField.stringValue != model.code { codeField.stringValue = model.code }
        sendCodeButton.update(sending: model.smsSending, cooldown: model.smsCooldown, enabled: model.canSendCode)
        let message = model.smsMessage
        if smsMessage.stringValue != message ?? "" || smsMessage.isHidden != (message == nil) {
            smsMessage.stringValue = message ?? ""
            smsMessage.isHidden = message == nil
        }
        smsLogin.isEnabled = model.canLoginWithCode
        smsLogin.isLoading = model.smsLoggingIn
        smsContainer.contentDidChange()
    }

    // MARK: Cookie

    private func buildCookie() {
        cookieSection.orientation = .vertical
        cookieSection.alignment = .centerX
        cookieSection.spacing = 16
        let description = NSTextField.wrapping(
            String(localized: "在浏览器登录网易云音乐后，粘贴包含 MUSIC_U 的 Cookie；可同时包含 __csrf。请勿分享 Cookie。"),
            font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
        description.preferredMaxLayoutWidth = Self.width - 56
        cookieSection.addArrangedSubview(description)

        configurePlain(cookieField, placeholder: String(localized: "Cookie 内容"))
        cookieField.target = self
        cookieField.action = #selector(submitCookie)
        let field = FieldChrome(content: cookieField)
        cookieSection.addArrangedSubview(field)

        cookieMessage.alignment = .center
        cookieMessage.preferredMaxLayoutWidth = Self.width - 56
        cookieSection.addArrangedSubview(cookieMessage)

        cookieLogin.title = String(localized: "登录")
        cookieLogin.bezelStyle = .push
        cookieLogin.bezelColor = NativeTheme.accent
        cookieLogin.keyEquivalent = "\r"
        cookieLogin.target = self
        cookieLogin.action = #selector(submitCookie)
        let loginLine = NSStackView(views: [cookieLogin, cookieSpinner])
        loginLine.spacing = 6
        cookieSection.addArrangedSubview(loginLine)

        for view in [description, field] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalToConstant: Self.width - 56).isActive = true
        }
    }

    private func applyCookie() {
        if cookieField.stringValue != model.cookieHeader { cookieField.stringValue = model.cookieHeader }
        let attempting = model.cookieAttempt != nil
        cookieField.isEnabled = !attempting
        let message = model.cookieMessage
        cookieMessage.stringValue = message ?? ""
        cookieMessage.isHidden = message == nil
        cookieLogin.isEnabled = model.canLoginWithCookie
        if attempting { cookieSpinner.startAnimation(nil) } else { cookieSpinner.stopAnimation(nil) }
        cookieContainer.contentDidChange()
    }

    @objc private func submitCookie() {
        model.cookieHeader = cookieField.stringValue
        model.loginWithCookie()
    }

    private func configurePlain(_ field: NSTextField, placeholder: String) {
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 15)
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.delegate = self
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
}

extension LoginViewController: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === phoneField { model.phone = field.stringValue }
        else if field === codeField { model.code = field.stringValue }
        else if field === cookieField { model.cookieHeader = field.stringValue }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if control === phoneField {
            view.window?.makeFirstResponder(codeField)
            return true
        }
        if control === codeField {
            model.loginWithCode()
            return true
        }
        return false
    }
}

// MARK: - Pieces

extension NSTextField {
    /// A multi-line label; give it `preferredMaxLayoutWidth`.
    static func wrapping(_ text: String = "", font: NSFont, color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = font
        field.textColor = color
        field.isSelectable = false
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }
}

/// Centres its content vertically in at least `minHeight`
/// (`.frame(minHeight:)`). Call `contentDidChange()` when the content's
/// height may have changed.
private final class MinHeightCenteringView: NSView {
    private let content: NSView
    private let minHeight: CGFloat

    init(content: NSView, minHeight: CGFloat) {
        self.content = content
        self.minHeight = minHeight
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = true
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        let size = content.fittingSize
        return NSSize(width: size.width, height: max(minHeight, ceil(size.height)))
    }

    func contentDidChange() {
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = content.fittingSize
        content.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(),
                               y: ((bounds.height - size.height) / 2).rounded(),
                               width: size.width, height: size.height)
    }
}

/// `fieldChrome()`: 14/12 padding, a faint quaternary fill and hairline in a
/// 12pt continuous rounded rect.
private final class FieldChrome: NSView {
    init(content: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        addPinned(content, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        // `.quaternary.opacity(0.4)`: quaternary is ~10% of the contrast colour.
        layer?.backgroundColor = resolvedCGColor(.contrast(0.04))
        layer?.borderColor = resolvedCGColor(.primary(0.06))
    }
}

/// A plain filled rounded rect.
private final class TintedBox: NSView {
    private let color: NSColor

    init(radius: CGFloat, color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() { layer?.backgroundColor = resolvedCGColor(color) }
}

/// 获取验证码 / the cooldown seconds / a spinner while sending.
private final class SendCodeButton: PressableControl {
    private let label = NSTextField.label(String(localized: "获取验证码"),
                                          font: .monospacedDigitSystemFont(ofSize: 13, weight: .medium))
    private let spinner = makeSmallSpinner()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressScale = 0.95
        disabledOpacity = 1
        addSubview(label)
        addSubview(spinner)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityLabel(String(localized: "获取验证码"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(sending: Bool, cooldown: Int, enabled: Bool) {
        isEnabled = enabled
        label.stringValue = cooldown > 0 ? "\(cooldown)s" : String(localized: "获取验证码")
        label.alphaValue = sending ? 0 : 1
        label.textColor = enabled ? NativeTheme.accent : .secondaryLabelColor
        if sending { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        setAccessibilityValue(cooldown > 0 ? "\(cooldown)s" : nil)
    }
}

/// The accent-gradient capsule button (`Theme.accentGradient` in a Capsule,
/// 15pt semibold white, 13pt vertical padding); grey while disabled, a
/// spinner while loading.
final class GradientCapsuleButton: PressableControl {
    private let gradient = CAGradientLayer()
    private let label: NSTextField
    private let spinner = NSProgressIndicator()

    var isLoading = false {
        didSet {
            label.alphaValue = isLoading ? 0 : 1
            if isLoading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        }
    }

    init(title: String) {
        label = NSTextField.label(title, font: .systemFont(ofSize: 15, weight: .semibold), color: .white)
        super.init(frame: .zero)
        pressScale = 0.97
        disabledOpacity = 1
        gradient.colors = [NativeTheme.accentGradientStart.cgColor, NativeTheme.accentDeep.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        layer?.addSublayer(gradient)
        layer?.masksToBounds = true
        label.alignment = .center
        addSubview(label)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.appearance = NSAppearance(named: .darkAqua)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 13 + 18 + 13),
        ])
        setAccessibilityLabel(title)
        updateFill()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isEnabled: Bool {
        didSet { updateFill() }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        layer?.cornerRadius = bounds.height / 2
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() {
        gradient.isHidden = !isEnabled
        layer?.backgroundColor = isEnabled ? nil : resolvedCGColor(.secondary(0.25))
    }
}
#endif
