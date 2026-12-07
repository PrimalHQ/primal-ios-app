//
//  NoteTranslationSettings.swift
//  Primal
//
//  User preferences for note translation. The provider endpoint and toggles
//  live in UserDefaults (same pattern as ContentDisplaySettings); the API
//  key lives in the Keychain.
//

import Foundation
import KeychainAccess

extension String {
    static let noteTranslationEnabledKey = "noteTranslationEnabledKey"
    static let noteTranslationAutoKey = "noteTranslationAutoKey"
    static let noteTranslationTargetLanguageKey = "noteTranslationTargetLanguageKey"
    static let noteTranslationEndpointKey = "noteTranslationEndpointKey"
}

struct NoteTranslationLanguage: Hashable {
    let code: String

    var displayName: String {
        Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    /// Languages LibreTranslate instances commonly support.
    static let supported: [NoteTranslationLanguage] = [
        "en", "es", "fr", "de", "pt", "it", "nl", "ru", "uk", "pl",
        "sv", "tr", "ar", "fa", "hi", "ja", "ko", "zh", "zt", "id",
        "vi", "th", "cs", "da", "fi", "el", "he", "hu", "ro"
    ].map { NoteTranslationLanguage(code: $0) }

    /// Normalizes a locale identifier ("en-US", "zh-Hans-CN", "pt-BR") to a
    /// LibreTranslate language code.
    static func normalizedCode(forLocaleIdentifier identifier: String) -> String {
        let parts = identifier.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        guard let base = parts.first?.lowercased() else { return "en" }
        if base == "zh" {
            let isTraditional = parts.contains { ["hant", "tw", "hk", "mo"].contains($0.lowercased()) }
            return isTraditional ? "zt" : "zh"
        }
        return base
    }

    static var deviceDefault: NoteTranslationLanguage {
        let identifier = Locale.preferredLanguages.first ?? "en"
        let code = normalizedCode(forLocaleIdentifier: identifier)
        return supported.first(where: { $0.code == code }) ?? NoteTranslationLanguage(code: code)
    }
}

enum NoteTranslationSettings {
    /// Whether the Translate control is shown on notes.
    static var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: .noteTranslationEnabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: .noteTranslationEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: .noteTranslationEnabledKey) }
    }

    /// Whether eligible notes translate automatically when displayed.
    static var autoTranslate: Bool {
        get { UserDefaults.standard.bool(forKey: .noteTranslationAutoKey) }
        set { UserDefaults.standard.set(newValue, forKey: .noteTranslationAutoKey) }
    }

    static var targetLanguage: NoteTranslationLanguage {
        get {
            if let code = UserDefaults.standard.string(forKey: .noteTranslationTargetLanguageKey), !code.isEmpty {
                return NoteTranslationLanguage(code: code)
            }
            return .deviceDefault
        }
        set { UserDefaults.standard.set(newValue.code, forKey: .noteTranslationTargetLanguageKey) }
    }

    /// Raw endpoint text as entered by the user (may be empty/invalid).
    static var endpointText: String {
        get { UserDefaults.standard.string(forKey: .noteTranslationEndpointKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: .noteTranslationEndpointKey) }
    }

    /// Validated base URL of the configured LibreTranslate endpoint.
    static var endpoint: URL? { normalizedEndpoint(endpointText) }

    /// True when a usable provider endpoint is configured. Translation is
    /// fail-closed: without this, no request is ever made.
    static var isConfigured: Bool { endpoint != nil }

    private static let keychain = Keychain(service: "net.primal.noteTranslation")

    static var apiKey: String {
        get { (try? keychain.getString("libreTranslateAPIKey")) ?? "" }
        set {
            if newValue.isEmpty {
                try? keychain.remove("libreTranslateAPIKey")
            } else {
                try? keychain.set(newValue, key: "libreTranslateAPIKey")
            }
        }
    }

    /// Normalizes user-entered endpoint text into a base URL, or nil when it
    /// is not a usable http(s) URL. Accepts a trailing "/translate" path.
    static func normalizedEndpoint(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // Reject anything containing whitespace ("not a url"): URL(string:)
        // is lenient about spaces on newer OS versions and would otherwise
        // accept prose as a host.
        guard text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            text = "https://" + text
        }
        while text.hasSuffix("/") { text.removeLast() }
        if text.lowercased().hasSuffix("/translate") {
            text.removeLast("/translate".count)
            while text.hasSuffix("/") { text.removeLast() }
        }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, host.contains(".") || host == "localhost" else { return nil }
        return url
    }
}
