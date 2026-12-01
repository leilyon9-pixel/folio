import XCTest
@testable import ReaderKit

final class ContextGlossTests: XCTestCase {
    func testRequestCarriesKeyModelAndSentence() throws {
        let request = try ContextGloss(apiKey: "test-key", model: .opus)
            .request(word: "bank", sentence: "They sat on the bank of the river.")
        XCTAssertEqual(request.url, ContextGloss.endpoint)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "server-side-fallback-2026-07-01")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "claude-opus-5-5")
        XCTAssertEqual(body["fallbacks"] as? String, "default")
        XCTAssertNil(body["temperature"])
        let message = try XCTUnwrap((body["messages"] as? [[String: Any]])?.first)
        let content = try XCTUnwrap(message["content"] as? String)
        XCTAssertTrue(content.contains("bank"))
        XCTAssertTrue(content.contains("<sentence>They sat on the bank of the river.</sentence>"))
    }

    func testHaikuSkipsServerFallback() throws {
        let request = try ContextGloss(apiKey: "k", model: .haiku).request(word: "a", sentence: "b")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertNil(request.value(forHTTPHeaderField: "anthropic-beta"))
        XCTAssertNil(body["fallbacks"])
    }

    func testParseJoinsTextBlocksAndSkipsThinking() throws {
        let json = """
            {"stop_reason":"end_turn","content":[
              {"type":"thinking","thinking":""},
              {"type":"text","text":"n. 河岸\\n"},
              {"type":"text","text":"on the bank of the river 指河边。"}]}
            """
        XCTAssertEqual(try ContextGloss.parse(Data(json.utf8), status: 200), "n. 河岸\non the bank of the river 指河边。")
    }

    func testParseMapsFailures() {
        let error = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"bad model"}}"#.utf8)
        XCTAssertThrowsError(try ContextGloss.parse(error, status: 401)) { XCTAssertEqual($0 as? GlossError, .unauthorized) }
        XCTAssertThrowsError(try ContextGloss.parse(error, status: 429)) { XCTAssertEqual($0 as? GlossError, .rateLimited) }
        XCTAssertThrowsError(try ContextGloss.parse(error, status: 529)) { XCTAssertEqual($0 as? GlossError, .unavailable) }
        XCTAssertThrowsError(try ContextGloss.parse(error, status: 400)) { XCTAssertEqual($0 as? GlossError, .rejected("bad model")) }
        let refusal = Data(#"{"stop_reason":"refusal","content":[]}"#.utf8)
        XCTAssertThrowsError(try ContextGloss.parse(refusal, status: 200)) { XCTAssertEqual($0 as? GlossError, .refused) }
        let empty = Data(#"{"stop_reason":"end_turn","content":[]}"#.utf8)
        XCTAssertThrowsError(try ContextGloss.parse(empty, status: 200)) { XCTAssertEqual($0 as? GlossError, .empty) }
    }
}
