import CoreImage.CIFilterBuiltins
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The login sheet's state and flows (QR, SMS code, cookie), shared by the
/// AppKit and UIKit sheets. The sheet tells it when it appears/disappears and
/// when the scene becomes active again; the model calls `onDismiss` once a
/// login succeeded.
@MainActor
final class LoginModel: ObservableObject {
    enum Mode: CaseIterable {
        case qr, sms, cookie

        var title: String {
            switch self {
            case .qr: return String(localized: "扫码登录")
            case .sms: return String(localized: "手机验证码")
            case .cookie: return String(localized: "Cookie 登录")
            }
        }
    }

    enum Phase: Equatable {
        case loading
        case waiting          // 801
        case scanned(String)  // 802, nickname
        case expired          // 800
        case success
        case failed(String)
    }

    /// Closes the sheet (after a successful login, or 取消).
    var onDismiss: (() -> Void)?

    @Published private(set) var mode: Mode = .qr
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var qrImage: PlatformImage?

    // SMS login
    @Published var phone = ""
    @Published var code = ""
    @Published private(set) var smsCooldown = 0
    @Published private(set) var smsSending = false
    @Published private(set) var smsLoggingIn = false
    @Published private(set) var smsMessage: String?

    // Cookie login
    @Published var cookieHeader = ""
    @Published private(set) var cookieMessage: String?
    @Published private(set) var cookieAttempt: UUID?

    @Published private(set) var syncedLoggingIn = false

    private var unikey: String?
    private var pollTask: Task<Void, Never>?
    private var cooldownTask: Task<Void, Never>?
    private var cookieTask: Task<Void, Never>?
    private var isPresented = false
    private let account = AccountStore.shared

    // MARK: Sheet lifecycle

    func appeared() {
        isPresented = true
        startLogin()
    }

    func disappeared() {
        isPresented = false
        cancelCookieLogin()
        pollTask?.cancel()
        cooldownTask?.cancel()
    }

    func cancel() {
        isPresented = false
        cancelCookieLogin()
        pollTask?.cancel()
        onDismiss?()
    }

    /// Coming back from the official app (single-device flow): if polling
    /// died while we were in the background, pick it up again.
    func sceneBecameActive() {
        guard mode == .qr else { return }
        if case .failed = phase { startLogin(reusingKey: true) }
        else if pollTask == nil || pollTask?.isCancelled == true { startLogin(reusingKey: true) }
    }

    func setMode(_ newMode: Mode) {
        guard newMode != mode else { return }
        mode = newMode
        cancelCookieLogin()
        pollTask?.cancel()
        if mode == .qr { startLogin(reusingKey: true) }
    }

    /// The mode picker is locked while a code or synced login is running.
    var canChangeMode: Bool { !smsLoggingIn && !syncedLoggingIn }

    // MARK: Synced logins

    /// The synced-login buttons may not start while another login runs.
    var canStartSyncedLogin: Bool { !smsLoggingIn && cookieAttempt == nil }

    func syncedLoginStarted() {
        syncedLoggingIn = true
        cancelCookieLogin()
        pollTask?.cancel()
    }

    func syncedLoginFinished(signedIn: Bool) {
        syncedLoggingIn = false
        if signedIn { onDismiss?() }
        else if mode == .qr, !account.isLoggedIn { startLogin(reusingKey: true) }
    }

    // MARK: QR

    var qrOverlayVisible: Bool {
        switch phase {
        case .expired, .scanned: return true
        default: return false
        }
    }

    var qrStatusText: String {
        switch phase {
        case .loading: return String(localized: "正在获取二维码…")
        case .waiting: return String(localized: "打开官方 App，扫一扫登录")
        case .scanned: return String(localized: "等待手机确认…")
        case .expired: return String(localized: "二维码已失效，请刷新")
        case .success: return String(localized: "登录成功！")
        case .failed(let message): return message
        }
    }

    func refreshQR() { startLogin() }

