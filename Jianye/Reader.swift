import UIKit.UIGestureRecognizerSubclass
import SwiftUI
import AVFoundation
import SwiftData
import UniformTypeIdentifiers
import ReaderKit

struct Reader: View {
    let volume: Volume
    let book: Book
    @Environment(\.modelContext) private var context
    @Environment(\.landscapeReading) private var landscape
    @State private var place: Place
    @State private var sheet: Panel?
    @State private var message: String?
    @AppStorage("reader.typeSize") private var typeSize = 1
    @AppStorage("reader.paper") private var theme = "暖纸"
    @Query private var versions: [ChapterVersion]
    @State private var selectedQuote: String?
    @State private var circleFinger = false
    @State private var forward = true
    @StateObject private var pronunciation = WordPronunciation()
    @State private var lookup: WordLookup?
    @State private var glosses: [String: Gloss] = [:]
    @AppStorage("gloss.model") private var glossModel = ContextGloss.Model.opus.rawValue
    @AppStorage("gloss.auto") private var glossAuto = false
    @ScaledMetric(relativeTo: .body) private var baseSize = 21.0
    private enum Panel: Int, Identifiable { case contents, notebook, editor, exchange, gloss; var id: Self { self } }

    init(volume: Volume, book: Book) {
        self.volume = volume
        self.book = book
        let key = book.id
        _versions = Query(filter: #Predicate<ChapterVersion> { $0.bookKey == key }, sort: \ChapterVersion.name)
        let stored = Place(volume.chapterIndex, volume.passageIndex)
        _place = State(initialValue: book.contains(stored) ? stored : Place())
    }

    private var chapter: Chapter { book.chapters[place.chapter] }
    private var text: String { chapter.paragraphs[place.paragraph] }
    private var editions: [ChapterVersion] { versions.filter { $0.chapter == place.chapter } }
    private var edition: ChapterVersion? { editions.first { $0.name == volume.preferredVersion } ?? editions.first }
    private var translation: String? {
        if let edition { return edition.values[place.paragraph] }
        return place == Place() && book.id == BookSource.sampleKey ? BookSource.openingTranslation : nil
    }
    private var translated: some View {
        VStack(alignment: .leading, spacing: 14) {
            ColumnLabel(title: edition.map { L("译文", "Translation") + " · " + $0.name } ?? L("译文", "Translation"), language: nil)
            if let translation { passage(translation, side: edition?.name ?? L("示例译文", "Sample translation")) }
            else {
                Text(L("本段尚无译文", "No translation for this passage yet.")).foregroundStyle(.secondary)
                Button(L("导入章节译文", "Import Chapter Translation")) { sheet = .exchange }
            }
        }
    }
    private func passage(_ value: String, side: String) -> some View {
        CirclePassage(text: value, size: baseSize * [0.88, 1, 1.18, 1.4][min(3, max(0, typeSize))],
                      finger: circleFinger, color: UIColor(Paper.ink), tint: UIColor(Paper.tint),
                      pronounce: { word, sentence, screenY in
                          pronunciation.play(word)
                          let key = VocabularyEntry.identity(book: book.id, place: place, source: side, word: word, sentence: sentence)
                          let tapped = WordLookup(key: key, word: word, meaning: ChineseDictionary.definition(for: word),
                                                  sentence: sentence, source: side, screenY: screenY)
                          lookup = tapped
                          if glossAuto, GlossKey.load() != nil { explain(tapped) }
                      },
                      missed: { fraction in pageTap(at: fraction) }) { excerpt in
            selectedQuote = "\(side) · \(excerpt)"
            circleFinger = false
            sheet = .editor
        }
    }

    var body: some View {
        GeometryReader { geo in
            let short = geo.size.height < 420
            VStack(spacing: 0) {
                ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: short ? 12 : 24) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(chapter.title).font(.system(short ? .title3 : .largeTitle, design: .serif, weight: .semibold))
                            Text(L("第 \(place.chapter + 1) 章 · 共 \(book.chapters.count) 章", "Chapter \(place.chapter + 1) of \(book.chapters.count)"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Divider()
                        if landscape {
                            HStack(alignment: .top, spacing: 0) {
                                original.frame(maxWidth: .infinity, alignment: .leading)
                                Rectangle().fill(Paper.divider).frame(width: 1).padding(.horizontal, short ? 14 : 26)
                                translated
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            original
                        }
                    }
                    .frame(maxWidth: landscape ? 1220 : 640, alignment: .leading)
                    .padding(.horizontal, geo.size.width >= 750 ? 42 : 20)
                    .padding(.vertical, short ? 12 : 30)
                    .frame(maxWidth: .infinity)
                }
                // Taps on the page outside the text (margins, blank space) turn pages by side.
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .global) { point in
                    let frame = geo.frame(in: .global)
                    let fraction = (point.x - frame.minX) / max(frame.width, 1)
                    // A tap on the passage itself is handled by the passage (word lookup or page turn);
                    // wait a turn of the run loop so it can claim the tap first.
                    DispatchQueue.main.async {
                        if CACurrentMediaTime() - PassageView.lastTap > 0.3 { pageTap(at: fraction) }
                    }
                }
                .id(place)
                .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                        removal: .opacity))
                }
                .clipped()
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                    let dx = drag.translation.width, dy = drag.translation.height
                    // Swipe left for the next passage, right for the previous one; vertical drags scroll.
                    guard !circleFinger, abs(dx) > 60, abs(dx) > abs(dy) * 1.5 else { return }
                    turn(dx < 0 ? 1 : -1)
                })
                .onScrollPhaseChange { _, phase in
                    if phase != .idle { lookup = nil }
                }
                .overlay {
                    GeometryReader { viewport in
                        if let lookup {
                            let above = lookup.screenY > viewport.frame(in: .global).midY
                            WordCard(lookup: lookup, bookTitle: book.title, chapterTitle: chapter.title,
                                     gloss: glosses[glossID(lookup)],
                                     explain: { explain(lookup) },
                                     replay: { pronunciation.play(lookup.word) },
                                     close: { self.lookup = nil })
                                .frame(maxWidth: 350)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: above ? .top : .bottom)
                        }
                    }
                }
                if circleFinger {
                    HStack {
                        Text(L("圈住要记的文字，抬手后开始写笔记。", "Circle the text to note, then lift to start writing.")).font(.caption)
                        Spacer()
                        Button(L("取消圈选", "Stop Circling")) { circleFinger = false }
                    }.padding(.horizontal).padding(.vertical, 6).background(Paper.card)
                }
                Divider()
                HStack(spacing: 12) {
                    Button { turn(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                        .disabled(book.moved(from: place, by: -1) == nil)
                        .accessibilityLabel(L("上一段", "Previous Passage")).keyboardShortcut(.leftArrow, modifiers: [])
                    Text(L("\(place.paragraph + 1) / \(chapter.paragraphs.count) 段", "\(place.paragraph + 1) / \(chapter.paragraphs.count)"))
                        .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                    Button { turn(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                        .disabled(book.moved(from: place, by: 1) == nil)
                        .accessibilityLabel(L("下一段", "Next Passage")).keyboardShortcut(.rightArrow, modifiers: [])
                    Spacer()
                    Button { selectedQuote = nil; sheet = .editor } label: {
                        Label(L("写笔记", "Write Note"), systemImage: "square.and.pencil").font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                    }.keyboardShortcut("n", modifiers: [.command])
                }.padding(.horizontal, 16).frame(maxWidth: 1220)
            }
        }
        .background(Paper.background).navigationTitle(BookSource.shownTitle(key: book.id, title: book.title)).navigationBarTitleDisplayMode(.inline)
        .onDisappear { pronunciation.stop() }
        .onChange(of: place) { _, _ in lookup = nil }
        .onChange(of: sheet) { _, _ in lookup = nil }
        .onChange(of: circleFinger) { _, _ in lookup = nil }
        .onChange(of: landscape) { _, _ in lookup = nil }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { sheet = .contents } label: { Label(L("目录", "Contents"), systemImage: "list.bullet") }
                Button { sheet = .exchange } label: { Label(L("章节文件", "Chapter Files"), systemImage: "doc.on.doc") }
                Menu {
                    Button { sheet = .notebook } label: { Label(L("本书笔记", "Notes in This Book"), systemImage: "note.text") }
                    Picker(L("字号", "Text Size"), selection: $typeSize) {
                        ForEach(Array(ReadingOptions.sizes.enumerated()), id: \.offset) { index, name in
                            Text(name).tag(index)
                        }
                    }
                    Picker(L("纸色", "Paper"), selection: $theme) {
                        ForEach(ReadingOptions.papers, id: \.self) { Text(ReadingOptions.paperName($0)).tag($0) }
                    }
                    Toggle(L("手指圈选", "Circle with Finger"), isOn: $circleFinger)
                    if !editions.isEmpty {
                        Picker(L("当前译本", "Translation"), selection: Binding(get: { edition?.name ?? "" }, set: { volume.preferredVersion = $0 })) {
                            ForEach(editions) { Text($0.name).tag($0.name) }
                        }
                    }
                } label: { Label(L("阅读设置与笔记", "Reading Options and Notes"), systemImage: "ellipsis.circle") }
            }
        }
        .sheet(item: $sheet) { panel in
            switch panel {
            case .contents:
                NavigationStack {
                    List(book.chapters.indices, id: \.self) { index in
                        Button {
                            jump(Place(index, 0))
                            sheet = nil
                        } label: {
                            HStack(spacing: 12) {
                                Text("\(index + 1)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                Text(book.chapters[index].title).foregroundStyle(.primary)
                                Spacer()
                                if place.chapter == index { Image(systemName: "book.fill").accessibilityLabel(L("当前章节", "Current chapter")) }
                            }
                        }
                    }.navigationTitle(L("目录", "Contents"))
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成", "Done")) { sheet = nil } } }
                }
            case .notebook:
                Notebook(book: book) { location in jump(location); sheet = nil }
            case .editor:
                NoteEditor(book: book, place: place, selection: selectedQuote)
            case .exchange:
                ChapterFiles(book: book, index: place.chapter, volume: volume, versions: editions)
            case .gloss:
                NavigationStack {
                    GlossSettings()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成", "Done")) { sheet = nil } } }
                }
            }
        }
        .onAppear { volume.lastOpened = .now }
        .alert(L("进度保存失败", "Couldn’t Save Progress"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(L("好", "OK")) {}
        } message: { Text(message ?? "") }
    }

    private var original: some View {
        VStack(alignment: .leading, spacing: 14) {
            ColumnLabel(title: L("原文", "Original"), language: book.language)
            passage(text, side: L("原文", "Original"))
        }
    }

    // The same word in the same sentence gets one request per model; the answer is reused on later taps.
    private func glossID(_ lookup: WordLookup) -> String {
        [glossModel, lookup.word.lowercased(), lookup.sentence].joined(separator: "\u{1f}")
    }

    private func explain(_ lookup: WordLookup) {
        let id = glossID(lookup)
        switch glosses[id] {
        case .loading, .text: return
        case .failed, nil: break
        }
        guard let key = GlossKey.load() else { sheet = .gloss; return }
        glosses[id] = .loading
        let client = ContextGloss(apiKey: key, model: ContextGloss.Model(rawValue: glossModel) ?? .opus)
        let entryKey = lookup.key
        Task {
            do {
                let text = try await client.explain(word: lookup.word, sentence: lookup.sentence)
                glosses[id] = .text(text)
                attach(text, toVocabulary: entryKey)
            } catch {
                glosses[id] = .failed(error.localizedDescription)
            }
        }
    }

    // A word saved before its explanation arrived picks the explanation up afterwards.
    private func attach(_ text: String, toVocabulary key: String) {
        var query = FetchDescriptor<VocabularyEntry>(predicate: #Predicate { $0.key == key })
        query.fetchLimit = 1
        guard let entry = try? context.fetch(query).first, entry.contextMeaning == nil else { return }
        entry.contextMeaning = text
        try? context.save()
    }

    private func turn(_ offset: Int) {
        guard let next = book.moved(from: place, by: offset) else { return }
        forward = offset > 0
        withAnimation(.easeOut(duration: 0.25)) { jump(next) }
    }

    /// A tap that hits no word: the left third of the screen goes back, the right third goes forward.
    /// An open word card is closed first instead.
    private func pageTap(at fraction: CGFloat) {
        if lookup != nil { lookup = nil; return }
        guard !circleFinger else { return }
        if fraction < 1.0 / 3 { turn(-1) } else if fraction > 2.0 / 3 { turn(1) }
    }

    private func jump(_ location: Place) {
        guard book.contains(location) else { return }
        place = location
        volume.chapterIndex = location.chapter
        volume.passageIndex = location.paragraph
        volume.lastOpened = .now
        do { try context.save() } catch { message = error.localizedDescription }
    }
}

private struct ColumnLabel: View {
    let title: String
    let language: String?
    var body: some View {
        HStack(spacing: 8) {
            Text(title).fontWeight(.semibold).foregroundStyle(Paper.tint)
            if let language {
                Text(Locale(identifier: UILanguage.isEnglish ? "en" : "zh-Hans").localizedString(forIdentifier: language) ?? language)
                    .foregroundStyle(.secondary)
            }
        }.font(.caption)
    }
}


private struct ExchangeDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct ChapterFiles: View {
    let book: Book
    let index: Int
    let volume: Volume
    let versions: [ChapterVersion]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var exporting = false
    @State private var importing = false
    @State private var pasted = ""
    @State private var document: ExchangeDocument?
    @State private var pending: [Int: String] = [:]
    @State private var name = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(book.chapters[index].title) {
                    Button(L("导出本章原文…", "Export Chapter Text…")) {
                        document = ExchangeDocument(Data(ChapterExchange(book: book, index: index).text.utf8))
                        exporting = true
                    }
                }
                Section {
                    Text(L("请翻译工具保留开头两行及每段的 [p001] 等编号，将原文替换为译文。可导回 TXT，或直接粘贴结果。", "Ask your translation tool to keep the first two lines and each [p001]-style number, replacing the original text with the translation. Import the TXT back or paste the result."))
                        .font(.callout)
                    Button(L("选择译文文件…", "Choose Translation File…")) { importing = true }
                    DisclosureGroup(L("粘贴带编号的译文", "Paste Numbered Translation")) {
                        TextEditor(text: $pasted).frame(minHeight: 120).accessibilityLabel(L("译文全文", "Full translation"))
                            .onChange(of: pasted) { _, _ in pending = [:] }
                        Button(L("核对段落", "Check Passages")) { preview(pasted) }
                    }
                } header: { Text(L("导回译文", "Import Translation")) }
                if !pending.isEmpty {
                    Section {
                        TextField(L("译本名称，例如 DeepL", "Translation name, e.g. DeepL"), text: $name)
                        if let first = pending.keys.min(), let value = pending[first] {
                            Text(L("第 \(first + 1) 段 · \(value)", "Passage \(first + 1) · \(value)")).lineLimit(4)
                        }
                        Button(L("保存译文", "Save Translation")) { save() }.disabled(label.isEmpty)
                    } header: { Text(L("已匹配 \(pending.count) / \(book.chapters[index].paragraphs.count) 段", "Matched \(pending.count) of \(book.chapters[index].paragraphs.count) passages")) } footer: { Text(L("相同名称只更新本次匹配的段落。使用新的名称可保留两个译本。", "Using the same name updates only the matched passages. Use a new name to keep both translations.")) }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            .navigationTitle(L("章节翻译", "Chapter Translation")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("关闭", "Close")) { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: document, contentType: .plainText,
                          defaultFilename: L("\(book.title)-第\(index + 1)章", "\(book.title)-Chapter \(index + 1)")) { result in
                if case .failure(let error) = result { report(error) }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText]) { result in
                do {
                    let url = try result.get()
                    pending = [:]
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    preview(try TextImport.decode(Data(contentsOf: url)))
                } catch { report(error) }
            }
        }
    }

    private func preview(_ input: String) {
        do {
            pending = try ChapterExchange(book: book, index: index).translations(from: input)
            name = volume.preferredVersion ?? L("我的译文", "My Translation")
            message = nil
        } catch { pending = [:]; report(error) }
    }

    private var label: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func report(_ error: Error) {
        if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
    }
    private func save() {
        do {
            let existing = versions.first { $0.name == label }
            let version = existing ?? ChapterVersion(book: book.id, chapter: index, name: label)
            var combined = try existing.map { try JSONDecoder().decode([Int: String].self, from: $0.payload) } ?? [:]
            combined.merge(pending) { _, new in new }
            let data = try JSONEncoder().encode(combined)
            if existing == nil { context.insert(version) }
            version.payload = data
            volume.preferredVersion = label
            try context.save()
            dismiss()
        } catch { context.rollback(); report(error) }
    }
}

