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
    @StateObject private var pronunciation = WordPronunciation()
    @State private var lookup: WordLookup?
    @ScaledMetric(relativeTo: .body) private var baseSize = 21.0
    private enum Panel: Int, Identifiable { case contents, notebook, editor, exchange; var id: Self { self } }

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
            ColumnLabel(title: edition.map { "译文 · " + $0.name } ?? "译文", language: nil)
            if let translation { passage(translation, side: edition?.name ?? "示例译文") }
            else {
                Text("本段尚无译文").foregroundStyle(.secondary)
                Button("导入章节译文") { sheet = .exchange }
            }
        }
    }
    private func passage(_ value: String, side: String) -> some View {
        CirclePassage(text: value, size: baseSize * [0.88, 1, 1.18, 1.4][min(3, max(0, typeSize))],
                      finger: circleFinger, color: UIColor(Paper.ink), tint: UIColor(Paper.tint),
                      pronounce: { word, sentence, screenY in
                          pronunciation.play(word)
                          let key = VocabularyEntry.identity(book: book.id, place: place, source: side, word: word, sentence: sentence)
                          lookup = WordLookup(key: key, word: word, meaning: ChineseDictionary.definition(for: word),
                                              sentence: sentence, source: side, screenY: screenY)
                      }) { excerpt in
            selectedQuote = "\(side) · \(excerpt)"
            circleFinger = false
            sheet = .editor
        }
    }

    var body: some View {
        GeometryReader { geo in
            let short = geo.size.height < 420
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: short ? 12 : 24) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(chapter.title).font(.system(short ? .title3 : .largeTitle, design: .serif, weight: .semibold))
                            Text("第 \(place.chapter + 1) 章 · 共 \(book.chapters.count) 章")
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
                }.id(place)
                .onScrollPhaseChange { _, phase in
                    if phase != .idle { lookup = nil }
                }
                .overlay {
                    GeometryReader { viewport in
                        if let lookup {
                            let above = lookup.screenY > viewport.frame(in: .global).midY
                            WordCard(lookup: lookup, bookTitle: book.title, chapterTitle: chapter.title,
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
                        Text("圈住要记的文字，抬手后开始写笔记。").font(.caption)
                        Spacer()
                        Button("取消圈选") { circleFinger = false }
                    }.padding(.horizontal).padding(.vertical, 6).background(Paper.card)
                }
                Divider()
                HStack(spacing: 12) {
                    Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                        .disabled(book.moved(from: place, by: -1) == nil)
                        .accessibilityLabel("上一段").keyboardShortcut(.leftArrow, modifiers: [])
                    Text("\(place.paragraph + 1) / \(chapter.paragraphs.count) 段")
                        .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                    Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                        .disabled(book.moved(from: place, by: 1) == nil)
                        .accessibilityLabel("下一段").keyboardShortcut(.rightArrow, modifiers: [])
                    Spacer()
                    Button { selectedQuote = nil; sheet = .editor } label: {
                        Label("写笔记", systemImage: "square.and.pencil").font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                    }.keyboardShortcut("n", modifiers: [.command])
                }.padding(.horizontal, 16).frame(maxWidth: 1220)
            }
        }
        .background(Paper.background).navigationTitle(book.title).navigationBarTitleDisplayMode(.inline)
        .onDisappear { pronunciation.stop() }
        .onChange(of: place) { _, _ in lookup = nil }
        .onChange(of: sheet) { _, _ in lookup = nil }
        .onChange(of: circleFinger) { _, _ in lookup = nil }
        .onChange(of: landscape) { _, _ in lookup = nil }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { sheet = .contents } label: { Label("目录", systemImage: "list.bullet") }
                Button { sheet = .exchange } label: { Label("章节文件", systemImage: "doc.on.doc") }
                Menu {
                    Button { sheet = .notebook } label: { Label("本书笔记", systemImage: "note.text") }
                    Picker("字号", selection: $typeSize) {
                        ForEach(Array(["小", "标准", "大", "特大"].enumerated()), id: \.offset) { index, name in
                            Text(name).tag(index)
                        }
                    }
                    Picker("纸色", selection: $theme) {
                        ForEach(["暖纸", "灰绿", "夜读"], id: \.self) { Text($0) }
                    }
                    Toggle("手指圈选", isOn: $circleFinger)
                    if !editions.isEmpty {
                        Picker("当前译本", selection: Binding(get: { edition?.name ?? "" }, set: { volume.preferredVersion = $0 })) {
                            ForEach(editions) { Text($0.name).tag($0.name) }
                        }
                    }
                } label: { Label("阅读设置与笔记", systemImage: "ellipsis.circle") }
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
                                if place.chapter == index { Image(systemName: "book.fill").accessibilityLabel("当前章节") }
                            }
                        }
                    }.navigationTitle("目录")
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { sheet = nil } } }
                }
            case .notebook:
                Notebook(book: book) { location in jump(location); sheet = nil }
            case .editor:
                NoteEditor(book: book, place: place, selection: selectedQuote)
            case .exchange:
                ChapterFiles(book: book, index: place.chapter, volume: volume, versions: editions)
            }
        }
        .onAppear { volume.lastOpened = .now }
        .alert("进度保存失败", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") {}
        } message: { Text(message ?? "") }
    }

    private var original: some View {
        VStack(alignment: .leading, spacing: 14) {
            ColumnLabel(title: "原文", language: book.language)
            passage(text, side: "原文")
        }
    }

    private func move(_ offset: Int) {
        if let next = book.moved(from: place, by: offset) { jump(next) }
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
                Text(Locale(identifier: "zh-Hans").localizedString(forIdentifier: language) ?? language)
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
                    Button("导出本章原文…") {
                        document = ExchangeDocument(Data(ChapterExchange(book: book, index: index).text.utf8))
                        exporting = true
                    }
                }
                Section {
                    Text("请翻译工具保留开头两行及每段的 [p001] 等编号，将原文替换为译文。可导回 TXT，或直接粘贴结果。")
                        .font(.callout)
                    Button("选择译文文件…") { importing = true }
                    DisclosureGroup("粘贴带编号的译文") {
                        TextEditor(text: $pasted).frame(minHeight: 120).accessibilityLabel("译文全文")
                            .onChange(of: pasted) { _, _ in pending = [:] }
                        Button("核对段落") { preview(pasted) }
                    }
                } header: { Text("导回译文") }
                if !pending.isEmpty {
                    Section {
                        TextField("译本名称，例如 DeepL", text: $name)
                        if let first = pending.keys.min(), let value = pending[first] {
                            Text("第 \(first + 1) 段 · \(value)").lineLimit(4)
                        }
                        Button("保存译文") { save() }.disabled(label.isEmpty)
                    } header: { Text("已匹配 \(pending.count) / \(book.chapters[index].paragraphs.count) 段") } footer: { Text("相同名称只更新本次匹配的段落。使用新的名称可保留两个译本。") }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            .navigationTitle("章节翻译").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: document, contentType: .plainText,
                          defaultFilename: "\(book.title)-第\(index + 1)章") { result in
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
            name = volume.preferredVersion ?? "我的译文"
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
    let replay: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: lookup.word).font(.headline).lineLimit(1)
                Spacer()
                Button(action: replay) { Image(systemName: "speaker.wave.2").frame(width: 44, height: 44) }
                    .accessibilityLabel("再听一次")
                Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .accessibilityLabel("关闭释义")
            }
            ViewThatFits(in: .vertical) {
                meaning.fixedSize(horizontal: false, vertical: true)
                ScrollView { meaning }.frame(height: 94)
            }.frame(maxHeight: 94, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            SaveVocabularyButton(lookup: lookup, bookTitle: bookTitle, chapterTitle: chapterTitle)
                .id(lookup.key)
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
        .background(Paper.background, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Paper.divider).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.16), radius: 7, y: 2)
    }

    private var meaning: some View {
        Text(verbatim: lookup.meaning ?? "离线词库未收录这个词。").font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(Paper.ink)
    }
}

