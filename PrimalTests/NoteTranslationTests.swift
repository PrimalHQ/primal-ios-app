//
//  NoteTranslationTests.swift
//  PrimalTests
//
//  Tests for note translation masking, eligibility, caching and the
//  LibreTranslate provider client.
//

import XCTest
@testable import Primal

final class NoteTranslationMaskingTests: XCTestCase {

    private func roundTrip(_ text: String, knownRanges: [NSRange] = []) throws -> String {
        let masked = NoteTranslationMasking.mask(text: text, knownRanges: knownRanges)
        return try NoteTranslationMasking.restore(translated: masked.text, masked: masked)
    }

    func testRoundTripPlainText() throws {
        let text = "Hola mundo, esto es una prueba"
        XCTAssertEqual(try roundTrip(text), text)
    }

    func testMaskedTextHidesEntities() {
        let nsec = "nsec1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq"
        let text = "no compartas esto \(nsec) por favor"
        let masked = NoteTranslationMasking.mask(text: text)
        XCTAssertFalse(masked.text.contains("nsec1"))
        XCTAssertEqual(masked.entities, [nsec])
    }

    func testRoundTripAllEntityKinds() throws {
        let text = """
        Mira nostr:npub1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq y \
        nevent1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq \
        paga lnbc10u1pqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq \
        o lnurl1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq \
        cashuAeyJ0b2tlbiI6W3sicHJvb2ZzIjpbXX1dfQ== \
        bc1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq \
        https://example.com/path?a=1. #nostr :party_parrot: escríbeme a alice@primal.net #[0]
        """
        let masked = NoteTranslationMasking.mask(text: text)
        for entity in masked.entities {
            XCTAssertFalse(masked.text.contains(entity), "entity leaked into masked text: \(entity)")
        }
        XCTAssertEqual(try NoteTranslationMasking.restore(translated: masked.text, masked: masked), text)
    }

    func testURLTrailingPunctuationStaysOutsideMask() throws {
        let text = "Visita https://example.com/hola."
        let masked = NoteTranslationMasking.mask(text: text)
        XCTAssertEqual(masked.entities, ["https://example.com/hola"])
        XCTAssertTrue(masked.text.hasSuffix("."))
        XCTAssertEqual(try NoteTranslationMasking.restore(translated: masked.text, masked: masked), text)
    }

    func testKnownRangesTakePrecedence() throws {
        let text = "Hola @alice mira example.com/hola"
        let nsText = text as NSString
        let mentionRange = nsText.range(of: "@alice")
        let urlRange = nsText.range(of: "example.com/hola")
        let masked = NoteTranslationMasking.mask(text: text, knownRanges: [mentionRange, urlRange])
        XCTAssertEqual(masked.entities, ["@alice", "example.com/hola"])
        XCTAssertEqual(try NoteTranslationMasking.restore(translated: masked.text, masked: masked), text)
    }

    func testRestoreToleratesProviderMangling() throws {
        let text = "Hola #nostr mundo"
        let masked = NoteTranslationMasking.mask(text: text)
        XCTAssertEqual(masked.entities, ["#nostr"])
        // Provider lowercased brackets to [], added spaces and changed case.
        let mangled = masked.text
            .replacingOccurrences(of: "⌜", with: "[")
            .replacingOccurrences(of: "⌟", with: "]")
            .replacingOccurrences(of: "NT", with: "n t")
        XCTAssertEqual(try NoteTranslationMasking.restore(translated: mangled, masked: masked), text)
    }

