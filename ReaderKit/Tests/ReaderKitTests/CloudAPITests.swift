import XCTest
@testable import ReaderKit

final class CloudAPITests: XCTestCase {
    /// Expected values come from server/folio_server/translate.py paragraph_hash; the two must agree
    /// or cached translations will not map back onto passages.
    func testParagraphHashMatchesServer() {
        let vectors = [
            ("It was a bright cold day.", "037b540e822033f4d99a098078145e8a6238b8eb5e203ddcbf0e052eed791b4b"),
            ("  Second  chapter\n text.\t", "866254e29051be71822223a16f4530ecb0afb947c6db571c30b126bbf4e82d13"),
            ("Cafe\u{301} au lait", "793e7643ce558259f6fe71f9ecaaf268acbcd011a2bb4c7f561df05a133d4d08"),
            ("Tab\there\u{a0}nbsp", "27b73031221823654283597b06283d6bee6e820396c799b06feb446e84c7fcd3"),
            ("“Quoted” — dash…", "8b223264bf731333d6179d367ac8c05ed1ab3735f44fc1c0ee89cb61a93e242e"),
        ]
        for (text, hash) in vectors { XCTAssertEqual(CloudAPI.paragraphHash(text), hash, text) }
    }

    func testRequestUsesSnakeCaseAndBearerToken() throws {
        struct Body: Encodable { let gutenbergId: Int; let dryRun: Bool }
        let api = CloudAPI(base: URL(string: "http://example.test")!, token: "abc")
        let request = try api.request("POST", URL(string: "http://example.test/v1/books/translate")!,
                                      body: Body(gutenbergId: 205, dryRun: true))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        XCTAssertEqual(json["gutenberg_id"] as? Int, 205)
        XCTAssertEqual(json["dry_run"] as? Bool, true)
    }

    func testDecodesServerProfileAndSubmission() throws {
        let profile = #"{"id":1,"account_token":"u","is_admin":true,"subscribed":false,"subscription_expires_ms":null,"quota":{"month":"2026-12","free_books_used":0,"free_books_limit":1,"unlimited":true}}"#
        let decoded = try CloudAPI.decoder.decode(CloudAPI.Profile.self, from: Data(profile.utf8))
        XCTAssertTrue(decoded.isAdmin)
        XCTAssertTrue(decoded.quota.unlimited)
        let submission = #"{"book_id":3,"paragraphs":4,"cached":1,"missing":3,"job":{"id":9,"book_id":3,"status":"queued","total":3,"done":0,"error":null},"uses_free_quota":true}"#
        let sub = try CloudAPI.decoder.decode(CloudAPI.Submission.self, from: Data(submission.utf8))
        XCTAssertEqual(sub.job?.id, 9)
        XCTAssertNil(sub.quotaExceeded)
    }

    func testErrorMapping() {
        XCTAssertEqual(CloudError(status: 402, body: Data(#"{"detail":"quota_exceeded"}"#.utf8)), .quotaExceeded)
        XCTAssertEqual(CloudError(status: 400, body: Data(#"{"detail":"not_public_domain"}"#.utf8)), .notPublicDomain)
        XCTAssertEqual(CloudError(status: 401, body: Data()), .signedOut)
        XCTAssertEqual(CloudError(status: 502, body: Data()), .unavailable)
        XCTAssertEqual(CloudError(status: 502, body: Data(#"{"detail":"gloss_failed: no key"}"#.utf8)), .serverFailed("gloss_failed: no key"))
    }
}
