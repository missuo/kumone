#if os(iOS)
import Combine
import UIKit

/// Native `PlaybackHandoffBanner`: a floating capsule at the top of the
/// screen, shown while nothing is playing, offering to continue the session
/// another device of the same account left off.
final class PlaybackHandoffBannerView: UIView {
    private let sync = SyncService.shared
    private let account = AccountStore.shared
    private let player = PlayerService.shared
    private var dismissedRecordID: UUID?
    private var shownRecord: SyncRecord<PlaybackCheckpoint>?
    private var bag = CancellableBag()

    private let surface = GlassSurfaceView(shape: .capsule, material: .blur(.systemUltraThinMaterial))
    private let deviceIcon = UIImageView()
    private let deviceBadge = UIView()
    private let deviceLabel = UILabel()
    private let trackLabel = UILabel()
    private let resumeButton = UIButton(type: .custom)
    private let resumeSpinner = UIActivityIndicatorView(style: .medium)
    private let closeButton = UIButton(type: .custom)

    /// Called when visibility changes so the container can animate it.
    var onVisibilityChange: ((Bool) -> Void)?
    private(set) var isShowing = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        surface.strokeColor = UIColor.label.withAlphaComponent(0.08)
        surface.shadow = .init(color: UIColor.black.withAlphaComponent(0.12), radius: 10, offset: CGSize(width: 0, height: 3))
        addPinnedSubview(surface)

        deviceBadge.backgroundColor = NativeTheme.accent.withAlphaComponent(0.12)
        deviceBadge.layer.cornerRadius = 14
        deviceIcon.tintColor = NativeTheme.accent
        deviceIcon.contentMode = .center
        deviceIcon.preferredSymbolConfiguration = .init(pointSize: 13, weight: .medium)
        deviceBadge.addPinnedSubview(deviceIcon)

        deviceLabel.font = .systemFont(ofSize: 12, weight: .medium)
        trackLabel.font = .systemFont(ofSize: 11)
        trackLabel.textColor = .secondaryLabel
        let labels = UIStackView(arrangedSubviews: [deviceLabel, trackLabel])
        labels.axis = .vertical
        labels.spacing = 1
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)

        var resume = UIButton.Configuration.filled()
        resume.baseBackgroundColor = NativeTheme.accent
        resume.baseForegroundColor = .white
        resume.cornerStyle = .capsule
        resume.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12)
        resume.attributedTitle = AttributedString(String(localized: "接续"),
                                                  attributes: .init([.font: UIFont.systemFont(ofSize: 12, weight: .semibold)]))
        resumeButton.configuration = resume
        resumeButton.addAction(UIAction { [weak self] _ in self?.resume() }, for: .touchUpInside)
        resumeSpinner.hidesWhenStopped = true
        resumeSpinner.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
        resumeSpinner.translatesAutoresizingMaskIntoConstraints = false
        resumeButton.addSubview(resumeSpinner)
        resumeSpinner.centerXAnchor.constraint(equalTo: resumeButton.centerXAnchor).isActive = true
        resumeSpinner.centerYAnchor.constraint(equalTo: resumeButton.centerYAnchor).isActive = true

        closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)),
                             for: .normal)
        closeButton.tintColor = .secondaryLabel
        closeButton.backgroundColor = UIColor.label.withAlphaComponent(0.06)
        closeButton.layer.cornerRadius = 11
        closeButton.accessibilityLabel = String(localized: "关闭")
        closeButton.addAction(UIAction { [weak self] _ in self?.dismissCurrent() }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [deviceBadge, labels, resumeButton, closeButton])
        row.alignment = .center
        row.spacing = 10
        row.setCustomSpacing(8, after: labels)
        surface.contentView.addPinnedSubview(row, insets: UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12))
        NSLayoutConstraint.activate([
            deviceBadge.widthAnchor.constraint(equalToConstant: 28),
            deviceBadge.heightAnchor.constraint(equalToConstant: 28),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),
        ])

        coalescedChanges(of: sync, account) { [weak self] in self?.refresh() }.store(in: &bag)
        player.$currentTrack.map { $0 != nil }.removeDuplicates().dropFirst()
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
            .store(in: &bag)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var activeRecord: SyncRecord<PlaybackCheckpoint>? {
        guard !player.hasCurrentTrack, let accountID = account.authenticatedAccountID else { return nil }
        return sync.sessions.first { record in
            guard let session = record.payload, session.accountID == accountID else { return false }
            return record.id != dismissedRecordID
        }
    }

    private func refresh() {
        let record = activeRecord
        shownRecord = record
        if let record, let session = record.payload {
            deviceIcon.image = UIImage(systemName: record.deviceSymbolName)
            deviceLabel.text = String(localized: "来自 \(record.deviceName)")
            trackLabel.text = session.currentTrack.name
            let resuming = sync.resumingDeviceID == record.id
            resumeButton.isEnabled = !resuming
            resumeButton.configuration?.attributedTitle?.foregroundColor = resuming ? .clear : .white
            if resuming { resumeSpinner.startAnimating() } else { resumeSpinner.stopAnimating() }
        }
        let visible = record != nil
        if visible != isShowing {
            isShowing = visible
            onVisibilityChange?(visible)
        }
    }

    private func resume() {
        guard let record = shownRecord else { return }
        Task {
            do { try await sync.resume(record) }
            catch is CancellationError {}
            catch { ToastCenter.shared.show(error.localizedDescription) }
        }
    }

    private func dismissCurrent() {
        dismissedRecordID = shownRecord?.id
        refresh()
    }
}
#endif
