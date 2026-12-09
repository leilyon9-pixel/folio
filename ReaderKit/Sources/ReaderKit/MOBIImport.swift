import Foundation

/// Mobipocket books (.mobi, .azw, .azw3, .prc): a Palm database whose text records hold
/// compressed HTML. Only DRM-free books can be read.
public enum MOBIImport {
    /// The Palm database type and creator that mark a Mobipocket or plain PalmDOC book.
    public static func matches(_ data: Data) -> Bool {
        guard data.count >= 78 else { return false }
        let kind = data.subdata(in: data.startIndex + 60 ..< data.startIndex + 68)
        return kind == Data("BOOKMOBI".utf8) || kind == Data("TEXtREAd".utf8)
    }

    public static func book(data: Data, id: String, fallbackTitle: String) throws -> Book {
        let bytes = [UInt8](data)
        let reader = Bytes(bytes)
        let count = try reader.u16(76)
        guard count >= 2 else { throw BookError.invalidMOBI }
        var offsets: [Int] = []
        for index in 0..<count { offsets.append(try reader.u32(78 + index * 8)) }
        offsets.append(bytes.count)
        func record(_ index: Int) throws -> ArraySlice<UInt8> {
            guard index + 1 < offsets.count, offsets[index] <= offsets[index + 1], offsets[index + 1] <= bytes.count else {
                throw BookError.invalidMOBI
            }
            return bytes[offsets[index]..<offsets[index + 1]]
        }

        let header = Bytes(Array(try record(0)))
        let compression = try header.u16(0)
        let textLength = try header.u32(4)
        let textRecords = try header.u16(8)
        guard try header.u16(12) == 0 else { throw BookError.protected }

        var encoding = String.Encoding.windowsCP1252
        var extraFlags = 0
        var title: String?
        var authors: [String] = []
        var language: String?
        var huffman: (first: Int, count: Int)?
        if header.count >= 24, header.string(16, 4) == "MOBI" {
            let length = try header.u32(20)
            if try header.u32(28) == 65001 { encoding = .utf8 }
            if length >= 0xE4, header.count >= 0xF4 { extraFlags = try header.u16(0xF2) }
            if header.count >= 0x78 {
                let first = try header.u32(0x70)
                let total = try header.u32(0x74)
                if total > 0 { huffman = (first, total) }
            }
            let nameOffset = try header.u32(84)
            let nameLength = try header.u32(88)
            if nameOffset + nameLength <= header.count, nameLength > 0 {
                title = String(bytes: header.bytes[nameOffset..<nameOffset + nameLength], encoding: encoding)
            }
            if try header.u32(0x80) & 0x40 != 0 {
                for (type, value) in try header.exth(at: 16 + length) {
                    guard let text = String(bytes: value, encoding: encoding)?
                        .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
                    switch type {
                    case 100: authors.append(text)
                    case 503: title = text
                    case 524: language = language ?? text
                    default: break
                    }
                }
            }
        }

        var decoder: Huffman?
        if compression == 17480 {
            guard let huffman else { throw BookError.invalidMOBI }
            decoder = try Huffman((0..<huffman.count).map { try Array(record(huffman.first + $0)) })
        } else if compression != 1 && compression != 2 {
            throw BookError.invalidMOBI
        }

        var text: [UInt8] = []
        text.reserveCapacity(textLength)
        for index in 1...max(1, min(textRecords, count - 1)) {
            let raw = trimmed(Array(try record(index)), flags: extraFlags)
            switch compression {
            case 1: text += raw
            case 2: text += try palmDOC(raw)
            default: text += try decoder!.unpack(raw)
            }
            guard text.count <= 64 * 1024 * 1024 else { throw BookError.tooLarge }
        }
        if text.count > textLength, textLength > 0 { text.removeLast(text.count - textLength) }

        guard let markup = String(bytes: text, encoding: encoding) ?? String(bytes: text, encoding: .windowsCP1252) else {
            throw BookError.encoding
        }
        let chapters = header.string(16, 4) == "MOBI" || markup.contains("<")
            ? try chaptersFromMarkup(markup)
            : try TextImport.chapters(markup)
        return Book(id: id, title: title?.isEmpty == false ? title! : fallbackTitle,
                    author: authors.joined(separator: ", "), language: language, chapters: chapters)
    }

    // MARK: Records

    /// Removes the trailing entries the MOBI header says each text record carries.
    static func trimmed(_ record: [UInt8], flags: Int) -> [UInt8] {
        var data = record[...]
        var flags = flags
        let multibyte = flags & 1 != 0
        flags >>= 1
        while flags != 0 {
            if flags & 1 != 0 {
                // The entry size is a backward-encoded integer in the last four bytes.
                var size = 0
                for byte in data.suffix(4) {
                    if byte & 0x80 != 0 { size = 0 }
                    size = (size << 7) | Int(byte & 0x7f)
                }
                data = data.dropLast(min(size, data.count))
            }
            flags >>= 1
        }
        if multibyte, let last = data.last { data = data.dropLast(min(Int(last & 3) + 1, data.count)) }
        return Array(data)
    }

