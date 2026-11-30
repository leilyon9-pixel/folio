import Foundation
import ZIPFoundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum EPUBImport {
    public static func book(data: Data, id: String, fallbackTitle: String) throws -> Book {
        guard let archive = try? Archive(data: data, accessMode: .read) else { throw BookError.invalidEPUB }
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
        var chapters: [Chapter] = []
        for key in package.spine {
            guard let item = package.manifest[key] else { throw BookError.invalidEPUB }
            guard item.media.contains("html") else { continue }
            guard let path = resolve(item.href, relativeTo: root) else { throw BookError.invalidEPUB }
            var body = try read(path)
            if let text = String(data: body, encoding: .utf8), text.contains("&nbsp;") {
                body = Data(text.replacingOccurrences(of: "&nbsp;", with: "&#160;").utf8)
            }
            let page = try Markup(body, kind: .chapter)
            guard !page.paragraphs.isEmpty else { continue }
            let title = page.heading ?? page.fields["title"] ?? "第 \(chapters.count + 1) 节"
            let paragraphs = page.paragraphs
            if paragraphs.count > 1, paragraphs.first == title {
                chapters.append(Chapter(title: title, paragraphs: Array(paragraphs.dropFirst())))
            } else {
                chapters.append(Chapter(title: title, paragraphs: paragraphs))
            }
        }
        guard !chapters.isEmpty else { throw BookError.empty }
        return Book(id: id, title: package.fields["title"] ?? fallbackTitle,
                    author: package.fields["creator"] ?? "", language: package.fields["language"],
                    chapters: chapters)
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
    enum Kind: Equatable { case container, package, chapter }
    let kind: Kind
    var rootPath: String?
    var manifest: [String: (href: String, media: String)] = [:]
    var spine: [String] = []
    var fields: [String: String] = [:]
    var paragraphs: [String] = []
    var heading: String?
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

    init(_ data: Data, kind: Kind) throws {
        self.kind = kind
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
        stack.append(name)
        if kind == .container, name == "rootfile", rootPath == nil {
            rootPath = attributes["full-path"]
        }
        if kind == .package {
            if name == "item", let id = attributes["id"], let href = attributes["href"] {
                manifest[id] = (href, attributes["media-type"] ?? "")
            }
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
        if inBody && (breaks.contains(name) || name == "body") {
            if ["h1", "h2", "h3"].contains(name), heading == nil {
                let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { heading = value }
            }
            flush()
        }
        stack.removeLast()
    }

    private func flush() {
        paragraphs += TextImport.passages(buffer.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        buffer = ""
    }
}
