import XCTest
@testable import ReaderKit

final class ReaderKitTests: XCTestCase {
    func testTappedOccurrenceChoosesItsOwnSentence() {
        let text = "📖 I crossed the pond. The pond was quiet."
        let second = (text as NSString).range(of: "pond", options: .backwards)
        XCTAssertEqual(EnglishWord.sentence(at: second.location, in: text), "The pond was quiet.")
        XCTAssertNil(EnglishWord.sentence(at: (text as NSString).length, in: text))
    }

    func testBundledChineseDictionary() throws {
        XCTAssertTrue(try XCTUnwrap(ChineseDictionary.definition(for: "Pond")).contains("池塘"))
        let base = try XCTUnwrap(ChineseDictionary.definition(for: "action"))
        XCTAssertEqual(ChineseDictionary.definition(for: "actioning"), base)
        XCTAssertNil(ChineseDictionary.definition(for: "zzzznotawordzzzz"))
    }

    func testPronunciationUsesTappedUTF16Offset() {
        let text = "📖书 Don’t re-read Walden."
        let source = text as NSString
        for word in ["Don’t", "re-read", "Walden"] {
            let range = source.range(of: word)
            for index in range.location..<NSMaxRange(range) {
                XCTAssertEqual(EnglishWord.at(index, in: text), word)
            }
        }
        for index in [-1, 0, 2, 3, source.length - 1, source.length] {
            XCTAssertNil(EnglishWord.at(index, in: text))
        }
    }

    func testWrappedTextAndChapterBoundariesSurviveWindowsNewlines() throws {
        let text = "Chapter I\r\nFirst wrapped\r\nline.\r\n\r\nSecond paragraph.\r\n\r\n第二章 开端\r\n尾声。"
        let chapters = try TextImport.chapters(text)
        XCTAssertEqual(chapters.map(\.title), ["Chapter I", "第二章 开端"])
        XCTAssertEqual(chapters[0].paragraphs, ["First wrapped line.", "Second paragraph."])
        XCTAssertEqual(chapters[1].paragraphs, ["尾声。"])
    }

    func testBOMAndInvalidEncoding() throws {
        XCTAssertEqual(try TextImport.decode(Data([0xef, 0xbb, 0xbf]) + Data("书".utf8)), "书")
        XCTAssertEqual(try TextImport.decode(Data([0xff, 0xfe, 0x41, 0x00])), "A")
        XCTAssertThrowsError(try TextImport.decode(Data([0xff, 0xf0])))
        XCTAssertThrowsError(try TextImport.chapters(" \n "))
    }

    func testLongUnbrokenPassagesDoNotLoseCharacters() throws {
        let text = String(repeating: "读书📖", count: 1200)
        let passages = try TextImport.chapters(text)[0].paragraphs
        XCTAssertGreaterThan(passages.count, 1)
        XCTAssertEqual(passages.joined(), text)
        XCTAssertTrue(passages.allSatisfy { $0.count <= 1000 })
    }

    func testEPUBUsesSpineOrderMetadataAndNestedInlineText() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "two-chapters", withExtension: "epub", subdirectory: "Fixtures"))
        let book = try EPUBImport.book(data: Data(contentsOf: url), id: "fixture", fallbackTitle: "Fallback")
        XCTAssertEqual(book.title, "At the shore")
        XCTAssertEqual(book.language, "en")
        XCTAssertEqual(book.author, "ReaderKit")
        XCTAssertEqual(book.chapters.map(\.title), ["Dawn", "Night"])
        XCTAssertEqual(book.chapters[0].paragraphs, ["A quiet lake."])
        XCTAssertEqual(book.chapters[1].paragraphs.last, "晚安。")
    }

    func testRelativeArchivePathsStayInsideBook() {
        XCTAssertEqual(EPUBImport.resolve("../Text/Part%201.xhtml#start", relativeTo: "OPS/meta/content.opf"), "OPS/Text/Part 1.xhtml")
        XCTAssertNil(EPUBImport.resolve("../outside.xhtml", relativeTo: "content.opf"))
        XCTAssertNil(EPUBImport.resolve("https://example.com/chapter", relativeTo: "content.opf"))
        XCTAssertThrowsError(try EPUBImport.book(data: Data([1, 2, 3]), id: "bad", fallbackTitle: "bad"))
    }

    func testPositionAndAnnotationAnchorsAcrossChapters() throws {
        let chapters = [Chapter(title: "One", paragraphs: ["a", "b"]), Chapter(title: "Two", paragraphs: ["c"])]
        let book = Book(id: "book", title: "Book", author: "", language: nil, chapters: chapters)
        XCTAssertEqual(book.moved(from: Place(0, 1), by: 1), Place(1, 0))
        XCTAssertEqual(book.moved(from: Place(1, 0), by: -1), Place(0, 1))
        XCTAssertNil(book.moved(from: Place(), by: -1))
        XCTAssertNil(book.moved(from: Place(1, 0), by: 1))
        let position = Place(1, 0)
        XCTAssertEqual(try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(position)).id, position.id)
    }
}

extension ReaderKitTests {
    func testEPUBChapterTranslationRoundTrip() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "two-chapters", withExtension: "epub", subdirectory: "Fixtures"))
        let book = try EPUBImport.book(data: Data(contentsOf: url), id: "fixture", fallbackTitle: "Book")
        let exchange = ChapterExchange(book: book, index: 0)
        XCTAssertEqual(exchange.text, "[book fixture]\n[chapter 1]\n\n[p001]\nA quiet lake.")
        let translated = exchange.text.replacingOccurrences(of: "A quiet lake.", with: "宁静的湖。")
        XCTAssertEqual(try exchange.translations(from: translated), [0: "宁静的湖。"])
        XCTAssertThrowsError(try ChapterExchange(book: book, index: 1).translations(from: translated))
        XCTAssertThrowsError(try exchange.translations(from: exchange.text))
    }

    func testPartialReorderedAndMalformedTranslations() throws {
        let book = Book(id: "a", title: "Test", author: "", language: "en",
                        chapters: [Chapter(title: "One", paragraphs: ["First", "Second", "Third"])])
        let exchange = ChapterExchange(book: book, index: 0)
        let header = "[book a]\n[chapter 1]\n"
        let result = try exchange.translations(from: "\u{FEFF}" + (header + "[p003]\n三\n行\n[p001]\n一").replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(result, [2: "三\n行", 0: "一"])
        for invalid in ["[p000]\n零", "[p004]\n四", "[p001]\n一\n[p001]\n重复", "[p002]\n", "无编号"] {
            XCTAssertThrowsError(try exchange.translations(from: header + invalid))
        }
        XCTAssertThrowsError(try exchange.translations(from: "[book b]\n[chapter 1]\n[p001]\n一"))
    }
}