    /// PalmDOC compression: literals, runs of literals, space-plus-character pairs and back references.
    static func palmDOC(_ input: [UInt8]) throws -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(input.count * 2)
        var index = 0
        while index < input.count {
            let byte = input[index]
            index += 1
            switch byte {
            case 0x01...0x08:
                let end = min(index + Int(byte), input.count)
                output += input[index..<end]
                index = end
            case 0x80...0xBF:
                guard index < input.count else { break }
                let pair = (Int(byte) << 8) | Int(input[index])
                index += 1
                let distance = (pair >> 3) & 0x7FF
                let length = (pair & 7) + 3
                guard distance > 0, distance <= output.count else { throw BookError.invalidMOBI }
                for _ in 0..<length { output.append(output[output.count - distance]) }
            case 0xC0...0xFF:
                output.append(0x20)
                output.append(byte ^ 0x80)
            default:
                output.append(byte)
            }
        }
        return output
    }

    /// HUFF/CDIC compression, used by some books made with Amazon's own tools.
    struct Huffman {
        private var table: [(length: Int, terminal: Bool, maximum: UInt64)] = []
        private var minimums: [UInt64] = [0]
        private var maximums: [UInt64] = [UInt64.max >> 32]
        private var dictionary: [(bytes: [UInt8], done: Bool)?] = []
        private var depth = 0

        init(_ records: [[UInt8]]) throws {
            guard let huff = records.first, huff.count >= 24, String(bytes: huff[0..<4], encoding: .ascii) == "HUFF" else {
                throw BookError.invalidMOBI
            }
            let head = Bytes(huff)
            let first = try head.u32(8)
            let second = try head.u32(12)
            for slot in 0..<256 {
                let value = try head.u32(first + slot * 4)
                let length = value & 0x1F
                guard length > 0 else { throw BookError.invalidMOBI }
                let maximum = ((UInt64(value >> 8) + 1) << (32 - length)) - 1
                table.append((length, value & 0x80 != 0, maximum))
            }
            for length in 1...32 {
                minimums.append(UInt64(try head.u32(second + (length - 1) * 8)) << (32 - length))
                maximums.append(((UInt64(try head.u32(second + (length - 1) * 8 + 4)) + 1) << (32 - length)) - 1)
            }
            for cdic in records.dropFirst() {
                let block = Bytes(cdic)
                guard cdic.count >= 16, block.string(0, 4) == "CDIC" else { throw BookError.invalidMOBI }
                let phrases = try block.u32(8)
                let bits = try block.u32(12)
                let entries = min(1 << min(bits, 30), phrases - dictionary.count)
                for entry in 0..<max(0, entries) {
                    let start = 16 + (try block.u16(16 + entry * 2))
                    let header = try block.u16(start)
                    let end = start + 2 + (header & 0x7FFF)
                    guard end <= cdic.count else { throw BookError.invalidMOBI }
                    dictionary.append((Array(cdic[(start + 2)..<end]), header & 0x8000 != 0))
                }
            }
        }

        mutating func unpack(_ input: [UInt8]) throws -> [UInt8] {
            depth += 1
            defer { depth -= 1 }
            guard depth < 32 else { throw BookError.invalidMOBI }
            var bitsLeft = input.count * 8
            let data = input + [UInt8](repeating: 0, count: 8)
            var position = 0
            var window = word(data, 0)
            var shift = 32
            var output: [UInt8] = []
            while true {
                if shift <= 0 {
                    position += 4
                    window = word(data, position)
                    shift += 32
                }
                let code = (window >> UInt64(shift)) & 0xFFFF_FFFF
                var (length, terminal, maximum) = table[Int(code >> 24)]
                if !terminal {
                    while length < 32, code < minimums[length] { length += 1 }
                    maximum = maximums[length]
                }
                shift -= length
                bitsLeft -= length
                if bitsLeft < 0 { break }
                let index = Int((maximum - code) >> UInt64(32 - length))
                guard index < dictionary.count, let entry = dictionary[index] else { throw BookError.invalidMOBI }
                if entry.done {
                    output += entry.bytes
                } else {
                    dictionary[index] = nil
                    let expanded = try unpack(entry.bytes)
                    dictionary[index] = (expanded, true)
                    output += expanded
                }
            }
            return output
        }

        private func word(_ data: [UInt8], _ at: Int) -> UInt64 {
            var value: UInt64 = 0
            for offset in 0..<8 { value = (value << 8) | UInt64(at + offset < data.count ? data[at + offset] : 0) }
            return value
        }
    }

    // MARK: Markup

    struct Block {
        var text: String
        var level: Int?
        var pageBreak: Bool
    }

    /// Mobipocket markup is loose HTML that an XML parser rejects, so it is read tag by tag.
    static func blocks(_ markup: String) -> [Block] {
        let breaks: Set<String> = ["p", "div", "section", "article", "li", "blockquote", "pre", "tr", "table",
                                   "h1", "h2", "h3", "h4", "h5", "h6", "body", "dt", "dd"]
        let skipped: Set<String> = ["head", "script", "style", "svg", "guide"]
        var result: [Block] = []
        var buffer = ""
        var level: Int?
        var pendingBreak = false
        var skipping: String?
        func flush() {
            let text = HTMLEntities.decoded(buffer).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            buffer = ""
            if !text.isEmpty {
                result.append(Block(text: text, level: level, pageBreak: pendingBreak))
                pendingBreak = false
            }
        }
        let source = markup.unicodeScalars
        var index = source.startIndex
        while index < source.endIndex {
            guard source[index] == "<" else {
                if skipping == nil { buffer.unicodeScalars.append(source[index]) }
                index = source.index(after: index)
                continue
            }
            guard let close = source[index...].firstIndex(of: ">") else { break }
            let tag = String(source[source.index(after: index)..<close])
            index = source.index(after: close)
            if tag.hasPrefix("!") || tag.hasPrefix("?") { continue }
            let closing = tag.hasPrefix("/")
            let name = tag.drop { $0 == "/" }.prefix { !$0.isWhitespace && $0 != "/" }.lowercased()
            if let open = skipping {
                if closing, name == open { skipping = nil }
                continue
            }
            if skipped.contains(name), !closing, !tag.hasSuffix("/") { skipping = name; continue }
            if name == "mbp:pagebreak" {
                flush()
                pendingBreak = true
            } else if name == "br" {
                buffer += " "
            } else if breaks.contains(name) {
                flush()
                if let heading = ["h1": 1, "h2": 2, "h3": 3][name] { level = closing ? nil : heading }
            }
        }
        flush()
        return result
    }

    static func chaptersFromMarkup(_ markup: String) throws -> [Chapter] {
        let blocks = blocks(markup)
        guard !blocks.isEmpty else { throw BookError.empty }
        var starts: [(title: String?, start: Int)] = []
        if let level = [1, 2].first(where: { level in blocks.filter { $0.level == level }.count >= 2 }) {
            for (index, block) in blocks.enumerated() where block.level == level { starts.append((block.text, index)) }
        } else if blocks.filter(\.pageBreak).count >= 2 {
            // Books without headings usually start each chapter on a new page with a short title line.
            for (index, block) in blocks.enumerated() where block.pageBreak || index == 0 {
                starts.append((block.text.count <= 80 ? block.text : nil, index))
            }
        } else {
            return try TextImport.chapters(blocks.map(\.text).joined(separator: "\n\n"))
        }
        if let first = starts.first, first.start > 0 { starts.insert((blocks[0].text.count <= 80 ? blocks[0].text : nil, 0), at: 0) }
        var chapters: [Chapter] = []
        for (offset, mark) in starts.enumerated() {
            let end = offset + 1 < starts.count ? starts[offset + 1].start : blocks.count
            guard mark.start < end else { continue }
            var paragraphs = blocks[mark.start..<end].flatMap { TextImport.passages($0.text) }
            let title = mark.title ?? L("第 \(chapters.count + 1) 节", "Section \(chapters.count + 1)")
            if paragraphs.count > 1, mark.title != nil, paragraphs.first == title { paragraphs.removeFirst() }
            chapters.append(Chapter(title: title, paragraphs: paragraphs))
        }
        guard !chapters.isEmpty else { throw BookError.empty }
        return chapters
    }
}

