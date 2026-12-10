import Foundation

/// The two passphrase prompts of login sync.
enum LoginPassphraseMode {
    /// A new passphrase for the folder; replaces any earlier one.
    case create
    /// The folder's existing passphrase, entered once per device.
    case unlock

    var title: String {
        self == .create ? String(localized: "设置同步密码") : String(localized: "输入同步密码")
    }

    var message: String {
        switch self {
        case .create: return String(localized: "登录信息会用此密码加密。其他设备需输入同一密码才能登录。")
        case .unlock: return String(localized: "输入在其他设备上设置的同步密码。")
        }
    }

    var confirmTitle: String {
        self == .create ? String(localized: "保存") : String(localized: "解锁")
    }

    /// `create` asks twice.
    var asksConfirmation: Bool { self == .create }
}

/// Signing in with a login another device shared through sync (the
/// 「以…登录」 buttons in the sidebar, library and login sheet).
@MainActor
enum SyncedLoginFlow {
    /// The offers to show: only while signed out, with sync connected.
    static var offers: [(record: SyncRecord<SyncedLogin>, login: SyncedLogin)] {
        let sync = SyncService.shared, account = AccountStore.shared
        guard sync.enabled, sync.connected, account.isBootstrapped, account.authenticatedAccountID == nil else { return [] }
        return sync.logins.compactMap { record in record.payload.map { (record, $0) } }
    }

    /// The offer is sealed; this device needs the passphrase once.
    static var needsPassphrase: Bool { SyncService.shared.loginKeyState != .unlocked }

    static func buttonTitle(for login: SyncedLogin) -> String {
        String(localized: "以\(login.nickname)登录")
    }

    static var caption: String { String(localized: "在已连接的设备间同步登录状态") }

    /// Unlocks with `passphrase`, then signs in with `record`.
    static func unlock(passphrase: String, thenSignIn record: SyncRecord<SyncedLogin>,
                       onStart: @escaping () -> Void = {}, onFinished: @escaping (Bool) -> Void = { _ in }) {
        Task {
            do {
                try await SyncService.shared.unlockLogin(passphrase: passphrase)
                signIn(with: record, onStart: onStart, onFinished: onFinished)
            } catch is CancellationError {
            } catch { ToastCenter.shared.show(error.localizedDescription) }
        }
    }

    static func signIn(with record: SyncRecord<SyncedLogin>,
                       onStart: @escaping () -> Void = {}, onFinished: @escaping (Bool) -> Void = { _ in }) {
        onStart()
        let sync = SyncService.shared
        Task {
            do {
                let signedIn = try await sync.importLogin(record)
                onFinished(signedIn)
                if let error = sync.errorMessage { ToastCenter.shared.show(error) }
            } catch is CancellationError {
                onFinished(false)
            } catch {
                onFinished(false)
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}
