import XCTest
@testable import Primal

final class NoteTranslationServiceTests: XCTestCase {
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
