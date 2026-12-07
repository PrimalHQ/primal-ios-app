//
//  NoteTranslationManager.swift
//  Primal
//
//  Orchestrates inline note translation: entity masking, the
//  user-configured LibreTranslate-compatible provider, a bounded
//  in-memory cache, and change notifications for visible cells.
//
//  Fail-closed by design: with no endpoint configured, no request is ever
//  made and the original text stays untouched. Note text is only sent to
//  the endpoint the user configured, only for notes they choose to
//  translate (or all eligible notes when auto-translate is on), and
//  entities are masked out before anything leaves the device.
//

import CryptoKit
import Foundation

extension Notification.Name {
    static let noteTranslationDidChange = Notification.Name("noteTranslationDidChange")
}

enum NoteTranslationError: Error {
    case notConfigured
    case provider(statusCode: Int)
    case invalidResponse
    case network(Error)
}

struct NoteTranslationResult {
    let text: String
    let sourceLanguage: String?
}

/// Bounded LRU cache for translations, keyed by content + target +
/// endpoint so changing provider settings never serves stale results.
final class NoteTranslationCache {
    private struct Entry {
        let result: NoteTranslationResult
        let byteCount: Int
    }

    private let maxEntries: Int
    private let maxBytes: Int
    private var entries: [String: Entry] = [:]
    private var order: [String] = [] // least recently used first
    private var totalBytes = 0

    init(maxEntries: Int = 200, maxBytes: Int = 256 * 1024) {
        self.maxEntries = maxEntries
        self.maxBytes = maxBytes
    }

    func get(_ key: String) -> NoteTranslationResult? {
        guard let entry = entries[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return entry.result
    }

    func set(_ key: String, result: NoteTranslationResult) {
        let byteCount = result.text.utf8.count
        guard byteCount <= maxBytes else { return }
        if let existing = entries[key] {
            totalBytes -= existing.byteCount
            order.removeAll { $0 == key }
        }
        entries[key] = Entry(result: result, byteCount: byteCount)
        order.append(key)
        totalBytes += byteCount
        while entries.count > maxEntries || totalBytes > maxBytes, let victim = order.first {
            order.removeFirst()
            if let removed = entries.removeValue(forKey: victim) {
                totalBytes -= removed.byteCount
            }
        }
    }

    func clear() {
        entries.removeAll()
        order.removeAll()
        totalBytes = 0
    }

    var count: Int { entries.count }
}

/// Minimal LibreTranslate-compatible client (official POST /translate).
struct LibreTranslateClient {
    var session: URLSession = .shared

