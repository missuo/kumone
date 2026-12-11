#if os(iOS)
import Combine
import UIKit

// `SettingsListController`: an inset-grouped `UICollectionView` list built
// from plain row descriptions, the UIKit counterpart of a SwiftUI grouped
// `Form`. Subclasses return their sections from `makeSections()` and call
// `setNeedsRowsUpdate()` whenever state they show changes; the controller
// diffs the rows (by id) and reconfigures only the rows whose displayed
// content (`SettingsRow.signature`) changed, so a slider tick or a toggle
// never reloads the whole list.

/// One row of a settings list.
struct SettingsRow {
    enum Kind {
        /// A switch on the trailing edge.
        case toggle(isOn: Bool, action: (Bool) -> Void)
        /// A pull-down menu showing the selected option's title.
        case menu(value: String, options: [SettingsMenuOption])
        /// A tappable row with a disclosure chevron.
        case navigation(value: String?, action: () -> Void)
        /// A tappable text row (`role` colours it), optionally busy.
        case button(destructive: Bool, busy: Bool, action: () -> Void)
        /// Title on the leading edge, value on the trailing edge.
        case value(String)
        /// A secondary caption row (`.font(.caption)` text in a Form).
        case caption(color: UIColor)
        /// A custom view (sliders, previews, bars). `make` builds the view
        /// once per cell; `update` refreshes it in place.
        case custom(reuseKey: String, make: () -> UIView, update: (UIView) -> Void)
    }

    let id: String
    var title: String
    var subtitle: String?
    var subtitleColor: UIColor = .secondaryLabel
    var image: String?
    var imageTint: UIColor?
    var titleColor: UIColor?
    var isEnabled = true
    var kind: Kind
    /// Swipe-to-delete action (custom sources).
    var deleteAction: (() -> Void)?
    /// Shows a drag handle; the list's `didReorder` decides what it means.
    var reorderable = false
    /// Tapping the row (outside its control) runs this; toggle rows then
    /// also show an ⓘ detail button.
    var tapAction: (() -> Void)?
    /// A `.button` row that opens this menu instead of running its action
    /// (导入音源's 从文件/链接/粘贴), looking like any other button row.
    var menu: UIMenu?
    /// No cell background or separator (the version footer).
    var plainBackground = false
    var accessibilityIdentifier: String?
    var accessibilityValue: String?
    /// Anything else the row shows that is not in its title/subtitle/kind
    /// values (e.g. a custom view's state), so changes reconfigure it.
    var extraSignature: String = ""

    init(id: String, title: String, subtitle: String? = nil, kind: Kind) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
    }

    /// What the row displays; a change reconfigures the cell.
    var signature: String {
        var parts = [title, subtitle ?? "", image ?? "", "\(isEnabled)", "\(reorderable)", "\(tapAction != nil)", "\(menu != nil)",
                     "\(subtitleColor.hashValue)", "\(titleColor?.hashValue ?? 0)",
                     accessibilityValue ?? "", extraSignature]
        switch kind {
        case .toggle(let isOn, _): parts.append("t\(isOn)")
        case .menu(let value, let options):
            parts.append("m\(value)|" + options.map { "\($0.title)\($0.isSelected)" }.joined(separator: ","))
        case .navigation(let value, _): parts.append("n\(value ?? "")")
        case .button(let destructive, let busy, _): parts.append("b\(destructive)\(busy)")
        case .value(let value): parts.append("v\(value)")
        case .caption(let color): parts.append("c\(color.hashValue)")
        case .custom(let key, _, _): parts.append("x\(key)")
        }
        return parts.joined(separator: "\u{1}")
    }

    var isSelectable: Bool {
        if menu != nil { return false } // the row's own button takes the tap
        if tapAction != nil { return true }
        guard isEnabled else { return false }
        switch kind {
        case .navigation, .button: return true
        default: return false
        }
    }
}

struct SettingsMenuOption {
    let title: String
    let isSelected: Bool
    let action: () -> Void
}

struct SettingsSection {
    let id: String
    var header: String?
    var footer: String?
    var rows: [SettingsRow]
}