    func testRestoreThrowsOnMissingMarker() {
        let text = "Hola #nostr mundo"
        let masked = NoteTranslationMasking.mask(text: text)
        XCTAssertThrowsError(try NoteTranslationMasking.restore(translated: "Hello world", masked: masked)) { error in
            guard case NoteTranslationMaskingError.missingMarker(0) = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }

    func testMarkerCollisionAvoidance() throws {
        // Text that literally contains a marker-looking token.
        let text = "El token ⌜NT0⌟ y #nostr"
        let masked = NoteTranslationMasking.mask(text: text)
        XCTAssertNotEqual(masked.markerCore, "NT")
        XCTAssertEqual(try NoteTranslationMasking.restore(translated: masked.text, masked: masked), text)
    }

    func testTranslatableLetterCount() {
        XCTAssertEqual(NoteTranslationMasking.translatableLetterCount(in: "https://example.com"), 0)
        XCTAssertEqual(NoteTranslationMasking.translatableLetterCount(in: "lnbc10u1pqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq"), 0)
        XCTAssertGreaterThanOrEqual(NoteTranslationMasking.translatableLetterCount(in: "Hola #nostr"), 4)
        XCTAssertGreaterThanOrEqual(NoteTranslationMasking.translatableLetterCount(in: "你好世界"), 4)
    }

    func testTextWithoutEntities() {
        let stripped = NoteTranslationMasking.textWithoutEntities("Hola #nostr https://example.com")
        XCTAssertFalse(stripped.contains("nostr"))
        XCTAssertFalse(stripped.contains("example"))
        XCTAssertTrue(stripped.contains("Hola"))
    }
}

final class NoteTranslationRangeTests: XCTestCase {
    func testRecomputeRangesAfterTranslation() {
        let specs = [
            ParsedElement(position: 5, length: 6, text: "@alice", reference: "pubkey1"),
            ParsedElement(position: 17, length: 7, text: "#nostr", reference: "#nostr")
        ]
        let translated = "Hello @alice look at #nostr please"
        let ranges = ParsedContent.recomputeRanges(specs: specs, in: translated)
        XCTAssertEqual(ranges.count, 2)
        XCTAssertEqual(ranges[0].position, 6)
        XCTAssertEqual(ranges[0].reference, "pubkey1")
        XCTAssertEqual(ranges[1].position, 21)
    }

    func testRecomputeRangesDropsVanishedElements() {
        let specs = [ParsedElement(position: 0, length: 6, text: "@alice", reference: "pubkey1")]
        XCTAssertTrue(ParsedContent.recomputeRanges(specs: specs, in: "Hello world").isEmpty)
    }

    func testRecomputeRangesDedupesSpecs() {
        let spec = ParsedElement(position: 0, length: 6, text: "@alice", reference: "pubkey1")
        let ranges = ParsedContent.recomputeRanges(specs: [spec, spec], in: "@alice @alice")
        XCTAssertEqual(ranges.count, 2)
    }
}

final class NoteTranslationSettingsTests: XCTestCase {
    func testEndpointNormalization() {
        XCTAssertEqual(
            NoteTranslationSettings.normalizedEndpoint("https://libretranslate.com")?.absoluteString,
            "https://libretranslate.com"
        )
        XCTAssertEqual(
            NoteTranslationSettings.normalizedEndpoint(" https://example.com/translate ")?.absoluteString,
            "https://example.com"
        )
        XCTAssertEqual(
            NoteTranslationSettings.normalizedEndpoint("example.com:5000/")?.absoluteString,
            "https://example.com:5000"
        )
        XCTAssertEqual(
            NoteTranslationSettings.normalizedEndpoint("http://localhost:5000")?.absoluteString,
            "http://localhost:5000"
        )
        XCTAssertNil(NoteTranslationSettings.normalizedEndpoint(""))
        XCTAssertNil(NoteTranslationSettings.normalizedEndpoint("not a url"))
        XCTAssertNil(NoteTranslationSettings.normalizedEndpoint("ftp://example.com"))
    }

    func testLanguageNormalization() {
        XCTAssertEqual(NoteTranslationLanguage.normalizedCode(forLocaleIdentifier: "en-US"), "en")
        XCTAssertEqual(NoteTranslationLanguage.normalizedCode(forLocaleIdentifier: "es"), "es")
        XCTAssertEqual(NoteTranslationLanguage.normalizedCode(forLocaleIdentifier: "zh-Hans-CN"), "zh")
        XCTAssertEqual(NoteTranslationLanguage.normalizedCode(forLocaleIdentifier: "zh-Hant-TW"), "zt")
        XCTAssertEqual(NoteTranslationLanguage.normalizedCode(forLocaleIdentifier: "pt-BR"), "pt")
    }
}

final class NoteTranslationCacheTests: XCTestCase {
    func testLRUEvictionByCount() {
        let cache = NoteTranslationCache(maxEntries: 2, maxBytes: 1024)
        cache.set("a", result: .init(text: "A", sourceLanguage: nil))
        cache.set("b", result: .init(text: "B", sourceLanguage: nil))
        XCTAssertNotNil(cache.get("a")) // a becomes most recently used
        cache.set("c", result: .init(text: "C", sourceLanguage: nil))
        XCTAssertNil(cache.get("b"))
        XCTAssertNotNil(cache.get("a"))
        XCTAssertNotNil(cache.get("c"))
    }

