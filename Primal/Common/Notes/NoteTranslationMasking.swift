//
//  NoteTranslationMasking.swift
//  Primal
//
//  Entity masking for note translation.
//
//  Before note text is sent to a translation provider, every span that must
//  survive translation byte-for-byte (mentions, hashtags, links, nostr
//  identifiers, invoices, addresses, ...) is replaced with a numbered
//  marker. After the provider responds, markers are swapped back for the
//  original spans. If any marker is missing from the response the whole
//  translation is rejected, so a provider can never mangle or leak an
//  entity (most importantly a pasted nsec).
//

import Foundation

enum NoteTranslationMaskingError: Error {
    case missingMarker(Int)
}

struct NoteTranslationMaskedText {
    /// Text with entities replaced by markers, safe to send to a provider.
    let text: String
    /// Original entity strings, indexed by marker number.
    let entities: [String]
    /// Marker core (e.g. "NT"), chosen so it cannot collide with the text.
    let markerCore: String
}

enum NoteTranslationMasking {

    // MARK: - Public API

    /// Masks entities in `text`.
    ///
    /// `knownRanges` are UTF-16 ranges (in `text`) the caller already knows
    /// are entities — ParsedContent's mention/hashtag/link ranges. They take
    /// precedence; the gaps between them are scanned with regexes for raw
    /// entities (bech32 identifiers, invoices, addresses, ...).
    static func mask(text: String, knownRanges: [NSRange] = []) -> NoteTranslationMaskedText {
        let nsText = text as NSString
        let spans = entitySpans(in: nsText, knownRanges: knownRanges)
        let core = markerCore(for: text)

        var result = ""
        var entities: [String] = []
        var cursor = 0
        for span in spans {
            if span.location > cursor {
                result += nsText.substring(with: NSRange(location: cursor, length: span.location - cursor))
            }
            entities.append(nsText.substring(with: span))
            result += "⌜\(core)\(entities.count - 1)⌟"
            cursor = span.location + span.length
        }
        if cursor < nsText.length {
            result += nsText.substring(from: cursor)
        }
        return NoteTranslationMaskedText(text: result, entities: entities, markerCore: core)
    }

    /// Restores entities into a provider response.
    ///
    /// Tolerates providers that change marker case, insert spaces inside a
    /// marker, or swap the bracket characters. Throws if any marker is
    /// missing, so callers can fall back to the original text.
    static func restore(translated: String, masked: NoteTranslationMaskedText) throws -> String {
        guard !masked.entities.isEmpty else { return translated }
        guard let regex = restoreRegex(core: masked.markerCore) else { return translated }

        let nsText = translated as NSString
        let matches = regex.matches(in: translated, range: NSRange(location: 0, length: nsText.length))

        var found = Set<Int>()
        for match in matches {
            if let index = Int(nsText.substring(with: match.range(at: 1))) {
                found.insert(index)
            }
        }
        for index in masked.entities.indices where !found.contains(index) {
            throw NoteTranslationMaskingError.missingMarker(index)
        }

        var result = ""
        var cursor = 0
        for match in matches {
            let range = match.range
            guard let index = Int(nsText.substring(with: match.range(at: 1))),
                  masked.entities.indices.contains(index) else { continue }
            if range.location > cursor {
                result += nsText.substring(with: NSRange(location: cursor, length: range.location - cursor))
            }
            result += masked.entities[index]
            cursor = range.location + range.length
        }
        if cursor < nsText.length {
            result += nsText.substring(from: cursor)
        }
        return result
    }

