#if os(macOS)
import AppKit
import Combine

/// The menu bar popover's content (`MenuBarPlayerController` shows it), 280pt
/// wide with 10pt padding:
///
/// ```
/// [art 44] Title (13 semibold)            ♡
///          Artist (11, secondary)
///          0:42 / 3:15 (10, monospaced digits)
/// ───────────────────────────────────────────
/// 打开 Kumone                              ⋯   ← 11pt, 20pt tall
/// ───────────────────────────────────────────   ← only while a toast shows
/// toast message (11, up to two lines)
/// ```
///
/// Built fresh each time the popover opens; its subscriptions (the time label
/// ticks with the clock) end when the popover closes and drops it.
@MainActor
final class MenuBarPlayerViewController: NSViewController {
    /// Closes the popover.
    private let dismiss: () -> Void

    private let artwork = ArtworkImageView(cornerRadius: Theme.Radius.small)
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: 13, weight: .semibold))
    private let artistLabel = NSTextField.label(font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    private let timeLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                              color: .secondaryLabelColor)
    private let likeButton = IconButton(symbol: "heart", size: 14)
    private let openButton = NSButton()
    private let moreButton = NSButton()
    private let feedbackDivider = MenuBarDivider()
    private let feedbackLabel = NSTextField.label(font: .systemFont(ofSize: 11), lines: 2)
    private let stack = NSStackView()

    private var track: Track?
    private var duration: TimeInterval = 0
    private var bag = CancellableBag()

    private var player: PlayerService { .shared }
    private var account: AccountStore { .shared }

    init(dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = MenuBarRootView()
        root.onCancel = { [weak self] in self?.dismiss() }
        view = root

        artwork.translatesAutoresizingMaskIntoConstraints = false
        artwork.animatesReveal = false
        artwork.setAccessibilityElement(false)

        likeButton.showsActiveBackground = false
        likeButton.onPress = { [weak self] in
            guard let id = self?.track?.id else { return }
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }

        let texts = NSStackView(views: [titleLabel, artistLabel, timeLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        texts.setHuggingPriority(.defaultLow, for: .horizontal)
        // The text column takes the row's spare width (the title truncates
        // at the heart, not at the artist's width); the heart hugs its glyph.
        texts.setContentHuggingPriority(.init(1), for: .horizontal)
        likeButton.setContentHuggingPriority(.required, for: .horizontal)
        likeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        for label in [titleLabel, artistLabel] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let top = NSStackView(views: [artwork, texts, likeButton])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.distribution = .fill
        top.spacing = 10

        openButton.isBordered = false
        openButton.attributedTitle = NSAttributedString(string: String(localized: "打开 Kumone"), attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor,
        ])
        openButton.target = self
        openButton.action = #selector(openMainWindow)
        openButton.setContentHuggingPriority(.required, for: .horizontal)

        moreButton.isBordered = false
        moreButton.image = NSImage.symbol("ellipsis", pointSize: 11)
        moreButton.imagePosition = .imageOnly
        moreButton.contentTintColor = .labelColor
        moreButton.target = self
        moreButton.action = #selector(showMenu(_:))
        moreButton.toolTip = String(localized: "更多")
        moreButton.setAccessibilityLabel(String(localized: "更多"))
        moreButton.translatesAutoresizingMaskIntoConstraints = false

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bottom = NSStackView(views: [openButton, spacer, moreButton])
        bottom.orientation = .horizontal
        bottom.alignment = .centerY
        bottom.spacing = 8

        feedbackLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        feedbackLabel.setAccessibilityRole(.staticText)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        for row in [top, MenuBarDivider(), bottom] as [NSView] {
            stack.addArrangedSubview(row)
        }
        root.addPinned(stack)

        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 280),
            artwork.widthAnchor.constraint(equalToConstant: 44),
            artwork.heightAnchor.constraint(equalToConstant: 44),
            moreButton.widthAnchor.constraint(equalToConstant: 24),
            moreButton.heightAnchor.constraint(equalToConstant: 20),
            bottom.heightAnchor.constraint(equalToConstant: 20),
        ])
        for row in stack.arrangedSubviews {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
        }
        feedbackLabel.preferredMaxLayoutWidth = 260

        observe()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(view)
    }

    // MARK: Observation

    private func observe() {
        player.$currentTrack
            .sinkOnMain { [weak self] track in self?.apply(track: track) }
            .store(in: &bag)
        account.$likedTrackIDs
            .sinkOnMain { [weak self] ids in self?.applyLike(ids: ids) }
            .store(in: &bag)
        // Login state is derived from the profile; re-read it after the change lands.
        account.$profile
            .map { _ in () }
            .sinkOnMain { [weak self] in
                DispatchQueue.main.async { self?.applyLike(ids: AccountStore.shared.likedTrackIDs) }
            }
            .store(in: &bag)
        player.$duration
            .sinkDistinctOnMain { [weak self] duration in
                self?.duration = duration
                self?.applyTime(PlayerService.shared.progress)
            }
            .store(in: &bag)
        player.clock.$progress
            .sinkOnMain { [weak self] progress in self?.applyTime(progress) }
            .store(in: &bag)
        ToastCenter.shared.$current
            .sinkOnMain { [weak self] toast in self?.applyToast(toast) }
            .store(in: &bag)
    }

    private func apply(track: Track?) {
        self.track = track
        let title = track?.name ?? String(localized: "暂无播放")
        let artist = track?.artistNames ?? "Kumone"
        titleLabel.stringValue = title
        titleLabel.toolTip = title
        artistLabel.stringValue = artist
        artistLabel.toolTip = artist
        artwork.url = track?.album.picUrl?.resizedImageURL(128)
        timeLabel.isHidden = track == nil
        likeButton.isHidden = track == nil
        applyLike(ids: account.likedTrackIDs, track: track)
        resize()
    }

    private func applyLike(ids: Set<Int>, track: Track?? = nil) {
        let track = track ?? self.track
        let liked = track.map { ids.contains($0.id) } ?? false
        let loggedIn = account.isLoggedIn
        likeButton.symbolName = liked ? "heart.fill" : "heart"
        likeButton.isActive = liked
        likeButton.isEnabled = loggedIn
        let label = liked ? String(localized: "取消喜欢") : String(localized: "喜欢")
        likeButton.setAccessibilityLabel(label)
        likeButton.toolTip = loggedIn ? label : String(localized: "登录后即可收藏歌曲")
    }

    private func applyTime(_ progress: TimeInterval) {
        guard track != nil else { return }
        let text = "\(Formatters.duration(progress)) / \(Formatters.duration(duration))"
        if timeLabel.stringValue != text { timeLabel.stringValue = text }
    }

    private func applyToast(_ toast: Toast?) {
        feedbackLabel.stringValue = toast?.message ?? ""
        feedbackLabel.toolTip = toast?.message
        // The feedback rows join the stack only while there is a toast.
        let showing = feedbackLabel.superview != nil
        if toast != nil, !showing {
            for row in [feedbackDivider, feedbackLabel] as [NSView] {
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
            }
        } else if toast == nil, showing {
            feedbackDivider.removeFromSuperview()
            feedbackLabel.removeFromSuperview()
        }
        resize()
    }

    /// The popover follows the content's height.
    private func resize() {
        guard isViewLoaded else { return }
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        if preferredContentSize != size { preferredContentSize = size }
    }

    // MARK: Actions

    @objc private func openMainWindow() {
        dismiss()
        AppDelegate.shared?.reopenMainWindow()
    }

    @objc private func showMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let hasTrack = player.hasCurrentTrack
        func item(_ title: String, enabled: Bool = true, _ action: @escaping () -> Void) {
            let entry = ClosureMenuItem(title: title, action: action)
            entry.isEnabled = enabled
            menu.addItem(entry)
        }
        item(player.isPlaying ? String(localized: "暂停") : String(localized: "播放"), enabled: hasTrack) {
            PlayerService.shared.togglePlayPause()
        }
        item(String(localized: "上一首"), enabled: hasTrack && !player.isFMMode) {
            PlayerService.shared.previous()
        }
        item(String(localized: "下一首"), enabled: hasTrack) {
            PlayerService.shared.next()
        }
        menu.addItem(.separator())
        item(String(localized: "设置…")) { [weak self] in
            self?.dismiss()
            AppRouter.shared.presentSettings()
        }
        menu.addItem(.separator())
        item(String(localized: "退出 Kumone")) {
            NSApp.terminate(nil)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }
}

/// The popover's root: first responder so Esc closes it.
private final class MenuBarRootView: NSView {
    var onCancel: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// SwiftUI's `Divider()` in a vertical stack: a hairline in the separator colour.
private final class MenuBarDivider: NSBox {
    init() {
        super.init(frame: .zero)
        boxType = .separator
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A menu item running a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String = "", action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
#endif
