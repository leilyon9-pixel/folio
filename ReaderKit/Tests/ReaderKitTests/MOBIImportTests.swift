import XCTest
@testable import ReaderKit

final class MOBIImportTests: XCTestCase {
    func testPalmDOCLiteralsRunsPairsAndBackReferences() throws {
        // "abc", then copy 3 bytes from 3 back, then a space pair " a", then a run of two literals.
        let input: [UInt8] = [0x61, 0x62, 0x63, 0x80, 0x18, 0xE1, 0x02, 0xC8, 0x21]
        XCTAssertEqual(try MOBIImport.palmDOC(input), Array("abcabc a".utf8) + [0xC8, 0x21])
    }

    func testTrailingEntriesAndMultibyteTailAreRemoved() {
        // One trailing entry of size 3 (its last byte holds the size), after one multibyte overlap byte.
        let record: [UInt8] = Array("text".utf8) + [0xE4, 0x00] + [0x00, 0x00, 0x83]
        XCTAssertEqual(MOBIImport.trimmed(record, flags: 0b11), Array("text".utf8) + [0xE4])
    }

    func testCompressedBookUsesMetadataAndSplitsOnHeadings() throws {
        let html = """
        <html><head><guide><reference type="toc" filepos=0000000123 /></guide></head><body>
        <h1>The Lighthouse</h1><p>Rain came&nbsp;in from the sea &amp; the lamp kept turning.</p>
        <mbp:pagebreak/><h1>The Harbour</h1><p>Boats waited<br>for morning &#8212; and the tide.</p>
        </body></html>
        """
        let book = try MOBIImport.book(data: mobi(html, compressed: true, trailing: true),
                                       id: "x", fallbackTitle: "file name")
        XCTAssertEqual(book.title, "Night Harbour")
        XCTAssertEqual(book.author, "A. Keeper")
        XCTAssertEqual(book.language, "en")
        XCTAssertEqual(book.chapters.map(\.title), ["The Lighthouse", "The Harbour"])
        XCTAssertEqual(book.chapters[0].paragraphs, ["Rain came in from the sea & the lamp kept turning."])
        XCTAssertEqual(book.chapters[1].paragraphs, ["Boats waited for morning \u{2014} and the tide."])
    }

    func testPageBreaksSplitBooksWithoutHeadings() throws {
        let html = """
        <body><p>Contents</p><mbp:pagebreak/><p>One</p><p>First words.</p>
        <mbp:pagebreak/><p>Two</p><p>Second words.</p></body>
        """
        let book = try MOBIImport.book(data: mobi(html), id: "x", fallbackTitle: "fallback")
        XCTAssertEqual(book.chapters.map(\.title), ["Contents", "One", "Two"])
        XCTAssertEqual(book.chapters[2].paragraphs, ["Second words."])
    }

    func testDRMProtectedBooksAreRefused() {
        XCTAssertThrowsError(try MOBIImport.book(data: mobi("<p>x</p>", encryption: 2), id: "x", fallbackTitle: "f")) {
            XCTAssertEqual($0 as? BookError, .protected)
        }
    }

    func testDetectsMobipocketFiles() {
        XCTAssertTrue(MOBIImport.matches(mobi("<p>x</p>")))
        XCTAssertFalse(MOBIImport.matches(Data("plain text that is long enough to have a type field at sixty".utf8) + Data(count: 40)))
    }

    // MARK: Building test books

    /// A minimal Mobipocket file: record 0 holds the PalmDOC and MOBI headers plus EXTH metadata.
    private func mobi(_ html: String, compressed: Bool = false, trailing: Bool = false, encryption: Int = 0) -> Data {
        let text = Array(html.utf8)
        let chunks = stride(from: 0, to: text.count, by: 4096).map { Array(text[$0..<min($0 + 4096, text.count)]) }
        let records: [[UInt8]] = chunks.map { chunk in
            // Compressed records here use only single literals, which PalmDOC stores as themselves
            // when they fall in 0x09...0x7F; other bytes are escaped as a one-byte literal run.
            var body: [UInt8] = compressed ? chunk.flatMap { (0x09...0x7F).contains($0) ? [$0] : [0x01, $0] } : chunk
            if trailing { body += [0x00, 0x00, 0x83] }
            return body
        }

        var exth: [UInt8] = Array("EXTH".utf8)
        let entries: [(Int, String)] = [(100, "A. Keeper"), (503, "Night Harbour"), (524, "en")]
        var entryBytes: [UInt8] = []
        for (type, value) in entries {
            entryBytes += be32(type) + be32(8 + value.utf8.count) + Array(value.utf8)
        }
        exth += be32(12 + entryBytes.count) + be32(entries.count) + entryBytes

        let headerLength = 0xE8
        var record0 = [UInt8](repeating: 0, count: 16 + headerLength)
        put16(&record0, 0, compressed ? 2 : 1)
        put32(&record0, 4, text.count)
        put16(&record0, 8, records.count)
        put16(&record0, 10, 4096)
        put16(&record0, 12, encryption)
        record0.replaceSubrange(16..<20, with: Array("MOBI".utf8))
        put32(&record0, 20, headerLength)
        put32(&record0, 28, 65001)
        put32(&record0, 0x50, records.count + 1)
        let name = Array("Full Name".utf8)
        put32(&record0, 84, 16 + headerLength + exth.count)
        put32(&record0, 88, name.count)
        put32(&record0, 0x80, 0x40)
        put16(&record0, 0xF2, trailing ? 0b10 : 0)
        record0 += exth + name

        let all = [record0] + records
        var data = [UInt8](repeating: 0, count: 78)
        data.replaceSubrange(0..<4, with: Array("test".utf8))
        data.replaceSubrange(60..<68, with: Array("BOOKMOBI".utf8))
        put16(&data, 76, all.count)
        var offset = 78 + all.count * 8 + 2
        for record in all {
            data += be32(offset) + be32(0)
            offset += record.count
        }
        data += [0, 0]
        for record in all { data += record }
        return Data(data)
    }

    private func be32(_ value: Int) -> [UInt8] { (0..<4).map { UInt8((value >> (24 - $0 * 8)) & 0xFF) } }
    private func put16(_ bytes: inout [UInt8], _ at: Int, _ value: Int) {
        bytes[at] = UInt8((value >> 8) & 0xFF); bytes[at + 1] = UInt8(value & 0xFF)
    }
    private func put32(_ bytes: inout [UInt8], _ at: Int, _ value: Int) {
        bytes.replaceSubrange(at..<at + 4, with: be32(value))
    }
}
