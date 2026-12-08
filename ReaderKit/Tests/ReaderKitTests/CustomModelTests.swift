import XCTest
@testable import ReaderKit

final class CustomModelTests: XCTestCase {
    private func client(_ format: CustomModel.Format, base: String, key: String? = "k", session: URLSession = .shared) -> ModelClient {
        ModelClient(config: CustomModel(enabled: true, preset: "x", format: format, baseURL: base, model: "m"), apiKey: key, session: session)
    }

    func testAnthropicRequest() throws {
        let request = try client(.anthropic, base: "https://api.anthropic.com/").request(system: "s", user: "u", maxTokens: 10, json: true)
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "anthropic-version"))
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        XCTAssertEqual(body["system"] as? String, "s")
        XCTAssertEqual(body["max_tokens"] as? Int, 10)
    }

    func testOpenAICompatibleRequest() throws {
        let openai = try client(.openai, base: "https://api.openai.com/v1").request(system: "s", user: "u", maxTokens: 10, json: true)
        XCTAssertEqual(openai.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(openai.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        var body = try JSONSerialization.jsonObject(with: openai.httpBody!) as! [String: Any]
        XCTAssertEqual(body["max_completion_tokens"] as? Int, 10)
        XCTAssertNotNil(body["response_format"])

        let ollama = try client(.openai, base: "http://localhost:11434/v1", key: nil).request(system: "s", user: "u", maxTokens: 10, json: false)
        XCTAssertNil(ollama.value(forHTTPHeaderField: "Authorization"))
        body = try JSONSerialization.jsonObject(with: ollama.httpBody!) as! [String: Any]
        XCTAssertEqual(body["max_tokens"] as? Int, 10)
        XCTAssertNil(body["response_format"])
    }

    func testRejectsBadBaseURL() {
        XCTAssertThrowsError(try client(.openai, base: "not a url").request(system: "", user: "", maxTokens: 1, json: false))
    }

    func testResponseParsing() throws {
        let claude = #"{"content":[{"type":"text","text":" 释义 "}],"stop_reason":"end_turn"}"#
        XCTAssertEqual(try ModelClient.text(from: Data(claude.utf8), format: .anthropic), "释义")
        let cut = #"{"content":[],"stop_reason":"max_tokens"}"#
        XCTAssertThrowsError(try ModelClient.text(from: Data(cut.utf8), format: .anthropic)) { XCTAssertEqual($0 as? ModelError, .cutOff) }
        let chat = #"{"choices":[{"message":{"content":"好"},"finish_reason":"stop"}]}"#
        XCTAssertEqual(try ModelClient.text(from: Data(chat.utf8), format: .openai), "好")
        XCTAssertEqual(try ModelClient.parseTranslations("```json\n{\"translations\": [\" 甲 \", \"乙\"]}\n```"), ["甲", "乙"])
        XCTAssertThrowsError(try ModelClient.parseTranslations("sorry"))
        XCTAssertEqual(ModelClient.error(status: 401, body: Data()), .badKey)
        XCTAssertEqual(ModelClient.error(status: 400, body: Data(#"{"error":{"message":"bad model"}}"#.utf8)), .rejected("HTTP 400: bad model"))
    }

    func testPlanSkipsDoneAndBatchesBySize() {
        let book = Book(id: "b", title: "T", author: "A", language: "en", chapters: [
            Chapter(title: "1", paragraphs: ["aaaa", "  ", "bbbb"]),
            Chapter(title: "2", paragraphs: ["cccc", "dddd"]),
        ])
        let plan = TranslationPlan(book: book, done: [[0: "甲"]], limit: 8)
        XCTAssertEqual(plan.total, 4)
        XCTAssertEqual(plan.alreadyDone, 1)
        XCTAssertEqual(plan.batches.map { $0.map(\.text) }, [["bbbb", "cccc"], ["dddd"]])
        XCTAssertEqual(plan.batches[0][0].chapter, 0)
        XCTAssertEqual(plan.batches[0][0].index, 2)
    }

    /// A model that drops a paragraph gets the batch split in half until the counts match.
    func testTranslateSplitsOnCountMismatch() async throws {
        StubProtocol.handler = { request in
            let body = try JSONSerialization.jsonObject(with: request.bodyData) as! [String: Any]
            let user = ((body["messages"] as! [[String: Any]]).last!["content"] as! String)
            let input = try JSONSerialization.jsonObject(with: Data(user[user.firstIndex(of: "[")!...].utf8)) as! [String]
            let out = input.count > 1 ? ["只有一段"] : input.map { "译:\($0)" }
            let content = String(decoding: try JSONSerialization.data(withJSONObject: ["translations": out]), as: UTF8.self)
            return try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content], "finish_reason": "stop"]]])
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let model = client(.openai, base: "https://stub.test/v1", session: URLSession(configuration: configuration))
        let result = try await model.translate(["a", "b", "c"], title: "T", author: "A")
        XCTAssertEqual(result, ["译:a", "译:b", "译:c"])
    }
}

private final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> Data)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let data = try Self.handler!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private extension URLRequest {
    /// URLProtocol sees the body as a stream.
    var bodyData: Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
