import Foundation

public enum TextImport {
    public static func decode(_ data: Data) throws -> String {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]),
           let value = String(data: data, encoding: .utf16) { return value }
        guard let value = String(data: data, encoding: .utf8), !value.contains("\u{0}") else {
            throw BookError.encoding
        }
        return value.hasPrefix("\u{feff}") ? String(value.dropFirst()) : value
    }

    // Keep stable reading and annotation anchors even for texts without paragraph breaks.
    static func passages(_ source: String) -> [String] {
        var tail = source[...]
        var result: [String] = []
        while let limit = tail.index(tail.startIndex, offsetBy: 1000, limitedBy: tail.endIndex),
              limit < tail.endIndex {
            let middle = tail.index(tail.startIndex, offsetBy: 450)
            let window = tail[middle..<limit]
            let boundary = window.lastIndex { ".!?。！？".contains($0) }
                ?? window.lastIndex(where: \.isWhitespace)
            let split = boundary.map { tail.index(after: $0) } ?? limit
            result.append(String(tail[..<split]).trimmingCharacters(in: .whitespacesAndNewlines))
            tail = tail[split...]
        }
        result.append(String(tail).trimmingCharacters(in: .whitespacesAndNewlines))
        return result.filter { !$0.isEmpty }
    }

    public static func chapters(_ text: String, named headings: [String] = []) throws -> [Chapter] {
        var result: [Chapter] = []
        var title = L("正文", "Text")
        var rows: [String] = []
        var paragraphs: [String] = []
        let chapterPattern = #"^(?:(?:chapter|part|book)\s+(?:[0-9]+|[ivxlcdm]+|one|two|three|four|five|six|seven|eight|nine|ten)\b.*|第[零〇一二三四五六七八九十百千万两0-9]+[章节卷部回].*)$"#
        let headingRE = try NSRegularExpression(pattern: chapterPattern, options: [.caseInsensitive])
        let names = Set(headings)
        func flushParagraph() {
            paragraphs += passages(rows.joined(separator: " "))
            rows.removeAll(keepingCapacity: true)
        }
        func flushChapter() {
            flushParagraph()
            if !paragraphs.isEmpty {
                result.append(Chapter(title: title, paragraphs: paragraphs))
                paragraphs.removeAll(keepingCapacity: true)
            }
        }
        for line in normalized(text).components(separatedBy: "\n") {
            let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { flushParagraph(); continue }
            if names.contains(s) || (names.isEmpty && s.utf8.count < 240 &&
                headingRE.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil) {
                flushChapter()
                title = s
            } else {
                rows.append(s)
            }
        }
        flushChapter()
        guard !result.isEmpty else { throw BookError.empty }
        return result
    }

    public static func normalized(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}