    /// Number of letters in `text` that sit outside any entity span.
    /// Used to decide whether a note has anything worth translating
    /// (a note that is only a link or an invoice has nothing to translate).
    static func translatableLetterCount(in text: String, knownRanges: [NSRange] = []) -> Int {
        let nsText = text as NSString
        let spans = entitySpans(in: nsText, knownRanges: knownRanges)
        var count = 0
        var cursor = 0
        var segments: [String] = []
        for span in spans {
            if span.location > cursor {
                segments.append(nsText.substring(with: NSRange(location: cursor, length: span.location - cursor)))
            }
            cursor = max(cursor, span.location + span.length)
        }
        if cursor < nsText.length {
            segments.append(nsText.substring(from: cursor))
        }
        for segment in segments {
            for scalar in segment.unicodeScalars where CharacterSet.letters.contains(scalar) {
                count += 1
            }
        }
        return count
    }

    /// The text with entity spans removed (for language detection).
    static func textWithoutEntities(_ text: String, knownRanges: [NSRange] = []) -> String {
        let nsText = text as NSString
        let spans = entitySpans(in: nsText, knownRanges: knownRanges)
        var result = ""
        var cursor = 0
        for span in spans {
            if span.location > cursor {
                result += nsText.substring(with: NSRange(location: cursor, length: span.location - cursor))
            }
            result += " "
            cursor = max(cursor, span.location + span.length)
        }
        if cursor < nsText.length {
            result += nsText.substring(from: cursor)
        }
        return result
    }

    // MARK: - Marker selection

