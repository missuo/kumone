#if os(macOS)
import AppKit
import Combine

/// macOS output picker: a popover modelled on Control Centre's Sound module.
///
/// ```
/// 输出设备
/// (◉) 系统默认                  ✓     ← follows macOS; subtitle = what it resolves to
///     Mac mini 扬声器
/// 此 Mac
/// (◯) Mac mini 扬声器                 ← built-in speakers / headphone jack
/// 外接设备
/// (◯) OF27UT Pro   HDMI               ← wired, then Bluetooth
/// 虚拟设备                              ← only when there are any
/// AirPlay
///     AirPlay 音箱需先在控制中心…        ← hint, only when none are listed
/// ─────────
/// 声音设置…                            ← System Settings › Sound
/// ```
///
/// A popover rather than a menu: a menu cannot carry the explanatory hint for
/// the empty AirPlay section, a two-line row ("系统默认" over the device it
/// resolves to) or icon wells. Rows are listed from
/// `AudioOutputDevices.sections`, which only ever contains devices that can
/// actually be selected.
///
/// "系统默认" is not a device — it follows whatever macOS is routing to, which
/// is also how an AirPlay receiver picked in Control Centre reaches Kumone.
///
/// Hover and the arrow keys share one highlight, the way a native menu does;
/// Return / Space picks the highlighted row, Esc closes (the popover's own
/// behaviour), and any pick closes it.
@MainActor
final class OutputDevicePanelController: NSViewController {
    enum Row: Hashable {
        case systemDefault
        case device(uid: String)
        case soundSettings
    }