private enum Gloss: Equatable {
    case loading
    case text(String)
    case failed(String)
}

private struct WordLookup {
    let key: String
    let word: String
    let meaning: String?
    let sentence: String
    let source: String
    let screenY: CGFloat
}

private struct WordCard: View {
    // Paper colors are read from UserDefaults; observing the setting redraws this view when it changes.
    @AppStorage("reader.paper") private var paper = "暖纸"
    let lookup: WordLookup
    let bookTitle: String
    let chapterTitle: String
    let gloss: Gloss?
    let explain: () -> Void
    let replay: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: lookup.word).font(.headline).lineLimit(1)
                Spacer()
                Button(action: replay) { Image(systemName: "speaker.wave.2").frame(width: 44, height: 44) }
                    .accessibilityLabel(L("再听一次", "Play Again"))
                Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .accessibilityLabel(L("关闭释义", "Close"))
            }
            ViewThatFits(in: .vertical) {
                meaning.fixedSize(horizontal: false, vertical: true)
                ScrollView { meaning }.frame(height: 94)
            }.frame(maxHeight: 94, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            if case .text(let value) = gloss {
                ViewThatFits(in: .vertical) {
                    explanation(value).fixedSize(horizontal: false, vertical: true)
                    ScrollView { explanation(value) }.frame(height: 110)
                }.frame(maxHeight: 110, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            } else if case .failed(let message) = gloss {
                Text(verbatim: message).font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
            }
            HStack(spacing: 16) {
                glossControl
                Spacer(minLength: 0)
                SaveVocabularyButton(lookup: lookup, bookTitle: bookTitle, chapterTitle: chapterTitle, contextMeaning: explained)
                    .id(lookup.key)
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
        .background(Paper.background, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Paper.divider).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.16), radius: 7, y: 2)
    }

    private var meaning: some View {
        Text(verbatim: lookup.meaning ?? L("离线词库未收录这个词。", "This word isn’t in the offline dictionary.")).font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(Paper.ink)
    }

    private var explained: String? {
        if case .text(let value) = gloss { value } else { nil }
    }

    private func explanation(_ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("本句释义", "In This Sentence")).font(.caption.weight(.semibold)).foregroundStyle(Paper.tint)
            Text(verbatim: value).font(.callout).foregroundStyle(Paper.ink)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var glossControl: some View {
        switch gloss {
        case nil:
            Button(action: explain) {
                Label(L("本句释义", "Explain in Sentence"), systemImage: "text.magnifyingglass").font(.subheadline).frame(minHeight: 44)
            }
        case .loading:
            HStack(spacing: 6) {
                ProgressView()
                Text(L("正在解释…", "Explaining…")).font(.subheadline).foregroundStyle(.secondary)
            }.frame(minHeight: 44)
        case .failed:
            Button(action: explain) {
                Label(L("重试", "Retry"), systemImage: "arrow.clockwise").font(.subheadline).frame(minHeight: 44)
            }
        case .text:
            EmptyView()
        }
    }
}

