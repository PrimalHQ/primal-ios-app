import XCTest
@testable import Primal

final class NoteTranslationServiceTests: XCTestCase {
    func testValidatesProviderURLBeforeSaving() {
        XCTAssertEqual(
            NoteTranslationSettings.validatedEndpoint("  https://translate.example/translate  ")?.absoluteString,
            "https://translate.example/translate"
        )
        XCTAssertNil(NoteTranslationSettings.validatedEndpoint("http://translate.example/translate"))
        XCTAssertNil(NoteTranslationSettings.validatedEndpoint("https://user:password@translate.example/translate"))
        XCTAssertNil(NoteTranslationSettings.validatedEndpoint("translate.example/translate"))
        XCTAssertNil(NoteTranslationSettings.validatedEndpoint("https://translate.example/translate#fragment"))
    }

    func testNormalizesLanguageCodes() {
        XCTAssertEqual(NoteTranslationSettings.validatedLanguage(" PT-br "), "pt-br")
        XCTAssertEqual(NoteTranslationSettings.validatedLanguage(" es "), "es")
        XCTAssertNil(NoteTranslationSettings.validatedLanguage("Portuguese"))
        XCTAssertNil(NoteTranslationSettings.validatedLanguage("en 1"))
        XCTAssertNil(NoteTranslationSettings.validatedLanguage(""))
    }

    func testRoundTripsProtectedEntitiesLiterally() {
        let entities = ["https://example.org/?q=$&", "nostr:npub1example", "#cafe\u{0301}"]
        let suffix = entities.joined(separator: " ")
        let protected = NoteTranslationService.protectEntities(in: "Hola \(suffix)")
        for entity in entities {
            XCTAssertFalse(protected.text.contains(entity))
        }
        XCTAssertEqual(
            protected.restore(in: protected.text.replacingOccurrences(of: "Hola", with: "Hello")),
            "Hello \(suffix)"
        )
    }

    func testPreservesOriginalPlaceholderLikeText() {
        let text = "Hola PRIMALENTITY_0_TOKEN https://example.org/"
        let protected = NoteTranslationService.protectEntities(in: text)
        XCTAssertTrue(protected.text.contains("PRIMALENTITY_0_TOKEN"))
        XCTAssertEqual(protected.restore(in: protected.text), text)
    }

    func testRejectsMissingOrDuplicatedEntities() {
        let protected = NoteTranslationService.protectEntities(in: "Hola https://example.org/")
        XCTAssertNil(protected.restore(in: "Hello"))
        XCTAssertNil(protected.restore(in: "\(protected.text) \(protected.text)"))
    }
}