    /// Shows the panel in a transient popover under (or over) `view`.
    @discardableResult
    static func present(relativeTo view: NSView, preferredEdge: NSRectEdge = .maxY) -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = OutputDevicePanelController { [weak popover] in
            popover?.performClose(nil)
        }
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: preferredEdge)
        return popover
    }

    private let dismiss: () -> Void
    private let controller = AudioOutputController.shared
    private let stack = NSStackView()
    private var rowViews: [Row: OutputDeviceRowView] = [:]
    private var order: [Row] = []
    /// What the rows were built from; a change that leaves it equal (a level
    /// meter, an unrelated device property) rebuilds nothing.
    private var signature: Signature?
    /// Keyboard highlight only; the mouse has its own (`hovered`).
    private var highlighted: Row? { didSet { if highlighted != oldValue { applyHighlight() } } }
    /// Which row the mouse is over, for the arrow keys to start from.
    private var hovered: Row?
    private var bag = CancellableBag()

    private struct Signature: Equatable {
        var sections: [AudioOutputSection]
        var selection: AudioOutputSelection
        var systemDefaultName: String?
    }

    init(dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = OutputDevicePanelView()
        root.onKey = { [weak self] key in self?.handle(key) ?? false }
        view = root
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 6, right: 0)
        root.addPinned(stack)
        root.widthAnchor.constraint(equalToConstant: 290).isActive = true

        rebuild()
        coalescedChanges(of: controller) { [weak self] in self?.rebuild() }
            .store(in: &bag)
        controller.refresh()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(view)
    }

    // MARK: Building

    private func rebuild() {
        let next = Signature(sections: AudioOutputDevices.sections(controller.devices),
                             selection: controller.selection,
                             systemDefaultName: controller.systemDefaultName)
        guard next != signature else { return }
        signature = next

        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowViews = [:]
        order = []

        add(Self.text(String(localized: "输出设备"), size: 13, weight: .semibold, color: .labelColor),
            insets: NSEdgeInsets(top: 12, left: 14, bottom: 6, right: 14))

        addRow(.systemDefault, title: String(localized: "系统默认"),
               subtitle: next.systemDefaultName ?? String(localized: "跟随系统设置"),
               symbol: "speaker.wave.2", selected: next.selection == .systemDefault)

        for section in next.sections {
            let header = Self.text(section.group.title, size: 11, weight: .semibold, color: .secondaryLabelColor)
            header.setAccessibilityRole(.staticText)
            header.setAccessibilitySubrole(.init(rawValue: "AXHeader"))
            add(header, insets: NSEdgeInsets(top: 8, left: 14, bottom: 2, right: 14))
            for device in section.devices {
                addRow(.device(uid: device.uid), title: device.name,
                       subtitle: device.kind.transportLabel, symbol: device.symbolName,
                       selected: next.selection == .device(uid: device.uid))
            }
            if section.group == .airPlay, section.devices.isEmpty {
                let hint = Self.text(String(localized: "AirPlay 音箱需先在控制中心或“声音”设置中选择一次，才会出现在这里"),
                                     size: 11, weight: .regular, color: .secondaryLabelColor, wraps: true)
                add(hint, insets: NSEdgeInsets(top: 4, left: 14, bottom: 4, right: 14))
            }
        }

        let divider = NSBox()
        divider.boxType = .separator
        add(divider, insets: NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 14))

        let settings = OutputDeviceRowView(title: String(localized: "声音设置…"))
        settings.setAccessibilityHelp(String(localized: "打开系统设置中的“声音”"))
        install(settings, for: .soundSettings)

        if let highlighted, rowViews[highlighted] == nil { self.highlighted = nil }
        applyHighlight()
        view.layoutSubtreeIfNeeded()
        preferredContentSize = view.fittingSize
    }

    private func add(_ view: NSView, insets: NSEdgeInsets) {
        let wrapper = NSView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addPinned(view, insets: insets)
        stack.addArrangedSubview(wrapper)
        wrapper.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func addRow(_ row: Row, title: String, subtitle: String?, symbol: String, selected: Bool) {
        let view = OutputDeviceRowView(title: title, subtitle: subtitle, symbol: symbol, selected: selected)
        install(view, for: row)
    }

    private func install(_ view: OutputDeviceRowView, for row: Row) {
        view.onPress = { [weak self] in self?.pick(row) }
        view.onHoverChange = { [weak self] inside in self?.hover(row, inside) }
        rowViews[row] = view
        order.append(row)
        add(view, insets: NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6))
    }

    private static func text(_ string: String, size: CGFloat, weight: NSFont.Weight, color: NSColor,
                             wraps: Bool = false) -> NSTextField {
        let field = wraps ? NSTextField(wrappingLabelWithString: string) : NSTextField(labelWithString: string)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.translatesAutoresizingMaskIntoConstraints = false
        if wraps {
            field.preferredMaxLayoutWidth = 290 - 28
        } else {
            field.lineBreakMode = .byTruncatingTail
        }
        return field
    }

    // MARK: Interaction

    /// The mouse taking over clears the keyboard highlight, so exactly one
    /// row is ever lit.
    private func hover(_ row: Row, _ inside: Bool) {
        if inside {
            hovered = row
            highlighted = nil
        } else if hovered == row {
            hovered = nil
        }
    }

    private func applyHighlight() {
        for (row, view) in rowViews { view.isKeyboardHighlighted = row == highlighted }
    }

    private func handle(_ key: OutputDevicePanelView.Key) -> Bool {
        switch key {
        case .down: move(by: 1)
        case .up: move(by: -1)
        case .activate:
            guard let highlighted else { return false }
            pick(highlighted)
        }
        return true
    }

    /// The first arrow press starts from the checked row, as a native menu
    /// opened on its current value would.
    private func move(by step: Int) {
        let current = highlighted ?? hovered
        let anchor: Row = current ?? {
            switch controller.selection {
            case .systemDefault: return .systemDefault
            case .device(let uid): return .device(uid: uid)
            }
        }()
        guard let index = order.firstIndex(of: anchor) else {
            highlighted = order.first
            return
        }
        if current == nil {
            highlighted = anchor
            return
        }
        highlighted = order[min(max(index + step, 0), order.count - 1)]
    }

    private func pick(_ row: Row) {
        dismiss()
        switch row {
        case .systemDefault:
            select(.systemDefault)
        case .device(let uid):
            select(.device(uid: uid))
        case .soundSettings:
            SoundSettings.open()
        }
    }

    /// Re-picking the current row is a no-op here: `select` always re-points
    /// the engine, which is an audible rebuild for nothing.
    private func select(_ selection: AudioOutputSelection) {
        guard selection != controller.selection else { return }
        controller.select(selection)
    }
}

/// The panel's root: takes the arrow keys, Return and Space.
private final class OutputDevicePanelView: NSView {
    enum Key { case up, down, activate }
    var onKey: ((Key) -> Bool)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        let key: Key?
        switch event.keyCode {
        case 125: key = .down
        case 126: key = .up
        case 36, 76, 49: key = .activate // Return, keypad Enter, Space
        default: key = nil
        }
        if let key, onKey?(key) == true { return }
        super.keyDown(with: event)
    }
}

/// One row: a 26pt icon well (accent when selected), title over an optional
/// subtitle, a checkmark when selected; a 6pt rounded `.primary` 0.08 fill
/// while hovered or keyboard-highlighted. Owns its hover state, so moving the
/// mouse across the list touches one row at a time.
private final class OutputDeviceRowView: PressableControl {
    var isKeyboardHighlighted = false { didSet { if isKeyboardHighlighted != oldValue { updateFill() } } }

    private let fill = CALayer()

