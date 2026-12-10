#if os(macOS)
import AppKit
import Combine
import UniformTypeIdentifiers

/// The iCloud group of the Settings page: 同步 (picking the sync folder when
/// needed), 登录同步 with its passphrase buttons, 重新连接 and errors.
@MainActor
final class SyncSettingsRows {
    let section = FormSection("iCloud")
    private let sync = SyncService.shared
    private let presentingWindow: () -> NSWindow?
    private var bag = CancellableBag()
    private var connectionError: String? { didSet { refresh() } }

    private let syncToggle = FormSwitch(accessibilityLabel: String(localized: "同步"))
    private let loginToggle = FormSwitch(accessibilityLabel: String(localized: "登录同步"))
    private let syncRow: FormRow
    private let loginRow: FormControlRow
    private let loginCaption = FormCaptionRow(String(localized: "允许已连接的设备登录此账号，登录信息以同步密码加密"))
    private let passphraseRow = FormRow()
    private let passphraseStack = NSStackView()
    private let reconnectRow = FormRow()
    private let errorRow = FormCaptionRow("", color: .systemRed)

    init(presentingWindow: @escaping () -> NSWindow?) {
        self.presentingWindow = presentingWindow
        // Toggle and its caption share one row (a VStack in the SwiftUI form).
        let title = NSTextField.label(String(localized: "同步"), font: FormMetrics.bodyFont)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let toggleLine = NSStackView(views: [title, spacer, syncToggle])
        toggleLine.alignment = .centerY
        let caption = NSTextField.label(String(localized: "在设备间接续播放，同步设置"),
                                        font: FormMetrics.captionFont, color: .secondaryLabelColor)
        let stack = NSStackView(views: [toggleLine, caption])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        toggleLine.translatesAutoresizingMaskIntoConstraints = false
        toggleLine.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        syncRow = FormRow(content: stack)
        loginRow = FormControlRow(String(localized: "登录同步"), accessory: loginToggle)

        passphraseStack.spacing = 8
        passphraseRow.setContent(leading(passphraseStack))
        let reconnect = FormButton(String(localized: "重新连接"), small: true) { [weak self] in self?.chooseFolder() }
        reconnectRow.setContent(leading(reconnect))

        for row in [syncRow, loginRow, loginCaption, passphraseRow, reconnectRow, errorRow] { section.add(row) }

        syncToggle.onChange = { [weak self] enabled in self?.setSyncEnabled(enabled) }
        loginToggle.onChange = { [weak self] enabled in self?.setLoginEnabled(enabled) }
        coalescedChanges(of: sync) { [weak self] in self?.refresh() }.store(in: &bag)
        refresh()
    }

    private func refresh() {
        syncToggle.isOn = sync.enabled
        loginRow.isHidden = !sync.enabled
        loginCaption.isHidden = !sync.enabled
        loginToggle.isOn = sync.loginEnabled
        let showsPassphrase = sync.enabled && sync.loginEnabled && sync.connected
        passphraseRow.isHidden = !showsPassphrase
        if showsPassphrase { rebuildPassphraseButtons() }
        let error = connectionError ?? sync.errorMessage
        reconnectRow.isHidden = !(!sync.connected && (sync.enabled || error != nil))
        errorRow.text = error ?? ""
        errorRow.isHidden = error == nil
    }

    private var shownKeyState: LoginSync.KeyState?

    private func rebuildPassphraseButtons() {
        guard shownKeyState != sync.loginKeyState else { return }
        shownKeyState = sync.loginKeyState
        passphraseStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let buttons: [FormButton]
        switch sync.loginKeyState {
        case .unset:
            buttons = [FormButton(String(localized: "设置同步密码"), small: true) { [weak self] in self?.prompt(.create) }]
        case .locked:
            buttons = [
                FormButton(String(localized: "输入同步密码"), small: true) { [weak self] in self?.prompt(.unlock) },
                // A forgotten passphrase is replaced, not recovered.
                FormButton(String(localized: "重设同步密码"), small: true) { [weak self] in self?.prompt(.create) },
            ]
        case .unlocked:
            buttons = [FormButton(String(localized: "更改同步密码"), small: true) { [weak self] in self?.prompt(.create) }]
        }
        buttons.forEach { passphraseStack.addArrangedSubview($0) }
    }

    // MARK: Actions

    private func setSyncEnabled(_ enabled: Bool) {
        Task {
            connectionError = nil
            if enabled {
                do {
                    if try await !sync.enable() { chooseFolder() }
                } catch is CancellationError {
                    return
                } catch {
                    connectionError = error.localizedDescription
                }
            } else {
                _ = await sync.disable()
            }
            refresh()
        }
    }

    private func setLoginEnabled(_ enabled: Bool) {
        // Nothing is shared until this device holds the folder's key.
        if enabled, sync.loginKeyState != .unlocked {
            loginToggle.isOn = false
            prompt(sync.loginKeyState == .unset ? .create : .unlock)
        } else {
            Task { await sync.setLoginEnabled(enabled) }
        }
    }

    private func prompt(_ mode: LoginPassphraseMode) {
        LoginPassphrasePrompt.present(mode, in: presentingWindow()) { [weak self] passphrase, confirmation in
            guard let self else { return }
            Task {
                self.connectionError = nil
                do {
                    switch mode {
                    case .create: try await self.sync.createLoginKey(passphrase: passphrase, confirmation: confirmation)
                    case .unlock: try await self.sync.unlockLogin(passphrase: passphrase)
                    }
                    if !self.sync.loginEnabled { await self.sync.setLoginEnabled(true) }
                } catch is CancellationError {
                } catch { self.connectionError = error.localizedDescription }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self, weak panel] response in
            guard let self else { return }
            guard response == .OK, let directory = panel?.url else {
                self.refresh()
                return
            }
            self.connectionError = nil
            Task { await self.sync.connect(to: directory) }
        }
        if let window = presentingWindow() {
            panel.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(panel.runModal())
        }
    }

    private func leading(_ view: NSView) -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [view, spacer])
        stack.alignment = .centerY
        return stack
    }
}

/// The 设置同步密码 / 输入同步密码 alert: secure fields (twice when
/// creating), 取消 and 保存 / 解锁.
@MainActor
enum LoginPassphrasePrompt {
    static func present(_ mode: LoginPassphraseMode, in window: NSWindow?,
                        onSubmit: @escaping (_ passphrase: String, _ confirmation: String) -> Void) {
        let alert = NSAlert()
        alert.messageText = mode.title
        alert.informativeText = mode.message
        let passphrase = NSSecureTextField()
        passphrase.placeholderString = String(localized: "同步密码")
        let confirmation = NSSecureTextField()
        confirmation.placeholderString = String(localized: "再次输入")
        var fields = [passphrase]
        if mode.asksConfirmation { fields.append(confirmation) }
        let stack = NSStackView(views: fields)
        stack.orientation = .vertical
        stack.spacing = 8
        for field in fields {
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 228).isActive = true
        }
        stack.frame = NSRect(x: 0, y: 0, width: 228, height: CGFloat(fields.count) * 22 + CGFloat(fields.count - 1) * 8)
        alert.accessoryView = stack
        alert.addButton(withTitle: mode.confirmTitle)
        alert.addButton(withTitle: String(localized: "取消"))
        alert.window.initialFirstResponder = passphrase
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            onSubmit(passphrase.stringValue, confirmation.stringValue)
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }
}
#endif