class SettingsListController: UIViewController, UICollectionViewDelegate {
    private(set) var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<String, String>!
    private var sections: [SettingsSection] = []
    private var rowsByID: [String: SettingsRow] = [:]
    private var signatures: [String: String] = [:]
    private var updateScheduled = false
    var bag = CancellableBag()

    /// Subclasses build the list here.
    func makeSections() -> [SettingsSection] { [] }

    /// Called after the user dragged a reorderable row from `from` to `to`
    /// (offsets within `section`).
    func didReorder(section: String, from: Int, to: Int) {}

    override func viewDidLoad() {
        super.viewDidLoad()
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.headerMode = .supplementary
        configuration.footerMode = .supplementary
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, let id = dataSource.itemIdentifier(for: indexPath),
                  let delete = rowsByID[id]?.deleteAction else { return nil }
            let action = UIContextualAction(style: .destructive, title: String(localized: "删除")) { _, _, done in
                delete()
                done(true)
            }
            return UISwipeActionsConfiguration(actions: [action])
        }
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .onDrag
        view.addSubview(collectionView)
        adoptContentScrollView(collectionView)
        configureDataSource()
        applyRows(animated: false)
    }

    /// Coalesces to one rebuild per main-queue turn.
    func setNeedsRowsUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            updateScheduled = false
            applyRows(animated: view.window != nil)
        }
    }

    func row(withID id: String) -> SettingsRow? { rowsByID[id] }

    #if DEBUG
    func debugIndexPath(for id: String) -> IndexPath? { dataSource.indexPath(for: id) }
    #endif

    private func applyRows(animated: Bool) {
        guard dataSource != nil else { return }
        let newSections = makeSections()
        var newRows: [String: SettingsRow] = [:]
        var snapshot = NSDiffableDataSourceSnapshot<String, String>()
        for section in newSections {
            snapshot.appendSections([section.id])
            snapshot.appendItems(section.rows.map(\.id), toSection: section.id)
            for row in section.rows { newRows[row.id] = row }
        }
        var changed: [String] = []
        for (id, row) in newRows where signatures[id] != nil && signatures[id] != row.signature {
            changed.append(id)
        }
        let old = dataSource.snapshot()
        let existing = Set(old.itemIdentifiers)
        let toReconfigure = changed.filter { existing.contains($0) }
        sections = newSections
        rowsByID = newRows
        signatures = newRows.mapValues(\.signature)
        // A switch the user flipped whose setting did not follow.
        var reconfigure = Set(toReconfigure)
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let cell = collectionView.cellForItem(at: indexPath) as? SettingsToggleCell,
                  let id = dataSource.itemIdentifier(for: indexPath), existing.contains(id),
                  case .toggle(let isOn, _)? = newRows[id]?.kind, cell.isOn != isOn else { continue }
            reconfigure.insert(id)
        }
        if !reconfigure.isEmpty { snapshot.reconfigureItems(Array(reconfigure)) }
        // Headers/footers are supplementary views: reload the sections
        // whose text changed (rare: a footer that appears with a message).
        let existingSections = Set(old.sectionIdentifiers)
        let changedSections = newSections.filter { section in
            guard existingSections.contains(section.id), let before = sectionsBefore[section.id] else { return false }
            return before.header != section.header || before.footer != section.footer
        }.map(\.id)
        if !changedSections.isEmpty { snapshot.reloadSections(changedSections) }
        sectionsBefore = Dictionary(uniqueKeysWithValues: newSections.map { ($0.id, $0) })
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    private var sectionsBefore: [String: SettingsSection] = [:]

    private func configureDataSource() {
        let plain = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            guard let self, let row = rowsByID[id] else { return }
            Self.configurePlain(cell, row)
        }
        let toggle = UICollectionView.CellRegistration<SettingsToggleCell, String> { [weak self] cell, _, id in
            guard let self, let row = rowsByID[id] else { return }
            cell.configure(row)
            cell.onToggled = { [weak self] in self?.setNeedsRowsUpdate() }
        }
        let menu = UICollectionView.CellRegistration<SettingsMenuCell, String> { [weak self] cell, _, id in
            guard let self, let row = rowsByID[id] else { return }
            cell.configure(row)
        }
        let custom = UICollectionView.CellRegistration<SettingsCustomCell, String> { [weak self] cell, _, id in
            guard let self, let row = rowsByID[id] else { return }
            cell.configure(row)
        }
        let menuButton = UICollectionView.CellRegistration<SettingsMenuButtonCell, String> { [weak self] cell, _, id in
            guard let self, let row = rowsByID[id] else { return }
            cell.configure(row)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, id in
            let row = self?.rowsByID[id]
            if row?.menu != nil {
                return collectionView.dequeueConfiguredReusableCell(using: menuButton, for: indexPath, item: id)
            }
            switch row?.kind {
            case .toggle: return collectionView.dequeueConfiguredReusableCell(using: toggle, for: indexPath, item: id)
            case .menu: return collectionView.dequeueConfiguredReusableCell(using: menu, for: indexPath, item: id)
            case .custom: return collectionView.dequeueConfiguredReusableCell(using: custom, for: indexPath, item: id)
            default: return collectionView.dequeueConfiguredReusableCell(using: plain, for: indexPath, item: id)
            }
        }

        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] cell, _, indexPath in
            var content = UIListContentConfiguration.groupedHeader()
            content.text = self?.section(at: indexPath.section)?.header
            cell.contentConfiguration = content
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { [weak self] cell, _, indexPath in
            var content = UIListContentConfiguration.groupedFooter()
            content.text = self?.section(at: indexPath.section)?.footer
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(
                using: kind == UICollectionView.elementKindSectionHeader ? header : footer, for: indexPath)
        }

        dataSource.reorderingHandlers.canReorderItem = { [weak self] id in self?.rowsByID[id]?.reorderable ?? false }
        dataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            guard let self else { return }
            for sectionTransaction in transaction.sectionTransactions {
                let before = sectionTransaction.initialSnapshot.items
                let after = sectionTransaction.finalSnapshot.items
                guard before != after else { continue }
                var removed: Int?
                var inserted: Int?
                for change in sectionTransaction.difference {
                    switch change {
                    case .remove(let offset, _, _): removed = offset
                    case .insert(let offset, _, _): inserted = offset
                    }
                }
                if let from = removed, let to = inserted {
                    didReorder(section: sectionTransaction.sectionIdentifier, from: from, to: to)
                }
            }
        }
    }

    private func section(at index: Int) -> SettingsSection? {
        let ids = dataSource.snapshot().sectionIdentifiers
        guard ids.indices.contains(index) else { return nil }
        return sections.first { $0.id == ids[index] }
    }

    static func configurePlain(_ cell: UICollectionViewListCell, _ row: SettingsRow) {
        var content = UIListContentConfiguration.valueCell()
        content.text = row.title
        content.secondaryText = nil
        content.textProperties.color = row.titleColor ?? .label
        content.secondaryTextProperties.color = .secondaryLabel
        if let image = row.image {
            content.image = UIImage(systemName: image)
            content.imageProperties.tintColor = row.imageTint ?? NativeTheme.accent
        }
        var accessories: [UICellAccessory] = []
        switch row.kind {
        case .navigation(let value, _):
            content.secondaryText = value
            accessories = [.disclosureIndicator()]
            if let subtitle = row.subtitle {
                content = Self.subtitleContent(row, base: content)
                content.secondaryText = subtitle
                content.secondaryTextProperties.color = row.subtitleColor
                if let value { accessories.insert(.label(text: value), at: 0) }
            }
        case .button(let destructive, let busy, _):
            content = UIListContentConfiguration.cell()
            content.text = row.title
            content.textProperties.color = row.isEnabled
                ? (row.titleColor ?? (destructive ? .systemRed : NativeTheme.accent)) : .tertiaryLabel
            if let image = row.image {
                content.image = UIImage(systemName: image)
                content.imageProperties.tintColor = row.isEnabled ? (destructive ? .systemRed : NativeTheme.accent) : .tertiaryLabel
            }
            if busy {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                accessories = [.customView(configuration: .init(customView: spinner, placement: .trailing()))]
            }
        case .value(let value):
            content.secondaryText = value
            content.secondaryTextProperties.font = .monospacedDigitSystemFont(
                ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        case .caption(let color):
            content = UIListContentConfiguration.cell()
            content.text = row.title
            content.textProperties.font = .preferredFont(forTextStyle: .caption1)
            content.textProperties.color = color
            content.directionalLayoutMargins.top = 8
            content.directionalLayoutMargins.bottom = 8
        default:
            if row.subtitle != nil { content = subtitleContent(row, base: content) }
        }
        cell.contentConfiguration = content
        cell.accessories = accessories
        cell.accessibilityIdentifier = row.accessibilityIdentifier
        cell.accessibilityValue = row.accessibilityValue
        cell.accessibilityTraits = row.isSelectable ? .button : .staticText
        if !row.isEnabled, case .navigation = row.kind { cell.contentView.alpha = 0.5 } else { cell.contentView.alpha = 1 }
    }

    /// Title over a caption-sized subtitle (`VStack { Text; Text.caption }`).
    static func subtitleContent(_ row: SettingsRow, base: UIListContentConfiguration) -> UIListContentConfiguration {
        var content = UIListContentConfiguration.subtitleCell()
        content.text = row.title
        content.textProperties.color = row.titleColor ?? .label
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.secondaryText = row.subtitle
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
        content.secondaryTextProperties.color = row.subtitleColor
        content.textToSecondaryTextVerticalPadding = 4
        content.image = base.image
        content.imageProperties = base.imageProperties
        return content
    }

    // MARK: UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath).flatMap { rowsByID[$0] }?.isSelectable ?? false
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath).flatMap { rowsByID[$0] }?.isSelectable ?? false
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource.itemIdentifier(for: indexPath), let row = rowsByID[id] else { return }
        if let tap = row.tapAction { tap(); return }
        guard row.isEnabled else { return }
        switch row.kind {
        case .navigation(_, let action): action()
        case .button(_, let busy, let action): if !busy { action() }
        default: break
        }
    }

    /// Keeps a dragged row among the reorderable rows of its own section.
    func collectionView(_ collectionView: UICollectionView,
                        targetIndexPathForMoveOfItemFromOriginalIndexPath originalIndexPath: IndexPath,
                        atCurrentIndexPath currentIndexPath: IndexPath,
                        toProposedIndexPath proposedIndexPath: IndexPath) -> IndexPath {
        let snapshot = dataSource.snapshot()
        let sectionIDs = snapshot.sectionIdentifiers
        guard sectionIDs.indices.contains(originalIndexPath.section) else { return originalIndexPath }
        let items = snapshot.itemIdentifiers(inSection: sectionIDs[originalIndexPath.section])
        let reorderable = items.indices.filter { rowsByID[items[$0]]?.reorderable == true }
        guard let first = reorderable.first, let last = reorderable.last else { return originalIndexPath }
        guard proposedIndexPath.section == originalIndexPath.section else {
            return IndexPath(item: proposedIndexPath.section < originalIndexPath.section ? first : last,
                             section: originalIndexPath.section)
        }
        return IndexPath(item: min(max(proposedIndexPath.item, first), last), section: originalIndexPath.section)
    }
}

