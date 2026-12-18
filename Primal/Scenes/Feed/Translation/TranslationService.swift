//
//  TranslationService.swift
//  Primal
//
//  v1: LibreTranslate-first note translation (issue #206).
//  Zelfstandige service; menu-/settings-koppeling volgt het PopupMenuViewController.addAction-patroon
//  (zie PR-omschrijving voor het koppelplan).
//

import Foundation

final class TranslationService {
    static let shared = TranslationService()

    struct TranslationResponse: Codable {
        let translatedText: String
    }

    private let baseURL: String
    private let apiKey: String?
    private let cache = NSCache<NSString, NSString>()
    private let session: URLSession

    init(baseURL: String = "https://libretranslate.com", apiKey: String? = nil) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.session = URLSession(configuration: .default)
        self.cache.totalCostLimit = 1024 * 1024 // ~1 MB
    }

    func translate(_ text: String, source: String = "auto", target: String,
                   completion: @escaping (String?) -> Void) {
        let cacheKey = "\(source)|\(target)|\(text)" as NSString
        if let hit = cache.object(forKey: cacheKey) {
            completion(hit as String)
            return
        }

        let trimmed = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed + "/translate") else {
            completion(nil)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "api-key")
        }
        let payload: [String: Any] = ["q": text, "source": source, "target": target, "format": "text"]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        let task = session.dataTask(with: request) { data, response, error in
            guard error == nil,
                  let data,
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let parsed = try? JSONDecoder().decode(TranslationResponse.self, from: data),
                  !parsed.translatedText.isEmpty else {
                completion(nil)
                return
            }
            self.cache.setObject(parsed.translatedText as NSString, forKey: cacheKey)
            completion(parsed.translatedText)
        }
        task.resume()
    }
}
