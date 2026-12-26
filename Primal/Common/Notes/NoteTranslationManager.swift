//
//  NoteTranslationManager.swift
//  Primal

import Foundation
import NaturalLanguage
import UIKit

extension Notification.Name {
    static let noteTranslationChanged = Notification.Name("noteTranslationChanged")
}

// MARK: - Settings

enum NoteTranslationSettings {
    static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("es", "Spanish"), ("pt", "Portuguese"), ("fr", "French"),
        ("de", "German"), ("it", "Italian"), ("nl", "Dutch"), ("pl", "Polish"),
        ("cs", "Czech"), ("sv", "Swedish"), ("da", "Danish"), ("fi", "Finnish"),
        ("no", "Norwegian"), ("tr", "Turkish"), ("ru", "Russian"), ("uk", "Ukrainian"),
        ("ar", "Arabic"), ("he", "Hebrew"), ("hi", "Hindi"), ("id", "Indonesian"),
        ("ja", "Japanese"), ("ko", "Korean"), ("zh", "Chinese"), ("vi", "Vietnamese"),
        ("th", "Thai"), ("el", "Greek"), ("hu", "Hungarian"), ("ro", "Romanian")
    ]
    
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "noteTranslationEnabled") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "noteTranslationEnabled")
            NoteTranslationManager.instance.settingsChanged()
        }
    }
    
    static var autoTranslate: Bool {
        get { UserDefaults.standard.bool(forKey: "noteTranslationAuto") }
        set {
            UserDefaults.standard.set(newValue, forKey: "noteTranslationAuto")
            NoteTranslationManager.instance.settingsChanged()
        }
    }
    
    static var targetLanguage: String {
        get {
            if let stored = UserDefaults.standard.string(forKey: "noteTranslationTarget"), !stored.isEmpty {
                return stored
            }
            return deviceLanguage
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "noteTranslationTarget")
            NoteTranslationManager.instance.settingsChanged()
        }
    }
    
    static var deviceLanguage: String {
        let preferred = Locale.preferredLanguages.first ?? "en"
        let code = Locale(identifier: preferred).language.languageCode?.identifier ?? "en"
        return code == "nb" || code == "nn" ? "no" : code
    }
    
    static func languageName(_ code: String) -> String {
        languages.first(where: { $0.code == code })?.name
            ?? Locale.current.localizedString(forLanguageCode: code)?.capitalized
            ?? code
    }
    
    // Empty when the user hasn't set up their own server
    static var libreTranslateURL: String {
        get { UserDefaults.standard.string(forKey: "noteTranslationLibreURL") ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: "noteTranslationLibreURL")
            NoteTranslationManager.instance.settingsChanged()
        }
    }
    
    static var libreTranslateKey: String {
        get { UserDefaults.standard.string(forKey: "noteTranslationLibreKey") ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: "noteTranslationLibreKey")
            NoteTranslationManager.instance.settingsChanged()
        }
    }
    
    static var useOnlineFallback: Bool {
        get { UserDefaults.standard.object(forKey: "noteTranslationOnlineFallback") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "noteTranslationOnlineFallback")
            NoteTranslationManager.instance.settingsChanged()
        }
    }
    
    static var libreTranslateEndpoint: URL? {
        normalizedEndpoint(libreTranslateURL)
    }
    
    static func normalizedEndpoint(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        
        if !text.contains("://") {
            text = "https://" + text
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        if !text.lowercased().hasSuffix("/translate") {
            text += "/translate"
        }
        
        guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return nil }
        let scheme = url.scheme?.lowercased()
        // Plain http is only ok for a server on the local network
        if scheme == "http" {
            let local = host == "localhost" || host.hasSuffix(".local") || host.hasPrefix("127.") || host.hasPrefix("192.168.") || host.hasPrefix("10.")
            guard local else { return nil }
        } else if scheme != "https" {
            return nil
        }
        return url
    }
}

// MARK: - Masking

