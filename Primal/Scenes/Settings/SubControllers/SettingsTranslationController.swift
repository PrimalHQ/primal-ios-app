//
//  SettingsTranslationController.swift
//  Primal

import UIKit

final class SettingsTranslationController: UIViewController, Themeable {
    let enabledSwitch = SettingsSwitchView("Show translate button")
    let autoSwitch = SettingsSwitchView("Translate automatically")
    let fallbackSwitch = SettingsSwitchView("Use online translation service")
    
    let languageRow = UIView()
    let languageLabel = UILabel("Translate to", color: .foreground, font: .appFont(withSize: 16, weight: .regular))
    let languageButton = UIButton(type: .system)
    let serverInput = RoundedInputField(placeholder: "https://")
    let keyInput = RoundedInputField(placeholder: "Optional")
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setup()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        saveServer()
    }
    
    func updateTheme() {
        view.backgroundColor = .background
        navigationItem.leftBarButtonItem = customBackButton
        languageRow.backgroundColor = .background3
        languageLabel.textColor = .foreground
        languageButton.backgroundColor = .background3
        languageButton.setTitleColor(.foreground, for: .normal)
    }
}

private extension SettingsTranslationController {
    func setup() {
        title = "Translation"
        
        languageRow.layer.cornerRadius = 12
        languageRow.constrainToSize(height: 48)
        languageButton.titleLabel?.font = .appFont(withSize: 16, weight: .regular)
        languageButton.showsMenuAsPrimaryAction = true
        languageButton.contentEdgeInsets = .init(top: 0, left: 8, bottom: 0, right: 8)
        
        let languageStack = UIStackView([languageLabel, UIView(), languageButton])
        languageStack.alignment = .center
        languageRow.addSubview(languageStack)
        languageStack.pinToSuperview(edges: .horizontal, padding: 16).centerToSuperview()
        languageRow.backgroundColor = .background3
        
        serverInput.input.autocapitalizationType = .none
        serverInput.input.autocorrectionType = .no
        serverInput.input.keyboardType = .URL
        serverInput.input.text = NoteTranslationSettings.libreTranslateURL
        serverInput.input.addAction(.init(handler: { [weak self] _ in
            self?.saveServer()
        }), for: .editingDidEnd)
        
        keyInput.input.autocapitalizationType = .none
        keyInput.input.autocorrectionType = .no
        keyInput.input.isSecureTextEntry = true
        keyInput.input.text = NoteTranslationSettings.libreTranslateKey
        keyInput.input.addAction(.init(handler: { [weak self] _ in
            NoteTranslationSettings.libreTranslateKey = self?.keyInput.input.text ?? ""
        }), for: .editingDidEnd)
        
        let stack = UIStackView(axis: .vertical, [
            enabledSwitch, SpacerView(height: 10),
            descLabel("Adds a Translate link under notes that are in another language."), SpacerView(height: 32),
            languageRow, SpacerView(height: 10),
            descLabel("Notes are translated into this language. Defaults to the language of your device."), SpacerView(height: 32),
            autoSwitch, SpacerView(height: 10),
            descLabel("Translate notes in feeds as they appear, without tapping Translate."), SpacerView(height: 32),
            titleLabel("LibreTranslate server"), SpacerView(height: 8),
            serverInput, SpacerView(height: 10),
            keyInput, SpacerView(height: 10),
            descLabel("Optional. If you set your own LibreTranslate server, notes are only sent there and never to the public online service."), SpacerView(height: 32),
            fallbackSwitch, SpacerView(height: 10),
            descLabel("When on-device translation isn't available, use MyMemory, a free online service, so translation works without any setup. Turn this off to only use on-device translation or your own server.")
        ])
        
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .onDrag
        view.addSubview(scroll)
        scroll
            .pinToSuperview(edges: .horizontal)
            .pinToSuperview(edges: .bottom, padding: 56, safeArea: true)
            .pinToSuperview(edges: .top, padding: 7, safeArea: true)
        
        scroll.addSubview(stack)
        stack.pinToSuperview(edges: .horizontal, padding: 20).pinToSuperview(edges: .vertical, padding: 38)
        stack.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -40).isActive = true
        
        view.addGestureRecognizer(BindableTapGestureRecognizer(action: { [weak self] in
            self?.view.endEditing(true)
        }))
        
        updateTheme()
        updateLanguageButton()
        
        enabledSwitch.switchView.isOn = NoteTranslationSettings.isEnabled
        autoSwitch.switchView.isOn = NoteTranslationSettings.autoTranslate
        fallbackSwitch.switchView.isOn = NoteTranslationSettings.useOnlineFallback
        
        enabledSwitch.switchView.addAction(.init(handler: { [weak self] _ in
            guard let self else { return }
            NoteTranslationSettings.isEnabled = enabledSwitch.switchView.isOn
        }), for: .valueChanged)
        
        autoSwitch.switchView.addAction(.init(handler: { [weak self] _ in
            guard let self else { return }
            NoteTranslationSettings.autoTranslate = autoSwitch.switchView.isOn
        }), for: .valueChanged)
        
        fallbackSwitch.switchView.addAction(.init(handler: { [weak self] _ in
            guard let self else { return }
            NoteTranslationSettings.useOnlineFallback = fallbackSwitch.switchView.isOn
        }), for: .valueChanged)
    }
    
    func updateLanguageButton() {
        let current = NoteTranslationSettings.targetLanguage
        languageButton.setTitle(NoteTranslationSettings.languageName(current), for: .normal)
        
        var codes = NoteTranslationSettings.languages
        if !codes.contains(where: { $0.code == current }) {
            codes.insert((current, NoteTranslationSettings.languageName(current)), at: 0)
        }
        languageButton.menu = UIMenu(children: codes.map { code, name in
            UIAction(title: name, state: code == current ? .on : .off) { [weak self] _ in
                NoteTranslationSettings.targetLanguage = code
                self?.updateLanguageButton()
            }
        })
    }
    
    func saveServer() {
        let text = serverInput.input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty {
            NoteTranslationSettings.libreTranslateURL = ""
            NoteTranslationSettings.libreTranslateKey = keyInput.input.text ?? ""
            return
        }
        guard let url = NoteTranslationSettings.normalizedEndpoint(text) else {
            showErrorMessage("Please enter a valid server URL")
            serverInput.input.text = NoteTranslationSettings.libreTranslateURL
            return
        }
        NoteTranslationSettings.libreTranslateURL = url.absoluteString
        serverInput.input.text = url.absoluteString
        NoteTranslationSettings.libreTranslateKey = keyInput.input.text ?? ""
    }
    
    func descLabel(_ text: String) -> UILabel {
        let label = ThemeableLabel().setTheme { $0.textColor = .foreground3 }
        label.text = text
        label.font = .appFont(withSize: 14, weight: .regular)
        label.numberOfLines = 0
        return label
    }
    
    func titleLabel(_ text: String) -> UILabel {
        let label = ThemeableLabel().setTheme { $0.textColor = .foreground }
        label.text = text
        label.font = .appFont(withSize: 18, weight: .semibold)
        return label
    }
}
