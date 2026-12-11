//
//  SettingsTranslationViewController.swift
//  Primal
//
//  Settings for inline note translation: enable/auto-translate toggles,
//  target language, provider preference (Apple on-device first, or
//  LibreTranslate only), and the user-configured LibreTranslate-compatible
//  endpoint + API key. On-device translation sends nothing anywhere;
//  the endpoint is only used as configured here.
//

import UIKit

final class SettingsTranslationViewController: UIViewController, Themeable {
    private let enabledSwitch = SettingsSwitchView("Note translation")
    private let autoSwitch = SettingsSwitchView("Auto-translate notes")
    private let languageButton = SettingsOptionButton(title: "Translate to")
    private let languageValueLabel = UILabel()
    private let providerButton = SettingsOptionButton(title: "Provider")
    private let providerValueLabel = UILabel()
    private let endpointField = SettingsTextFieldView(title: "LibreTranslate endpoint")
    private let apiKeyField = SettingsTextFieldView(title: "API key (optional)", isSecure: true)
    private let usePublicButton = UIButton(type: .system)
    private let testButton = UIButton(type: .system)
    private let testStatusLabel = UILabel()
    private let clearCacheButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        setup()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        saveProviderFields()
    }

    func updateTheme() {
        view.backgroundColor = .background
        navigationItem.leftBarButtonItem = customBackButton
        languageValueLabel.textColor = .foreground3
        languageValueLabel.font = .appFont(withSize: 16, weight: .regular)
        providerValueLabel.textColor = .foreground3
        providerValueLabel.font = .appFont(withSize: 16, weight: .regular)
        testStatusLabel.font = .appFont(withSize: 14, weight: .regular)
        [usePublicButton, testButton, clearCacheButton].forEach {
            $0.setTitleColor(.accent2, for: .normal)
            $0.titleLabel?.font = .appFont(withSize: 16, weight: .regular)
            $0.contentHorizontalAlignment = .leading
        }
        endpointField.updateTheme()
        apiKeyField.updateTheme()
    }
}

