import XCTest
import ZIPFoundation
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

    func testWholeBookExchangeRoundTrip() throws {
        let book = Book(id: "w", title: "Test", author: "", language: "en", chapters: [
            Chapter(title: "One", paragraphs: ["First", "Second"]),
            Chapter(title: "Two", paragraphs: ["Third"]),
        ])
        let exchange = BookExchange(book: book)
        XCTAssertEqual(exchange.text, "[book w]\n[whole book]\n\n[chapter 1]\nOne\n\n[p1-001]\nFirst\n\n[p1-002]\nSecond\n\n[chapter 2]\nTwo\n\n[p2-001]\nThird")
        let translated = exchange.text
            .replacingOccurrences(of: "\nOne\n", with: "\n第一章\n")
            .replacingOccurrences(of: "First", with: "一")
            .replacingOccurrences(of: "Third", with: "三")
        XCTAssertEqual(try exchange.translations(from: translated), [0: [0: "一"], 1: [0: "三"]])
        XCTAssertThrowsError(try exchange.translations(from: exchange.text))
        XCTAssertThrowsError(try exchange.translations(from: "[book w]\n[whole book]\n[p3-001]\n四"))
        XCTAssertThrowsError(try exchange.translations(from: "[book x]\n[whole book]\n[p1-001]\n一"))
        XCTAssertThrowsError(try exchange.translations(from: "[book w]\n[chapter 1]\n[p001]\n一"))
    }

    // MARK: - EPUB structure

    private func epub(_ files: [String: String], spine: [String], toc: String? = nil) throws -> Data {
        let archive = try Archive(data: Data(), accessMode: .create, pathEncoding: nil)
        func add(_ path: String, _ text: String) throws {
            let data = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        try add("META-INF/container.xml", #"<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OPS/content.opf"/></rootfiles></container>"#)
        var manifest = files.keys.sorted().enumerated().map { #"<item id="f\#($0.offset)" href="\#($0.element)" media-type="application/xhtml+xml"/>"# }
        let ids = Dictionary(uniqueKeysWithValues: files.keys.sorted().enumerated().map { ($0.element, "f\($0.offset)") })
        if toc != nil { manifest.append(#"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#) }
        let itemrefs = spine.map { #"<itemref idref="\#(ids[$0]!)"/>"# }.joined()
        try add("OPS/content.opf", #"<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>Book</dc:title></metadata><manifest>\#(manifest.joined())</manifest><spine\#(toc == nil ? "" : #" toc="ncx""#)>\#(itemrefs)</spine></package>"#)
        if let toc { try add("OPS/toc.ncx", toc) }
        for (path, body) in files {
            try add("OPS/" + path, #"<?xml version="1.0"?><!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd"><html xmlns="http://www.w3.org/1999/xhtml"><head><title>Page</title></head><body>\#(body)</body></html>"#)
        }
        return try XCTUnwrap(archive.data)
    }

    func testEPUBDecodesHTMLNamedEntities() throws {
        let data = try epub(["a.xhtml": "<h1>One</h1><p>It&rsquo;s here &mdash; caf&eacute; &amp; &lt;b&gt; &unknown; &#8220;x&#8221;</p>"], spine: ["a.xhtml"])
        let book = try EPUBImport.book(data: data, id: "e", fallbackTitle: "e")
        XCTAssertEqual(book.chapters[0].paragraphs, ["It’s here — café & <b> &unknown; “x”"])
    }

    func testSingleFileBookSplitsOnRepeatedChapterHeadings() throws {
        let body = "<h1>Novel</h1><p>By someone</p><h2>Chapter 1</h2><p>a</p><h3>Note</h3><p>b</p><h2>Chapter 2</h2><p>c</p>"
        let book = try EPUBImport.book(data: try epub(["all.xhtml": body], spine: ["all.xhtml"]), id: "s", fallbackTitle: "s")
        XCTAssertEqual(book.chapters.map(\.title), ["Novel", "Chapter 1", "Chapter 2"])
        XCTAssertEqual(book.chapters[1].paragraphs, ["a", "Note", "b"])
    }

    func testSubsectionHeadingsStayInsideTheirChapter() throws {
        let body = "<h1>Only</h1><p>a</p><h3>s1</h3><p>b</p><h3>s2</h3><p>c</p>"
        let book = try EPUBImport.book(data: try epub(["c.xhtml": body], spine: ["c.xhtml"]), id: "u", fallbackTitle: "u")
        XCTAssertEqual(book.chapters.map(\.title), ["Only"])
        XCTAssertEqual(book.chapters[0].paragraphs, ["a", "s1", "b", "s2", "c"])
    }

    func testTableOfContentsSplitsFilesAndJoinsContinuations() throws {
        let files = [
            "p0.xhtml": #"<h2 id="one">First</h2><p>a</p><h2 id="two">Second</h2><p>b</p>"#,
            "p1.xhtml": "<p>still second</p>",
            "p2.xhtml": "<h2>Third</h2><p>c</p>"
        ]
        let toc = #"<?xml version="1.0"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap><navPoint><navLabel><text>First</text></navLabel><content src="p0.xhtml#one"/></navPoint><navPoint><navLabel><text>Second</text></navLabel><content src="p0.xhtml#two"/></navPoint><navPoint><navLabel><text>Third</text></navLabel><content src="p2.xhtml"/></navPoint></navMap></ncx>"#
        let book = try EPUBImport.book(data: try epub(files, spine: ["p0.xhtml", "p1.xhtml", "p2.xhtml"], toc: toc), id: "t", fallbackTitle: "t")
        XCTAssertEqual(book.chapters.map(\.title), ["First", "Second", "Third"])
        XCTAssertEqual(book.chapters[1].paragraphs, ["b", "still second"])
        XCTAssertEqual(book.chapters[2].paragraphs, ["c"])
    }
}
