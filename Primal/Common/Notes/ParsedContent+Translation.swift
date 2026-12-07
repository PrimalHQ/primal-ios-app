//
//  ParsedContent+Translation.swift
//  Primal
//
//  Inline note translation state and rendering. Applying a translation
//  swaps the display text and recomputes mention/hashtag/link ranges on
//  the translated text (entities were masked during translation, so their
//  display strings survive verbatim and stay tappable), then rebuilds the
//  attributed strings through the existing pipeline.
//

import Foundation
import NaturalLanguage

enum NoteTranslationState: Equatable {
    case original
    case translating
    case translated(sourceLanguage: String?)
    case failed
}

extension ParsedContent {

    /// UTF-16 ranges of the display-text spans that must not be translated.
    var translationKnownRanges: [NSRange] {
        (mentions + hashtags + httpUrls + highlights).map {
            NSRange(location: $0.position, length: $0.length)
        }
    }

    /// The untranslated display text (the translated text while applied).
    var untranslatedText: String { originalText ?? text }

    /// Whether this note should offer translation at all: kind-1 text notes
    /// with actual translatable letters outside entities.
    var isTranslatable: Bool {
        guard post.kind == NostrKind.text.rawValue else { return false }
        let source = untranslatedText
        guard source.count >= 2 else { return false }
        if let cached = translatableLetterCountCache { return cached >= 2 }
        let ranges = originalText == nil ? translationKnownRanges : originalKnownRanges
        let count = NoteTranslationMasking.translatableLetterCount(in: source, knownRanges: ranges)
        translatableLetterCountCache = count
        return count >= 2
    }

    var originalKnownRanges: [NSRange] {
        (originalMentions + originalHashtags + originalHttpUrls + originalHighlights).map {
            NSRange(location: $0.position, length: $0.length)
        }
    }

    /// Whether the Translate control should be visible for this note.
    /// Hidden when translation is disabled in settings, the note is not
    /// translatable, or its language confidently matches the target.
    var shouldShowTranslationControl: Bool {
        guard NoteTranslationSettings.isEnabled, isTranslatable else { return false }
        if case .translated = translationState { return true }
        if translationState == .translating || translationState == .failed { return true }
        return !isInTargetLanguage
    }

    /// True when on-device language detection confidently identifies the
    /// note's language as the configured target language.
    var isInTargetLanguage: Bool {
        guard let detected = detectedSourceLanguage else { return false }
        return detected == NoteTranslationSettings.targetLanguage.code
    }

    /// Detected source language (base code), computed once and cached.
    /// nil when detection is not confident enough to trust.
    var detectedSourceLanguage: String? {
        if languageDetectionAttempted { return detectedLanguage }
        languageDetectionAttempted = true
        let ranges = originalText == nil ? translationKnownRanges : originalKnownRanges
        let plain = NoteTranslationMasking.textWithoutEntities(untranslatedText, knownRanges: ranges)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(plain)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= 0.65 else { return nil }
        let code = NoteTranslationLanguage.normalizedCode(forLocaleIdentifier: language.rawValue)
        detectedLanguage = code
        return code
    }

    // MARK: - Apply / clear

    func applyTranslation(_ translated: String, sourceLanguage: String?) {
        if originalText == nil {
            originalText = text
            originalMentions = mentions
            originalHashtags = hashtags
            originalHttpUrls = httpUrls
            originalHighlights = highlights
        }

        text = translated
        mentions = Self.recomputeRanges(specs: originalMentions, in: translated)
        hashtags = Self.recomputeRanges(specs: originalHashtags, in: translated)
        httpUrls = Self.recomputeRanges(specs: originalHttpUrls, in: translated)
        highlights = Self.recomputeRanges(specs: originalHighlights, in: translated)
        buildContentString(style: contentStyle)
        translationState = .translated(sourceLanguage: sourceLanguage)
    }

    func clearTranslation() {
        guard let originalText else {
            translationState = .original
            return
        }
        text = originalText
        mentions = originalMentions
        hashtags = originalHashtags
        httpUrls = originalHttpUrls
        highlights = originalHighlights
        self.originalText = nil
        originalMentions = []
        originalHashtags = []
        originalHttpUrls = []
        originalHighlights = []
        buildContentString(style: contentStyle)
        translationState = .original
    }

    /// Rebuilds element ranges for `text` from element specs (text +
    /// reference pairs). Specs are deduplicated; elements whose display
    /// string no longer appears are dropped.
    static func recomputeRanges(specs: [ParsedElement], in text: String) -> [ParsedElement] {
        let nsText = text as NSString
        var seen = Set<String>()
        var result: [ParsedElement] = []
        for spec in specs {
            let key = spec.text + "\u{1}" + spec.reference
            guard seen.insert(key).inserted else { continue }
            result.append(contentsOf: nsText.positions(of: spec.text, reference: spec.reference))
        }
        return result.sorted { $0.position < $1.position }
    }
}