enum NoteTranslationMasking {
    // Things that shouldn't be rewritten by a translator
    static let patterns = [
        "(?i)\\bhttps?://[^\\s]+",
        "(?i)\\bwww\\.[^\\s]+",
        "(?i)(nostr:|@)?(npub|note|nevent|nprofile|naddr|nrelay)1[02-9ac-hj-np-z]{6,}",
        "(?i)\\bln(bc|tb|bcrt|sb)[0-9][02-9ac-hj-np-z]{20,}",
        "(?i)\\blnurl[02-9ac-hj-np-z]{20,}",
        "\\bcashu[AB][A-Za-z0-9_\\-=+/]{10,}",
        "\\b(bc1|tb1)[02-9ac-hj-np-z]{20,}",
        "#[\\p{L}\\p{N}_]+",
        "(?<![\\p{L}\\p{N}_])@[\\p{L}\\p{N}_.]+"
    ]
    
    static let regexes: [NSRegularExpression] = patterns.compactMap { try? NSRegularExpression(pattern: $0) }
    
    static func chooseNamespace(for text: String) -> String {
        var ns = "PRIMALXLT"
        let upper = text.uppercased()
        while upper.contains(ns) {
            ns += "Q"
        }
        return ns
    }
    
    static func placeholder(_ index: Int, namespace: String = "PRIMALXLT") -> String {
        "\(namespace)\(index)XLT"
    }
    
    static func mask(_ text: String, knownRanges: [NSRange] = []) -> (text: String, tokens: [String], namespace: String) {
        let namespace = chooseNamespace(for: text)
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var ranges = knownRanges.filter { $0.location != NSNotFound && $0.location + $0.length <= ns.length && $0.length > 0 }
        
        for regex in regexes {
            regex.enumerateMatches(in: text, range: full) { match, _, _ in
                if let range = match?.range { ranges.append(range) }
            }
        }
        
        ranges.sort { $0.location == $1.location ? $0.length > $1.length : $0.location < $1.location }
        
        var merged: [NSRange] = []
        for range in ranges {
            if let last = merged.last, range.location < last.location + last.length {
                let end = max(last.location + last.length, range.location + range.length)
                merged[merged.count - 1] = NSRange(location: last.location, length: end - last.location)
            } else {
                merged.append(range)
            }
        }
        
        var tokens: [String] = []
        var result = ns
        for range in merged.reversed() {
            tokens.insert(ns.substring(with: range), at: 0)
        }
        for (index, range) in merged.enumerated().reversed() {
            result = result.replacingCharacters(in: range, with: placeholder(index, namespace: namespace)) as NSString
        }
        return (result as String, tokens, namespace)
    }
    
    static func restore(_ text: String, tokens: [String], namespace: String = "PRIMALXLT") -> String? {
        guard !tokens.isEmpty else { return text }
        let escaped = NSRegularExpression.escapedPattern(for: namespace)
        guard let regex = try? NSRegularExpression(pattern: "\(escaped)\\s*([0-9]+)\\s*XLT", options: [.caseInsensitive]) else {
            return nil
        }
        
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var seen = Array(repeating: 0, count: tokens.count)
        var result = ns
        
        for match in matches.reversed() {
            let indexString = ns.substring(with: match.range(at: 1))
            guard let index = Int(indexString), index >= 0, index < tokens.count else {
                return nil
            }
            seen[index] += 1
            result = result.replacingCharacters(in: match.range, with: tokens[index]) as NSString
        }
        
        guard seen.allSatisfy({ $0 == 1 }) else { return nil }
        return result as String
    }
    
    static func letterCount(_ text: String, knownRanges: [NSRange] = []) -> Int {
        let stripped = textWithoutTokens(text, knownRanges: knownRanges)
        return stripped.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
    }
    
    static func textWithoutTokens(_ text: String, knownRanges: [NSRange] = []) -> String {
        let masked = mask(text, knownRanges: knownRanges)
        let escaped = NSRegularExpression.escapedPattern(for: masked.namespace)
        return masked.text.replacingOccurrences(of: "\(escaped)[0-9]+XLT", with: " ", options: .regularExpression)
    }
}

// MARK: - Cache

final class NoteTranslationCache {
    private var values: [String: NoteTranslationResult] = [:]
    private var order: [String] = []
    private let limit: Int
    
