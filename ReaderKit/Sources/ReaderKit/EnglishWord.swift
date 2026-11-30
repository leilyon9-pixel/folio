import Foundation

public enum EnglishWord {
    public static func sentence(at index: Int, in text: String) -> String? {
        let source = text as NSString
        guard index >= 0, index < source.length else { return nil }
        var sentence: String?
        source.enumerateSubstrings(in: NSRange(location: 0, length: source.length), options: .bySentences) { value, range, _, stop in
            if NSLocationInRange(index, range) {
                sentence = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if NSMaxRange(range) > index { stop.pointee = true }
        }
        return sentence
    }

    // TextKit supplies UTF-16 character offsets, including in mixed-language passages.
    private static let words = try! NSRegularExpression(
        pattern: #"[\p{Latin}][\p{Latin}\p{M}]*(?:['’‐‑-][\p{Latin}][\p{Latin}\p{M}]*)*"#
    )

    public static func at(_ index: Int, in text: String) -> String? {
        let source = text as NSString
        guard index >= 0, index < source.length else { return nil }
        var word: String?
        words.enumerateMatches(in: text, range: NSRange(location: 0, length: source.length)) { match, _, stop in
            guard let range = match?.range else { return }
            if NSLocationInRange(index, range) { word = source.substring(with: range) }
            if NSMaxRange(range) > index { stop.pointee = true }
        }
        return word
    }
}