    /// A device row.
    init(title: String, subtitle: String?, symbol: String, selected: Bool) {
        super.init(frame: .zero)
        setUp()

        let well = FlippedView()
        well.wantsLayer = true
        well.layer?.cornerRadius = 13
        well.translatesAutoresizingMaskIntoConstraints = false
        let glyph = NSImageView()
        glyph.image = NSImage.symbol(symbol, pointSize: 12, weight: .medium)
        glyph.imageScaling = .scaleNone
        glyph.contentTintColor = selected ? .white : .labelColor
        glyph.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(glyph)
        wellColor = selected ? NativeTheme.accent : .primary(0.1)
        self.well = well

        let titleLabel = NSTextField.label(title, font: .systemFont(ofSize: 13))
        let texts = NSStackView(views: [titleLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        if let subtitle {
            texts.addArrangedSubview(NSTextField.label(subtitle, font: .systemFont(ofSize: 11),
                                                       color: .secondaryLabelColor))
        }
        for case let label as NSTextField in texts.arrangedSubviews {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        var views: [NSView] = [well, texts]
        if selected {
            let check = NSImageView()
            check.image = NSImage.symbol("checkmark", pointSize: 11, weight: .semibold)
            check.contentTintColor = NativeTheme.accent
            check.setContentHuggingPriority(.required, for: .horizontal)
            views.append(check)
        }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 10
        row.setCustomSpacing(8, after: texts)
        texts.setHuggingPriority(.defaultLow, for: .horizontal)
        addPinned(row, insets: NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8))
        NSLayoutConstraint.activate([
            well.widthAnchor.constraint(equalToConstant: 26),
            well.heightAnchor.constraint(equalToConstant: 26),
            glyph.centerXAnchor.constraint(equalTo: well.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: well.centerYAnchor),
        ])
        setAccessibilityLabel([title, subtitle].compactMap { $0 }.joined(separator: ", "))
        setAccessibilitySelected(selected)
        updateColors()
    }

    /// The plain text row (声音设置…).
    init(title: String) {
        super.init(frame: .zero)
        setUp()
        let label = NSTextField.label(title, font: .systemFont(ofSize: 13))
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            label.topAnchor.constraint(equalTo: holder.topAnchor),
            label.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor),
        ])
        addPinned(holder, insets: NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8))
        setAccessibilityLabel(title)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var well: NSView?
    private var wellColor: NSColor = .clear

    private func setUp() {
        translatesAutoresizingMaskIntoConstraints = false
        // `.plain` buttons only dim while pressed.
        pressScale = 1
        pressedOpacity = 0.75
        fill.cornerRadius = Theme.Radius.small
        fill.cornerCurve = .continuous
        layer?.addSublayer(fill)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        CATransaction.commit()
    }

    override func hoverDidChange() { updateFill() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        well?.layer?.backgroundColor = resolvedCGColor(wellColor)
        updateFill()
    }

    private func updateFill() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.backgroundColor = resolvedCGColor(.primary(isHovering || isKeyboardHighlighted ? 0.08 : 0))
        CATransaction.commit()
    }
}

private extension AudioOutputGroup {
    var title: String {
        switch self {
        case .thisMac: return String(localized: "此 Mac")
        case .external: return String(localized: "外接设备")
        case .virtual: return String(localized: "虚拟设备")
        case .airPlay: return "AirPlay"
        }
    }
}

private extension AudioOutputKind {
    /// The picker's secondary line — the "类型" column of System Settings ›
    /// Sound, for the sections whose header does not already say it.
    var transportLabel: String? {
        switch self {
        case .bluetooth: return String(localized: "蓝牙")
        case .usb: return "USB"
        case .hdmi: return "HDMI"
        case .displayPort: return "DisplayPort"
        case .thunderbolt: return "Thunderbolt"
        case .virtual: return String(localized: "虚拟")
        case .aggregate: return String(localized: "聚合")
        case .builtInSpeakers, .builtInHeadphones, .airPlay, .other: return nil
        }
    }
}

/// System Settings › Sound. The extension ID is what the Sound pane
/// registers on macOS 13+ (`/System/Library/ExtensionKit/Extensions/
/// Sound.appex`, `CFBundleIdentifier` = `com.apple.Sound-Settings.extension`);
/// the legacy prefPane ID is kept as a fallback, then System Settings itself.
@MainActor
enum SoundSettings {
    static let urls = [
        "x-apple.systempreferences:com.apple.Sound-Settings.extension",
        "x-apple.systempreferences:com.apple.preference.sound",
    ]

    static func open() {
        for string in urls {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
        if let app = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.apple.systempreferences") {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        }
    }
}
#endif