    /// Picks a marker core ("NT", "NTT", ...) whose restore pattern does not
    /// match anywhere in the original text, so restoration can never mistake
    /// genuine text for a marker.
    static func markerCore(for text: String) -> String {
        var core = "NT"
        while let regex = restoreRegex(core: core),
              regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
            core += "T"
        }
        return core
    }

    static func restoreRegex(core: String) -> NSRegularExpression? {
        // ⌜NT12⌟ with tolerance for provider mangling: case changes, spaces
        // between characters, and common bracket substitutions.
        let spacedCore = core.map { String($0) }.joined(separator: "\\s*")
        let pattern = "[⌜\\[\\(]\\s*\(spacedCore)\\s*(\\d+)\\s*[⌟\\]\\)]"
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    // MARK: - Entity spans

    /// All entity spans in the text, sorted and non-overlapping.
    static func entitySpans(in nsText: NSString, knownRanges: [NSRange]) -> [NSRange] {
        var spans: [NSRange] = []

        // Caller-known ranges first; they win over regex matches.
        let validKnown = knownRanges
            .filter { $0.location >= 0 && $0.length > 0 && $0.location + $0.length <= nsText.length }
            .sorted { $0.location < $1.location }
        for range in validKnown {
            if let last = spans.last, range.location < last.location + last.length {
                continue // overlapping an earlier known range
            }
            spans.append(range)
        }

        // Regex scan in the gaps between known ranges.
        var gaps: [NSRange] = []
        var cursor = 0
        for span in spans {
            if span.location > cursor {
                gaps.append(NSRange(location: cursor, length: span.location - cursor))
            }
            cursor = max(cursor, span.location + span.length)
        }
        if cursor < nsText.length {
            gaps.append(NSRange(location: cursor, length: nsText.length - cursor))
        }

        var regexSpans: [NSRange] = []
        for gap in gaps {
            regexSpans.append(contentsOf: regexEntitySpans(in: nsText, range: gap))
        }

        return (spans + regexSpans).sorted { $0.location < $1.location }
    }

    private static func regexEntitySpans(in nsText: NSString, range: NSRange) -> [NSRange] {
        var candidates: [(range: NSRange, priority: Int)] = []

        for (priority, pattern) in entityPatterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern.pattern, options: pattern.options) else { continue }
            for match in regex.matches(in: nsText as String, range: range) {
                var matchRange = match.range
                if pattern.trimTrailingPunctuation {
                    matchRange = trimmingTrailingPunctuation(matchRange, in: nsText)
                }
                guard matchRange.length > 0 else { continue }
                if pattern.requiresMixedAlphanumeric {
                    let value = nsText.substring(with: matchRange)
                    let hasDigit = value.rangeOfCharacter(from: .decimalDigits) != nil
                    let hasLetter = value.rangeOfCharacter(from: .letters) != nil
                    guard hasDigit && hasLetter else { continue }
                }
                candidates.append((matchRange, priority))
            }
        }

        // Earliest first; at the same start, higher priority (lower number),
        // then longer match. Drop anything overlapping an accepted span.
        candidates.sort {
            if $0.range.location != $1.range.location { return $0.range.location < $1.range.location }
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return $0.range.length > $1.range.length
        }

        var accepted: [NSRange] = []
        var occupiedUntil = range.location
        for candidate in candidates where candidate.range.location >= occupiedUntil {
            accepted.append(candidate.range)
            occupiedUntil = candidate.range.location + candidate.range.length
        }
        return accepted
    }

    private static func trimmingTrailingPunctuation(_ range: NSRange, in nsText: NSString) -> NSRange {
        var length = range.length
        let trailing = CharacterSet(charactersIn: ".,;:!?\"'»›)]}>")
        while length > 0 {
            let lastChar = nsText.substring(with: NSRange(location: range.location + length - 1, length: 1))
            guard lastChar.rangeOfCharacter(from: trailing) != nil else { break }
            length -= 1
        }
        return NSRange(location: range.location, length: length)
    }

    private struct EntityPattern {
        let pattern: String
        var options: NSRegularExpression.Options = []
        var trimTrailingPunctuation = false
        var requiresMixedAlphanumeric = false
    }

    /// Ordered by priority: the most sensitive / most specific first.
    private static let entityPatterns: [EntityPattern] = [
        // nostr: URIs and bare bech32 identifiers (nsec included: a pasted
        // private key must never reach a provider).
        .init(pattern: "nostr:(?:npub|nprofile|note|nevent|naddr|nrelay|nsec)1[0-9a-z]+", options: [.caseInsensitive]),
        .init(pattern: "\\b(?:npub|nprofile|note|nevent|naddr|nrelay|nsec)1[0-9a-z]{20,}\\b", options: [.caseInsensitive]),
        // Lightning invoices / LNURL, with or without the lightning: scheme.
        .init(pattern: "lightning:(?:lnbc|lntb|lnbcrt|lnurl)[0-9a-z]+", options: [.caseInsensitive]),
        .init(pattern: "\\b(?:lnbc|lntb|lnbcrt)[0-9a-z]{20,}\\b", options: [.caseInsensitive]),
        .init(pattern: "\\blnurl1[0-9a-z]+\\b", options: [.caseInsensitive]),
        // Cashu tokens.
        .init(pattern: "\\bcashu[AB][A-Za-z0-9_\\-+/=]{10,}"),
        // bitcoin: URIs and addresses.
        .init(pattern: "bitcoin:[^\\s]+", options: [.caseInsensitive], trimTrailingPunctuation: true),
        .init(pattern: "\\b(?:bc1|tb1|bcrt1)[0-9a-z]{20,}\\b", options: [.caseInsensitive]),
        .init(pattern: "\\b[13][a-km-zA-HJ-NP-Z1-9]{25,34}\\b", requiresMixedAlphanumeric: true),
        // URLs.
        .init(pattern: "https?://[^\\s<>\"']+", options: [.caseInsensitive], trimTrailingPunctuation: true),
        // Email / lightning addresses (before the @mention backstop).
        .init(pattern: "\\b[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}\\b"),
        // NIP-08 positional references.
        .init(pattern: "#\\[\\d+\\]"),
        // Hashtags (backstop; known ranges normally cover these).
        .init(pattern: "#[\\p{L}\\p{N}_][\\p{L}\\p{N}_]*"),
        // @mentions (backstop).
        .init(pattern: "@[\\p{L}\\p{N}._\\-]+"),
        // Emoji shortcodes.
        .init(pattern: ":[a-zA-Z][a-zA-Z0-9_+-]*:")
    ]
}