    func translate(text: String, target: String, endpoint: URL, apiKey: String) async throws -> NoteTranslationResult {
        var request = URLRequest(url: endpoint.appendingPathComponent("translate"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20

        var body: [String: String] = [
            "q": text,
            "source": "auto",
            "target": target,
            "format": "text"
        ]
        if !apiKey.isEmpty { body["api_key"] = apiKey }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NoteTranslationError.network(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw NoteTranslationError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw NoteTranslationError.provider(statusCode: http.statusCode)
        }
        return try Self.parseResponse(data)
    }

    /// Cheap reachability check for the settings screen.
    func testConnection(endpoint: URL) async throws {
        var request = URLRequest(url: endpoint.appendingPathComponent("languages"))
        request.timeoutInterval = 15
        let (_, response): (Data, URLResponse)
        do {
            (_, response) = try await session.data(for: request)
        } catch {
            throw NoteTranslationError.network(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw NoteTranslationError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw NoteTranslationError.provider(statusCode: http.statusCode)
        }
    }

    static func parseResponse(_ data: Data) throws -> NoteTranslationResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let translated = json["translatedText"] as? String, !translated.isEmpty else {
            throw NoteTranslationError.invalidResponse
        }
        var source: String?
        if let detected = json["detectedLanguage"] as? [String: Any],
           let language = detected["language"] as? String {
            source = NoteTranslationLanguage.normalizedCode(forLocaleIdentifier: language)
        }
        return NoteTranslationResult(text: translated, sourceLanguage: source)
    }
}

enum NoteTranslationAction {
    case started
    case cleared
    case needsSettings
    case ignored
}

/// All entry points are main-queue confined; network work hops back to
/// main before touching ParsedContent or the cache.
final class NoteTranslationManager {
    static let instance = NoteTranslationManager()

    var client = LibreTranslateClient()
    let cache = NoteTranslationCache()
    private var inFlight: Set<String> = []

    private init() {}

    /// Handles a tap on the Translate / Show original control.
    @discardableResult
    func toggleTranslation(for content: ParsedContent) -> NoteTranslationAction {
        switch content.translationState {
        case .translated:
            content.clearTranslation()
            notifyChange(content)
            return .cleared
        case .translating:
            return .ignored
        case .original, .failed:
            return startTranslation(for: content)
        }
    }

    /// Called by cells when they display a note; translates only when the
    /// user turned auto-translate on.
    func autoTranslateIfNeeded(_ content: ParsedContent) {
        guard NoteTranslationSettings.autoTranslate,
              content.translationState == .original,
              content.shouldShowTranslationControl else { return }
        startTranslation(for: content)
    }

    @discardableResult
    func startTranslation(for content: ParsedContent) -> NoteTranslationAction {
        guard NoteTranslationSettings.isEnabled, content.isTranslatable else { return .ignored }
        guard let endpoint = NoteTranslationSettings.endpoint else { return .needsSettings }
        guard content.translationState != .translating else { return .ignored }

        let target = NoteTranslationSettings.targetLanguage.code
        let sourceText = content.untranslatedText
        let knownRanges = content.originalText == nil ? content.translationKnownRanges : content.originalKnownRanges
        let cacheKey = Self.cacheKey(text: sourceText, target: target, endpoint: endpoint)

        if let cached = cache.get(cacheKey) {
            content.applyTranslation(cached.text, sourceLanguage: cached.sourceLanguage ?? content.detectedSourceLanguage)
            notifyChange(content)
            return .started
        }

        guard !inFlight.contains(cacheKey) else { return .ignored }
        inFlight.insert(cacheKey)
        content.translationState = .translating
        notifyChange(content)

        let masked = NoteTranslationMasking.mask(text: sourceText, knownRanges: knownRanges)
        let apiKey = NoteTranslationSettings.apiKey
        let client = self.client

        Task { [weak self] in
            let outcome: Result<NoteTranslationResult, Error>
            do {
                let providerResult = try await client.translate(
                    text: masked.text, target: target, endpoint: endpoint, apiKey: apiKey
                )
                let restored = try NoteTranslationMasking.restore(translated: providerResult.text, masked: masked)
                outcome = .success(NoteTranslationResult(text: restored, sourceLanguage: providerResult.sourceLanguage))
            } catch {
                outcome = .failure(error)
            }

            await MainActor.run {
                guard let self else { return }
                self.inFlight.remove(cacheKey)
                switch outcome {
                case .success(let result):
                    self.cache.set(cacheKey, result: result)
                    // Only apply if the note is still waiting for this result.
                    if content.translationState == .translating {
                        content.applyTranslation(result.text, sourceLanguage: result.sourceLanguage ?? content.detectedSourceLanguage)
                    }
                case .failure:
                    if content.translationState == .translating {
                        content.translationState = .failed
                    }
                }
                self.notifyChange(content)
            }
        }
        return .started
    }

    func clearCache() {
        cache.clear()
    }

    static func cacheKey(text: String, target: String, endpoint: URL) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "\(hex)|\(target)|\(endpoint.absoluteString)"
    }

    private func notifyChange(_ content: ParsedContent) {
        // Posted asynchronously: a cache-hit auto-translate can apply during
        // cell configuration, and observers must not mutate the table while
        // a diffable snapshot is being applied.
        let postID = content.post.id
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .noteTranslationDidChange,
                object: nil,
                userInfo: ["postID": postID]
            )
        }
    }
}
