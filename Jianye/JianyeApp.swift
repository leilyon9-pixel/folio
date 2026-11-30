import SwiftUI
import SwiftData
import ReaderKit

@main
struct JianyeApp: App {
    @AppStorage("reader.paper") private var theme = "暖纸"
    var body: some Scene {
        WindowGroup {
            GeometryReader { window in
                let insets = window.safeAreaInsets
                let width = window.size.width + insets.leading + insets.trailing
                // Two columns need a landscape window wide enough for both; narrow split views keep the original alone.
                Bookshelf()
                    .environment(\.landscapeReading,
                                  width > window.size.height + insets.top + insets.bottom && width >= 600)
                    .tint(Paper.tint)
            }.ignoresSafeArea(.keyboard).preferredColorScheme(theme == "夜读" ? .dark : .light)
        }
        .modelContainer(for: [Volume.self, MarginNote.self, SavedTranslation.self, ChapterVersion.self, VocabularyEntry.self])
    }
}

private struct LandscapeReadingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var landscapeReading: Bool {
        get { self[LandscapeReadingKey.self] }
        set { self[LandscapeReadingKey.self] = newValue }
    }
}

enum Paper {
    static var background: Color { adaptive(green ? 0xe7ede2 : 0xf4f0e6, 0x232622) }
    static var green: Bool { UserDefaults.standard.string(forKey: "reader.paper") == "灰绿" }
    static var ink: Color { adaptive(green ? 0x2c342c : 0x302f29, 0xdddcd0) }
    static let tint = adaptive(0x375548, 0xa6ceb7)
    static let card = adaptive(0xe6ebde, 0x2a382e)
    static let divider = adaptive(0xd4d3c7, 0x414941)

    static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

struct Bookshelf: View {
    // Paper colors are read from UserDefaults; observing the setting redraws this view when it changes.
    @AppStorage("reader.paper") private var paper = "暖纸"
    @Environment(\.modelContext) private var context
    @Query(sort: \Volume.lastOpened, order: .reverse) private var volumes: [Volume]
    @State private var path: [String] = []
    @State private var importing = false
    @State private var message: String?
    @State private var removing: Volume?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Folio 壹页")
                        .font(.system(.largeTitle, design: .serif, weight: .medium))
                        .foregroundStyle(Paper.ink)
                        .accessibilityAddTraits(.isHeader)
                    Divider()
                    if let current = volumes.first {
                        Text("接着读").font(.headline)
                        NavigationLink(value: current.key) {
                            HStack(spacing: 22) {
                                BookCover(volume: current).frame(width: 83, height: 134)
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(current.title).font(.system(.title, design: .serif, weight: .semibold))
                                    if !current.author.isEmpty {
                                        Text(current.author).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Text("第 \(current.chapterIndex + 1) 章 · 第 \(current.passageIndex + 1) 段")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Label("继续阅读", systemImage: "book.pages").font(.subheadline.weight(.medium))
                                        .foregroundStyle(Paper.tint).padding(.top, 8)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    HStack {
                        Text("藏书").font(.headline)
                        Spacer()
                        Text("\(volumes.count) 本").font(.subheadline).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(volumes) { volume in
                            NavigationLink(value: volume.key) {
                                HStack(spacing: 16) {
                                    BookCover(volume: volume).frame(width: 40, height: 61)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(volume.title).font(.headline)
                                        Text("\(volume.chapterCount) 个章节").font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }.padding(.vertical, 12).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .contextMenu {
                                // The bundled sample is shelved again on launch, so it is not removable.
                                if volume.key != BookSource.sampleKey {
                                    Button("删除这本书", systemImage: "trash", role: .destructive) { removing = volume }
                                }
                            }
                            Divider()
                        }
                    }
                    Button { importing = true } label: {
                        Label("添加书籍", systemImage: "plus.circle").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered)
                }
                .frame(maxWidth: 740).padding(.horizontal, 22).padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .background(Paper.background).navigationTitle("书架")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink("生词本") { VocabularyBook() }
                }
            }
            .navigationDestination(for: String.self) { key in
                if let volume = volumes.first(where: { $0.key == key }) {
                    BookDestination(volume: volume)
                }
            }
            .sheet(isPresented: $importing) {
                ImportSheet { key in
                    importing = false
                    path = [key]
                }
            }
            .task {
                let key = BookSource.sampleKey
                do {
                    if try context.fetchCount(FetchDescriptor<Volume>(predicate: #Predicate { $0.key == key })) == 0 {
                        let sample = try await Task.detached(priority: .userInitiated) { try BookSource.sample() }.value
                        _ = try shelve(sample, in: context)
                    }
                } catch { message = error.localizedDescription }
            }
            .confirmationDialog("删除《\(removing?.title ?? "")》？",
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible) {
                Button("删除书籍、笔记和译文", role: .destructive) {
                    if let removing { remove(removing) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本书的阅读进度、笔记 PDF 和导入的译文都会从这台设备上删除，无法恢复。生词本保留。")
            }
            .alert("无法打开书架", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") {}
            } message: { Text(message ?? "") }
        }
    }
}

extension Bookshelf {
    private func remove(_ volume: Volume) {
        let key = volume.key
        let folder = NotePDF.folder(title: volume.title, key: key)
        do {
            try context.delete(model: MarginNote.self, where: #Predicate { $0.bookKey == key })
            try context.delete(model: ChapterVersion.self, where: #Predicate { $0.bookKey == key })
            context.delete(volume)
            try context.save()
        } catch {
            context.rollback()
            message = error.localizedDescription
            return
        }
        try? FileManager.default.removeItem(at: folder)
    }
}

struct BookCover: View {
    let volume: Volume
    var body: some View {
        Group {
            if volume.key == BookSource.sampleKey {
                Image("WaldenCover").resizable().scaledToFill()
            } else {
                ZStack {
                    Color(red: 0.17, green: 0.30, blue: 0.24)
                    Image(systemName: "book.closed").font(.title3).foregroundStyle(.white)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Paper.divider, lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

private struct BookDestination: View {
    let volume: Volume
    @State private var book: Book?
    @State private var error: String?
    var body: some View {
        Group {
            if let book { Reader(volume: volume, book: book) }
            else if let error { ContentUnavailableView("无法打开书籍", systemImage: "book.closed", description: Text(error)) }
            else { ProgressView("打开书籍…") }
        }
        .task(id: volume.key) {
            do { book = try volume.open() } catch { self.error = error.localizedDescription }
        }
    }
}
