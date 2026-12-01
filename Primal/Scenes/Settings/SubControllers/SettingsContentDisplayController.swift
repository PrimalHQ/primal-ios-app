//
//  SettingsContentDisplayController.swift
//  Primal
//
//  Created by Pavle Stevanović on 14.11.23..
//

import UIKit

extension String {
    static let autoPlayVideosKey = "autoPlayVideosKey"
    static let animatedAvatarsKey = "animatedAvatarsKey"
    static let fullScreenFeedKey = "fullScreenFeedKey"
    static let autoDarkModeKey = "autoDarkModeKey"
    static let hugeFontKey = "hugeFontKey"
}

struct ContentDisplaySettings {
    static var autoPlayVideos: Bool {
        get { UserDefaults.standard.bool(forKey: .autoPlayVideosKey) }
        set { UserDefaults.standard.set(newValue, forKey: .autoPlayVideosKey) }
    }
    
    static var animatedAvatars: Bool {
        get { UserDefaults.standard.bool(forKey: .animatedAvatarsKey) }
        set { UserDefaults.standard.set(newValue, forKey: .animatedAvatarsKey) }
    }
    
    static var autoDarkMode: Bool {
        get { UserDefaults.standard.bool(forKey: .autoDarkModeKey) }
        set { UserDefaults.standard.set(newValue, forKey: .autoDarkModeKey) }
    }
    
    static var hugeFonts: Bool {
        get { UserDefaults.standard.bool(forKey: .hugeFontKey) }
        set { UserDefaults.standard.setValue(newValue, forKey: .hugeFontKey) }
    }
}

final class SettingsContentDisplayController: UIViewController, Themeable {
    override func viewDidLoad() {
        super.viewDidLoad()
        setup()
    }
    
    func updateTheme() {
        view.backgroundColor = .background
        navigationItem.leftBarButtonItem = customBackButton
    }
}

private extension SettingsContentDisplayController {
    func setup() {
        title = "Content Display"
        
        let autoplay = SettingsSwitchView("Auto play videos")
        let animatedAvatars = SettingsSwitchView("Show animated avatars")
        let hugeFont = SettingsSwitchView("Use huge font for short notes")
        let translation = SettingsSwitchView("Offer note translations")
        let translationProvider = SettingsOptionButton(title: "Translation settings")
        
        let stack = UIStackView(axis: .vertical, [
            autoplay, SpacerView(height: 10),
            descLabel("Start playing videos automatically as you scroll the feed. Turn this off to use less network data."), SpacerView(height: 32),
            animatedAvatars, SpacerView(height: 10),
            descLabel("Switch off to disable animated avatars in feeds. Profile will continue to show the full version."), SpacerView(height: 32),
            hugeFont, SpacerView(height: 10),
            descLabel("Display short notes of up to 42 characters using an unreasonably large font."), SpacerView(height: 32),
            translation, SpacerView(height: 10),
            translationProvider
        ])
        
        let scroll = UIScrollView()
        view.addSubview(scroll)
        scroll
            .pinToSuperview(edges: .horizontal)
            .pinToSuperview(edges: .bottom, padding: 56, safeArea: true)
            .pinToSuperview(edges: .top, padding: 7, safeArea: true)
        
        scroll.addSubview(stack)
        stack.pinToSuperview(edges: .horizontal, padding: 20).pinToSuperview(edges: .vertical, padding: 38)
        stack.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -40).isActive = true
        
        updateTheme()
        
        autoplay.switchView.isOn = ContentDisplaySettings.autoPlayVideos
        animatedAvatars.switchView.isOn = ContentDisplaySettings.animatedAvatars
        hugeFont.switchView.isOn = ContentDisplaySettings.hugeFonts
        translation.switchView.isOn = NoteTranslationSettings.isEnabled

        translation.switchView.addAction(.init(handler: { [weak translation] _ in
            guard let value = translation?.switchView.isOn else { return }
            NoteTranslationSettings.isEnabled = value
        }), for: .valueChanged)

        translationProvider.addAction(.init(handler: { [weak self] _ in
            self?.showTranslationSettings()
        }), for: .touchUpInside)
        
