import Foundation
import SwiftData
import ReaderKit
import CryptoKit

@Model final class VocabularyEntry {
    @Attribute(.unique) var key: String
    var word: String
    var meaning: String?
    var contextMeaning: String?
    var sentence: String
    var bookTitle: String
    var chapterTitle: String
    var source: String
    var added: Date

    init(key: String, word: String, meaning: String?, sentence: String, bookTitle: String,
         chapterTitle: String, source: String, contextMeaning: String? = nil) {
        self.key = key
        self.word = word
        self.meaning = meaning
        self.contextMeaning = contextMeaning
        self.sentence = sentence
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        self.source = source
        added = .now
    }

    static func identity(book: String, place: Place, source: String, word: String, sentence: String) -> String {
        let fields = [book, place.id, source, word.lowercased(), sentence]
        let bytes = fields.map { "\($0.utf8.count):\($0)" }.joined().utf8
        return SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
    }
}

@Model final class Volume {
    @Attribute(.unique) var key: String
    var title: String
    var author: String
    var preferredVersion: String?
    var language: String?
    var chapterCount: Int
    var chapterIndex: Int
    var passageIndex: Int
    var lastOpened: Date
    /// Set for books from the public-domain library, so the server can treat them as public domain.
    var gutenbergID: Int?
    @Attribute(.externalStorage) var content: Data
    /// "pdf" for books read as fixed pages; nil for books read as passages. For a PDF, chapterCount is its page
    /// count and chapterIndex the page last read.
    var format: String? = nil

    var isPDF: Bool { format == "pdf" }

    init(pdf item: PDFLibrary.Imported) {
        key = item.key
        title = item.title
        author = item.author
        chapterCount = item.pages
        chapterIndex = 0
        passageIndex = 0
        lastOpened = .now
        content = Data()
        format = "pdf"
    }

    init(_ book: Book) throws {
        key = book.id
        title = book.title
        author = book.author
        language = book.language
        chapterCount = book.chapters.count
        chapterIndex = 0
        passageIndex = 0
        lastOpened = .now
        content = try JSONEncoder().encode(book.chapters)
    }

    func open() throws -> Book {
        let chapters = try JSONDecoder().decode([Chapter].self, from: content)
        guard !chapters.isEmpty, chapters.allSatisfy({ !$0.paragraphs.isEmpty }) else { throw BookError.empty }
        return Book(id: key, title: title, author: author, language: language, chapters: chapters)
    }
}

@Model final class MarginNote {
    @Attribute(.unique) var key: String
    var bookKey: String
    var chapterIndex: Int
    var passageIndex: Int
    var text: String
    @Attribute(.externalStorage) var ink: Data?
    var excerpt: String?
    var modified: Date

    init(bookKey: String, place: Place) {
        key = UUID().uuidString
        self.bookKey = bookKey
        chapterIndex = place.chapter
        passageIndex = place.paragraph
        text = ""
        modified = .now
    }
}

@Model final class SavedTranslation {
    @Attribute(.unique) var key: String
    var value: String
    init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

@MainActor
func shelve(_ book: Book, in context: ModelContext) throws -> Volume {
    let key = book.id
    var query = FetchDescriptor<Volume>(predicate: #Predicate { $0.key == key })
    query.fetchLimit = 1
    if let existing = try context.fetch(query).first { return existing }
    let volume = try Volume(book)
    context.insert(volume)
    do {
        try context.save()
    } catch {
        context.delete(volume)
        throw error
    }
    return volume
}

@Model final class ChapterVersion {
    var bookKey: String
    var chapter: Int
    var name: String
    @Attribute(.externalStorage) var payload: Data
    var values: [Int: String] { (try? JSONDecoder().decode([Int: String].self, from: payload)) ?? [:] }
    init(book: String, chapter: Int, name: String) {
        self.bookKey = book
        self.chapter = chapter
        self.name = name
        payload = Data()
    }
}
