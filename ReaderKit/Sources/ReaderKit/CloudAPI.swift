import Foundation
import CryptoKit
import Security

/// Client for the Folio backend: sign-in, word glosses, whole-book translation, and the public-domain catalog.
public struct CloudAPI: Sendable {
    /// The server the app was built for: the `FolioServer` Info.plist key, set from `FOLIO_SERVER` in Config/.
    /// Empty in the open-source build, which runs standalone.
    public static let configuredServer: String = {
        let value = Bundle.main.object(forInfoDictionaryKey: "FolioServer") as? String ?? ""
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }()
    public static let serverKey = "cloud.server"

    /// Whether this build has a server. Without one, every cloud feature is hidden.
    public static var isConfigured: Bool { URL(string: configuredServer)?.host != nil }

    public static var server: URL {
        let stored = UserDefaults.standard.string(forKey: serverKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = stored?.isEmpty == false ? stored! : configuredServer
        return URL(string: address) ?? URL(string: "https://folio.invalid")!
    }

    public let base: URL
    public let token: String?
    private let session: URLSession

    public init(base: URL = CloudAPI.server, token: String? = CloudToken.load(), session: URLSession = .shared) {
        self.base = base
        self.token = token
        self.session = session
    }

    // MARK: Models

    public struct Quota: Codable, Sendable, Equatable {
        public let month: String
        public let freeBooksUsed: Int
        public let freeBooksLimit: Int
        public let unlimited: Bool
    }

    public struct Profile: Codable, Sendable, Equatable {
        public let id: Int
        public let accountToken: String
        public let isAdmin: Bool
        public let subscribed: Bool
        public let subscriptionExpiresMs: Int64?
        public let quota: Quota
    }

    public struct Job: Codable, Sendable, Equatable {
        public let id: Int
        public let bookId: Int
        public let status: String
        public let total: Int
        public let done: Int
        public let error: String?
        public var finished: Bool { status == "done" || status == "failed" }
    }

    public struct Submission: Codable, Sendable, Equatable {
        public let bookId: Int
        public let paragraphs: Int
        public let cached: Int
        public let missing: Int
        public let usesFreeQuota: Bool
        public let quotaExceeded: Bool?
        public let job: Job?
    }

    public struct CatalogBook: Codable, Sendable, Identifiable, Equatable {
        public let id: Int
        public let title: String
        public let author: String
        public let translatedParagraphs: Int
    }

    private struct SignInResponse: Decodable { let token: String; let user: Profile }
    private struct GlossResponse: Decodable { let text: String }
    private struct TranslationsResponse: Decodable { let translations: [String: String] }
    private struct SearchResponse: Decodable { let results: [CatalogBook] }

    // MARK: Calls

    /// Exchanges a Sign in with Apple identity token for a session, stored in the keychain.
    public func signIn(identityToken: String) async throws -> Profile {
        let response: SignInResponse = try await call("POST", "v1/auth/apple", body: ["identity_token": identityToken])
        CloudToken.save(response.token)
        return response.user
    }

    /// Debug builds signed by a free developer team can't use Sign in with Apple; they use the server's dev password.
    public func signIn(password: String) async throws -> Profile {
        let response: SignInResponse = try await call("POST", "v1/auth/password", body: ["password": password])
        CloudToken.save(response.token)
        return response.user
    }

    public func signOut() async {
        _ = try? await send("POST", "v1/auth/signout", body: [String: String]())
        CloudToken.delete()
    }

    public func profile() async throws -> Profile { try await call("GET", "v1/me") }

    public func verify(signedTransaction: String) async throws -> Profile {
        try await call("POST", "v1/subscription/verify", body: ["signed_transaction": signedTransaction])
    }

    public func explain(word: String, sentence: String) async throws -> String {
        let response: GlossResponse = try await call("POST", "v1/gloss", body: ["word": word, "sentence": sentence])
        return response.text
    }

    public func submit(_ book: Book, gutenbergID: Int?, dryRun: Bool) async throws -> Submission {
        struct Body: Encodable {
            let title: String, author: String, chapters: [[String]], gutenbergId: Int?, dryRun: Bool
        }
        return try await call("POST", "v1/books/translate", body: Body(
            title: book.title, author: book.author, chapters: book.chapters.map(\.paragraphs),
            gutenbergId: gutenbergID, dryRun: dryRun))
    }

    public func job(_ id: Int) async throws -> Job { try await call("GET", "v1/jobs/\(id)") }

    /// Cached translations for each chapter, as passage index -> translation.
    public func translations(bookID: Int, book: Book) async throws -> [[Int: String]] {
        let hashes = book.chapters.map { $0.paragraphs.map(Self.paragraphHash) }
        let unique = Array(Set(hashes.joined()))
        var found: [String: String] = [:]
        for start in stride(from: 0, to: unique.count, by: 5000) {
            let chunk = Array(unique[start..<min(start + 5000, unique.count)])
            let response: TranslationsResponse = try await call("POST", "v1/books/\(bookID)/translations", body: ["hashes": chunk])
            found.merge(response.translations) { _, new in new }
        }
        return hashes.map { chapter in
            Dictionary(uniqueKeysWithValues: chapter.enumerated().compactMap { index, hash in found[hash].map { (index, $0) } })
        }
    }

    /// Translations for just these paragraph hashes (only the pages the device still needs).
    public func translations(bookID: Int, hashes: [String]) async throws -> [String: String] {
        var found: [String: String] = [:]
        let unique = Array(Set(hashes))
        for start in stride(from: 0, to: unique.count, by: 5000) {
            let chunk = Array(unique[start..<min(start + 5000, unique.count)])
            let response: TranslationsResponse = try await call("POST", "v1/books/\(bookID)/translations", body: ["hashes": chunk])
            found.merge(response.translations) { _, new in new }
        }
        return found
    }

    public func search(_ query: String) async throws -> [CatalogBook] {
        var components = URLComponents(url: base.appendingPathComponent("v1/catalog/search"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        let response: SearchResponse = try await call("GET", components.url!)
        return response.results
    }

    public func epub(_ gutenbergID: Int) async throws -> Data {
        try await send("GET", base.appendingPathComponent("v1/catalog/\(gutenbergID)/epub"), body: Optional<String>.none, timeout: 180)
    }

    // MARK: Paragraph identity (must match server/folio_server/translate.py)

    /// SHA-256 of the paragraph after NFC normalization, collapsing whitespace runs to one space and trimming.
    public static func paragraphHash(_ text: String) -> String {
        let collapsed = text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return SHA256.hash(data: Data(collapsed.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Transport

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private func call<T: Decodable>(_ method: String, _ path: String) async throws -> T {
        try await call(method, base.appendingPathComponent(path))
    }

    private func call<T: Decodable, B: Encodable>(_ method: String, _ path: String, body: B) async throws -> T {
        let data = try await send(method, base.appendingPathComponent(path), body: body)
        return try decode(data)
    }

    private func call<T: Decodable>(_ method: String, _ url: URL) async throws -> T {
        try decode(try await send(method, url, body: Optional<String>.none))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try Self.decoder.decode(T.self, from: data) } catch {
            throw CloudError.serverFailed(L("无法读取服务器的回应（服务器版本可能过旧）。", "Couldn’t read the server’s response (the server may be out of date)."))
        }
    }

    @discardableResult
    private func send<B: Encodable>(_ method: String, _ path: String, body: B) async throws -> Data {
        try await send(method, base.appendingPathComponent(path), body: body)
    }

    func request<B: Encodable>(_ method: String, _ url: URL, body: B?, timeout: TimeInterval = 60) throws -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.encoder.encode(body)
        }
        return request
    }

    private func send<B: Encodable>(_ method: String, _ url: URL, body: B?, timeout: TimeInterval = 60) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request(method, url, body: body, timeout: timeout))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw CloudError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw CloudError(status: status, body: data) }
        return data
    }
}

