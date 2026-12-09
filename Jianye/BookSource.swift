import Foundation
import CryptoKit
import NaturalLanguage
import ReaderKit

enum BookSource {
    static let limit = 32 * 1024 * 1024
    static let sampleKey = "walden-1854"
    static let sampleTitles = [
        "Economy", "Where I Lived, and What I Lived For", "Reading", "Sounds", "Solitude", "Visitors",
        "The Bean-Field", "The Village", "The Ponds", "Baker Farm", "Higher Laws", "Brute Neighbors",
        "House-Warming", "Former Inhabitants and Winter Visitors", "Winter Animals", "The Pond in Winter",
        "Spring", "Conclusion"
    ]
    static let openingTranslation = "写下这些文字，或者说写下其中大部分的时候，我独自住在林中，离最近的邻居也有一英里。那所房子是我亲手搭的，就在马萨诸塞州康科德镇的瓦尔登湖畔。我全靠双手劳动维持生计，在那里住了两年零两个月。如今，我又暂时寄居在文明生活之中了。"

    /// The bundled sample is stored under its Chinese title; show it in the interface language.
    static func shownTitle(key: String, title: String) -> String {
        key == sampleKey ? L("瓦尔登湖", "Walden") : title
    }

    static func sample() throws -> Book {
        guard let url = Bundle.main.url(forResource: "Walden", withExtension: "txt") else { throw BookError.empty }
        let text = TextImport.normalized(try String(contentsOf: url, encoding: .utf8))
        guard let start = text.range(of: "\nWALDEN\n"),
              let end = text.range(of: "\nON THE DUTY OF CIVIL DISOBEDIENCE\n",
                                   range: start.upperBound..<text.endIndex) else { throw BookError.empty }
        let chapters = try TextImport.chapters(String(text[start.upperBound..<end.lowerBound]), named: sampleTitles)
        return Book(id: sampleKey, title: "瓦尔登湖", author: "Henry David Thoreau", language: "en", chapters: chapters)
    }

    static func local(_ url: URL) throws -> Book {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= limit else { throw BookError.tooLarge }
        return try parse(Data(contentsOf: url, options: .mappedIfSafe), name: url.lastPathComponent)
    }

    /// A downloaded EPUB, e.g. from the public-domain library.
    static func epub(_ data: Data, name: String) throws -> Book {
        try parse(data, name: name)
    }

    private static func parse(_ data: Data, name: String) throws -> Book {
        guard data.count <= limit else { throw BookError.tooLarge }
        let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let title = (name as NSString).deletingPathExtension
        if data.starts(with: [0x50, 0x4b, 0x03, 0x04]) {
            return try EPUBImport.book(data: data, id: id, fallbackTitle: title)
        }
        if MOBIImport.matches(data) {
            return try MOBIImport.book(data: data, id: id, fallbackTitle: title)
        }
        guard (name as NSString).pathExtension.lowercased() == "txt" else { throw BookError.unsupported }
        var text = TextImport.normalized(try TextImport.decode(data))
        if let start = text.range(of: #"(?im)^\*{3}\s*START OF (?:THIS|THE) PROJECT GUTENBERG[^\n]*"#,
                                  options: .regularExpression) {
            text = String(text[start.upperBound...])
            if let end = text.range(of: #"(?im)^\*{3}\s*END OF (?:THIS|THE) PROJECT GUTENBERG"#,
                                    options: .regularExpression) {
                text = String(text[..<end.lowerBound])
            }
        }
        let chapters = try TextImport.chapters(text)
        let language = NLLanguageRecognizer.dominantLanguage(for: String(text.prefix(3000)))?.rawValue
        return Book(id: id, title: title, author: "",
                    language: language, chapters: chapters)
    }
}
