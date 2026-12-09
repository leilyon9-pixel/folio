import SwiftUI
import SwiftData
import ReaderKit

@main
struct JianyeApp: App {
    init() { Appearance.migrateNightPaper() }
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
            }.ignoresSafeArea(.keyboard).modifier(AppearanceFollower())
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

/// Light or dark is chosen apart from the paper, so both papers work by day and by night.
enum Appearance: String, CaseIterable {
    case system, light, dark
    static let storageKey = "app.appearance"

    var name: String {
        switch self {
        case .system: L("跟随系统", "System")
        case .light: L("浅色", "Light")
        case .dark: L("深色", "Dark")
        }
    }

    /// Sets the style on every window, which also reaches sheets and popovers.
    @MainActor static func apply(_ value: String) {
        let style: UIUserInterfaceStyle = switch Appearance(rawValue: value) {
        case .light: .light
        case .dark: .dark
        default: .unspecified
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }

    /// Night used to be a paper. Readers who chose it keep a dark app on the sage paper, whose dark side matches it.
    static func migrateNightPaper() {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: "reader.paper") == "夜读" else { return }
        defaults.set("灰绿", forKey: "reader.paper")
        defaults.set(Appearance.dark.rawValue, forKey: storageKey)
    }
}

extension View {
    /// Rows sit on a sheet of the current paper instead of the system's white or cool gray.
    func paperRows() -> some View {
        listRowBackground(Paper.sheet).listRowSeparatorTint(Paper.divider)
    }
    /// The list itself shows the paper behind its rows.
    func paperList() -> some View {
        scrollContentBackground(.hidden).background(Paper.background)
    }
}

/// Watches the appearance setting from inside the view tree, where changes reliably arrive.
private struct AppearanceFollower: ViewModifier {
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system.rawValue
    func body(content: Content) -> some View {
        content
            .onAppear { Appearance.apply(appearance) }
            .onChange(of: appearance) { Appearance.apply($1) }
    }
}

enum Paper {
    static var green: Bool { UserDefaults.standard.string(forKey: "reader.paper") == "灰绿" }
    static var background: Color { green ? adaptive(0xe7ede2, 0x232622) : adaptive(0xf4f0e6, 0x262420) }
    static var ink: Color { green ? adaptive(0x2c342c, 0xdddcd0) : adaptive(0x302f29, 0xe2ddd1) }
    /// Surfaces that hold writing, such as the note field and the handwriting canvas.
    static var sheet: Color { green ? adaptive(0xf5f8f2, 0x2c302b) : adaptive(0xfbf9f3, 0x302d28) }
    static var card: Color { green ? adaptive(0xdde6d6, 0x2a382e) : adaptive(0xe6ebde, 0x2f3a2f) }
    static var divider: Color { green ? adaptive(0xcbd3c5, 0x414941) : adaptive(0xd4d3c7, 0x46443d) }
    static let tint = adaptive(0x375548, 0xa6ceb7)
    /// Placeholder covers for imported books.
    static let cover = adaptive(0x2b4d3d, 0x34503f)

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
    // Observing the language redraws the shelf when it changes in Settings.
    @AppStorage(UILanguage.storageKey) private var language = UILanguage.system.rawValue
    @Environment(\.modelContext) private var context
    @Query(sort: \Volume.lastOpened, order: .reverse) private var volumes: [Volume]
    @State private var path: [String]
    @State private var importing = false
    @State private var message: String?
    @State private var removing: Volume?

