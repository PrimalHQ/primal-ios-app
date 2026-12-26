//
//  NoteTranslationTests.swift
//  PrimalTests

import XCTest
@testable import Primal

final class NoteTranslationTests: XCTestCase {
    
    func testMaskingKeepsLinksMentionsAndInvoices() {
        let text = "Hola https://example.com/a mira nostr:npub1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqsz4f2k0 #bitcoin @alice lnbc1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq"
        let masked = NoteTranslationMasking.mask(text)
        
        XCTAssertFalse(masked.text.contains("https://example.com"))
        XCTAssertFalse(masked.text.contains("#bitcoin"))
        XCTAssertFalse(masked.text.contains("@alice"))
        XCTAssertFalse(masked.text.contains("lnbc1"))
        XCTAssertEqual(NoteTranslationMasking.restore(masked.text, tokens: masked.tokens, namespace: masked.namespace), text)
    }
    
    func testMaskingPreservesLiteralPlaceholderTextAndToleratesSpaces() {
        let text = "Check PRIMALXLT0XLT and [[T0]] at https://primal.net"
        let masked = NoteTranslationMasking.mask(text)
        let spaced = masked.text.replacingOccurrences(
            of: NoteTranslationMasking.placeholder(0, namespace: masked.namespace),
            with: "\(masked.namespace) 0 XLT"
        )
        XCTAssertEqual(NoteTranslationMasking.restore(spaced, tokens: masked.tokens, namespace: masked.namespace), text)
    }
    
    func testRestoreFailsWhenPlaceholderIsLost() {
        let masked = NoteTranslationMasking.mask("Hola https://example.com y https://primal.net")
        let broken = masked.text.replacingOccurrences(of: NoteTranslationMasking.placeholder(0, namespace: masked.namespace), with: "")
        XCTAssertNil(NoteTranslationMasking.restore(broken, tokens: masked.tokens, namespace: masked.namespace))
    }
    
    func testRestoreHandlesTwoDigitPlaceholders() {
        let tokens = (0..<12).map { "token\($0)" }
        let text = (0..<12).map { NoteTranslationMasking.placeholder($0) }.joined(separator: " ")
        XCTAssertEqual(NoteTranslationMasking.restore(text, tokens: tokens), tokens.joined(separator: " "))
    }
    
    func testLetterCountIgnoresLinksOnlyNotes() {
        XCTAssertEqual(NoteTranslationMasking.letterCount("https://example.com/some/page"), 0)
        XCTAssertGreaterThan(NoteTranslationMasking.letterCount("Hola mundo https://example.com"), 2)
    }
    
    func testEndpointNormalization() {
        XCTAssertEqual(NoteTranslationSettings.normalizedEndpoint("libretranslate.example")?.absoluteString, "https://libretranslate.example/translate")
        XCTAssertEqual(NoteTranslationSettings.normalizedEndpoint("https://libretranslate.example/")?.absoluteString, "https://libretranslate.example/translate")
        XCTAssertEqual(NoteTranslationSettings.normalizedEndpoint("https://libretranslate.example/translate")?.absoluteString, "https://libretranslate.example/translate")
        XCTAssertEqual(NoteTranslationSettings.normalizedEndpoint("http://192.168.1.20:5000")?.absoluteString, "http://192.168.1.20:5000/translate")
        XCTAssertNil(NoteTranslationSettings.normalizedEndpoint("http://libretranslate.example"))
        XCTAssertNil(NoteTranslationSettings.normalizedEndpoint("not a url"))
        XCTAssertNil(NoteTranslationSettings.normalizedEndpoint(""))
    }
    
    func testChunksStayUnderLimitAndKeepText() {
        let text = Array(repeating: "Esta es una frase de prueba sobre bitcoin y nostr.", count: 40).joined(separator: " ")
        let chunks = NoteTranslationProviders.chunks(text, maxLength: 450)
        XCTAssertGreaterThan(chunks.count, 1)
        for chunk in chunks {
            XCTAssertLessThanOrEqual(chunk.count, 450)
        }
        XCTAssertEqual(chunks.joined(), text)
    }
    
    func testCacheEvictsLeastRecentlyUsed() {
        let cache = NoteTranslationCache(limit: 2)
        cache.insert(.init(text: "a", sourceLanguage: nil), for: "a")
        cache.insert(.init(text: "b", sourceLanguage: nil), for: "b")
        _ = cache.value(for: "a")
        cache.insert(.init(text: "c", sourceLanguage: nil), for: "c")
        
        XCTAssertNil(cache.value(for: "b"))
        XCTAssertEqual(cache.value(for: "a")?.text, "a")
        XCTAssertEqual(cache.value(for: "c")?.text, "c")
    }
}