/// Big-endian reads that fail instead of trapping on a short or damaged file.
private struct Bytes {
    let bytes: [UInt8]
    init(_ bytes: [UInt8]) { self.bytes = bytes }
    var count: Int { bytes.count }

    func u16(_ at: Int) throws -> Int {
        guard at >= 0, at + 2 <= bytes.count else { throw BookError.invalidMOBI }
        return Int(bytes[at]) << 8 | Int(bytes[at + 1])
    }

    func u32(_ at: Int) throws -> Int {
        guard at >= 0, at + 4 <= bytes.count else { throw BookError.invalidMOBI }
        return (0..<4).reduce(0) { $0 << 8 | Int(bytes[at + $1]) }
    }

    func string(_ at: Int, _ length: Int) -> String? {
        guard at >= 0, at + length <= bytes.count else { return nil }
        return String(bytes: bytes[at..<at + length], encoding: .ascii)
    }

    /// EXTH metadata records: (type, value).
    func exth(at start: Int) throws -> [(Int, ArraySlice<UInt8>)] {
        guard string(start, 4) == "EXTH" else { return [] }
        let total = try u32(start + 8)
        var cursor = start + 12
        var result: [(Int, ArraySlice<UInt8>)] = []
        for _ in 0..<min(total, 4096) {
            let type = try u32(cursor)
            let length = try u32(cursor + 4)
            guard length >= 8, cursor + length <= bytes.count else { break }
            result.append((type, bytes[(cursor + 8)..<(cursor + length)]))
            cursor += length
        }
        return result
    }
}
