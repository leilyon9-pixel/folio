import Foundation

public struct Chapter: Codable, Sendable {
    public var title: String
    public var paragraphs: [String]

    public init(title: String, paragraphs: [String]) {
        self.title = title
        self.paragraphs = paragraphs
    }
}

public struct Book: Codable, Identifiable, Sendable {
    public let id: String
    public var title: String
    public var author: String
    public var language: String?
    public var chapters: [Chapter]

    public init(id: String, title: String, author: String, language: String?, chapters: [Chapter]) {
        self.id = id
        self.title = title
        self.author = author
        self.language = language
        self.chapters = chapters
    }
}

public struct Place: Codable, Hashable, Identifiable, Sendable {
    public let chapter: Int
    public let paragraph: Int
    public var id: String { "\(chapter)-\(paragraph)" }

    public init(_ chapter: Int = 0, _ paragraph: Int = 0) {
        self.chapter = chapter
        self.paragraph = paragraph
    }
}

extension Book {
    public func contains(_ place: Place) -> Bool {
        chapters.indices.contains(place.chapter)
            && chapters[place.chapter].paragraphs.indices.contains(place.paragraph)
    }

    public func moved(from place: Place, by offset: Int) -> Place? {
        guard contains(place), offset == 1 || offset == -1 else { return nil }
        let next = Place(place.chapter, place.paragraph + offset)
        if contains(next) { return next }
        let chapter = place.chapter + offset
        guard chapters.indices.contains(chapter), !chapters[chapter].paragraphs.isEmpty else { return nil }
        return Place(chapter, offset > 0 ? 0 : chapters[chapter].paragraphs.count - 1)
    }
}

public enum BookError: LocalizedError {
    case empty, unsupported, tooLarge, encoding, invalidEPUB, invalidLink, download

    public var errorDescription: String? {
        switch self {
        case .empty: return "没有找到可阅读的文字。请选用文字版 EPUB 或 TXT。"
        case .unsupported: return "请选择无加密的 EPUB 文件或 TXT 文本。"
        case .tooLarge: return "这本书超过导入容量。请使用较小的文字版文件。"
        case .encoding: return "无法识别文字编码。请将 TXT 另存为 UTF-8 后再导入。"
        case .invalidEPUB: return "EPUB 的目录或正文无法读取。请检查文件是否完整或受 DRM 保护。"
        case .invalidLink: return "请输入以 https:// 开头的 EPUB 或 TXT 下载地址。"
        case .download: return "书源暂时无法下载。请稍后重试，或将电子书下载到「文件」后导入。"
        }
    }
}
