//
//  NoteTranslationService.swift
//  Primal
//

import Foundation
import Security

struct NoteTranslationSettings {
    private static let defaults = UserDefaults.standard
    static let defaultEndpointURL = URL(string: "https://libretranslate.com/translate")!
    private static let apiKeyQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Primal.NoteTranslation",
        kSecAttrAccount as String: "apiKey"
    ]

    static var isEnabled: Bool {
        get {
            guard defaults.object(forKey: "noteTranslationEnabled") != nil else { return true }
            return defaults.bool(forKey: "noteTranslationEnabled")
        }
        set { defaults.set(newValue, forKey: "noteTranslationEnabled") }
    }

    static var endpointURL: URL {
        get {
            if let string = defaults.string(forKey: "noteTranslationEndpointURL"), let url = validatedEndpoint(string) {
                return url
            }
            return defaultEndpointURL
        }
        set { defaults.set(newValue.absoluteString, forKey: "noteTranslationEndpointURL") }
    }

    static var apiKey: String {
        var query = apiKeyQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func saveAPIKey(_ value: String) -> Bool {
        if value.isEmpty {
            let status = SecItemDelete(apiKeyQuery as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }

        let attributes = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(apiKeyQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }

        var item = apiKeyQuery
        item[kSecValueData as String] = attributes[kSecValueData as String]
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func validatedEndpoint(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil
        else { return nil }
        return url
    }

    static func validatedLanguage(_ text: String) -> String? {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return code.range(of: #"^[a-z]{2,3}(?:-[a-z0-9]{2,8})*$"#, options: .regularExpression) == nil ? nil : code
    }

    static var targetLanguage: String {
        get {
            if let language = defaults.string(forKey: "noteTranslationTargetLanguage"), !language.isEmpty {
                return language
            }
            return Locale.preferredLanguages.first?
                .split(separator: "-")
                .first
                .map(String.init) ?? "en"
        }
        set { defaults.set(newValue, forKey: "noteTranslationTargetLanguage") }
    }
}

final class NoteTranslationService {
    struct TranslationResult {
        let translatedText: String
        let detectedLanguage: String?
    }

    enum TranslationError: Error {
        case disabled
        case emptyText
        case badResponse
        case noTranslation
    }

    static let shared = NoteTranslationService()

    private let cache = NSCache<NSString, CachedTranslation>()
    private let minimumTextLength = 12

    private init() {}

    func shouldOfferTranslation(for text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard NoteTranslationSettings.isEnabled, trimmed.count >= minimumTextLength else { return false }
        return trimmed.rangeOfCharacter(from: .letters) != nil
    }

    func translate(_ text: String, completion: @escaping (Result<TranslationResult, Error>) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard NoteTranslationSettings.isEnabled else {
            completion(.failure(TranslationError.disabled))
            return
        }

        guard shouldOfferTranslation(for: trimmed) else {
            completion(.failure(TranslationError.emptyText))
            return
        }

        let targetLanguage = NoteTranslationSettings.targetLanguage
        let endpoint = NoteTranslationSettings.endpointURL
        let cacheKey = cacheKey(for: trimmed, targetLanguage: targetLanguage, endpoint: endpoint)

        if let cached = cache.object(forKey: cacheKey as NSString) {
            completion(.success(.init(translatedText: cached.translatedText, detectedLanguage: cached.detectedLanguage)))
            return
        }

        let protectedText = Self.protectEntities(in: trimmed)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload: [String: Any] = [
            "q": protectedText.text,
            "source": "auto",
            "target": targetLanguage,
            "format": "text"
        ]

        let apiKey = NoteTranslationSettings.apiKey
        if !apiKey.isEmpty {
            payload["api_key"] = apiKey
        }

        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }

            if let error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }

            guard
                let httpResponse = response as? HTTPURLResponse,
                (200..<300).contains(httpResponse.statusCode),
                let data
            else {
                DispatchQueue.main.async { completion(.failure(TranslationError.badResponse)) }
                return
            }

            do {
                let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                guard
                    let translated = decoded?["translatedText"] as? String,
                    !translated.isEmpty,
                    let restored = protectedText.restore(in: translated)
                else {
                    DispatchQueue.main.async { completion(.failure(TranslationError.noTranslation)) }
                    return
                }

                let result = TranslationResult(
                    translatedText: restored,
                    detectedLanguage: self.detectedLanguage(from: decoded?["detectedLanguage"])
                )

                self.cache.setObject(
                    CachedTranslation(translatedText: result.translatedText, detectedLanguage: result.detectedLanguage),
                    forKey: cacheKey as NSString
                )

                DispatchQueue.main.async { completion(.success(result)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }.resume()
    }
}

extension NoteTranslationService {
    struct ProtectedText {
        let text: String
        fileprivate let replacements: [String: String]
        fileprivate let prefix: String

        func restore(in text: String) -> String? {
            if replacements.isEmpty { return text }
            guard let regex = try? NSRegularExpression(pattern: "\(prefix)[0-9]+_TOKEN", options: [.caseInsensitive])
            else { return nil }

            let restored = NSMutableString(string: text)
            let range = NSRange(location: 0, length: restored.length)
            var remaining = replacements
            for match in regex.matches(in: text, range: range).reversed() {
                let token = restored.substring(with: match.range).uppercased()
                guard let value = remaining.removeValue(forKey: token) else { return nil }
                restored.replaceCharacters(in: match.range, with: value)
            }
            return remaining.isEmpty ? restored as String : nil
        }
    }

    private struct ProtectedEntity {
        let range: NSRange
        let value: String
    }

    private func cacheKey(for text: String, targetLanguage: String, endpoint: URL) -> String {
        "\(targetLanguage)|\(endpoint.absoluteString)|\(text)"
            .data(using: .utf8)?
            .hash256() ?? UUID().uuidString
    }

    static func protectEntities(in text: String) -> ProtectedText {
        let nsText = text as NSString
        let uppercasedText = text.uppercased()
        var prefix = "PRIMALENTITY_"
        while uppercasedText.contains(prefix) { prefix += "X" }
        let patterns = [
            #"https?://[^\s]+"#,
            #"nostr:[^\s]+"#,
            #"\b(?:npub1|nprofile1|note1|nevent1|naddr1)[023456789acdefghjklmnpqrstuvwxyz]+"#,
            #"\blnbc[0-9a-z]+"#,
            #"\bbc1[0-9a-z]+"#,
            #"(?<!\w)#[\p{L}\p{M}\p{N}_]+"#,
            #"(?<!\w)@[\p{L}\p{N}_.-]+"#
        ]

        let matches = patterns.flatMap { pattern -> [ProtectedEntity] in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
            return regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)).map {
                ProtectedEntity(range: $0.range, value: nsText.substring(with: $0.range))
            }
        }
        .sorted { $0.range.location < $1.range.location }

        var selected: [ProtectedEntity] = []
        for match in matches {
            guard let previous = selected.last else {
                selected.append(match)
                continue
            }
            if match.range.location >= previous.range.location + previous.range.length {
                selected.append(match)
            }
        }

        var protectedText = text
        var replacements: [String: String] = [:]

        for (index, entity) in selected.reversed().enumerated() {
            let token = "\(prefix)\(index)_TOKEN"
            replacements[token] = entity.value
            protectedText = (protectedText as NSString).replacingCharacters(in: entity.range, with: token)
        }

        return ProtectedText(text: protectedText, replacements: replacements, prefix: prefix)
    }

    private func detectedLanguage(from value: Any?) -> String? {
        if let string = value as? String {
            return string
        }

        if let dictionary = value as? [String: Any] {
            return dictionary["language"] as? String
        }

        return nil
    }
}

private final class CachedTranslation {
    let translatedText: String
    let detectedLanguage: String?

    init(translatedText: String, detectedLanguage: String?) {
        self.translatedText = translatedText
        self.detectedLanguage = detectedLanguage
    }
}
