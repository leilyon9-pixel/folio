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