    /// Starts (or resumes) the QR login. Polling tolerates transient network
    /// errors (the app being backgrounded while the user scans) instead of
    /// giving up on the first failure.
    private func startLogin(reusingKey: Bool = false) {
        guard isPresented, mode == .qr, !smsLoggingIn, !syncedLoggingIn, cookieAttempt == nil else { return }
        pollTask?.cancel()
        let existingKey = reusingKey ? unikey : nil
        if existingKey == nil {
            phase = .loading
            qrImage = nil
        } else {
            phase = .waiting
        }
        let account = account
        pollTask = Task { [weak self] in
            do {
                let key: String
                if let existingKey {
                    key = existingKey
                } else {
                    key = try await MusicAPI.qrKey()
                    try Task.checkCancellation()
                    self?.unikey = key
                    guard let loginURL = MusicAPI.qrLoginURL(unikey: key) else { throw MusicAPIError.notConfigured }
                    self?.qrImage = Self.generateQR(from: loginURL)
                    self?.phase = .waiting
                }

                var consecutiveErrors = 0
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(1.2))
                    let check: MusicAPI.QRCheckResponse
                    do {
                        check = try await MusicAPI.qrCheck(unikey: key)
                        consecutiveErrors = 0
                    } catch {
                        // Cancellation is not a transient network error.
                        // Retrying it would keep a stopped poll alive.
                        if Task.isCancelled { throw error }
                        consecutiveErrors += 1
                        if consecutiveErrors >= 15 { throw error }
                        continue
                    }
                    if Task.isCancelled {
                        // qrCheck can finish after this poll was cancelled.
                        // Code 803 has already stored Set-Cookie, so bootstrap
                        // has to run on a task that cancellation will not abort.
                        if check.code == 803 {
                            await Task { @MainActor in await account.bootstrap() }.value
                        }
                        return
                    }
                    guard let self else { return }
                    switch check.code {
                    case 800:
                        phase = .expired
                        unikey = nil
                        return
                    case 801:
                        if case .waiting = phase {} else { phase = .waiting }
                    case 802:
                        phase = .scanned(check.nickname ?? "")
                    case 803:
                        phase = .success
                        await account.bootstrap()
                        try Task.checkCancellation()
                        ToastCenter.shared.show(String(localized: "欢迎回来，\(account.profile?.nickname ?? "")"))
                        onDismiss?()
                        return
                    default:
                        break
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self?.phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    // MARK: SMS

    var canSendCode: Bool { !smsSending && smsCooldown == 0 && phone.count >= 11 }
    var canLoginWithCode: Bool {
        !smsLoggingIn && !syncedLoggingIn && cookieAttempt == nil && phone.count >= 11 && code.count >= 4
    }

    func sendCode() {
        guard canSendCode else { return }
        smsSending = true
        smsMessage = nil
        let phone = phone
        Task {
            defer { smsSending = false }
            do {
                try await MusicAPI.sendSMSCode(phone: phone)
                smsMessage = String(localized: "验证码已发送")
                smsCooldown = 60
                cooldownTask?.cancel()
                // Cancelled when the sheet goes away (`disappeared`).
                cooldownTask = Task {
                    while smsCooldown > 0, !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        smsCooldown -= 1
                    }
                }
            } catch {
                smsMessage = error.localizedDescription
            }
        }
    }

    func loginWithCode() {
        guard canLoginWithCode else { return }
        smsLoggingIn = true
        smsMessage = nil
        let phone = phone, code = code
        Task {
            defer { smsLoggingIn = false }
            do {
                try await MusicAPI.loginCellphone(phone: phone, captcha: code)
                pollTask?.cancel()
                await account.bootstrap()
                ToastCenter.shared.show(String(localized: "欢迎回来，\(account.profile?.nickname ?? "")"))
                onDismiss?()
            } catch {
                smsMessage = error.localizedDescription
            }
        }
    }

    // MARK: Cookie

    var canLoginWithCookie: Bool {
        cookieAttempt == nil && !smsLoggingIn && !syncedLoggingIn
            && !cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func cancelCookieLogin() {
        cookieAttempt = nil
        cookieTask?.cancel()
        cookieTask = nil
        cookieHeader = ""
    }

    func loginWithCookie() {
        guard isPresented, mode == .cookie, cookieAttempt == nil, !smsLoggingIn, !syncedLoggingIn else { return }
        let attempt = UUID()
        cookieAttempt = attempt
        cookieMessage = nil
        let header = cookieHeader
        let account = account
        cookieTask = Task { [weak self] in
            defer {
                if let self, self.cookieAttempt == attempt {
                    self.cookieAttempt = nil
                    self.cookieTask = nil
                }
            }
            do {
                try await account.importCookieLogin(header) { [weak self] in
                    guard let self else { return false }
                    return self.isPresented && self.mode == .cookie && self.cookieAttempt == attempt
                }
                // installLogin clears the previous account's playlists and
                // liked tracks. Fetch them even if this sheet task is cancelled
                // after the credentials are committed.
                await Task { @MainActor in await account.refreshLibrary() }.value
                try Task.checkCancellation()
                guard let self, isPresented, mode == .cookie, cookieAttempt == attempt else { return }
                cookieHeader = ""
                ToastCenter.shared.show(String(localized: "欢迎回来，\(account.profile?.nickname ?? "")"))
                onDismiss?()
            } catch is CancellationError {
            } catch {
                guard let self, !Task.isCancelled, cookieAttempt == attempt else { return }
                cookieMessage = error.localizedDescription
            }
        }
    }

    // MARK: QR image

    private static func generateQR(from string: String) -> PlatformImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        #if os(macOS)
        return NSImage(cgImage: cgImage, size: NSSize(width: 180, height: 180))
        #else
        return UIImage(cgImage: cgImage)
        #endif
    }
}
