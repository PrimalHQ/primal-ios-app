//
//  MainThreadElementTextCell.swift
//  Primal
//
//  Created by Pavle Stevanović on 11.12.24..
//

import Foundation

import UIKit
import Nantes

class MainThreadElementTextCell: FeedElementBaseCell, RegularFeedElementCell {
    static var cellID: String { "FeedElementTextCell" }

    var useShortText: Bool { true }

    private(set) var currentContent: ParsedContent?

    let selectionTextView = UITextView()
    let translateView = NoteTranslateView()
    private let translateContainer = UIView()
    private lazy var stack = UIStackView(arrangedSubviews: [selectionTextView, translateContainer])

    var heightC: NSLayoutConstraint?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        setup()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func update(_ parsedContent: ParsedContent) {
        currentContent = parsedContent
        // May apply a cached translation synchronously; do it before
        // reading the attributed text so the cell renders the right state.
        NoteTranslationManager.instance.autoTranslateIfNeeded(parsedContent)
        selectionTextView.attributedText = parsedContent.attributedText

        heightC?.isActive = false

        heightC = selectionTextView.heightAnchor.constraint(equalToConstant: parsedContent.attributedText.heightForWidth(UIScreen.main.bounds.width - 24) + 20)
        heightC?.priority = .defaultHigh
        heightC?.isActive = true

        translateView.update(with: parsedContent)
        translateContainer.isHidden = translateView.isHidden

        updateTheme()
    }

    override func updateTheme() {
        super.updateTheme()
        translateView.updateTheme()
    }
}

private extension MainThreadElementTextCell {
    func setup() {
        contentContainer.addSubview(stack)
        stack
            .pinToSuperview(edges: .horizontal, padding: -5)
            .pinToSuperview(edges: .top, padding: 3)
            .pinToSuperview(edges: .bottom, padding: -5)
        stack.axis = .vertical
        stack.spacing = 2

        translateContainer.addSubview(translateView)
        translateView
            .pinToSuperview(edges: .leading, padding: 5)
            .pinToSuperview(edges: .trailing)
            .pinToSuperview(edges: .vertical)

        translateView.onTap = { [weak self] in
            guard let self else { return }
            self.delegate?.postCellDidTap(self, .translate)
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