    init(limit: Int = 150) {
        self.limit = limit
    }
    
    func value(for key: String) -> NoteTranslationResult? {
        guard let value = values[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return value
    }
    
    func insert(_ value: NoteTranslationResult, for key: String) {
        if values[key] == nil, order.count >= limit, let oldest = order.first {
            order.removeFirst()
            values[oldest] = nil
        }
        values[key] = value
        order.removeAll { $0 == key }
        order.append(key)
    }
    
    var count: Int { values.count }
}

// MARK: - Providers

struct NoteTranslationResult {
    var text: String
    var sourceLanguage: String?
}

enum NoteTranslationError: Error {
    case failed
    case sameLanguage
    case noProvider
}

enum NoteTranslationProviders {
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()
    
    static func libreTranslate(_ text: String, source: String?, target: String, endpoint: URL, key: String) async throws -> NoteTranslationResult {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        var body: [String: String] = [
            "q": text,
            "source": source ?? "auto",
            "target": target,
            "format": "text"
        ]
        if !key.isEmpty {
            body["api_key"] = key
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let translated = json["translatedText"] as? String, !translated.isEmpty
        else { throw NoteTranslationError.failed }
        
        let detected = (json["detectedLanguage"] as? [String: Any])?["language"] as? String
        return NoteTranslationResult(text: translated, sourceLanguage: detected.map { baseCode($0) })
    }
    
    // MyMemory caps queries at 500 chars, so longer notes go out in pieces
    static func myMemory(_ text: String, source: String?, target: String) async throws -> NoteTranslationResult {
        var pieces: [String] = []
        var detected: String?
        
        for chunk in chunks(text, maxLength: 450) {
            if chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pieces.append(chunk)
                continue
            }
            let result = try await myMemoryChunk(chunk, source: source ?? detected, target: target)
            pieces.append(result.text)
            if detected == nil { detected = result.sourceLanguage }
        }
        return NoteTranslationResult(text: pieces.joined(), sourceLanguage: detected)
    }
    
    private static func myMemoryChunk(_ text: String, source: String?, target: String) async throws -> NoteTranslationResult {
        var components = URLComponents(string: "https://api.mymemory.translated.net/get")!
        components.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "\(source ?? "autodetect")|\(target)")
        ]
        
        let (data, _) = try await session.data(from: components.url!)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NoteTranslationError.failed
        }
        
        let status = (json["responseStatus"] as? Int) ?? Int(json["responseStatus"] as? String ?? "") ?? 0
        let details = (json["responseDetails"] as? String ?? "").uppercased()
        if details.contains("DISTINCT LANGUAGES") {
            throw NoteTranslationError.sameLanguage
        }
        guard status == 200,
              let responseData = json["responseData"] as? [String: Any],
              let translated = responseData["translatedText"] as? String, !translated.isEmpty
        else { throw NoteTranslationError.failed }
        
        let detected = (responseData["detectedLanguage"] as? String).map { baseCode($0) }
        return NoteTranslationResult(text: translated, sourceLanguage: detected)
    }
    
    static func chunks(_ text: String, maxLength: Int) -> [String] {
        guard text.count > maxLength else { return [text] }
        
        var result: [String] = []
        var current = ""
        
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var piece = String(line)
            if !current.isEmpty { piece = "\n" + piece }
            
            if current.count + piece.count <= maxLength {
                current += piece
                continue
            }
            if !current.isEmpty {
                // The line break goes to the next piece so this one stays under the limit
                result.append(current)
                current = "\n"
                piece = String(line)
            }
            
            // Still too long, break on spaces
            while piece.count > maxLength {
                let limit = piece.index(piece.startIndex, offsetBy: maxLength)
                let cut = piece[..<limit].lastIndex(of: " ") ?? limit
                let end = cut == piece.startIndex ? limit : piece.index(after: cut)
                result.append(String(piece[..<end]))
                piece = String(piece[end...])
            }
            current += piece
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
    
    static func baseCode(_ identifier: String) -> String {
        let code = identifier.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? identifier.lowercased()
        return code == "nb" || code == "nn" ? "no" : code
    }
}

// MARK: - State

