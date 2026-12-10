#if os(iOS)
import UIKit

/// First launch: two random arithmetic questions, both required, before the
/// app can be used (port of `UpstreamSetupView`).
final class UpstreamSetupViewController: UIViewController, UITextFieldDelegate {
    private let questions = Upstream.drawQuestions()
    private let apiField = UITextField()
    private let cdnField = UITextField()
    private let apiMark = UIImageView()
    private let cdnMark = UIImageView()
    private let startButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let title = UILabel()
        title.text = String(localized: "开始之前")
        title.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .largeTitle).pointSize, weight: .bold)
        title.textAlignment = .center
        title.accessibilityTraits = .header
        let subtitle = UILabel()
        subtitle.text = String(localized: "先做两道算术题，答对才能开始使用。")
        subtitle.font = .preferredFont(forTextStyle: .callout)
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = .secondaryLabel
        subtitle.textAlignment = .center
        subtitle.numberOfLines = 0
        let header = UIStackView(arrangedSubviews: [title, subtitle])
        header.axis = .vertical
        header.spacing = 8

        let rows = UIStackView(arrangedSubviews: [row(questions.api, apiField, apiMark), row(questions.cdn, cdnField, cdnMark)])
        rows.axis = .vertical
        rows.spacing = 16

        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = NativeTheme.accent
        configuration.buttonSize = .large
        configuration.attributedTitle = AttributedString(String(localized: "开始使用"), attributes: .init([
            .font: UIFont.preferredFont(forTextStyle: .headline),
        ]))
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
        startButton.configuration = configuration
        startButton.addAction(UIAction { [weak self] _ in self?.finish() }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [header, rows, startButton])
        stack.axis = .vertical
        stack.spacing = 28
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        // Centred in what the keyboard leaves visible.
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        scroll.addSubview(stack)
        let frame = scroll.frameLayoutGuide, content = scroll.contentLayoutGuide
        let width = stack.widthAnchor.constraint(equalToConstant: 420 - 64)
        width.priority = .defaultHigh
        // The page's height unless the content needs more (then it scrolls).
        let tight = content.heightAnchor.constraint(equalTo: frame.heightAnchor)
        tight.priority = UILayoutPriority(230)
        // Hug the content: without this the stack stretches to the page.
        let hug = stack.heightAnchor.constraint(equalToConstant: 0)
        hug.priority = UILayoutPriority(240)
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),
            content.heightAnchor.constraint(greaterThanOrEqualTo: frame.heightAnchor),
            tight, hug,
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: 32),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 32),
            width,
        ])
        update()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        apiField.becomeFirstResponder()
    }

    private func row(_ question: Upstream.Question, _ field: UITextField, _ mark: UIImageView) -> UIView {
        let prompt = UILabel()
        prompt.text = question.prompt
        prompt.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .title2).pointSize, weight: .semibold)
        prompt.adjustsFontSizeToFitWidth = true
        prompt.minimumScaleFactor = 0.6
        field.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .title3).pointSize, weight: .regular)
        field.textAlignment = .center
        field.borderStyle = .roundedRect
        field.keyboardType = .numberPad
        field.delegate = self
        field.accessibilityLabel = question.prompt
        field.addAction(UIAction { [weak self] _ in self?.update() }, for: .editingChanged)
        field.widthAnchor.constraint(equalToConstant: 96).isActive = true
        mark.preferredSymbolConfiguration = .init(font: .preferredFont(forTextStyle: .title3))
        mark.isAccessibilityElement = false
        mark.setContentHuggingPriority(.required, for: .horizontal)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [prompt, spacer, field, mark])
        row.alignment = .center
        row.spacing = 12
        return row
    }

    private var apiCorrect: Bool { questions.api.accepts(apiField.text ?? "") }
    private var cdnCorrect: Bool { questions.cdn.accepts(cdnField.text ?? "") }

    private func update() {
        for (mark, correct) in [(apiMark, apiCorrect), (cdnMark, cdnCorrect)] {
            mark.image = UIImage(systemName: correct ? "checkmark.circle.fill" : "circle")
            mark.tintColor = correct ? .systemGreen : .secondaryLabel
        }
        startButton.isEnabled = apiCorrect && cdnCorrect
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === apiField { cdnField.becomeFirstResponder() } else { textField.resignFirstResponder() }
        return true
    }

    private func finish() {
        guard apiCorrect, cdnCorrect,
              let api = Int((apiField.text ?? "").trimmingCharacters(in: .whitespaces)),
              let cdn = Int((cdnField.text ?? "").trimmingCharacters(in: .whitespaces)) else { return }
        view.endEditing(true)
        Upstream.configure(.init(api: api, cdn: cdn))
    }
}
#endif