// MARK: - Cells

/// A row with a persistent `UISwitch`, so toggling animates instead of the
/// switch being replaced on reconfigure.
final class SettingsToggleCell: UICollectionViewListCell {
    private let toggle = UISwitch()
    private var action: ((Bool) -> Void)?
    /// Lets the list re-check the switch against the model after a flip
    /// (a setting that refuses or changes asynchronously snaps back).
    var onToggled: (() -> Void)?
    var isOn: Bool { toggle.isOn }

    override init(frame: CGRect) {
        super.init(frame: frame)
        toggle.onTintColor = NativeTheme.accent
        toggle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            action?(toggle.isOn)
            onToggled?()
        }, for: .valueChanged)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ row: SettingsRow) {
        guard case .toggle(let isOn, let action) = row.kind else { return }
        self.action = action
        var content = row.subtitle == nil ? UIListContentConfiguration.cell()
            : SettingsListController.subtitleContent(row, base: .cell())
        content.text = row.title
        content.textProperties.color = row.isEnabled ? (row.titleColor ?? .label) : .secondaryLabel
        if let image = row.image {
            content.image = UIImage(systemName: image)
            content.imageProperties.tintColor = row.imageTint ?? NativeTheme.accent
        }
        contentConfiguration = content
        if toggle.isOn != isOn { toggle.setOn(isOn, animated: window != nil) }
        toggle.isEnabled = row.isEnabled
        toggle.accessibilityLabel = row.title
        toggle.accessibilityHint = row.subtitle
        var accessories: [UICellAccessory] = [
            .customView(configuration: .init(customView: toggle, placement: .trailing(), reservedLayoutWidth: .actual)),
        ]
        if let tap = row.tapAction {
            accessories.insert(.detail(displayed: .always, actionHandler: tap), at: 0)
        }
        if row.reorderable { accessories.append(.reorder(displayed: .always)) }
        self.accessories = accessories
        accessibilityIdentifier = row.accessibilityIdentifier
    }
}

