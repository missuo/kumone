#if os(iOS)
import Combine
import UIKit

/// Native `PlaybackHandoffList`: the sessions other devices of this account
/// left off, each with a 接续 button. Collapses (hidden) when there are none.
/// For the queue/now-playing pages; the SwiftUI list stays until they port.
final class PlaybackHandoffListView: UIView {
    private let stack = UIStackView()
    private var rows: [UUID: Row] = [:]
    private var bag = CancellableBag()

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.spacing = 6
        addPinnedSubview(stack)
        coalescedChanges(of: SyncService.shared, AccountStore.shared) { [weak self] in self?.refresh() }
            .store(in: &bag)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var availableSessions: [SyncRecord<PlaybackCheckpoint>] {
        guard let accountID = AccountStore.shared.authenticatedAccountID else { return [] }
        return SyncService.shared.sessions.filter { $0.payload?.accountID == accountID && $0.payload != nil }
    }

    private func refresh() {
        let sessions = availableSessions
        let ids = sessions.map(\.id)
        if ids != stack.arrangedSubviews.compactMap({ ($0 as? Row)?.recordID }) {
            for view in stack.arrangedSubviews { view.removeFromSuperview() }
            var next: [UUID: Row] = [:]
            for record in sessions {
                let row = rows[record.id] ?? Row()
                next[record.id] = row
                stack.addArrangedSubview(row)
            }
            rows = next
        }
        let resuming = SyncService.shared.resumingDeviceID
        for record in sessions { rows[record.id]?.show(record, resuming: resuming == record.id) }
        isHidden = sessions.isEmpty
    }

    private final class Row: UIView {
        private(set) var recordID: UUID?
        private var record: SyncRecord<PlaybackCheckpoint>?
        private let badge = UIView()
        private let icon = UIImageView()
        private let device = UILabel()
        private let track = UILabel()
        private let resume = UIButton(type: .custom)
        private let spinner = UIActivityIndicatorView(style: .medium)

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = UIColor.label.withAlphaComponent(0.04)
            layer.cornerRadius = 8
            layer.cornerCurve = .continuous
            badge.backgroundColor = NativeTheme.accent.withAlphaComponent(0.12)
            badge.layer.cornerRadius = 14
            icon.tintColor = NativeTheme.accent
            icon.contentMode = .center
            icon.preferredSymbolConfiguration = .init(pointSize: 13, weight: .medium)
            badge.addPinnedSubview(icon)
            device.font = .systemFont(ofSize: 12.5, weight: .medium)
            track.font = .systemFont(ofSize: 11)
            track.textColor = .secondaryLabel
            let labels = UIStackView(arrangedSubviews: [device, track])
            labels.axis = .vertical
            labels.spacing = 2
            labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
            labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            var configuration = UIButton.Configuration.filled()
            configuration.baseBackgroundColor = NativeTheme.accent.withAlphaComponent(0.12)
            configuration.baseForegroundColor = NativeTheme.accent
            configuration.cornerStyle = .capsule
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
            configuration.attributedTitle = AttributedString(
                String(localized: "接续"), attributes: .init([.font: UIFont.systemFont(ofSize: 11.5, weight: .semibold)]))
            resume.configuration = configuration
            resume.setContentCompressionResistancePriority(.required, for: .horizontal)
            resume.addAction(UIAction { [weak self] _ in self?.resumeSession() }, for: .touchUpInside)
            spinner.hidesWhenStopped = true
            spinner.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
            spinner.translatesAutoresizingMaskIntoConstraints = false
            resume.addSubview(spinner)

            let row = UIStackView(arrangedSubviews: [badge, labels, resume])
            row.alignment = .center
            row.spacing = 10
            row.setCustomSpacing(8, after: labels)
            addPinnedSubview(row, insets: UIEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
            NSLayoutConstraint.activate([
                badge.widthAnchor.constraint(equalToConstant: 28),
                badge.heightAnchor.constraint(equalToConstant: 28),
                spinner.centerXAnchor.constraint(equalTo: resume.centerXAnchor),
                spinner.centerYAnchor.constraint(equalTo: resume.centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        func show(_ record: SyncRecord<PlaybackCheckpoint>, resuming: Bool) {
            self.record = record
            recordID = record.id
            icon.image = UIImage(systemName: record.deviceSymbolName)
            device.text = record.deviceName
            track.text = record.payload?.currentTrack.name
            resume.isEnabled = !resuming
            resume.configuration?.attributedTitle?.foregroundColor = resuming ? .clear : NativeTheme.accent
            if resuming { spinner.startAnimating() } else { spinner.stopAnimating() }
        }

        private func resumeSession() {
            guard let record else { return }
            Task {
                do { try await SyncService.shared.resume(record) }
                catch is CancellationError {}
                catch { ToastCenter.shared.show(error.localizedDescription) }
            }
        }
    }
}
#endif
