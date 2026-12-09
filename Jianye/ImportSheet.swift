import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import ReaderKit

struct ImportSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let onOpen: (String) -> Void
    @State private var picking = false
    @State private var operation: Task<Void, Never>?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    Button { picking = true } label: { Label(L("从「文件」选择", "Choose from Files"), systemImage: "folder") }
                } footer: { Text(L("支持无加密的 EPUB、MOBI 和 TXT（单本最大 32 MB），以及 PDF（最大 300 MB，按原版式翻页阅读）。",
                                   "DRM-free EPUB, MOBI and TXT files up to 32 MB, and PDFs up to 300 MB, read page by page in their original layout.")) }
                if CloudAPI.isConfigured {
                    Section {
                        NavigationLink { CatalogSearch(onOpen: onOpen) } label: {
                            Label(L("公版书库", "Public-Domain Library"), systemImage: "building.columns")
                        }
                    } footer: { Text(L("四万多本无版权的英文经典，可直接下载，已有译文的书不占翻译额度。", "Over 40,000 public-domain English classics. Books that already have translations don’t use your allowance.")) }
                }
                if let message {
                    Section { Label(message, systemImage: "exclamationmark.circle").font(.callout) }
                }
            }.paperRows() }.paperList()
            .disabled(operation != nil)
            .safeAreaInset(edge: .bottom) {
                if operation != nil {
                    ProgressView(L("正在导入…", "Importing…")).frame(maxWidth: .infinity).padding().background(.regularMaterial)
                }
            }
            .navigationTitle(L("添加书籍", "Add Book")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("关闭", "Close")) { operation?.cancel(); dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: Self.bookTypes) { result in
                do {
                    let url = try result.get()
                    if url.pathExtension.lowercased() == "pdf" {
                        start {
                            let item = try await Task.detached(priority: .userInitiated) { try PDFLibrary.copy(url) }.value
                            try Task.checkCancellation()
                            return try shelvePDF(item, in: context)
                        }
                    } else {
                        start {
                            let book = try await Task.detached(priority: .userInitiated) { try BookSource.local(url) }.value
                            try Task.checkCancellation()
                            return try shelve(book, in: context)
                        }
                    }
                } catch {
                    if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
                }
            }
            .onDisappear { operation?.cancel() }
        }
    }

    /// Kindle formats have no system type, so each is matched by its extension.
    private static let bookTypes: [UTType] = [UTType(filenameExtension: "epub") ?? .data, .plainText, .pdf]
        + ["mobi", "azw", "azw3", "prc"].compactMap { UTType(filenameExtension: $0, conformingTo: .data) }

    private func start(_ load: @escaping @MainActor () async throws -> Volume) {
        guard operation == nil else { return }
        message = nil
        operation = Task { @MainActor in
            defer { operation = nil }
            do {
                let volume = try await load()
                onOpen(volume.key)
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
}
