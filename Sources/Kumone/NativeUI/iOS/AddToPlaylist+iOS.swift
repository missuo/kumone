#if os(iOS)
// `AddToPlaylistController` (iOS) — the 收藏到歌单 sheet: the account's own
// playlists (36pt cover, name, 首 count, a spinner on the one being added
// to) or 还没有创建歌单, a 新建歌单 field with 创建并收藏, and the error line.
// A medium/large sheet with 取消.
//
//     AddToPlaylistController.present(tracks: [track], from: someViewController)
import Combine
import UIKit

final class AddToPlaylistController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    private let model: AddToPlaylistModel
    private let table = UITableView(frame: .zero, style: .insetGrouped)
    private let statusLabel = UILabel()
    private let nameField = UITextField()
    private let createButton = UIButton(type: .system)
    private let emptyView = UIStackView()
    private var playlists: [PlaylistSummary] = []
    private var bag = CancellableBag()

    static func present(tracks: [Track], from presenter: UIViewController,
                        style: UIUserInterfaceStyle = .unspecified) {
        guard !tracks.isEmpty else { return }
        let navigation = UINavigationController(rootViewController: AddToPlaylistController(tracks: tracks))
        navigation.overrideUserInterfaceStyle = style
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        presenter.topmostPresented.present(navigation, animated: true)
    }

    init(tracks: [Track]) {
        model = AddToPlaylistModel(tracks: tracks)
        super.init(nibName: nil, bundle: nil)
        model.onChange = { [weak self] in self?.refresh() }
        model.dismiss = { [weak self] in self?.navigationController?.dismiss(animated: true) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "收藏到歌单")
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.navigationController?.dismiss(animated: true)
        })

        table.dataSource = self
        table.delegate = self
        table.register(PlaylistPickCell.self, forCellReuseIdentifier: PlaylistPickCell.identifier)
        table.rowHeight = 52
        table.keyboardDismissMode = .interactive
        table.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        statusLabel.numberOfLines = 0
        statusLabel.accessibilityIdentifier = "addToPlaylistStatus"
        statusLabel.isHidden = true

        let emptyIcon = UIImageView(image: UIImage(systemName: "music.note.list",
                                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 40)))
        emptyIcon.tintColor = .tertiaryLabel
        let emptyTitle = UILabel()
        emptyTitle.text = String(localized: "还没有创建歌单")
        emptyTitle.font = .preferredFont(forTextStyle: .headline)
        emptyView.addArrangedSubview(emptyIcon)
        emptyView.addArrangedSubview(emptyTitle)
        emptyView.axis = .vertical
        emptyView.alignment = .center
        emptyView.spacing = 12

        nameField.placeholder = String(localized: "新建歌单")
        nameField.borderStyle = .roundedRect
        nameField.returnKeyType = .done
        nameField.delegate = self
        nameField.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .editingChanged)
        var config = UIButton.Configuration.filled()
        config.title = String(localized: "创建并收藏")
        config.baseBackgroundColor = NativeTheme.accent
        config.cornerStyle = .medium
        createButton.configuration = config
        createButton.addAction(UIAction { [weak self] _ in self?.create() }, for: .touchUpInside)
        createButton.setContentHuggingPriority(.required, for: .horizontal)
        createButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let createRow = UIStackView(arrangedSubviews: [nameField, createButton])
        createRow.spacing = 8
        createRow.alignment = .center
        let bottom = UIStackView(arrangedSubviews: [statusLabel, createRow])
        bottom.axis = .vertical
        bottom.spacing = 8
        bottom.translatesAutoresizingMaskIntoConstraints = false
        bottom.isLayoutMarginsRelativeArrangement = true
        bottom.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)

        view.addSubview(table)
        view.addSubview(bottom)
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyView)
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: view.topAnchor),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: bottom.topAnchor),
            bottom.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            emptyView.centerXAnchor.constraint(equalTo: table.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: table.centerYAnchor),
        ])

        AccountStore.shared.$userPlaylists
            .sinkOnMain { [weak self] _ in DispatchQueue.main.async { self?.reloadPlaylists() } }
            .store(in: &bag)
        reloadPlaylists()
        refresh()
    }

    private func reloadPlaylists() {
        playlists = model.playlists
        table.reloadData()
        emptyView.isHidden = !playlists.isEmpty
    }

    private func refresh() {
        statusLabel.text = model.statusMessage
        statusLabel.isHidden = model.statusMessage == nil
        createButton.isEnabled = !model.isBusy
            && !(nameField.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        for cell in table.visibleCells {
            guard let cell = cell as? PlaylistPickCell, let indexPath = table.indexPath(for: cell) else { continue }
            cell.setBusy(playlists[indexPath.row].id == model.busyPlaylistID, enabled: !model.isBusy)
        }
    }

    private func create() {
        nameField.resignFirstResponder()
        model.createAndAdd(name: nameField.text ?? "")
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if createButton.isEnabled { create() }
        return true
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { playlists.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: PlaylistPickCell.identifier, for: indexPath)
        if let cell = cell as? PlaylistPickCell {
            let playlist = playlists[indexPath.row]
            cell.show(playlist)
            cell.setBusy(playlist.id == model.busyPlaylistID, enabled: !model.isBusy)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        model.add(to: playlists[indexPath.row])
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool { !model.isBusy }
}

private final class PlaylistPickCell: UITableViewCell {
    static let identifier = "PlaylistPickCell"
    private let cover = ArtworkImageView()
    private let nameLabel = UILabel()
    private let countLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        cover.shape = .rounded(6)
        cover.placeholderSymbolPointSize = 14
        cover.animatesReveal = false
        nameLabel.font = .systemFont(ofSize: 13, weight: .medium)
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabel
        spinner.hidesWhenStopped = true
        let labels = UIStackView(arrangedSubviews: [nameLabel, countLabel])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [cover, labels, spinner])
        row.spacing = 10
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: 36),
            cover.heightAnchor.constraint(equalToConstant: 36),
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ playlist: PlaylistSummary) {
        nameLabel.text = playlist.name
        countLabel.text = String(localized: "\(playlist.trackCount) 首")
        cover.setURL(playlist.coverURL?.resizedImageURL(80))
        accessibilityLabel = "\(playlist.name)，\(countLabel.text ?? "")"
    }

    func setBusy(_ busy: Bool, enabled: Bool) {
        busy ? spinner.startAnimating() : spinner.stopAnimating()
        contentView.alpha = enabled || busy ? 1 : 0.5
    }
}
#endif