    func testLRUEvictionByBytes() {
        let cache = NoteTranslationCache(maxEntries: 100, maxBytes: 10)
        cache.set("a", result: .init(text: "12345678", sourceLanguage: nil))
        cache.set("b", result: .init(text: "12345678", sourceLanguage: nil))
        XCTAssertNil(cache.get("a"))
        XCTAssertNotNil(cache.get("b"))
    }

    func testOversizedEntryRejected() {
        let cache = NoteTranslationCache(maxEntries: 10, maxBytes: 4)
        cache.set("a", result: .init(text: "12345", sourceLanguage: nil))
        XCTAssertNil(cache.get("a"))
    }

    func testCacheKeyDependsOnTargetAndEndpoint() {
        let endpoint = URL(string: "https://example.com")!
        let other = URL(string: "https://other.example.com")!
        XCTAssertNotEqual(
            NoteTranslationManager.cacheKey(text: "Hola", target: "en", endpoint: endpoint),
            NoteTranslationManager.cacheKey(text: "Hola", target: "fr", endpoint: endpoint)
        )
        XCTAssertNotEqual(
            NoteTranslationManager.cacheKey(text: "Hola", target: "en", endpoint: endpoint),
            NoteTranslationManager.cacheKey(text: "Hola", target: "en", endpoint: other)
        )
    }
}

final class LibreTranslateClientTests: XCTestCase {
    func testParseResponseWithDetectedLanguage() throws {
        let data = Data(#"{"translatedText":"Hello world","detectedLanguage":{"language":"es","confidence":92}}"#.utf8)
        let result = try LibreTranslateClient.parseResponse(data)
        XCTAssertEqual(result.text, "Hello world")
        XCTAssertEqual(result.sourceLanguage, "es")
    }

    func testParseResponseWithoutDetectedLanguage() throws {
        let data = Data(#"{"translatedText":"Hello"}"#.utf8)
        let result = try LibreTranslateClient.parseResponse(data)
        XCTAssertEqual(result.text, "Hello")
        XCTAssertNil(result.sourceLanguage)
    }

    func testParseResponseRejectsGarbage() {
        XCTAssertThrowsError(try LibreTranslateClient.parseResponse(Data("nope".utf8)))
        XCTAssertThrowsError(try LibreTranslateClient.parseResponse(Data(#"{"translatedText":""}"#.utf8)))
    }

    func testTranslateSendsMaskedTextOnly() async throws {
        StubURLProtocol.handler = { request in
            let body = StubURLProtocol.bodyString(from: request)
            XCTAssertFalse(body.contains("nsec1"), "nsec leaked into provider request")
            XCTAssertTrue(body.contains("NT0"), "marker missing from provider request")
            let data = Data(#"{"translatedText":"do not share ⌜NT0⌟ please","detectedLanguage":{"language":"es","confidence":88}}"#.utf8)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, data)
        }
        let client = LibreTranslateClient(session: StubURLProtocol.session())
        let nsec = "nsec1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq"
        let masked = NoteTranslationMasking.mask(text: "no compartas \(nsec) por favor")
        let result = try await client.translate(
            text: masked.text, target: "en",
            endpoint: URL(string: "https://example.com")!, apiKey: ""
        )
        XCTAssertEqual(try NoteTranslationMasking.restore(translated: result.text, masked: masked),
                       "do not share \(nsec) please")
        XCTAssertEqual(result.sourceLanguage, "es")
    }

    func testTranslateProviderError() async {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }
        let client = LibreTranslateClient(session: StubURLProtocol.session())
        do {
            _ = try await client.translate(text: "Hola", target: "en", endpoint: URL(string: "https://example.com")!, apiKey: "")
            XCTFail("expected provider error")
        } catch NoteTranslationError.provider(let statusCode) {
            XCTAssertEqual(statusCode, 429)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}

/// URLProtocol stub so provider tests never touch the network.
final class StubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    /// URLSession may hand the body over as a stream instead of Data.
    static func bodyString(from request: URLRequest) -> String {
        if let body = request.httpBody {
            return String(decoding: body, as: UTF8.self)
        }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return String(decoding: data, as: UTF8.self)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
