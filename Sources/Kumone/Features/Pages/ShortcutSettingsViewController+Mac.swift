#if os(macOS)
import AppKit
import Combine

/// 快捷键, pushed from Settings: 应用内 / 全局 scopes, one recorder per
/// action, and 恢复默认. Click a shortcut to record; Delete clears it, Esc
/// cancels. While a recorder is first responder the app delegate's key
/// monitor hands it every key event first (`ShortcutRecorderButton`).
@MainActor
final class ShortcutSettingsViewController: NSViewController {
    private let manager = ShortcutManager.shared
    private var bag = CancellableBag()
    private let scope = NSSegmentedControl(labels: [String(localized: "应用内"), String(localized: "全局")],
                                           trackingMode: .selectOne, target: nil, action: nil)
    private var recorders: [ShortcutAction: ShortcutRecorderButton] = [:]
    private var isGlobal: Bool { scope.selectedSegment == 1 }

    override func loadView() {
        title = String(localized: "快捷键")
        scope.selectedSegment = 0
        scope.target = self
        scope.action = #selector(scopeChanged)
        scope.segmentStyle = .automatic
        scope.setAccessibilityLabel(String(localized: "作用范围"))
        scope.translatesAutoresizingMaskIntoConstraints = false

        let form = FormScrollView(insets: NSEdgeInsets(top: 0, left: 20, bottom: 20, right: 20))
        let actions = FormSection()
        for action in ShortcutAction.allCases {
            let recorder = ShortcutRecorderButton()
            recorder.onRecord = { [weak self] key, modifiers in
                guard let self else { return }
                do {
                    try manager.setShortcut(UserShortcut(key: key, modifiers: modifiers), for: action, isGlobal: isGlobal)
                } catch { ToastCenter.shared.show(error.localizedDescription) }
            }
            recorder.onClear = { [weak self] in self?.clear(action) }
            recorder.onBeginRecording = { [weak self] in
                // One recorder at a time.
                for (other, button) in self?.recorders ?? [:] where other != action { button.cancelRecording() }
            }
            recorder.setAccessibilityLabel(action.displayName)
            recorders[action] = recorder
            let row = FormControlRow(action.displayName, symbol: action.systemImage, accessory: recorder)
            actions.add(row)
        }
        form.add(actions)

        let reset = FormSection()
        let resetButton = FormButton(String(localized: "恢复默认"), destructive: true) { [weak self] in
            do { try self?.manager.resetToDefaults() }
            catch { ToastCenter.shared.show(error.localizedDescription) }
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        reset.add(FormRow(content: NSStackView(views: [resetButton, spacer])))
        form.add(reset)

        let root = NSView()
        form.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scope)
        root.addSubview(form)
        // `.padding()` around the segmented picker.
        NSLayoutConstraint.activate([
            scope.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            scope.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            scope.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            form.topAnchor.constraint(equalTo: scope.bottomAnchor, constant: 16),
            form.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            form.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            form.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root

        coalescedChanges(of: manager) { [weak self] in self?.refresh() }.store(in: &bag)
        refresh()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        recorders.values.forEach { $0.cancelRecording() }
    }

    @objc private func scopeChanged() {
        recorders.values.forEach { $0.cancelRecording() }
        refresh()
    }

    private func refresh() {
        for (action, recorder) in recorders {
            recorder.shortcut = manager.shortcut(for: action, isGlobal: isGlobal)
        }
    }

    private func clear(_ action: ShortcutAction) {
        do {
            try manager.clearShortcut(for: action, isGlobal: isGlobal)
        } catch { ToastCenter.shared.show(error.localizedDescription) }
    }
}

extension ShortcutAction {
    var systemImage: String {
        switch self {
        case .togglePlayPause: return "playpause"
        case .nextTrack: return "forward.end"
        case .previousTrack: return "backward.end"
        case .cycleQueueOrder: return "shuffle"
        case .cycleRepeatMode: return "repeat"
        case .toggleLike: return "heart"
        case .toggleLyrics: return "quote.bubble"
        case .toggleQueue: return "list.bullet"
        case .closeImmersive: return "xmark.circle"
        case .volumeUp: return "speaker.wave.2"
        case .volumeDown: return "speaker.wave.1"
        }
    }
}

/// A shortcut's key cap: its display string in a rounded fill; while
/// recording, accent-filled 录制中… and first responder. The app delegate's
/// local key monitor delivers key events to a recording button before menu
/// key equivalents or playback shortcuts can consume them.
final class ShortcutRecorderButton: NSView {
    var onRecord: ((String, UserShortcut.ShortcutModifiers) -> Void)?
    var onClear: (() -> Void)?
    var onBeginRecording: (() -> Void)?
    /// Esc pressed while recording.
    var onCancel: (() -> Void)?
    private(set) var isRecording = false
    private let label = NSTextField.label(font: .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular))

    var shortcut = UserShortcut(key: "", modifiers: []) {
        didSet { update() }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        label.alignment = .center
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
        ])
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        toolTip = String(localized: "Delete 清除 · Esc 取消")
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: String(localized: "清除快捷键")) { [weak self] in self?.onClear?() })
        self.menu = menu
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { isRecording }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        !isRecording && !shortcut.key.isEmpty ? menu : nil
    }

    override func mouseDown(with event: NSEvent) {
        beginRecording()
    }

    func beginRecording() {
        guard !isRecording else { return }
        onBeginRecording?()
        isRecording = true
        update()
        window?.makeFirstResponder(self)
    }

    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        update()
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 { // Esc
            cancelRecording()
            onCancel?()
            return
        }
        let modifiers = UserShortcut.ShortcutModifiers(nsFlags: event.modifierFlags)
        if modifiers.isEmpty, event.keyCode == 51 || event.keyCode == 117 { // Delete / Forward Delete
            onClear?()
            cancelRecording()
            return
        }
        // The key, handling special characters/function keys.
        let key = event.charactersIgnoringModifiers ?? ""
        if key.isEmpty {
            let specialKey: String
            switch event.keyCode {
            case 123: specialKey = "\u{F702}" // Left
            case 124: specialKey = "\u{F703}" // Right
            case 125: specialKey = "\u{F701}" // Down
            case 126: specialKey = "\u{F700}" // Up
            case 122: specialKey = "\u{F704}" // F1
            default: specialKey = ""
            }
            guard !specialKey.isEmpty else {
                super.keyDown(with: event)
                return
            }
            record(specialKey, modifiers)
        } else {
            record(key, modifiers)
        }
    }

    private func record(_ key: String, _ modifiers: UserShortcut.ShortcutModifiers) {
        onRecord?(key, modifiers)
        cancelRecording()
    }

    override func resignFirstResponder() -> Bool {
        if isRecording {
            isRecording = false
            update()
        }
        return super.resignFirstResponder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        update()
    }

    private func update() {
        let text = isRecording ? String(localized: "录制中…") : shortcut.displayString
        label.stringValue = text
        label.textColor = isRecording ? .white : .labelColor
        layer?.backgroundColor = resolvedCGColor(isRecording ? .controlAccentColor : .secondary(0.15))
        setAccessibilityValue(text)
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityHelp() -> String? { String(localized: "Delete 清除 · Esc 取消") }
    override func accessibilityPerformPress() -> Bool {
        beginRecording()
        return true
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [NSAccessibilityCustomAction(name: String(localized: "清除快捷键")) { [weak self] in
            self?.onClear?()
            return true
        }]
    }
}
#endif