enum NoteTranslationState {
    case none
    case loading
    case translated
    case showingOriginal
    case failed
    case sameLanguage
}

private struct NoteTranslationEntry {
    var state: NoteTranslationState = .none
    var result: NoteTranslationResult?
    var target: String = ""
    var generation = 0
}

final class NoteTranslationManager {
    static let instance = NoteTranslationManager()
    
    let cache = NoteTranslationCache()
    private var entries: [String: NoteTranslationEntry] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var settingsGeneration = 0
    
    private init() {}
    
    func state(for content: ParsedContent) -> NoteTranslationState {
        guard let entry = entries[content.post.id], entry.target == NoteTranslationSettings.targetLanguage else { return .none }
        return entry.state
    }
    
    func sourceLanguage(for content: ParsedContent) -> String? {
        entries[content.post.id]?.result?.sourceLanguage
    }
    
    func shouldShowControl(for content: ParsedContent) -> Bool {
        guard NoteTranslationSettings.isEnabled, content.post.kind == NostrKind.text.rawValue else { return false }
        
        let state = state(for: content)
        if state != .none { return true }
        guard isTranslatable(content) else { return false }
        
        if let detected = detectLanguage(content.text), detected == NoteTranslationSettings.targetLanguage {
            return false
        }
        return true
    }
    
    func isTranslatable(_ content: ParsedContent) -> Bool {
        NoteTranslationMasking.letterCount(content.text, knownRanges: knownRanges(content)) >= 2
    }
    
    func knownRanges(_ content: ParsedContent) -> [NSRange] {
        (content.mentions + content.hashtags + content.httpUrls + content.highlights).map {
            NSRange(location: $0.position, length: $0.length)
        }
    }
    
    func detectLanguage(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(NoteTranslationMasking.textWithoutTokens(text))
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.7 else { return nil }
        return NoteTranslationProviders.baseCode(language.rawValue)
    }
    
    // Attributed text to show in place of the original, nil when the original should be shown
    func translatedText(for content: ParsedContent, short: Bool) -> NSAttributedString? {
        guard NoteTranslationSettings.isEnabled,
              state(for: content) == .translated,
              let result = entries[content.post.id]?.result
        else { return nil }
        
        let attributed = content.attributedString(forTranslation: result.text)
        if short, attributed.length > 550 {
            return attributed.attributedSubstring(from: .init(location: 0, length: 500))
        }
        return attributed
    }
    
    func autoTranslateIfNeeded(_ content: ParsedContent) {
        guard NoteTranslationSettings.autoTranslate,
              state(for: content) == .none,
              shouldShowControl(for: content)
        else { return }
        start(content)
    }
    
    func tapped(_ content: ParsedContent) {
        let id = content.post.id
        switch state(for: content) {
        case .none, .failed:
            start(content)
        case .loading:
            break
        case .translated:
            entries[id]?.state = .showingOriginal
            notify(id)
        case .showingOriginal:
            entries[id]?.state = .translated
            notify(id)
        case .sameLanguage:
            entries[id]?.state = .none
            notify(id)
        }
    }
    
    func settingsChanged() {
        settingsGeneration += 1
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        entries.removeAll()
        notify(nil)
    }
    
