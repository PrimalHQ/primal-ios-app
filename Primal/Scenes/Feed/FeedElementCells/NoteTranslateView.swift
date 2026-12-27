//
//  NoteTranslateView.swift
//  Primal

import UIKit

final class NoteTranslateView: UIView {
    var onTap: (() -> Void)?
    
    private let statusLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var stack = UIStackView(axis: .horizontal, spacing: 6, [spinner, statusLabel, actionButton, UIView()])
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        addSubview(stack)
        stack.pinToSuperview()
        stack.alignment = .center
        
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        actionButton.addAction(.init(handler: { [weak self] _ in
            self?.onTap?()
        }), for: .touchUpInside)
        
        constrainToSize(height: 26)
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    
    func update(for content: ParsedContent) {
        let manager = NoteTranslationManager.instance
        guard manager.shouldShowControl(for: content) else {
            isHidden = true
            spinner.stopAnimating()
            return
        }
        isHidden = false
        spinner.stopAnimating()
        spinner.isHidden = true
        statusLabel.isHidden = true
        actionButton.isHidden = false
        
        switch manager.state(for: content) {
        case .none:
            actionButton.setTitle("Translate", for: .normal)
        case .loading:
            spinner.isHidden = false
            spinner.startAnimating()
            statusLabel.isHidden = false
            statusLabel.text = "Translating..."
            actionButton.isHidden = true
        case .translated:
            statusLabel.isHidden = false
            if let source = manager.sourceLanguage(for: content), source != NoteTranslationSettings.targetLanguage {
                statusLabel.text = "Translated from \(NoteTranslationSettings.languageName(source))"
            } else {
                statusLabel.text = "Translated"
            }
            actionButton.setTitle("Show original", for: .normal)
        case .showingOriginal:
            actionButton.setTitle("Show translation", for: .normal)
        case .failed:
            statusLabel.isHidden = false
            statusLabel.text = "Translation failed"
            actionButton.setTitle("Retry", for: .normal)
        case .sameLanguage:
            statusLabel.isHidden = false
            statusLabel.text = "Already in your language"
            actionButton.isHidden = true
        }
        
        updateTheme()
    }
    
    func updateTheme() {
        let font = UIFont.appFont(withSize: 14, weight: .regular)
        statusLabel.font = font
        statusLabel.textColor = .foreground3
        actionButton.titleLabel?.font = font
        actionButton.setTitleColor(.accent2, for: .normal)
        spinner.color = .foreground3
    }
}

// Shared by the text cells so they all refresh the same way
protocol NoteTranslationCell: UITableViewCell {
    var translationContent: ParsedContent? { get set }
    var translateView: NoteTranslateView { get }
    func update(_ content: ParsedContent)
}

extension NoteTranslationCell {
    func translationTapped() {
        guard let translationContent else { return }
        NoteTranslationManager.instance.tapped(translationContent)
    }
    
    func refreshTranslation(postID: String?) {
        guard let translationContent else { return }
        if let postID, postID != translationContent.post.id { return }
        
        update(translationContent)
        
        var view = superview
        while view != nil, !(view is UITableView) {
            view = view?.superview
        }
        if let table = view as? UITableView {
            UIView.performWithoutAnimation {
                table.beginUpdates()
                table.endUpdates()
            }
        }
    }
}
