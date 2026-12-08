import Foundation

public struct ChapterExchange {
    let book: Book
    let index: Int
    public init(book: Book, index: Int) { self.book = book; self.index = index }

    private var header: String { "[book \(book.id)]\n[chapter \(index + 1)]" }
    public var text: String {
        let blocks = book.chapters[index].paragraphs.enumerated().map { offset, paragraph in
            String(format: "[p%03d]", offset + 1) + "\n" + paragraph
        }
        return header + "\n\n" + blocks.joined(separator: "\n\n")
    }

    public func translations(from input: String) throws -> [Int: String] {
        let lines = TextImport.normalized(input).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}").union(.whitespacesAndNewlines)).components(separatedBy: "\n")
        guard lines.prefix(2).joined(separator: "\n") == header else {
            throw ExchangeError(L("书籍或章节标识不匹配。请保留导出文件开头的两行，并打开对应章节。", "The book or chapter tag does not match. Keep the first two lines of the exported file and open the matching chapter."))
        }
        let originals = book.chapters[index].paragraphs
        var result: [Int: String] = [:]
        var seen = Set<Int>()
        var current: Int?
        var buffer: [String] = []
        func finish() {
            guard let current else { return }
            let value = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty && value != originals[current] { result[current] = value }
        }
        for line in lines.dropFirst(2) {
            let marker = line.trimmingCharacters(in: .whitespaces)
            if marker.hasPrefix("[p"), marker.dropFirst(2).first?.isNumber == true {
                guard marker.hasSuffix("]"), let number = Int(marker.dropFirst(2).dropLast()),
                      number > 0, number <= originals.count, seen.insert(number).inserted else {
                    throw ExchangeError(L("无法匹配段落 \(marker)。请检查编号是否重复、越界或格式有误。", "Could not match paragraph \(marker). Check for duplicate, out-of-range or malformed numbers."))
                }
                finish()
                current = number - 1
                buffer.removeAll(keepingCapacity: true)
            } else if current != nil { buffer.append(line) }
            else if !marker.isEmpty { throw ExchangeError(L("译文前缺少段落编号，例如 [p001]。", "A translation is missing its paragraph number, such as [p001].")) }
        }
        finish()
        guard !result.isEmpty else { throw ExchangeError(L("没有找到已翻译的段落。请保留编号，将原文替换成译文。", "No translated paragraphs were found. Keep the numbers and replace the original text with the translation.")) }
        return result
    }
}

public struct ExchangeError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// The whole book in one numbered text file, for translating with any outside tool and importing back.
/// Each passage is tagged `[p<chapter>-<passage>]`; `[chapter N]` lines and the chapter titles under them
/// are there for the translator's context and are ignored on import.
public struct BookExchange {
    let book: Book
    public init(book: Book) { self.book = book }

    private var header: String { "[book \(book.id)]\n[whole book]" }

    public var text: String {
        let chapters = book.chapters.enumerated().map { c, chapter in
            let blocks = chapter.paragraphs.enumerated().map { p, paragraph in
                String(format: "[p%d-%03d]", c + 1, p + 1) + "\n" + paragraph
            }
            return "[chapter \(c + 1)]\n\(chapter.title)\n\n" + blocks.joined(separator: "\n\n")
        }
        return header + "\n\n" + chapters.joined(separator: "\n\n")
    }

    /// Translations by chapter index, then passage index.
    public func translations(from input: String) throws -> [Int: [Int: String]] {
        let lines = TextImport.normalized(input).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}").union(.whitespacesAndNewlines)).components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "[book \(book.id)]",
              lines.dropFirst().first?.trimmingCharacters(in: .whitespaces) == "[whole book]" else {
            throw ExchangeError(L("这不是本书的整书文件。请保留导出文件开头的两行，并在对应的书里导入。", "This isn’t a whole-book file for this book. Keep the first two lines of the exported file and import it into the matching book."))
        }
        var result: [Int: [Int: String]] = [:]
        var seen = Set<Place>()
        var current: Place?
        var buffer: [String] = []
        func finish() {
            guard let current else { return }
            let value = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty && value != book.chapters[current.chapter].paragraphs[current.paragraph] {
                result[current.chapter, default: [:]][current.paragraph] = value
            }
        }
        for line in lines.dropFirst(2) {
            let marker = line.trimmingCharacters(in: .whitespaces)
            if marker.hasPrefix("[chapter "), marker.hasSuffix("]") {
                finish()
                current = nil
                buffer.removeAll(keepingCapacity: true)
            } else if marker.hasPrefix("[p"), marker.dropFirst(2).first?.isNumber == true {
                let numbers = marker.hasSuffix("]") ? marker.dropFirst(2).dropLast().split(separator: "-").compactMap { Int($0) } : []
                guard numbers.count == 2 else {
                    throw ExchangeError(L("无法识别段落编号 \(marker)。", "Could not read the paragraph number \(marker)."))
                }
                let place = Place(numbers[0] - 1, numbers[1] - 1)
                guard book.contains(place), seen.insert(place).inserted else {
                    throw ExchangeError(L("无法匹配段落 \(marker)。请检查编号是否重复或越界。", "Could not match paragraph \(marker). Check for duplicate or out-of-range numbers."))
                }
                finish()
                current = place
                buffer.removeAll(keepingCapacity: true)
            } else if current != nil { buffer.append(line) }
        }
        finish()
        guard !result.isEmpty else { throw ExchangeError(L("没有找到已翻译的段落。请保留编号，将原文替换成译文。", "No translated paragraphs were found. Keep the numbers and replace the original text with the translation.")) }
        return result
    }
}