/// A row whose trailing button opens a menu of options (a SwiftUI `Picker`
/// in a Form: the selected value with up/down chevrons).
final class SettingsMenuCell: UICollectionViewListCell {
    private let button = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        button.showsMenuAsPrimaryAction = true
        button.contentHorizontalAlignment = .trailing
        button.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ row: SettingsRow) {
        guard case .menu(let value, let options) = row.kind else { return }
        var content = UIListContentConfiguration.cell()
        content.text = row.title
        content.textProperties.color = row.isEnabled ? .label : .secondaryLabel
        contentConfiguration = content

        var configuration = UIButton.Configuration.plain()
        configuration.title = value
        configuration.image = UIImage(systemName: "chevron.up.chevron.down",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 5
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 0)
        configuration.titleLineBreakMode = .byTruncatingTail
        button.configuration = configuration
        button.isEnabled = row.isEnabled
        button.menu = UIMenu(children: options.map { option in
            UIAction(title: option.title, state: option.isSelected ? .on : .off) { _ in option.action() }
        })
        button.accessibilityLabel = row.title
        button.accessibilityValue = value
        // Its own width, up to most of the row (a long value truncates).
        let fitting = button.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 44))
        let limit = max(120, (bounds.width > 0 ? bounds.width : 320) * 0.6)
        button.frame.size = CGSize(width: min(fitting.width, limit), height: max(fitting.height, 32))
        accessories = [.customView(configuration: .init(customView: button, placement: .trailing(),
                                                        reservedLayoutWidth: .actual,
                                                        maintainsFixedSize: true))]
        accessibilityIdentifier = row.accessibilityIdentifier
    }
}

