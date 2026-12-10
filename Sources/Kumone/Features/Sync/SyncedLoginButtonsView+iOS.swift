#if os(iOS)
import Combine
import UIKit

/// Native `SyncedLoginButtons`: one bordered 「以…登录」 button per login
/// another device shared through sync, and a caption. Empty (and hidden)
/// unless signed out with sync connected and an offer present.
final class SyncedLoginButtonsView: UIView {
    /// Called before a synced login starts and once it finished.
    var onStart: () -> Void = {}
    var onFinished: (Bool) -> Void = { _ in }
    /// Reports emptiness changes so a container can collapse the slot.
    var onContentChange: ((_ isEmpty: Bool) -> Void)?
    /// Disables the buttons while another login runs (the login sheet).
    var isLocked = false { didSet { refresh() } }

    private let stack = UIStackView()
    private let caption = UILabel()
    private var buttons: [UIButton] = []
    private var offers: [(record: SyncRecord<SyncedLogin>, login: SyncedLogin)] = []
    private var bag = CancellableBag()
    private(set) var isEmpty = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        addPinnedSubview(stack)
        caption.font = .preferredFont(forTextStyle: .caption1)
        caption.adjustsFontForContentSizeCategory = true
        caption.textColor = .secondaryLabel
        caption.numberOfLines = 0
        caption.text = SyncedLoginFlow.caption
        coalescedChanges(of: SyncService.shared, AccountStore.shared) { [weak self] in self?.refresh() }
            .store(in: &bag)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        let offers = SyncedLoginFlow.offers
        let importing = SyncService.shared.importingLogin
        let ids = offers.map(\.record.id)
        if ids != self.offers.map(\.record.id) || buttons.count != offers.count {
            for view in stack.arrangedSubviews { view.removeFromSuperview() }
            buttons = offers.enumerated().map { index, _ in makeButton(index) }
            buttons.forEach(stack.addArrangedSubview)
            if !offers.isEmpty { stack.addArrangedSubview(caption) }
        }
        self.offers = offers
        for (button, offer) in zip(buttons, offers) {
            var configuration = button.configuration ?? .bordered()
            configuration.title = SyncedLoginFlow.buttonTitle(for: offer.login)
            configuration.showsActivityIndicator = importing
            button.configuration = configuration
            button.isEnabled = !importing && !isLocked
        }
        let empty = offers.isEmpty
        isHidden = empty
        if empty != isEmpty {
            isEmpty = empty
            onContentChange?(empty)
        }
    }

    private func makeButton(_ index: Int) -> UIButton {
        var configuration = UIButton.Configuration.bordered()
        configuration.image = UIImage(systemName: "icloud")
        configuration.imagePadding = 6
        configuration.baseForegroundColor = NativeTheme.accent
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.buttonSize = .medium
        let button = UIButton(configuration: configuration)
        button.addAction(UIAction { [weak self] _ in self?.tap(index) }, for: .touchUpInside)
        return button
    }

    private func tap(_ index: Int) {
        guard offers.indices.contains(index) else { return }
        let record = offers[index].record
        let start = { [weak self] in self?.onStart() ?? () }
        let finish = { [weak self] (signedIn: Bool) in self?.onFinished(signedIn) ?? () }
        if SyncedLoginFlow.needsPassphrase {
            guard let presenter = window?.rootViewController else { return }
            LoginPassphrasePrompt.present(.unlock, from: presenter) { passphrase, _ in
                SyncedLoginFlow.unlock(passphrase: passphrase, thenSignIn: record, onStart: start, onFinished: finish)
            }
        } else {
            SyncedLoginFlow.signIn(with: record, onStart: start, onFinished: finish)
        }
    }
}
#endif