public enum CloudError: LocalizedError, Equatable {
    case signedOut, quotaExceeded, glossLimit, notPublicDomain, tooLarge, offline, unavailable
    case rejected(String)
    /// The server answered with an error and said why (for example the model provider failed).
    case serverFailed(String)

    init(status: Int, body: Data) {
        let detail = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["detail"] as? String ?? ""
        switch (status, detail) {
        case (401, _): self = .signedOut
        case (402, _): self = .quotaExceeded
        case (429, _): self = .glossLimit
        case (413, _): self = .tooLarge
        case (_, "not_public_domain"), (_, "not_in_public_domain_catalog"): self = .notPublicDomain
        case (500..., ""), (0, _): self = .unavailable
        case (500..., _): self = .serverFailed(detail)
        default: self = .rejected(detail.isEmpty ? "HTTP \(status)" : detail)
        }
    }

    public var errorDescription: String? {
        switch self {
        case .signedOut: L("请先在设置里用 Apple 登录。", "Sign in with Apple in Settings first.")
        case .quotaExceeded: L("本月的免费整书翻译已用完。订阅后可翻译任意书籍。", "This month’s free book translation is used up. Subscribe to translate any book.")
        case .glossLimit: L("今天的本句释义次数已用完，明天再试，或订阅以提高额度。", "You’ve reached today’s explanation limit. Try again tomorrow, or subscribe for more.")
        case .notPublicDomain: L("这本书不在公版书库中。", "This book isn’t in the public-domain library.")
        case .tooLarge: L("这本书太大，无法整本翻译。", "This book is too large to translate at once.")
        case .offline: L("无法连接服务器，请检查网络。", "Couldn’t reach the server. Check your connection.")
        case .unavailable: L("服务器暂时不可用，请稍后再试。", "The server is unavailable. Try again later.")
        case .rejected(let detail): L("请求失败：\(detail)", "Request failed: \(detail)")
        case .serverFailed(let detail): L("服务器出错：\(detail)", "Server error: \(detail)")
        }
    }
}

/// The backend session token, kept in the device keychain.
public enum CloudToken {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "folio.cloud",
        kSecAttrAccount as String: "session"
    ]

    /// The session token, or nil when signed out or when the build has no server (standalone).
    public static func load() -> String? {
        guard CloudAPI.isConfigured else { return nil }
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else { return nil }
        return token
    }

    @discardableResult
    public static func save(_ token: String) -> Bool {
        delete()
        var item = query
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    public static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