        autoplay.switchView.addAction(.init(handler: { [weak autoplay] _ in
            guard let value = autoplay?.switchView.isOn else { return }
            ContentDisplaySettings.autoPlayVideos = value
        }), for: .valueChanged)
        
        animatedAvatars.switchView.addAction(.init(handler: { [weak animatedAvatars] _ in
            guard let value = animatedAvatars?.switchView.isOn else { return }
            ContentDisplaySettings.animatedAvatars = value
            ThemingManager.instance.themeDidChange()
        }), for: .valueChanged)
        
        hugeFont.switchView.addAction(.init(handler: { [weak hugeFont] _ in
            guard let value = hugeFont?.switchView.isOn else { return }
            ContentDisplaySettings.hugeFonts = value
            ThemingManager.instance.themeDidChange()
        }), for: .valueChanged)
    }
    
    func showTranslationSettings() {
        let alert = UIAlertController(
            title: "Translation settings",
            message: "When you request a translation, the note text is sent to this provider.",
            preferredStyle: .alert
        )
        alert.addTextField {
            $0.placeholder = "Target language code"
            $0.accessibilityLabel = "Target language code"
            $0.text = NoteTranslationSettings.targetLanguage
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        alert.addTextField {
            $0.placeholder = "HTTPS LibreTranslate URL"
            $0.accessibilityLabel = "HTTPS LibreTranslate URL"
            $0.text = NoteTranslationSettings.endpointURL.absoluteString
            $0.keyboardType = .URL
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        alert.addTextField {
            $0.placeholder = "New API key (optional)"
            $0.accessibilityLabel = "New API key"
            $0.isSecureTextEntry = true
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if !NoteTranslationSettings.apiKey.isEmpty {
            alert.addAction(UIAlertAction(title: "Remove API Key", style: .destructive) { [weak self] _ in
                if !NoteTranslationSettings.saveAPIKey("") {
                    self?.showTranslationSettingsError()
                }
            })
        }
        let save = UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let fields = alert?.textFields,
                  let language = NoteTranslationSettings.validatedLanguage(fields[0].text ?? ""),
                  let endpoint = NoteTranslationSettings.validatedEndpoint(fields[1].text ?? "")
            else { return }
            let key = (fields[2].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty || endpoint != NoteTranslationSettings.endpointURL {
                guard NoteTranslationSettings.saveAPIKey(key) else {
                    self?.showTranslationSettingsError()
                    return
                }
            }
            NoteTranslationSettings.endpointURL = endpoint
            NoteTranslationSettings.targetLanguage = language
        }
        let canSave: ([UITextField]) -> Bool = { fields in
            NoteTranslationSettings.validatedLanguage(fields[0].text ?? "") != nil
                && NoteTranslationSettings.validatedEndpoint(fields[1].text ?? "") != nil
        }
        if let fields = alert.textFields {
            save.isEnabled = canSave(fields)
            for field in fields.prefix(2) {
                field.addAction(UIAction { [weak alert, weak save] _ in
                    guard let fields = alert?.textFields else { return }
                    save?.isEnabled = canSave(fields)
                }, for: .editingChanged)
            }
        }
        alert.addAction(save)
        present(alert, animated: true)
    }

    func showTranslationSettingsError() {
        let alert = UIAlertController(
            title: "Could not update API key",
            message: nil,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }

    func descLabel(_ text: String) -> UILabel {
        let label = ThemeableLabel().setTheme { $0.textColor = .foreground3 }
        label.text = text
        label.font = .appFont(withSize: 14, weight: .regular)
        label.numberOfLines = 0
        return label
    }
}

final class SettingsSwitchView: UIView, Themeable {
    let switchView = UISwitch()
    let label = UILabel()
    
    init(_ text: String) {
        super.init(frame: .zero)
        
        updateTheme()
        
        label.font = .appFont(withSize: 16, weight: .regular)
        label.text = text
        
        let stack = UIStackView([label, UIView(), switchView])
        stack.alignment = .center
        
        addSubview(stack)
        stack.pinToSuperview(edges: .horizontal, padding: 16).centerToSuperview()
        
        layer.cornerRadius = 12
        constrainToSize(height: 48)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func updateTheme() {
        backgroundColor = .background3
        label.textColor = .foreground
    }
}
