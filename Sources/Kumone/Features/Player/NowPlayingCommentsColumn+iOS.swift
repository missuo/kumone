#if os(iOS)
import UIKit

/// 歌词 | 评论 above the regular Now Playing page's right column (SwiftUI
/// `RegularColumnSwitch`): two capsule segments on a faint white track.
/// The column under it shows the lyrics, or
/// `SongCommentsViewController(track:style: .embedded)` with `isActive` set
/// while the comments are selected.
final class RegularColumnSwitchView: UIView {
    var selection: RegularColumnPage = .lyrics {
        didSet { if selection != oldValue { updateSelection(animated: true) } }
    }
    /// Called when a tap changes `selection`.
    var onChange: ((RegularColumnPage) -> Void)?

    private let pages: [RegularColumnPage] = [.lyrics, .comments]
    private var buttons: [UIButton] = []
    private let indicator = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.white.withAlphaComponent(0.1)
        indicator.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        indicator.isUserInteractionEnabled = false
        addSubview(indicator)
        let stack = UIStackView()
        stack.spacing = 2
        for page in pages {
            var configuration = UIButton.Configuration.plain()
            configuration.title = page == .lyrics ? String(localized: "歌词") : String(localized: "评论")
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .systemFont(ofSize: 13, weight: .semibold)
                return attributes
            }
            let button = UIButton(configuration: configuration)
            button.addAction(UIAction { [weak self] _ in self?.select(page) }, for: .touchUpInside)
            buttons.append(button)
            stack.addArrangedSubview(button)
        }
        addPinnedSubview(stack, insets: UIEdgeInsets(top: 3, left: 3, bottom: 3, right: 3))
        accessibilityIdentifier = "regularColumnSwitch"
        updateSelection(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func select(_ page: RegularColumnPage) {
        guard page != selection else { return }
        selection = page
        onChange?(page)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        placeIndicator()
    }

    private func placeIndicator() {
        guard let index = pages.firstIndex(of: selection), buttons.indices.contains(index) else { return }
        let button = buttons[index]
        indicator.frame = button.convert(button.bounds, to: self)
        indicator.layer.cornerRadius = indicator.bounds.height / 2
    }

    private func updateSelection(animated: Bool) {
        for (page, button) in zip(pages, buttons) {
            let selected = page == selection
            button.configuration?.baseForegroundColor = UIColor.white.withAlphaComponent(selected ? 0.95 : 0.55)
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        guard animated, window != nil, !UIAccessibility.isReduceMotionEnabled else {
            setNeedsLayout()
            return
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseInOut) {
            self.placeIndicator()
        }
    }
}
#endif
