import SwiftUI
import SwiftData
import PDFKit
import CryptoKit
import ReaderKit

/// PDFs keep their own layout, so they are stored as files and shown page by page instead of as passages.
enum PDFLibrary {
    static let limit = 300 * 1024 * 1024
    static var folder: URL { URL.applicationSupportDirectory.appending(path: "PDFs", directoryHint: .isDirectory) }
    static func file(_ key: String) -> URL { folder.appending(path: "\(key).pdf") }

    struct Imported: Sendable {
        let key: String
        let title: String
        let author: String
        let pages: Int
    }

    /// Copies a picked PDF into the app's own storage, named by its contents so the same file is shelved once.
    static func copy(_ url: URL) throws -> Imported {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= limit else { throw BookError.tooLarge }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0 else {
            throw BookError.unsupported
        }
        let key = "pdf-" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = file(key)
        if !FileManager.default.fileExists(atPath: target.path) { try data.write(to: target, options: .atomic) }
        let author = (document.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Imported(key: key, title: url.deletingPathExtension().lastPathComponent,
                        author: author, pages: document.pageCount)
    }
}

@MainActor
func shelvePDF(_ item: PDFLibrary.Imported, in context: ModelContext) throws -> Volume {
    let key = item.key
    var query = FetchDescriptor<Volume>(predicate: #Predicate { $0.key == key })
    query.fetchLimit = 1
    if let existing = try context.fetch(query).first { return existing }
    let volume = Volume(pdf: item)
    context.insert(volume)
    do {
        try context.save()
    } catch {
        context.delete(volume)
        throw error
    }
    return volume
}

struct PDFReader: View {
    let volume: Volume
    @Environment(\.modelContext) private var context
    @State private var document: PDFDocument?
    @State private var failed = false
    @State private var page = 0

    var body: some View {
        Group {
            if let document {
                PDFPages(document: document, start: volume.chapterIndex) { index in
                    page = index
                    volume.chapterIndex = index
                    volume.lastOpened = .now
                    try? context.save()
                }
                .ignoresSafeArea(edges: .bottom)
            } else if failed {
                ContentUnavailableView(L("无法打开书籍", "Couldn’t Open Book"), systemImage: "doc",
                                       description: Text(L("PDF 文件丢失或已损坏。请删除这本书后重新导入。",
                                                           "The PDF is missing or damaged. Delete the book and import it again.")))
            } else {
                ProgressView(L("打开书籍…", "Opening book…"))
            }
        }
        .background(Paper.background)
        .navigationTitle(volume.shownTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if document != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Text(verbatim: "\(page + 1) / \(volume.chapterCount)")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { page = volume.chapterIndex; volume.lastOpened = .now }
        .task(id: volume.key) {
            let url = PDFLibrary.file(volume.key)
            if let opened = PDFDocument(url: url), opened.pageCount > 0 { document = opened } else { failed = true }
        }
    }
}

private struct PDFPages: UIViewRepresentable {
    let document: PDFDocument
    let start: Int
    let onPage: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPage: onPage) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.displayDirection = .horizontal
        view.usePageViewController(true)
        view.autoScales = true
        view.backgroundColor = UIColor(Paper.background)
        view.document = document
        let page = document.page(at: min(max(start, 0), document.pageCount - 1))
        // The page controller only moves once it has been laid out.
        DispatchQueue.main.async {
            if let page { view.go(to: page) }
            NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.changed(_:)),
                                                   name: .PDFViewPageChanged, object: view)
        }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.onPage = onPage
    }

    final class Coordinator: NSObject {
        var onPage: (Int) -> Void
        init(onPage: @escaping (Int) -> Void) { self.onPage = onPage }

        @objc func changed(_ notification: Notification) {
            guard let view = notification.object as? PDFView, let page = view.currentPage,
                  let document = view.document else { return }
            onPage(document.index(for: page))
        }
    }
}
