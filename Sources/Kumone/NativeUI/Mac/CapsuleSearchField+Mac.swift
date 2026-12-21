#if os(macOS)
// `CapsuleSearchField` — the toolbar search field (`SearchFieldView`): a
// magnifying glass and a plain 168pt text field in a `.primary.opacity(0.05)`
// capsule whose 1pt border brightens (0.08 → 0.18) while focused. Return
// submits the trimmed text, or the server's suggested keyword shown as the
// placeholder when the field is empty, then gives up focus. `trailingInset`
// keeps the capsule off the window's rounded corner (#88). The suggested
// keyword is a 热搜 term, so it follows `showHotSearch` (#101). Typing is
// reported through `onTextChange` and the arrow/Return/Esc keys can be
// claimed through `commandHandler` (the suggestions dropdown, #238).
import AppKit
import Combine

final class CapsuleSearchField: NSView, NSTextFieldDelegate {
    var onSubmit: ((String) -> Void)?
    /// Every edit, with the field's text.
    var onTextChange: ((String) -> Void)?
    /// Focus gained or lost.
    var onFocusChange: ((Bool) -> Void)?
    /// Gets first claim on moveUp:, moveDown:, insertNewline: and
    /// cancelOperation:; return true when handled.
    var commandHandler: ((Selector) -> Bool)?

    var stringValue: String {
        get { field.stringValue }
        set { field.stringValue = newValue }
    }

    /// The capsule's frame in this view's coordinates (without the trailing inset).
    var capsuleFrame: NSRect { capsule.frame }

    private let capsule = NSView()
    private let icon = NSImageView()
    private let field = FocusReportingTextField()
    private var placeholderQuery = ""
    private var suggestedKeyword: String?
    private var isFocused = false
    private let trailingInset: CGFloat
    private var bag = CancellableBag()

    init(trailingInset: CGFloat = 8, loadKeyword: @escaping () async throws -> String? = MusicAPI.searchDefaultKeyword) {
        self.trailingInset = trailingInset
        super.init(frame: .zero)
        capsule.wantsLayer = true
        capsule.layer?.cornerCurve = .continuous
        capsule.layer?.borderWidth = 1
        capsule.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capsule)

        icon.image = NSImage.symbol("magnifyingglass", pointSize: 12, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setContentHuggingPriority(.required, for: .horizontal)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12.5)
        field.placeholderString = String(localized: "搜索音乐、歌手、专辑")
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        field.onFocusChange = { [weak self] focused in self?.setFocused(focused) }
        field.setAccessibilityLabel(String(localized: "搜索"))

        capsule.addSubview(icon)
        capsule.addSubview(field)
        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor),
            capsule.topAnchor.constraint(equalTo: topAnchor),
            capsule.bottomAnchor.constraint(equalTo: bottomAnchor),
            trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: trailingInset),
            icon.leadingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            field.widthAnchor.constraint(equalToConstant: 168),
            capsule.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: 10),
            field.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            capsule.heightAnchor.constraint(equalToConstant: 25),
        ])
        updateColors(animated: false)

        Task { @MainActor [weak self] in
            guard let keyword = try? await loadKeyword(), !keyword.isEmpty else { return }
            self?.suggestedKeyword = keyword
            self?.applyPlaceholder(showHotSearch: SettingsManager.shared.showHotSearch)
        }
        SettingsManager.shared.$showHotSearch.removeDuplicates()
            .sinkOnMain { [weak self] show in self?.applyPlaceholder(showHotSearch: show) }
            .store(in: &bag)
    }

    private func applyPlaceholder(showHotSearch: Bool) {
        if showHotSearch, let suggestedKeyword {
            field.placeholderString = suggestedKeyword
            placeholderQuery = suggestedKeyword
        } else {
            field.placeholderString = String(localized: "搜索音乐、歌手、专辑")
            placeholderQuery = ""
        }
    }

    /// Ends editing, as a submitted search does.
    func resignFocus() {
        window?.makeFirstResponder(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 10 + 12 + 6 + 168 + 10 + trailingInset, height: 25)
    }

    override func layout() {
        super.layout()
        capsule.layer?.cornerRadius = capsule.bounds.height / 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors(animated: false)
    }

    private func setFocused(_ focused: Bool) {
        guard focused != isFocused else { return }
        isFocused = focused
        updateColors(animated: true)
        onFocusChange?(focused)
    }

    private func updateColors(animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && !MacMotion.reduceMotion ? MacMotion.quick.duration : 0)
        CATransaction.setDisableActions(!animated)
        capsule.layer?.backgroundColor = resolvedCGColor(.primary(0.05))
        capsule.layer?.borderColor = resolvedCGColor(.primary(isFocused ? 0.18 : 0.08))
        CATransaction.commit()
    }

    func controlTextDidChange(_ obj: Notification) {
        onTextChange?(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if let commandHandler, commandHandler(selector) { return true }
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        let query = field.stringValue.trimmingCharacters(in: .whitespaces)
        let effective = query.isEmpty ? placeholderQuery : query
        guard !effective.isEmpty else { return true }
        onSubmit?(effective)
        window?.makeFirstResponder(nil)
        return true
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        setFocused(false)
    }

    override func mouseDown(with event: NSEvent) {
        // A click anywhere on the capsule focuses the field.
        window?.makeFirstResponder(field)
    }
}

/// Reports when the field (through its field editor) gains focus.
private final class FocusReportingTextField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocusChange?(true) }
        return became
    }
}
#endif