private struct SaveVocabularyButton: View {
    let lookup: WordLookup
    let bookTitle: String
    let chapterTitle: String
    @Environment(\.modelContext) private var context
    @Query private var matches: [VocabularyEntry]
    @State private var justSaved = false
    @State private var failure: String?

    init(lookup: WordLookup, bookTitle: String, chapterTitle: String) {
        self.lookup = lookup
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        let key = lookup.key
        _matches = Query(filter: #Predicate<VocabularyEntry> { $0.key == key })
    }

    var body: some View {
        let saved = justSaved || !matches.isEmpty
        Button {
            let entry = VocabularyEntry(key: lookup.key, word: lookup.word, meaning: lookup.meaning,
                                        sentence: lookup.sentence, bookTitle: bookTitle,
                                        chapterTitle: chapterTitle, source: lookup.source)
            context.insert(entry)
            do {
                try context.save()
                justSaved = true
            } catch {
                context.delete(entry)
                failure = error.localizedDescription
            }
        } label: {
            Label(saved ? "已加入生词本" : "加入生词本", systemImage: saved ? "checkmark" : "bookmark")
                .font(.subheadline).frame(minHeight: 44)
        }
        .disabled(saved)
        .alert("生词未保存", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好") {}
        } message: { Text(failure ?? "") }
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
                ContentUnavailableView("还没有生词", systemImage: "bookmark",
                                       description: Text("阅读时轻点英文单词，再点「加入生词本」。"))
            } else {
                List(entries) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(verbatim: entry.word).font(.title3.weight(.semibold))
                            Spacer()
                            Button { pronunciation.play(entry.word) } label: {
                                Image(systemName: "speaker.wave.2").frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless).accessibilityLabel("听 \(entry.word) 的发音")
                        }
                        Text(verbatim: entry.meaning ?? "离线词库未收录这个词。")
                        Text(verbatim: entry.sentence).font(.system(.body, design: .serif))
                        Text("\(entry.bookTitle) · \(entry.chapterTitle) · \(entry.source)")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 6).listRowBackground(Paper.background)
                    .swipeActions {
                        Button("删除", systemImage: "trash", role: .destructive) {
                            context.delete(entry)
                            do { try context.save() } catch { context.rollback() }
                        }
                    }
                }.scrollContentBackground(.hidden)
            }
        }
        .background(Paper.background)
        .navigationTitle("生词本")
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
    let selected: (String) -> Void

    func makeUIView(context: Context) -> PassageView { PassageView(usingTextLayoutManager: false) }
    func updateUIView(_ view: PassageView, context: Context) {
        view.configure(text, size: size, color: color, tint: tint, finger: finger)
        view.selected = selected
        view.pronounce = pronounce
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
        let point = gesture.location(in: self)
        let layout = layoutManager
        layout.ensureLayout(for: textContainer)
        let glyph = layout.glyphIndex(for: point, in: textContainer)
        guard glyph < layout.numberOfGlyphs else { return }
        let box = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard box.contains(point) else { return }
        let index = layout.characterIndexForGlyph(at: glyph)
        guard let word = EnglishWord.at(index, in: text) else { return }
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