private struct SaveVocabularyButton: View {
    let lookup: WordLookup
    let bookTitle: String
    let chapterTitle: String
    let contextMeaning: String?
    @Environment(\.modelContext) private var context
    @Query private var matches: [VocabularyEntry]
    @State private var justSaved = false
    @State private var failure: String?

    init(lookup: WordLookup, bookTitle: String, chapterTitle: String, contextMeaning: String?) {
        self.lookup = lookup
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        self.contextMeaning = contextMeaning
        let key = lookup.key
        _matches = Query(filter: #Predicate<VocabularyEntry> { $0.key == key })
    }

    var body: some View {
        let saved = justSaved || !matches.isEmpty
        Button {
            let entry = VocabularyEntry(key: lookup.key, word: lookup.word, meaning: lookup.meaning,
                                        sentence: lookup.sentence, bookTitle: bookTitle,
                                        chapterTitle: chapterTitle, source: lookup.source,
                                        contextMeaning: contextMeaning)
            context.insert(entry)
            do {
                try context.save()
                justSaved = true
            } catch {
                context.delete(entry)
                failure = error.localizedDescription
            }
        } label: {
            Label(saved ? L("已加入生词本", "Saved") : L("加入生词本", "Save Word"), systemImage: saved ? "checkmark" : "bookmark")
                .font(.subheadline).frame(minHeight: 44)
        }
        .disabled(saved)
        .alert(L("生词未保存", "Word Not Saved"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(L("好", "OK")) {}
        } message: { Text(failure ?? "") }
    }
}

struct GlossSettings: View {
    @AppStorage("gloss.model") private var model = ContextGloss.Model.opus.rawValue
    @AppStorage("gloss.auto") private var automatic = false
    @State private var draft = ""
    @State private var stored = GlossKey.load() != nil
    @State private var status: String?
    @State private var testing = false

    var body: some View {
        Form {
            Section {
                if stored {
                    LabeledContent("API Key", value: L("已保存在本机钥匙串", "Saved in this device’s keychain"))
                    Button(L("删除 API Key", "Delete API Key"), role: .destructive) {
                        GlossKey.delete()
                        stored = false
                        status = nil
                    }
                } else {
                    SecureField("sk-ant-…", text: $draft)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(L("保存", "Save")) {
                        stored = GlossKey.save(draft)
                        status = stored ? nil : L("保存失败，请检查输入。", "Couldn’t save. Check the key.")
                        if stored { draft = "" }
                    }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } header: { Text("Anthropic API Key") } footer: {
                Text(L("在 platform.claude.com 创建 Key。费用由你的 Anthropic 账户支付，Key 只保存在这台设备上。", "Create a key at platform.claude.com. Usage is billed to your Anthropic account, and the key stays on this device."))
            }
            Section {
                Picker(L("模型", "Model"), selection: $model) {
                    ForEach(ContextGloss.Model.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle(L("点词时自动获取", "Explain on Tap"), isOn: $automatic)
            } footer: {
                Text(L("关闭自动获取时，在释义小窗点「本句释义」才会发送请求。Haiku 最便宜也最快，Opus 解释最细。", "When this is off, a request is sent only when you tap “Explain in Sentence”. Haiku is cheapest and fastest; Opus explains in the most detail."))
            }
            Section {
                Button(testing ? L("正在测试…", "Testing…") : L("测试连接", "Test Connection")) { Task { await test() } }
                    .disabled(!stored || testing)
                if let status { Text(verbatim: status).font(.callout) }
            } footer: {
                Text(L("获取本句释义时，所点的单词和它所在的句子会发送给 Anthropic，不会发送其他内容。", "Only the tapped word and its sentence are sent to Anthropic."))
            }
        }
        .navigationTitle(L("本句释义", "Sentence Gloss"))
    }

    private func test() async {
        guard let key = GlossKey.load() else { stored = false; return }
        testing = true
        defer { testing = false }
        let client = ContextGloss(apiKey: key, model: ContextGloss.Model(rawValue: model) ?? .opus)
        do {
            status = try await client.explain(word: "runs", sentence: "The path runs along the river.")
        } catch { status = error.localizedDescription }
    }
}

struct VocabularyBook: View {
    @Environment(\.modelContext) private var context
    // Paper colors are read from UserDefaults; observing the setting redraws this view when it changes.
    @AppStorage("reader.paper") private var paper = "暖纸"
    @Query(sort: \VocabularyEntry.added, order: .reverse) private var entries: [VocabularyEntry]
    @StateObject private var pronunciation = WordPronunciation()

    var body: some View {
        Group {
            if entries.isEmpty {
                ContentUnavailableView(L("还没有生词", "No Words Yet"), systemImage: "bookmark",
                                       description: Text(L("阅读时轻点英文单词，再点「加入生词本」。", "While reading, tap an English word, then tap “Save Word”.")))
            } else {
                List(entries) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(verbatim: entry.word).font(.title3.weight(.semibold))
                            Spacer()
                            Button { pronunciation.play(entry.word) } label: {
                                Image(systemName: "speaker.wave.2").frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless).accessibilityLabel(L("听 \(entry.word) 的发音", "Hear \(entry.word)"))
                        }
                        Text(verbatim: entry.meaning ?? L("离线词库未收录这个词。", "This word isn’t in the offline dictionary."))
                        if let context = entry.contextMeaning {
                            Text(verbatim: L("本句：", "In context: ") + context).foregroundStyle(Paper.tint)
                        }
                        Text(verbatim: entry.sentence).font(.system(.body, design: .serif))
                        Text("\(entry.bookTitle) · \(entry.chapterTitle) · \(entry.source)")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 6).listRowBackground(Paper.background)
                    .swipeActions {
                        Button(L("删除", "Delete"), systemImage: "trash", role: .destructive) {
                            context.delete(entry)
                            do { try context.save() } catch { context.rollback() }
                        }
                    }
                }.scrollContentBackground(.hidden)
            }
        }
        .background(Paper.background)
        .navigationTitle(L("生词本", "Vocabulary"))
        .onDisappear { pronunciation.stop() }
    }
}

private struct CirclePassage: UIViewRepresentable {
    let text: String
    let size: CGFloat
    let finger: Bool
    let color: UIColor
    let tint: UIColor
    let pronounce: (String, String, CGFloat) -> Void
    let missed: (CGFloat) -> Void
    let selected: (String) -> Void

    func makeUIView(context: Context) -> PassageView { PassageView(usingTextLayoutManager: false) }
    func updateUIView(_ view: PassageView, context: Context) {
        view.configure(text, size: size, color: color, tint: tint, finger: finger)
        view.selected = selected
        view.pronounce = pronounce
        view.missed = missed
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PassageView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fit.height))
    }
}

