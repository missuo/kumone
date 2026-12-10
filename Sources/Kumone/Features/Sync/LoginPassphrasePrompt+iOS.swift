#if os(iOS)
import UIKit

/// The login-sync passphrase prompt (`LoginPassphraseMode`): an alert with
/// one secure field, two for a new passphrase.
@MainActor
enum LoginPassphrasePrompt {
    static func present(_ mode: LoginPassphraseMode, from presenter: UIViewController,
                        onSubmit: @escaping (_ passphrase: String, _ confirmation: String) -> Void) {
        let alert = UIAlertController(title: mode.title, message: mode.message, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = String(localized: "同步密码")
            field.isSecureTextEntry = true
            field.textContentType = .password
        }
        if mode.asksConfirmation {
            alert.addTextField { field in
                field.placeholder = String(localized: "再次输入")
                field.isSecureTextEntry = true
                field.textContentType = .password
            }
        }
        alert.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel))
        let confirm = UIAlertAction(title: mode.confirmTitle, style: .default) { [weak alert] _ in
            let fields = alert?.textFields ?? []
            let passphrase = fields.first?.text ?? ""
            let confirmation = fields.count > 1 ? fields[1].text ?? "" : ""
            onSubmit(passphrase, confirmation)
        }
        alert.addAction(confirm)
        alert.preferredAction = confirm
        presenter.topmostPresented.present(alert, animated: true)
    }
}
#endif
