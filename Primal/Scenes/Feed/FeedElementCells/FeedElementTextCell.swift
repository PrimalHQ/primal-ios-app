//
//  FeedElementTextCell.swift
//  Primal
//
//  Created by Pavle Stevanović on 9.12.24..
//

import UIKit
import Nantes

// This is a helper class necessary to prevent retain cycle because delegate in Nantes isn't defined as "weak"
class FeedElementTextCellNantesDelegate {
    weak var cell: FeedElementBaseCell?
}

extension FeedElementTextCellNantesDelegate: NantesLabelDelegate {
    func attributedLabel(_ label: NantesLabel, didSelectLink link: URL) {
        guard let cell else { return }
        cell.delegate?.postCellDidTap(cell, .url(link))
    }
}

class FeedElementTextCell: FeedElementBaseCell, RegularFeedElementCell, NoteTranslationCell {
    static var cellID: String { "FeedElementTextCell" }
    
    var useShortText: Bool { true }
    
    let nantesDelegate = FeedElementTextCellNantesDelegate()
    
    var translationContent: ParsedContent?
    let translateView = NoteTranslateView()
    
    let mainLabel = NantesLabel()
    lazy var seeMoreLabel = UILabel("See more...", color: .accent2, font: .appFont(withSize: FontSizeSelection.current.contentFontSize, weight: .regular))
    lazy var textStack = UIStackView(arrangedSubviews: [mainLabel, seeMoreLabel, translateView])
    
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        
        setup()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    
    override func update(_ parsedContent: ParsedContent) {
        translationContent = parsedContent
        NoteTranslationManager.instance.autoTranslateIfNeeded(parsedContent)
        
        if let translated = NoteTranslationManager.instance.translatedText(for: parsedContent, short: useShortText) {
            mainLabel.attributedText = translated
        } else {
            mainLabel.attributedText = parsedContent.attributedTextShort
        }
        mainLabel.numberOfLines = (parsedContent.mediaResources.isEmpty && parsedContent.linkPreviews.isEmpty && parsedContent.embeddedPosts.isEmpty) ? 12 : 6
        
        seeMoreLabel.isHidden = !(mainLabel.isTruncated() || (mainLabel.attributedText?.length ?? 0) == 500)
        translateView.update(for: parsedContent)
        
        updateTheme()
    }

    private var translationObserver: NSObjectProtocol?
    
    deinit {
        if let translationObserver {
            NotificationCenter.default.removeObserver(translationObserver)
        }
    }
    
    override func updateTheme() {
        super.updateTheme()
        
        seeMoreLabel.textColor = .accent2
        seeMoreLabel.font = .appFont(withSize: FontSizeSelection.current.contentFontSize, weight: .regular)
        
        textStack.spacing = FontSizeSelection.current.contentLineSpacing
        mainLabel.font = UIFont.appFont(withSize: FontSizeSelection.current.contentFontSize, weight: .regular)
        translateView.updateTheme()
    }
}

private extension FeedElementTextCell {
    func setup() {
        contentContainer.addSubview(textStack)
        textStack
            .pinToSuperview(edges: .leading, padding: leadingPadding).pinToSuperview(edges: .trailing, padding: horizontalPadding)
            .pinToSuperview(edges: .bottom)
            .pinToSuperview(edges: .top, padding: 4)
        
        textStack.axis = .vertical
        
        seeMoreLabel.textAlignment = .natural
        seeMoreLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        
        nantesDelegate.cell = self
        
        mainLabel.enabledTextCheckingTypes = [.phoneNumber]
        mainLabel.numberOfLines = 0
        mainLabel.delegate = nantesDelegate
        mainLabel.labelTappedBlock = { [weak self] in
            guard let self else { return }
            self.delegate?.postCellDidTap(self, .post)
        }
        mainLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        
        translateView.onTap = { [weak self] in
            self?.translationTapped()
        }
        translationObserver = NotificationCenter.default.addObserver(forName: .noteTranslationChanged, object: nil, queue: .main) { [weak self] note in
            self?.refreshTranslation(postID: note.userInfo?["postID"] as? String)
        }
    }
}
