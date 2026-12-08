import Foundation
import ZIPFoundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum EPUBImport {
    public static func book(data: Data, id: String, fallbackTitle: String) throws -> Book {
        let archive: Archive
        do { archive = try Archive(data: data, accessMode: .read, pathEncoding: nil) } catch { throw BookError.invalidEPUB }
        var remaining = 48 * 1024 * 1024
        var entries: [String: Entry] = [:]
        for entry in archive where entry.type == .file {
            guard entries.count < 20_000 else { throw BookError.tooLarge }
            entries[entry.path] = entry
        }
        func read(_ path: String) throws -> Data {
            guard let entry = entries[path] else { throw BookError.invalidEPUB }
            let limit = min(8 * 1024 * 1024, remaining)
            guard entry.uncompressedSize <= UInt64(limit) else { throw BookError.tooLarge }
            var data = Data()
            let checksum = try archive.extract(entry) { block in
                guard block.count <= limit - data.count else { throw BookError.tooLarge }
                data.append(block)
            }
            guard checksum == entry.checksum else { throw BookError.invalidEPUB }
            remaining -= data.count
            return data
        }
        let container = try Markup(try read("META-INF/container.xml"), kind: .container)
        guard let root = container.rootPath else { throw BookError.invalidEPUB }
        let package = try Markup(try read(root), kind: .package)
        let contents = tableOfContents(package, root: root, read: read)
        var chapters: [Chapter] = []
        var untitled = Set<Int>()
        for key in package.spine {
            guard let item = package.manifest[key] else { throw BookError.invalidEPUB }
            guard item.media.contains("html") else { continue }
            guard let path = resolve(item.href, relativeTo: root) else { throw BookError.invalidEPUB }
            var body = try read(path)
            if let text = String(data: body, encoding: .utf8), text.contains("&") {
                body = Data(HTMLEntities.numeric(text).utf8)
            }
            let targets = contents?[path] ?? []
            let page = try Markup(body, kind: .chapter, anchors: Set(targets.compactMap(\.fragment)))
            guard !page.paragraphs.isEmpty else { continue }
            let pieces = contents == nil ? sections(byHeadings: page) : sections(page, targets: targets)
            for piece in pieces {
                let title = piece.title ?? page.headings.first?.title ?? page.fields["title"] ?? L("第 \(chapters.count + 1) 节", "Section \(chapters.count + 1)")
                var paragraphs = Array(page.paragraphs[piece.range])
                if paragraphs.count > 1, paragraphs.first?.caseInsensitiveCompare(title) == .orderedSame {
                    paragraphs.removeFirst()
                }
                if piece.title == nil { untitled.insert(chapters.count) }
                chapters.append(Chapter(title: title, paragraphs: paragraphs))
            }
        }
        // A file the table of contents does not point into continues the chapter before it
        // (books split into files by size). Leading untitled pages such as a title page stay apart.
        if contents != nil {
            var merged: [Chapter] = []
            var titled = false
            for (index, chapter) in chapters.enumerated() {
                if untitled.contains(index), titled {
                    merged[merged.count - 1].paragraphs += chapter.paragraphs
                } else {
                    merged.append(chapter)
                    titled = titled || !untitled.contains(index)
                }
            }
            chapters = merged
        }
        guard !chapters.isEmpty else { throw BookError.empty }
        return Book(id: id, title: package.fields["title"] ?? fallbackTitle,
                    author: package.fields["creator"] ?? "", language: package.fields["language"],
                    chapters: chapters)
    }

    private typealias Target = (title: String, fragment: String?)
    private typealias Piece = (title: String?, range: Range<Int>)

    /// Table-of-contents entries per spine file, in reading order. Returns nil when the book
    /// has no usable table of contents (missing, unreadable, or a single entry).
    private static func tableOfContents(_ package: Markup, root: String,
                                        read: (String) throws -> Data) -> [String: [Target]]? {
        let item = package.manifest.values.first { $0.properties.contains("nav") }
            ?? package.tocID.flatMap { package.manifest[$0] }
            ?? package.manifest.values.first { $0.media == "application/x-dtbncx+xml" }
        guard let item, let path = resolve(item.href, relativeTo: root),
              let data = try? read(path), let toc = try? Markup(data, kind: .toc) else { return nil }
        var result: [String: [Target]] = [:]
        var count = 0
        for entry in toc.entries {
            guard let file = resolve(entry.href, relativeTo: path) else { continue }
            let parts = entry.href.components(separatedBy: "#")
            let fragment = parts.count > 1 ? parts[1].removingPercentEncoding : nil
            let title = entry.label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            result[file, default: []].append((title.isEmpty ? L("第 \(count + 1) 节", "Section \(count + 1)") : title, fragment))
            count += 1
        }
        return count >= 2 ? result : nil
    }

    /// Splits a spine file at the places its table-of-contents entries point to.
    private static func sections(_ page: Markup, targets: [Target]) -> [Piece] {
        var starts: [(title: String, start: Int)] = []
        for target in targets {
            let start = target.fragment.map { page.anchors[$0] } ?? 0
            guard let start, start < page.paragraphs.count, !starts.contains(where: { $0.start == start }) else { continue }
            starts.append((target.title, start))
        }
        starts.sort { $0.start < $1.start }
        return pieces(count: page.paragraphs.count, starts: starts)
    }

    /// For books without a usable table of contents (often a whole book in one file):
    /// splits on h1 or h2 when that level repeats, keeping deeper subsection headings inside chapters.
    private static func sections(byHeadings page: Markup) -> [Piece] {
        let level = [1, 2].first { level in page.headings.filter { $0.level == level }.count >= 2 }
        guard let level else { return [(nil, 0..<page.paragraphs.count)] }
        let starts = page.headings.filter { $0.level == level }.map { (title: $0.title, start: $0.start) }
        return pieces(count: page.paragraphs.count, starts: starts).map { piece in
            // Text before the first chapter heading keeps the page's leading heading as its title.
            piece.title == nil ? (page.headings.first?.title, piece.range) : piece
        }
    }

    private static func pieces(count: Int, starts: [(title: String, start: Int)]) -> [Piece] {
        guard let first = starts.first else { return [(nil, 0..<count)] }
        var result: [Piece] = first.start > 0 ? [(nil, 0..<first.start)] : []
        for (offset, mark) in starts.enumerated() {
            let end = offset + 1 < starts.count ? starts[offset + 1].start : count
            if mark.start < end { result.append((mark.title, mark.start..<end)) }
        }
        return result
    }

    static func resolve(_ href: String, relativeTo package: String) -> String? {
        let resource = href.components(separatedBy: "#")[0]
        guard let decoded = resource.removingPercentEncoding, !decoded.isEmpty,
              !decoded.hasPrefix("/"), !decoded.contains(":") else { return nil }
        var parts = Array(package.split(separator: "/").dropLast())
        for piece in decoded.split(separator: "/") {
            switch piece {
            case ".": continue
            case "..":
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            default: parts.append(piece)
            }
        }
        return parts.joined(separator: "/")
    }
}