    init() {
        // Reopen the book that was on screen when the app last quit, at its saved passage.
        let open = UserDefaults.standard.string(forKey: ReadingSession.openBookKey) ?? ""
        _path = State(initialValue: open.isEmpty ? [] : [open])
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text(L("一页", "Folio"))
                        .font(.system(.largeTitle, design: .serif, weight: .medium))
                        .foregroundStyle(Paper.ink)
                        .accessibilityAddTraits(.isHeader)
                    Divider()
                    if let current = volumes.first {
                        Text(L("接着读", "Continue reading")).font(.headline)
                        NavigationLink(value: current.key) {
                            HStack(spacing: 22) {
                                BookCover(volume: current).frame(width: 83, height: 134)
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(current.shownTitle).font(.system(.title, design: .serif, weight: .semibold))
                                    if !current.author.isEmpty {
                                        Text(current.author).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Text(shelfPlace(current))
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Label(L("继续阅读", "Resume"), systemImage: "book.pages").font(.subheadline.weight(.medium))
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
                        Text(L("藏书", "Library")).font(.headline)
                        Spacer()
                        Text(L("\(volumes.count) 本", volumes.count == 1 ? "1 book" : "\(volumes.count) books"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(volumes) { volume in
                            NavigationLink(value: volume.key) {
                                HStack(spacing: 16) {
                                    BookCover(volume: volume).frame(width: 40, height: 61)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(volume.shownTitle).font(.headline)
                                        Text(volume.isPDF
                                             ? L("PDF · \(volume.chapterCount) 页", "PDF · \(volume.chapterCount) pages")
                                             : L("\(volume.chapterCount) 个章节",
                                                 volume.chapterCount == 1 ? "1 chapter" : "\(volume.chapterCount) chapters"))
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }.padding(.vertical, 12).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .contextMenu {
                                // The bundled sample is shelved again on launch, so it is not removable.
                                if volume.key != BookSource.sampleKey {
                                    Button(L("删除这本书", "Delete Book"), systemImage: "trash", role: .destructive) { removing = volume }
                                }
                            }
                            Divider()
                        }
                    }
                    Button { importing = true } label: {
                        Label(L("添加书籍", "Add Book"), systemImage: "plus.circle").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered)
                }
                .frame(maxWidth: 740).padding(.horizontal, 22).padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .background(Paper.background).navigationTitle(L("书架", "Bookshelf"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink { Profile() } label: { Label(L("我的", "Me"), systemImage: "person.crop.circle") }
                    NavigationLink { AppSettings() } label: { Label(L("设置", "Settings"), systemImage: "gearshape") }
                }
            }
            .navigationDestination(for: String.self) { key in
                if let volume = volumes.first(where: { $0.key == key }) {
                    BookDestination(volume: volume)
                } else {
                    // The book reopened at launch was removed; fall back to the shelf.
                    Color.clear.onAppear {
                        path.removeAll()
                        ReadingSession.close()
                    }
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
            .confirmationDialog(L("删除《\(removing?.shownTitle ?? "")》？", "Delete “\(removing?.shownTitle ?? "")”?"),
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible) {
                Button(L("删除书籍、笔记和译文", "Delete Book, Notes and Translations"), role: .destructive) {
                    if let removing { remove(removing) }
                }
                Button(L("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(L("本书的阅读进度、笔记 PDF 和导入的译文都会从这台设备上删除，无法恢复。生词本保留。",
                       "Reading progress, note PDFs and imported translations for this book will be removed from this device. This cannot be undone. Your vocabulary is kept."))
            }
            .alert(L("无法打开书架", "Couldn’t Open Bookshelf"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(L("好", "OK")) {}
            } message: { Text(message ?? "") }
        }
    }
}

/// Remembers which book is on screen so the next launch can return to it.
enum ReadingSession {
    static let openBookKey = "reader.openBook"
    static func open(_ key: String) { UserDefaults.standard.set(key, forKey: openBookKey) }
    static func close() { UserDefaults.standard.removeObject(forKey: openBookKey) }
}

/// Names for the reading options; the stored values stay the same in either language.
enum ReadingOptions {
    static let papers = ["暖纸", "灰绿"]
    static func paperName(_ value: String) -> String {
        switch value {
        case "灰绿": L("灰绿", "Sage")
        default: L("暖纸", "Warm Paper")
        }
    }
    static var sizes: [String] { [L("小", "Small"), L("标准", "Standard"), L("大", "Large"), L("特大", "Extra Large")] }
}

extension Volume {
    var shownTitle: String { BookSource.shownTitle(key: key, title: title) }
}

struct Profile: View {
    @AppStorage("reader.paper") private var paper = "暖纸"
    @AppStorage(UILanguage.storageKey) private var language = UILanguage.system.rawValue
    @Query private var volumes: [Volume]
    @Query private var words: [VocabularyEntry]
    @Query private var notes: [MarginNote]

    var body: some View {
        List { Group {
            Section {
                HStack(spacing: 0) {
                    stat(volumes.count, L("藏书", "Books"))
                    stat(notes.count, L("笔记", "Notes"))
                    stat(words.count, L("生词", "Words"))
                }.padding(.vertical, 8)
            }
            Section {
                NavigationLink { VocabularyBook() } label: {
                    LabeledContent {
                        Text("\(words.count)").monospacedDigit()
                    } label: {
                        Label(L("生词本", "Vocabulary"), systemImage: "bookmark")
                    }
                }
            }
        }.paperRows() }
        .scrollContentBackground(.hidden).background(Paper.background)
        .navigationTitle(L("我的", "Me"))
    }

    private func stat(_ value: Int, _ title: String) -> some View {
        VStack(spacing: 4) {
            Text("\(value)").font(.system(.title2, design: .serif, weight: .semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

/// Where a book was left, by page once the reader has measured it.
private func shelfPlace(_ volume: Volume) -> String {
    if volume.isPDF {
        return L("第 \(volume.chapterIndex + 1) / \(volume.chapterCount) 页", "Page \(volume.chapterIndex + 1) of \(volume.chapterCount)")
    }
    let chapter = volume.chapterIndex + 1
    if let left = PageMemory.load(key: volume.key) {
        return L("第 \(chapter) 章 · 第 \(left.page) / \(left.count) 页", "Chapter \(chapter) · Page \(left.page) of \(left.count)")
    }
    return L("第 \(chapter) 章 · 第 \(volume.passageIndex + 1) 段", "Chapter \(chapter) · Passage \(volume.passageIndex + 1)")
}

struct AppSettings: View {
    @AppStorage(UILanguage.storageKey) private var language = UILanguage.system.rawValue
    @AppStorage("reader.typeSize") private var typeSize = 1
    @AppStorage("reader.paper") private var paper = "暖纸"
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system.rawValue

    var body: some View {
        Form { Group {
            Section(L("语言", "Language")) {
                Picker(L("界面语言", "Interface Language"), selection: $language) {
                    Text(L("跟随系统", "System")).tag(UILanguage.system.rawValue)
                    Text(verbatim: "中文").tag(UILanguage.chinese.rawValue)
                    Text(verbatim: "English").tag(UILanguage.english.rawValue)
                }
            }
            Section(L("外观", "Appearance")) {
                Picker(L("浅色与深色", "Light and Dark"), selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                }
            }
            Section(L("阅读", "Reading")) {
                Picker(L("字号", "Text Size"), selection: $typeSize) {
                    ForEach(Array(ReadingOptions.sizes.enumerated()), id: \.offset) { index, name in
                        Text(name).tag(index)
                    }
                }
                Picker(L("纸色", "Paper"), selection: $paper) {
                    ForEach(ReadingOptions.papers, id: \.self) { Text(ReadingOptions.paperName($0)).tag($0) }
                }
            }
            Section {
                NavigationLink(CloudAPI.isConfigured ? L("账户与云端", "Account & Cloud") : L("AI 模型", "AI Model")) { CloudSettings() }
            } footer: {
                Text(CloudAPI.isConfigured
                     ? L("登录一页账户，或填入自己的大模型 API Key，即可使用本句释义和整本翻译。",
                         "Sign in to Folio, or add your own model API key, to explain words in context and translate whole books.")
                     : L("填入自己的大模型 API Key，即可使用本句释义和整本翻译。",
                         "Add your own model API key to explain words in context and translate whole books."))
            }
        }.paperRows() }
        .scrollContentBackground(.hidden).background(Paper.background)
        .navigationTitle(L("设置", "Settings"))
    }
}

extension Bookshelf {
    private func remove(_ volume: Volume) {
        let key = volume.key
        let folder = NotePDF.folder(title: volume.title, key: key)
        let pdf = volume.isPDF ? PDFLibrary.file(key) : nil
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
        if let pdf { try? FileManager.default.removeItem(at: pdf) }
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
                    Paper.cover
                    Image(systemName: volume.isPDF ? "doc.richtext" : "book.closed").font(.title3).foregroundStyle(.white)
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
            if volume.isPDF { PDFReader(volume: volume) }
            else if let book { Reader(volume: volume, book: book) }
            else if let error { ContentUnavailableView(L("无法打开书籍", "Couldn’t Open Book"), systemImage: "book.closed", description: Text(error)) }
            else { ProgressView(L("打开书籍…", "Opening book…")) }
        }
        .onAppear { ReadingSession.open(volume.key) }
        // Leaving the reader returns the next launch to the shelf; quitting from inside it does not.
        .onDisappear { ReadingSession.close() }
        .task(id: volume.key) {
            guard !volume.isPDF else { return }
            do { book = try volume.open() } catch { self.error = error.localizedDescription }
        }
    }
}
