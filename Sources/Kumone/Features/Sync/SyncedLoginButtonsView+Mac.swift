#if os(macOS)
import AppKit
import Combine

/// 「以…登录」 for each login another device shares through sync, and the
/// caption under them; empty (and hidden) unless signed out with sync
/// connected. The first use on this device asks for the sync passphrase.
/// Used in the sidebar footer and the login sheet.
final class SyncedLoginButtonsView: NSView {
    var onStart: (() -> Void)?
    var onFinished: ((Bool) -> Void)?
    /// Called after the buttons appeared, disappeared or changed.
    var onContentChange: (() -> Void)?
    /// Off while another login is running in the sheet.
    var allowsStart = true { didSet { updateEnabled() } }

    private let stack = NSStackView()
    private let caption = NSTextField.label(SyncedLoginFlow.caption, font: FormMetrics.captionFont,
                                            color: .secondaryLabelColor)
    private var buttons: [NSButton] = []
    private var spinners: [NSProgressIndicator] = []
    private var shownOffers: [String] = []
    private var bag = CancellableBag()

    init() {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        addPinned(stack)
        isHidden = true
        coalescedChanges(of: SyncService.shared, AccountStore.shared) { [weak self] in self?.refresh() }
            .store(in: &bag)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isEmpty: Bool { shownOffers.isEmpty }

    private func refresh() {
        let offers = SyncedLoginFlow.offers
        let keys = offers.map { "\($0.record.id)|\($0.login.nickname)" }
        if keys != shownOffers {
            shownOffers = keys
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            buttons = []
            spinners = []
            for offer in offers {
                let button = NSButton(title: SyncedLoginFlow.buttonTitle(for: offer.login), target: nil, action: nil)
                button.bezelStyle = .push
                button.image = NSImage(systemSymbolName: "icloud", accessibilityDescription: nil)
                button.imagePosition = .imageLeading
                button.lineBreakMode = .byTruncatingTail
                button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                button.target = self
                button.action = #selector(pressed(_:))
                button.tag = buttons.count
                buttons.append(button)
                let spinner = makeSmallSpinner()
                spinners.append(spinner)
                let row = NSStackView(views: [button, spinner])
                row.spacing = 6
                row.alignment = .centerY
                stack.addArrangedSubview(row)
            }
            if !offers.isEmpty { stack.addArrangedSubview(caption) }
            records = offers.map(\.record)
            isHidden = offers.isEmpty
            invalidateIntrinsicContentSize()
            onContentChange?()
        }
        let importing = SyncService.shared.importingLogin
        spinners.forEach { importing ? $0.startAnimation(nil) : $0.stopAnimation(nil) }
        updateEnabled()
    }

    private var records: [SyncRecord<SyncedLogin>] = []

    private func updateEnabled() {
        let enabled = allowsStart && !SyncService.shared.importingLogin
        buttons.forEach { $0.isEnabled = enabled }
    }

    @objc private func pressed(_ sender: NSButton) {
        guard records.indices.contains(sender.tag) else { return }
        let record = records[sender.tag]
        let onStart = { [weak self] in self?.onStart?() ?? () }
        let onFinished = { [weak self] (signedIn: Bool) in self?.onFinished?(signedIn) ?? () }
        // The offer is sealed; this device needs the passphrase once.
        if SyncedLoginFlow.needsPassphrase {
            LoginPassphrasePrompt.present(.unlock, in: window) { passphrase, _ in
                SyncedLoginFlow.unlock(passphrase: passphrase, thenSignIn: record,
                                       onStart: onStart, onFinished: onFinished)
            }
        } else {
            SyncedLoginFlow.signIn(with: record, onStart: onStart, onFinished: onFinished)
        }
    }
}

/// The other devices' sessions to continue (`PlaybackHandoffList`): device
/// badge, name, track, and 接续. A reusable piece for the queue panels;
/// hidden while there is nothing to offer.
final class PlaybackHandoffListView: NSView {
    /// Called when rows appear or disappear.
    var onContentChange: (() -> Void)?
    private let stack = NSStackView()
    private var shown: [UUID] = []
    private var rows: [UUID: HandoffRow] = [:]
    private var bag = CancellableBag()

    init() {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        addPinned(stack)
        isHidden = true
        coalescedChanges(of: SyncService.shared, AccountStore.shared) { [weak self] in self?.refresh() }
            .store(in: &bag)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        let sync = SyncService.shared
        let records = AccountStore.shared.authenticatedAccountID.map { accountID in
            sync.sessions.filter { $0.payload?.accountID == accountID }
        } ?? []
        let ids = records.map(\.id)
        if ids != shown {
            shown = ids
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            rows = [:]
            for record in records where record.payload != nil {
                let row = HandoffRow()
                rows[record.id] = row
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
            isHidden = rows.isEmpty
            onContentChange?()
        }
        for record in records {
            rows[record.id]?.configure(record, resuming: sync.resumingDeviceID == record.id)
        }
    }
}

private final class HandoffRow: NSView {
    private let badge = NSView()
    private let icon = NSImageView()
    private let name = NSTextField.label(font: .systemFont(ofSize: 12.5, weight: .medium))
    private let track = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    private let resume = ResumeCapsule()
    private var record: SyncRecord<PlaybackCheckpoint>?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 14
        badge.translatesAutoresizingMaskIntoConstraints = false
        icon.contentTintColor = NativeTheme.accent
        icon.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(icon)
        let texts = NSStackView(views: [name, track])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        texts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        resume.onPress = { [weak self] in self?.resumeSession() }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [badge, texts, spacer, resume])
        row.alignment = .centerY
        row.spacing = 10
        row.setCustomSpacing(8, after: texts)
        addPinned(row, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 28),
            badge.heightAnchor.constraint(equalToConstant: 28),
            icon.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
        ])
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ record: SyncRecord<PlaybackCheckpoint>, resuming: Bool) {
        self.record = record
        icon.image = NSImage.symbol(record.deviceSymbolName, pointSize: 13, weight: .medium)
        name.stringValue = record.deviceName
        track.stringValue = record.payload?.currentTrack.name ?? ""
        resume.setResuming(resuming)
    }

    private func resumeSession() {
        guard let record else { return }
        Task {
            do { try await SyncService.shared.resume(record) }
            catch is CancellationError {}
            catch { ToastCenter.shared.show(error.localizedDescription) }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        layer?.backgroundColor = resolvedCGColor(.primary(0.04))
        badge.layer?.backgroundColor = NativeTheme.accent.withAlphaComponent(0.12).cgColor
    }
}

/// 接续: accent text on a faint accent capsule; a spinner while resuming.
private final class ResumeCapsule: PressableControl {
    private let label = NSTextField.label(String(localized: "接续"), font: .systemFont(ofSize: 11.5, weight: .semibold),
                                          color: NativeTheme.accent)
    private let spinner = makeSmallSpinner()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.backgroundColor = NativeTheme.accent.withAlphaComponent(0.12).cgColor
        layer?.cornerCurve = .continuous
        addSubview(label)
        addSubview(spinner)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityLabel(String(localized: "接续"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    func setResuming(_ resuming: Bool) {
        label.alphaValue = resuming ? 0 : 1
        isEnabled = !resuming
        alphaValue = 1
        if resuming { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }
}
#endif