private final class PassageView: UITextView {
    var selected: ((String) -> Void)?
    var pronounce: ((String, String, CGFloat) -> Void)?
    /// Called with the tap's horizontal position as a fraction of the window width when no word was hit.
    var missed: ((CGFloat) -> Void)?
    /// When a passage last handled a tap, so the page-level tap handler can stand aside.
    static var lastTap: CFTimeInterval = 0
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(readWord(_:)))
    private let trace = CAShapeLayer()
    private lazy var circle = LoopGesture(target: self, action: #selector(track(_:)))
    private var installed = false

    func configure(_ string: String, size: CGFloat, color: UIColor, tint: UIColor, finger: Bool) {
        if !installed {
            isEditable = false
            isSelectable = false
            isScrollEnabled = false
            backgroundColor = .clear
            textContainerInset = .zero
            textContainer.lineFragmentPadding = 0
            trace.fillColor = nil
            trace.lineWidth = 2
            trace.lineCap = .round
            layer.addSublayer(trace)
            addGestureRecognizer(circle)
            tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            addGestureRecognizer(tap)
            circle.delegate = circle
            isAccessibilityElement = true
            accessibilityTraits = .staticText
            installed = true
        }
        circle.allowedTouchTypes = (finger ? [UITouch.TouchType.pencil, .direct] : [.pencil]).map { NSNumber(value: $0.rawValue) }
        tap.isEnabled = !finger
        trace.strokeColor = tint.resolvedColor(with: traitCollection).cgColor
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 8
        let font = UIFont(name: "Georgia", size: size) ?? UIFont.systemFont(ofSize: size)
        let content = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        if !attributedText.isEqual(to: content) { attributedText = content }
        accessibilityLabel = string
    }


    @objc private func readWord(_ gesture: UITapGestureRecognizer) {
        PassageView.lastTap = CACurrentMediaTime()
        let point = gesture.location(in: self)
        let layout = layoutManager
        layout.ensureLayout(for: textContainer)
        let width = window?.bounds.width ?? bounds.width
        let miss: () -> Void = { self.missed?(self.convert(point, to: nil).x / max(width, 1)) }
        let glyph = layout.glyphIndex(for: point, in: textContainer)
        guard glyph < layout.numberOfGlyphs else { return miss() }
        let box = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard box.contains(point) else { return miss() }
        let index = layout.characterIndexForGlyph(at: glyph)
        guard let word = EnglishWord.at(index, in: text) else { return miss() }
        let sentence = EnglishWord.sentence(at: index, in: text) ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
        pronounce?(word, sentence, convert(point, to: window).y)
    }

    @objc private func track(_ gesture: LoopGesture) {
        let path = gesture.path
        trace.path = path.cgPath
        guard gesture.state == .ended || gesture.state == .cancelled else { return }
        trace.path = nil
        guard gesture.state == .ended, gesture.closed else { return }
        path.close()
        let layout = layoutManager
        layout.ensureLayout(for: textContainer)
        let candidates = layout.glyphRange(forBoundingRect: path.bounds, in: textContainer)
        var first: Int?
        var last = 0
        for glyph in candidates.location..<NSMaxRange(candidates) {
            let box = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
            if path.contains(CGPoint(x: box.midX, y: box.midY)) {
                if first == nil { first = glyph }
                last = glyph
            }
        }
        guard let first else { return }
        let range = layout.characterRange(forGlyphRange: NSRange(location: first, length: last-first+1), actualGlyphRange: nil)
        selected?((text as NSString).substring(with: range))
    }
}

