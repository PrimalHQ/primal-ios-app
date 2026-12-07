//
//  NoteTranslateView.swift
//  Primal
//
//  The Translate / Show original row shown under note text in feed and
//  thread cells. Renders ParsedContent.translationState; taps are routed
//  through the cell delegate by the owning cell.
//

import UIKit

final class NoteTranslateView: UIView {
    /// Called when the user taps Translate / Show original / Retry.
    var onTap: (() -> Void)?

    private let statusLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var stack = UIStackView(arrangedSubviews: [statusLabel, actionButton, spinner, UIView()])

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(with content: ParsedContent) {
        guard content.shouldShowTranslationControl else {
            isHidden = true
            spinner.stopAnimating()
            return
        }
        isHidden = false

        switch content.translationState {
        case .original:
            statusLabel.isHidden = true
            spinner.stopAnimating()
            actionButton.isHidden = false
            actionButton.setTitle("Translate", for: .normal)
        case .translating:
            statusLabel.isHidden = false
            statusLabel.text = "Translating…"
            spinner.startAnimating()
            actionButton.isHidden = true
        case .translated(let sourceLanguage):
            spinner.stopAnimating()
            statusLabel.isHidden = false
            if let sourceLanguage,
               let name = Locale.current.localizedString(forLanguageCode: sourceLanguage) {
                statusLabel.text = "Translated from \(name)"
            } else {
                statusLabel.text = "Translated"
            }
            actionButton.isHidden = false
            actionButton.setTitle("Show original", for: .normal)
        case .failed:
            spinner.stopAnimating()
            statusLabel.isHidden = false
            statusLabel.text = "Couldn't translate"
            actionButton.isHidden = false
            actionButton.setTitle("Retry", for: .normal)
        }
        updateTheme()
    }

    func updateTheme() {
        statusLabel.textColor = .foreground3
        statusLabel.font = .appFont(withSize: 14, weight: .regular)
        actionButton.setTitleColor(.accent2, for: .normal)
        actionButton.titleLabel?.font = .appFont(withSize: 14, weight: .regular)
        spinner.color = .foreground3
    }
}

private extension NoteTranslateView {
    func setup() {
        addSubview(stack)
        stack.pinToSuperview(edges: [.horizontal, .vertical])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8

        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        spinner.setContentCompressionResistancePriority(.required, for: .horizontal)

        constrainToSize(height: 24)

        actionButton.addAction(.init(handler: { [weak self] _ in
            self?.onTap?()
        }), for: .touchUpInside)

        updateTheme()
    }
}