private extension SettingsTranslationViewController {
    func setup() {
        title = "Note Translation"

        let stack = UIStackView(axis: .vertical, [
            enabledSwitch, SpacerView(height: 10),
            descLabel("Show a Translate button under notes written in another language. With the Automatic provider, translation runs on-device with Apple's Translation framework on iOS 18 and later; otherwise it uses the provider you configure below."),
            SpacerView(height: 32),
            autoSwitch, SpacerView(height: 10),
            descLabel("Automatically translate notes as they appear in your feed instead of waiting for a tap."),
            SpacerView(height: 32),
            languageButton, SpacerView(height: 32),
            sectionTitle("TRANSLATION PROVIDER"), SpacerView(height: 12),
            providerButton, SpacerView(height: 10),
            descLabel(providerDescription),
            SpacerView(height: 16),
            endpointField, SpacerView(height: 10),
            descLabel("URL of a LibreTranslate-compatible server, for example your own self-hosted instance. Used when on-device translation is unavailable for a language pair, or as the only provider with LibreTranslate only. Note text is sent only to this endpoint, with mentions, links, invoices and other entities masked out first."),
            SpacerView(height: 16),
            usePublicButton, SpacerView(height: 16),
            apiKeyField, SpacerView(height: 10),
            descLabel("Stored in the Keychain. Only needed if your endpoint requires one."),
            SpacerView(height: 16),
            testButton, SpacerView(height: 6),
            testStatusLabel, SpacerView(height: 32),
            clearCacheButton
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

        languageButton.addSubview(languageValueLabel)
        languageValueLabel
            .pinToSuperview(edges: .trailing, padding: 48)
            .centerToSuperview(axis: .vertical)
        languageButton.addAction(.init(handler: { [weak self] _ in
            guard let self else { return }
            let picker = SettingsTranslationLanguageController()
            picker.onSelect = { [weak self] language in
                NoteTranslationSettings.targetLanguage = language
                self?.updateLanguageLabel()
            }
            self.navigationController?.pushViewController(picker, animated: true)
        }), for: .touchUpInside)

        providerButton.addSubview(providerValueLabel)
        providerValueLabel
            .pinToSuperview(edges: .trailing, padding: 48)
            .centerToSuperview(axis: .vertical)
        providerButton.addAction(.init(handler: { [weak self] _ in
            guard let self else { return }
            let picker = SettingsTranslationProviderController()
            picker.onSelect = { [weak self] preference in
                NoteTranslationSettings.providerPreference = preference
                self?.updateProviderLabel()
            }
            self.navigationController?.pushViewController(picker, animated: true)
        }), for: .touchUpInside)

        usePublicButton.setTitle("Use the public LibreTranslate instance", for: .normal)
        testButton.setTitle("Test connection", for: .normal)
        clearCacheButton.setTitle("Clear translation cache", for: .normal)
        testStatusLabel.numberOfLines = 0

        enabledSwitch.switchView.isOn = NoteTranslationSettings.isEnabled
        autoSwitch.switchView.isOn = NoteTranslationSettings.autoTranslate
        endpointField.textField.text = NoteTranslationSettings.endpointText
        apiKeyField.textField.text = NoteTranslationSettings.apiKey
        updateLanguageLabel()
        updateProviderLabel()
        updateEnabledState()

        enabledSwitch.switchView.addAction(.init(handler: { [weak self] _ in
            guard let self else { return }
            NoteTranslationSettings.isEnabled = self.enabledSwitch.switchView.isOn
            self.updateEnabledState()
        }), for: .valueChanged)

        autoSwitch.switchView.addAction(.init(handler: { [weak self] _ in
            guard let self else { return }
            NoteTranslationSettings.autoTranslate = self.autoSwitch.switchView.isOn
        }), for: .valueChanged)

        endpointField.textField.addAction(.init(handler: { [weak self] _ in
            self?.saveProviderFields()
        }), for: .editingDidEnd)
        apiKeyField.textField.addAction(.init(handler: { [weak self] _ in
            self?.saveProviderFields()
        }), for: .editingDidEnd)

        usePublicButton.addAction(.init(handler: { [weak self] _ in
            self?.endpointField.textField.text = "https://libretranslate.com"
            self?.saveProviderFields()
        }), for: .touchUpInside)

        testButton.addAction(.init(handler: { [weak self] _ in
            self?.testConnection()
        }), for: .touchUpInside)

        clearCacheButton.addAction(.init(handler: { [weak self] _ in
            NoteTranslationManager.instance.clearCache()
            self?.testStatusLabel.textColor = .foreground3
            self?.testStatusLabel.text = "Translation cache cleared."
        }), for: .touchUpInside)

        updateTheme()
    }

    func updateEnabledState() {
        let enabled = enabledSwitch.switchView.isOn
        [autoSwitch, languageButton, providerButton, endpointField, apiKeyField, usePublicButton, testButton].forEach {
            $0.alpha = enabled ? 1 : 0.4
            $0.isUserInteractionEnabled = enabled
        }
    }

    func updateLanguageLabel() {
        languageValueLabel.text = NoteTranslationSettings.targetLanguage.displayName
    }

    func updateProviderLabel() {
        providerValueLabel.text = NoteTranslationSettings.providerPreference.displayName
    }

    var providerDescription: String {
        if AppleNoteTranslationProvider.isOSSupported {
            return "Automatic translates on-device with Apple's Translation framework when the language pair is available — iOS may ask to download a language the first time — and falls back to the endpoint below. On-device translation sends nothing to a server."
        }
        return "On-device translation needs iOS 18 or later. On this device the endpoint below is used."
    }

    func saveProviderFields() {
        NoteTranslationSettings.endpointText = endpointField.textField.text ?? ""
        NoteTranslationSettings.apiKey = apiKeyField.textField.text ?? ""
    }

    func testConnection() {
        saveProviderFields()
        guard let endpoint = NoteTranslationSettings.endpoint else {
            testStatusLabel.textColor = .systemRed
            testStatusLabel.text = "Enter a valid endpoint URL first."
            return
        }
        testButton.isEnabled = false
        testStatusLabel.textColor = .foreground3
        testStatusLabel.text = "Testing…"

        Task { [weak self] in
            let result: Result<Void, Error>
            do {
                try await NoteTranslationManager.instance.client.testConnection(endpoint: endpoint)
                result = .success(())
            } catch {
                result = .failure(error)
            }
            await MainActor.run {
                guard let self else { return }
                self.testButton.isEnabled = true
                switch result {
                case .success:
                    self.testStatusLabel.textColor = .systemGreen
                    self.testStatusLabel.text = "Connection works."
                case .failure(let error):
                    self.testStatusLabel.textColor = .systemRed
                    self.testStatusLabel.text = Self.failureMessage(for: error)
                }
            }
        }
    }

    static func failureMessage(for error: Error) -> String {
        switch error {
        case NoteTranslationError.provider(let statusCode):
            return "Endpoint responded with HTTP \(statusCode)."
        case NoteTranslationError.network:
            return "Couldn't reach the endpoint. Check the URL and your connection."
        default:
            return "Connection failed."
        }
    }

    func descLabel(_ text: String) -> UILabel {
        let label = ThemeableLabel().setTheme { $0.textColor = .foreground3 }
        label.text = text
        label.font = .appFont(withSize: 14, weight: .regular)
        label.numberOfLines = 0
        return label
    }

    func sectionTitle(_ text: String) -> UILabel {
        let label = ThemeableLabel().setTheme { $0.textColor = .foreground3 }
        label.text = text
        label.font = .appFont(withSize: 13, weight: .bold)
        return label
    }
}

final class SettingsTextFieldView: UIView {
    let textField = UITextField()
    private let titleLabel = UILabel()

    init(title: String, isSecure: Bool = false) {
        super.init(frame: .zero)

        titleLabel.text = title
        titleLabel.font = .appFont(withSize: 13, weight: .regular)

        textField.isSecureTextEntry = isSecure
        textField.autocorrectionType = .no
        textField.autocapitalizationType = .none
        textField.keyboardType = isSecure ? .default : .URL
        textField.font = .appFont(withSize: 16, weight: .regular)
        textField.returnKeyType = .done
        textField.addAction(.init(handler: { [weak self] _ in
            self?.textField.resignFirstResponder()
        }), for: .editingDidEndOnExit)

        let stack = UIStackView(axis: .vertical, [titleLabel, textField])
        stack.spacing = 4
        addSubview(stack)
        stack.pinToSuperview(edges: .horizontal, padding: 16).centerToSuperview()

        layer.cornerRadius = 12
        constrainToSize(height: 56)
        updateTheme()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateTheme() {
        backgroundColor = .background3
        titleLabel.textColor = .foreground3
        textField.textColor = .foreground
    }
}

/// Simple checkmark list for picking the translation target language.
final class SettingsTranslationLanguageController: UITableViewController, Themeable {
    var onSelect: ((NoteTranslationLanguage) -> Void)?

    private let languages = NoteTranslationLanguage.supported

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Translate to"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "language")
        updateTheme()
    }

    func updateTheme() {
        view.backgroundColor = .background
        tableView.backgroundColor = .background
        navigationItem.leftBarButtonItem = customBackButton
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        languages.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "language", for: indexPath)
        let language = languages[indexPath.row]
        var configuration = cell.defaultContentConfiguration()
        configuration.text = language.displayName
        configuration.textProperties.color = .foreground
        configuration.textProperties.font = .appFont(withSize: 16, weight: .regular)
        cell.contentConfiguration = configuration
        cell.backgroundColor = .background
        cell.accessoryType = language.code == NoteTranslationSettings.targetLanguage.code ? .checkmark : .none
        cell.tintColor = .accent2
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onSelect?(languages[indexPath.row])
        navigationController?.popViewController(animated: true)
    }
}

/// Simple checkmark list for picking the translation provider order.
final class SettingsTranslationProviderController: UITableViewController, Themeable {
    var onSelect: ((NoteTranslationProviderPreference) -> Void)?

    private let preferences = NoteTranslationProviderPreference.allCases

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Provider"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "provider")
        updateTheme()
    }

    func updateTheme() {
        view.backgroundColor = .background
        tableView.backgroundColor = .background
        navigationItem.leftBarButtonItem = customBackButton
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        preferences.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "provider", for: indexPath)
        let preference = preferences[indexPath.row]
        var configuration = cell.defaultContentConfiguration()
        configuration.text = preference.displayName
        configuration.textProperties.color = .foreground
        configuration.textProperties.font = .appFont(withSize: 16, weight: .regular)
        configuration.secondaryText = preference.detailText
        configuration.secondaryTextProperties.color = .foreground3
        configuration.secondaryTextProperties.font = .appFont(withSize: 13, weight: .regular)
        cell.contentConfiguration = configuration
        cell.backgroundColor = .background
        cell.accessoryType = preference == NoteTranslationSettings.providerPreference ? .checkmark : .none
        cell.tintColor = .accent2
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onSelect?(preferences[indexPath.row])
        navigationController?.popViewController(animated: true)
    }
}