    private func start(_ content: ParsedContent) {
        let id = content.post.id
        let target = NoteTranslationSettings.targetLanguage
        let text = content.text
        let ranges = knownRanges(content)
        let detected = detectLanguage(text)
        
        if let detected, detected == target {
            entries[id] = NoteTranslationEntry(state: .sameLanguage, result: nil, target: target)
            notify(id)
            return
        }
        
        let endpoint = NoteTranslationSettings.libreTranslateEndpoint
        let cacheKey = "\(target)|\(endpoint?.absoluteString ?? "")|\(text)"
        if let cached = cache.value(for: cacheKey) {
            entries[id] = NoteTranslationEntry(state: .translated, result: cached, target: target)
            notify(id)
            return
        }
        
        var entry = entries[id] ?? NoteTranslationEntry()
        entry.generation += 1
        entry.state = .loading
        entry.target = target
        entries[id] = entry
        let generation = entry.generation
        let settings = settingsGeneration
        notify(id)
        
        let key = NoteTranslationSettings.libreTranslateKey
        let allowOnline = NoteTranslationSettings.useOnlineFallback
        
        tasks[id]?.cancel()
        tasks[id] = Task { [weak self] in
            let masked = NoteTranslationMasking.mask(text, knownRanges: ranges)
            var outcome: Result<NoteTranslationResult, Error> = .failure(NoteTranslationError.noProvider)
            
            if masked.text.trimmingCharacters(in: .whitespaces).isEmpty {
                outcome = .failure(NoteTranslationError.failed)
            } else {
                if #available(iOS 18.0, *), AppleNoteTranslator.isAvailable {
                    if let result = try? await AppleNoteTranslator.shared.translate(masked.text, source: detected, target: target),
                       let restored = NoteTranslationMasking.restore(result.text, tokens: masked.tokens, namespace: masked.namespace) {
                        outcome = .success(NoteTranslationResult(text: restored, sourceLanguage: result.sourceLanguage ?? detected))
                    }
                }
                
                if case .failure = outcome, !Task.isCancelled {
                    if let endpoint {
                        outcome = await Self.attempt(masked) {
                            try await NoteTranslationProviders.libreTranslate(masked.text, source: detected, target: target, endpoint: endpoint, key: key)
                        }
                    } else if allowOnline {
                        outcome = await Self.attempt(masked) {
                            try await NoteTranslationProviders.myMemory(masked.text, source: detected, target: target)
                        }
                    }
                }
            }
            
            await MainActor.run {
                guard let self, self.settingsGeneration == settings,
                      self.entries[id]?.generation == generation,
                      self.entries[id]?.state == .loading
                else { return }
                
                self.tasks[id] = nil
                switch outcome {
                case .success(let result):
                    var finished = result
                    if finished.sourceLanguage == nil { finished.sourceLanguage = detected }
                    self.cache.insert(finished, for: cacheKey)
                    self.entries[id]?.result = finished
                    self.entries[id]?.state = .translated
                case .failure(let error):
                    if case NoteTranslationError.sameLanguage = error {
                        self.entries[id]?.state = .sameLanguage
                    } else {
                        self.entries[id]?.state = .failed
                    }
                }
                self.notify(id)
            }
        }
    }
    
    private static func attempt(_ masked: (text: String, tokens: [String], namespace: String), _ work: () async throws -> NoteTranslationResult) async -> Result<NoteTranslationResult, Error> {
        do {
            let result = try await work()
            guard let restored = NoteTranslationMasking.restore(result.text, tokens: masked.tokens, namespace: masked.namespace) else {
                return .failure(NoteTranslationError.failed)
            }
            return .success(NoteTranslationResult(text: restored, sourceLanguage: result.sourceLanguage))
        } catch {
            return .failure(error)
        }
    }
    
    private func notify(_ postID: String?) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .noteTranslationChanged, object: nil, userInfo: postID.map { ["postID": $0] })
        }
    }
}

// MARK: - Rendering translated text

extension ParsedContent {
    func attributedString(forTranslation translated: String) -> NSAttributedString {
        // Keep whatever style the note was built with (the main thread post is enlarged)
        var style = ParsedContentTextStyle.regular
        if attributedText.length > 0, let font = attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont,
           font.pointSize > FontSizeSelection.current.contentFontSize + 1 {
            style = .enlarged
        }
        
        let copy = ParsedContent(post: post, user: user)
        let ns = translated as NSString
        copy.mentions = Self.relocated(mentions, in: ns)
        copy.hashtags = Self.relocated(hashtags, in: ns)
        copy.httpUrls = Self.relocated(httpUrls, in: ns)
        copy.highlights = Self.relocated(highlights, in: ns)
        return copy.contentStringForText(text: translated, style: style)
    }
    
    private static func relocated(_ elements: [ParsedElement], in text: NSString) -> [ParsedElement] {
        var seen = Set<String>()
        var result: [ParsedElement] = []
        for element in elements where seen.insert(element.text + "\u{1}" + element.reference).inserted {
            result += text.positions(of: element.text, reference: element.reference)
        }
        return result
    }
}