private final class Markup: NSObject, XMLParserDelegate {
    enum Kind: Equatable { case container, package, chapter, toc }
    let kind: Kind
    var rootPath: String?
    var manifest: [String: (href: String, media: String, properties: String)] = [:]
    var spine: [String] = []
    var tocID: String?
    /// Table-of-contents links (EPUB 3 nav or EPUB 2 NCX).
    var entries: [(label: String, href: String)] = []
    /// Paragraph index at which each requested element id begins.
    var anchors: [String: Int] = [:]
    private let wanted: Set<String>
    private var label = ""
    private var navIsTOC = false
    private var tocNavSeen = false
    var fields: [String: String] = [:]
    var paragraphs: [String] = []
    /// Headings h1–h3 in reading order; `start` is the index of the heading's own paragraph.
    var headings: [(level: Int, title: String, start: Int)] = []
    private var stack: [String] = []
    private var field: String?
    private var fieldValue = ""
    private var buffer = ""
    private let breaks: Set<String> = ["p", "div", "section", "article", "li", "blockquote", "pre", "tr",
                                        "h1", "h2", "h3", "h4", "h5", "h6"]
    private var inBody: Bool {
        kind == .chapter && stack.contains("body") &&
            !stack.contains(where: { ["script", "style", "nav", "svg"].contains($0) })
    }

    init(_ data: Data, kind: Kind, anchors wanted: Set<String> = []) throws {
        self.kind = kind
        self.wanted = wanted
        super.init()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse() else { throw BookError.invalidEPUB }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if inBody && breaks.contains(name) { flush() }
        if kind == .chapter, let id = attributes["id"] ?? attributes["name"], wanted.contains(id), anchors[id] == nil {
            if inBody { flush() }
            anchors[id] = paragraphs.count
        }
        stack.append(name)
        if kind == .toc { startTOC(name, attributes) }
        if kind == .container, name == "rootfile", rootPath == nil {
            rootPath = attributes["full-path"]
        }
        if kind == .package {
            if name == "item", let id = attributes["id"], let href = attributes["href"] {
                manifest[id] = (href, attributes["media-type"] ?? "", attributes["properties"] ?? "")
            }
            if name == "spine" { tocID = attributes["toc"] }
            if name == "itemref", attributes["linear"] != "no", let ref = attributes["idref"] {
                spine.append(ref)
            }
        }
        if (kind == .package && stack.contains("metadata") && ["title", "creator", "language"].contains(name)) ||
            (kind == .chapter && stack.contains("head") && name == "title") {
            field = name
            fieldValue = ""
        }
        if name == "br", inBody { buffer += " " }
    }

    func parser(_ parser: XMLParser, foundCharacters value: String) {
        if field != nil { fieldValue += value }
        if kind == .toc, stack.last == "text" || stack.contains("a") { label += value }
        if inBody { buffer += value }
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if field == name {
            let value = fieldValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if fields[name] == nil, !value.isEmpty { fields[name] = value }
            field = nil
        }
        if kind == .toc, name == "a", navIsTOC, let href = pendingHref {
            entries.append((label, href))
            pendingHref = nil
        }
        if kind == .toc, name == "nav" { navIsTOC = false }
        if inBody && (breaks.contains(name) || name == "body") {
            let start = paragraphs.count
            let value = buffer.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            flush()
            if let level = ["h1": 1, "h2": 2, "h3": 3][name], !value.isEmpty, paragraphs.count > start {
                headings.append((level, value, start))
            }
        }
        stack.removeLast()
    }

    private var pendingHref: String?

    private func startTOC(_ name: String, _ attributes: [String: String]) {
        switch name {
        case "nav":
            // EPUB 3: use the nav marked as the table of contents, or the first nav when none is marked.
            let type = attributes["epub:type"] ?? attributes["type"] ?? ""
            navIsTOC = type.split(separator: " ").contains("toc") || (!tocNavSeen && type.isEmpty)
            if navIsTOC { tocNavSeen = true }
        case "a":
            label = ""
            pendingHref = attributes["href"]
        case "navLabel":
            label = ""
        case "content":
            // EPUB 2 NCX: the label text precedes the content link of each navPoint.
            if let src = attributes["src"] { entries.append((label, src)) }
        default: break
        }
    }

    private func flush() {
        paragraphs += TextImport.passages(buffer.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        buffer = ""
    }
}
