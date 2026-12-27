//
//  MainThreadElementTextCell.swift
//  Primal
//
//  Created by Pavle Stevanović on 11.12.24..
//

import Foundation

import UIKit
import Nantes

class MainThreadElementTextCell: FeedElementBaseCell, RegularFeedElementCell, NoteTranslationCell {
    static var cellID: String { "FeedElementTextCell" }

    var useShortText: Bool { true }

    let selectionTextView = UITextView()
    
    var translationContent: ParsedContent?
    let translateView = NoteTranslateView()
    private lazy var translateContainer: UIView = {
        let container = UIView()
        container.addSubview(translateView)
        translateView.pinToSuperview(edges: .horizontal, padding: 5).pinToSuperview(edges: .vertical)
        return container
    }()
    private lazy var textStack = UIStackView(axis: .vertical, spacing: 4, [selectionTextView, translateContainer])
    private var translationObserver: NSObjectProtocol?
    
    deinit {
        if let translationObserver {
            NotificationCenter.default.removeObserver(translationObserver)
        }
    }

    var heightC: NSLayoutConstraint?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        setup()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func update(_ parsedContent: ParsedContent) {
        translationContent = parsedContent
        NoteTranslationManager.instance.autoTranslateIfNeeded(parsedContent)
        
        let text = NoteTranslationManager.instance.translatedText(for: parsedContent, short: false) ?? parsedContent.attributedText
        selectionTextView.attributedText = text
        translateView.update(for: parsedContent)
        translateContainer.isHidden = translateView.isHidden

        heightC?.isActive = false

        heightC = selectionTextView.heightAnchor.constraint(equalToConstant: text.heightForWidth(UIScreen.main.bounds.width - 24) + 20)
        heightC?.priority = .defaultHigh
        heightC?.isActive = true

        updateTheme()
    }

    override func updateTheme() {
        super.updateTheme()
        translateView.updateTheme()
    }
}

private extension MainThreadElementTextCell {
    func setup() {
        contentContainer.addSubview(textStack)
        textStack
            .pinToSuperview(edges: .horizontal, padding: -5)
            .pinToSuperview(edges: .top, padding: 3)
            .pinToSuperview(edges: .bottom, padding: 0)
        
        translateView.onTap = { [weak self] in
            self?.translationTapped()
        }
        translationObserver = NotificationCenter.default.addObserver(forName: .noteTranslationChanged, object: nil, queue: .main) { [weak self] note in
            self?.refreshTranslation(postID: note.userInfo?["postID"] as? String)
        }

        selectionTextView.backgroundColor = .clear
        selectionTextView.linkTextAttributes = [:]
        selectionTextView.isEditable = false
        selectionTextView.isScrollEnabled = false
        selectionTextView.delegate = self
    }
}

extension MainThreadElementTextCell: UITextViewDelegate {
    @available(iOS 17.0, *)
    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content else { return nil }
        return .init { [weak self] _ in
            self?.delegate?.postCellDidTap(self!, .url(url))
        }
    }

    @available(iOS 17.0, *)
    func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
        guard case .link(let url) = textItem.content else { return .init(menu: defaultMenu) }

        if url.scheme == "hashtag" {
            let hashtag = url.absoluteString.replacing("hashtag://", with: "")
            return UITextItem.MenuConfiguration(preview: .view(HashtagPreviewView(hashtag: hashtag)), menu: .init(children: [
                UIAction(title: "Open \(hashtag) feed", image: UIImage(systemName: "square.stack.fill"), handler: { [weak self] _ in
                    self?.delegate?.postCellDidTap(self!, .url(url))
                }),
                UIAction(title: "Copy hashtag", image: UIImage(named: "MenuCopyText"), handler: { _ in
                    UIPasteboard.general.string = hashtag
                    RootViewController.instance.view?.showToast("Copied!")
                })
            ]))
        }

        if url.scheme == "mention" {
            let mention = url.absoluteString.replacing("mention://", with: "")

            return UITextItem.MenuConfiguration(preview: .view(ProfilePreviewView(pubkey: mention)), menu: .init(children: [
                UIAction(title: "Open profile", image: UIImage(systemName: "person.crop.circle.fill"), handler: { [weak self] _ in
                    self?.delegate?.postCellDidTap(self!, .url(url))
                }),
                UIAction(title: "Copy pubkey", image: UIImage(named: "MenuCopyText"), handler: { _ in
                    UIPasteboard.general.string = bech32_pubkey(mention) ?? mention
                    RootViewController.instance.view?.showToast("Copied!")
                })
            ]))
        }

        if url.scheme == "highlight" {
            return nil
        }

        return .init(preview: .default, menu: defaultMenu)
    }

    func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
        delegate?.postCellDidTap(self, .url(URL))
        return false
    }
}