/// A `.button` row that opens `row.menu`: the plain button-row look, with a
/// clear full-row button on top that presents the menu from the row.
final class SettingsMenuButtonCell: UICollectionViewListCell {
    private let button = UIButton(type: .custom)

    override init(frame: CGRect) {
        super.init(frame: frame)
        button.showsMenuAsPrimaryAction = true
        button.configurationUpdateHandler = { [weak self] button in
            self?.isHighlighted = button.isHighlighted || button.isSelected
        }
        // On the cell itself: setting a content configuration swaps out
        // `contentView`, which would take the button with it.
        addPinnedSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ row: SettingsRow) {
        SettingsListController.configurePlain(self, row)
        button.menu = row.menu
        button.isEnabled = row.isEnabled
        button.accessibilityLabel = row.title
        button.accessibilityIdentifier = row.accessibilityIdentifier
        accessibilityIdentifier = nil
        bringSubviewToFront(button)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bringSubviewToFront(button)
    }

    // The button, not the cell (a list cell is an element of its own), is
    // what VoiceOver and UI tests reach, so activating it opens the menu.
    override var isAccessibilityElement: Bool {
        get { false }
        set {}
    }

    override var accessibilityElements: [Any]? {
        get { [button] }
        set {}
    }
}

/// Hosts a row's custom view, built once per reuse key.
final class SettingsCustomCell: UICollectionViewListCell {
    private var hosted: UIView?
    private var reuseKey: String?

    func configure(_ row: SettingsRow) {
        guard case .custom(let key, let make, let update) = row.kind else { return }
        if reuseKey != key || hosted == nil {
            hosted?.removeFromSuperview()
            let view = make()
            contentView.addPinnedSubview(view, to: contentView.layoutMarginsGuide)
            hosted = view
            reuseKey = key
        }
        if let hosted { update(hosted) }
        accessories = []
        backgroundConfiguration = row.plainBackground ? .clear() : .listGroupedCell()
        accessibilityIdentifier = row.accessibilityIdentifier
    }
}
#endif