@MainActor private final class WordPronunciation: ObservableObject {
    private let synthesizer = AVSpeechSynthesizer()
    private let voice = AVSpeechSynthesisVoice(language: "en-US")

    func play(_ word: String) {
        stop()
        let utterance = AVSpeechUtterance(string: word)
        utterance.voice = voice
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }
}

private final class LoopGesture: UIGestureRecognizer, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer && other.view is UIScrollView
    }
    private(set) var path = UIBezierPath()
    private var start = CGPoint.zero
    private var count = 0
    var closed: Bool {
        let box = path.bounds
        let end = path.currentPoint
        return count >= 5 && box.width > 8 && box.height > 8 &&
            hypot(end.x-start.x, end.y-start.y) <= min(32, max(10, min(box.width, box.height) * 0.65))
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, state == .possible, let touch = touches.first else { state = state == .possible ? .failed : .cancelled; return }
        start = touch.location(in: view)
        path.move(to: start)
        state = .began
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        for sample in event.coalescedTouches(for: touch) ?? [touch] {
            path.addLine(to: sample.location(in: view))
            count += 1
        }
        state = .changed
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { path.addLine(to: touch.location(in: view)) }
        state = .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }
    override func reset() { super.reset(); path = UIBezierPath(); count = 0 }
}
