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
                } footer: { Text(L("支持文字版 EPUB 和 TXT，单本最大 32 MB。", "Text-based EPUB and TXT files up to 32 MB.")) }
                Section {
                    NavigationLink { CatalogSearch(onOpen: onOpen) } label: {
                        Label(L("公版书库", "Public-Domain Library"), systemImage: "building.columns")
                    }
                } footer: { Text(L("四万多本无版权的英文经典，可直接下载，已有译文的书不占翻译额度。", "Over 40,000 public-domain English classics. Books that already have translations don’t use your allowance.")) }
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
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "epub") ?? .data, .plainText]) { result in
                do {
                    let url = try result.get()
                    start { try await Task.detached(priority: .userInitiated) { try BookSource.local(url) }.value }
                } catch {
                    if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
                }
            }
            .onDisappear { operation?.cancel() }
        }
    }

    private func start(_ load: @escaping () async throws -> Book) {
        guard operation == nil else { return }
        message = nil
        operation = Task { @MainActor in
            defer { operation = nil }
            do {
                let book = try await load()
                try Task.checkCancellation()
                let volume = try shelve(book, in: context)
                onOpen(volume.key)
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
}
