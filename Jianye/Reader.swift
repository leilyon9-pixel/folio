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
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system.rawValue
    @Query private var versions: [ChapterVersion]
    @State private var selectedQuote: String?
    /// The passage a note or looked-up word belongs to; a page can hold several passages.
    @State private var notePlace = Place()
    @AppStorage(TextShown.portraitKey) private var portraitText = TextShown.original.rawValue
    @AppStorage(TextShown.landscapeKey) private var landscapeText = TextShown.both.rawValue
    @State private var pagination = Pagination()
    @State private var quoteByPencil = false
    @State private var circleFinger = false
    @State private var forward = true
    /// Navigation and the bottom bar; hidden while reading, shown by a tap in the middle of the page.
    /// Starts hidden: the bar floats over the top of the page, so showing it on entry would cover the chapter title.
    @State private var chrome = false
    @StateObject private var pronunciation = WordPronunciation()
    @State private var lookup: WordLookup?
    @State private var cardHeight: CGFloat = 180
    @State private var glosses: [String: Gloss] = [:]
    @AppStorage("gloss.auto") private var glossAuto = false
    @AppStorage(ChapterTranslator.autoKey) private var autoTranslate = true
    @StateObject private var translator = ChapterTranslator()
    @StateObject private var account = CloudAccount.shared
    @ScaledMetric(relativeTo: .body) private var baseSize = 21.0
    private enum Panel: Int, Identifiable { case contents, notebook, editor, exchange, gloss, cloud; var id: Self { self } }

    init(volume: Volume, book: Book) {
        self.volume = volume
        self.book = book
        let key = book.id
        _versions = Query(filter: #Predicate<ChapterVersion> { $0.bookKey == key }, sort: \ChapterVersion.name)
        let stored = Place(volume.chapterIndex, volume.passageIndex)
        _place = State(initialValue: book.contains(stored) ? stored : Place())
    }

    private var chapter: Chapter { book.chapters[place.chapter] }
    private var editions: [ChapterVersion] { versions.filter { $0.chapter == place.chapter } }
    private var edition: ChapterVersion? { editions.first { $0.name == volume.preferredVersion } ?? editions.first }
    private var translationName: String { edition?.name ?? L("示例译文", "Sample translation") }
    private func translation(_ paragraph: Int) -> String? {
        if let edition { return edition.values[paragraph] }
        return place.chapter == 0 && paragraph == 0 && book.id == BookSource.sampleKey ? BookSource.openingTranslation : nil
    }
    /// The type size chosen in the reading options, as used in portrait.
    private var bodySize: CGFloat { baseSize * [0.88, 1, 1.18, 1.4][min(3, max(0, typeSize))] }
    private var shown: TextShown {
        landscape ? TextShown(rawValue: landscapeText) ?? .both
                  : (portraitText == TextShown.translation.rawValue ? .translation : .original)
    }

    // MARK: Pages

    /// Page starts for a chapter, always measured for the portrait screen.
    private func pageStarts(_ chapter: Int) -> [Int] {
        pagination.starts(for: book.chapters[chapter], index: chapter, size: bodySize,
                          page: Pagination.portraitPage, spacing: bodySize * 0.8)
    }
    private func pageIndex(_ starts: [Int], _ paragraph: Int) -> Int {
        starts.lastIndex { $0 <= paragraph } ?? 0
    }
    /// The passages on the page that holds the current place.
    private var page: Range<Int> {
        let starts = pageStarts(place.chapter)
        let index = pageIndex(starts, place.paragraph)
        return starts[index] ..< (index + 1 < starts.count ? starts[index + 1] : chapter.paragraphs.count)
    }
    private func neighbor(_ offset: Int) -> Place? {
        let starts = pageStarts(place.chapter)
        let next = pageIndex(starts, place.paragraph) + offset
        if starts.indices.contains(next) { return Place(place.chapter, starts[next]) }
        let other = place.chapter + offset
        guard book.chapters.indices.contains(other), !book.chapters[other].paragraphs.isEmpty else { return nil }
        return Place(other, offset > 0 ? 0 : pageStarts(other).last ?? 0)
    }
    private var pageHasTranslation: Bool { page.contains { translation($0) != nil } }

    private var noTranslation: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("本页尚无译文", "No translation for this page yet.")).foregroundStyle(.secondary)
            Button(L("整本翻译", "Translate Whole Book")) { sheet = .cloud }
            Button(L("导入章节译文", "Import Chapter Translation")) { sheet = .exchange }
        }
    }
    private func originalCell(_ index: Int, size: CGFloat) -> some View {
        passage(chapter.paragraphs[index], side: L("原文", "Original"), at: Place(place.chapter, index), size: size)
    }
    @ViewBuilder private func translationCell(_ index: Int, size: CGFloat) -> some View {
        if let value = translation(index) {
            passage(value, side: translationName, at: Place(place.chapter, index), size: size)
        } else {
            Text(L("本段尚无译文", "No translation for this passage yet.")).font(.system(size: size * 0.8)).foregroundStyle(.secondary)
        }
    }

    /// The page's passages as the reader chose to show them. Side by side, each original passage lines up
    /// with its translation.
    @ViewBuilder private func pageText(size: CGFloat, column: CGFloat, gutter: CGFloat) -> some View {
        let spacing = size * 0.8
        switch shown {
        case .original:
            VStack(alignment: .leading, spacing: spacing) { ForEach(page, id: \.self) { originalCell($0, size: size) } }
                .frame(width: column, alignment: .leading)
        case .translation:
            if pageHasTranslation {
                VStack(alignment: .leading, spacing: spacing) { ForEach(page, id: \.self) { translationCell($0, size: size) } }
                    .frame(width: column, alignment: .leading)
            } else { noTranslation.frame(width: column, alignment: .leading) }
        case .both:
            if pageHasTranslation {
                VStack(alignment: .leading, spacing: spacing) {
                    ForEach(page, id: \.self) { index in
                        HStack(alignment: .top, spacing: gutter * 2 + 1) {
                            originalCell(index, size: size).frame(width: column, alignment: .leading)
                            translationCell(index, size: size).frame(width: column, alignment: .leading)
                        }
                    }
                }
                .background(alignment: .leading) {
                    Rectangle().fill(Paper.divider).frame(width: 1).padding(.leading, column + gutter)
                }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: spacing) { ForEach(page, id: \.self) { originalCell($0, size: size) } }
                        .frame(width: column, alignment: .leading)
                    Rectangle().fill(Paper.divider).frame(width: 1).padding(.horizontal, gutter)
                    noTranslation.frame(width: column, alignment: .leading)
                }
            }
        }
    }

    private func passage(_ value: String, side: String, at location: Place, size: CGFloat) -> some View {
        CirclePassage(text: value, size: size,
                      finger: circleFinger, color: UIColor(Paper.ink), tint: UIColor(Paper.tint),
                      pronounce: { word, sentence, anchor in
                          pronunciation.play(word)
                          notePlace = location
                          let key = VocabularyEntry.identity(book: book.id, place: location, source: side, word: word, sentence: sentence)
                          let tapped = WordLookup(key: key, word: word, meaning: ChineseDictionary.definition(for: word),
                                                  sentence: sentence, source: side, anchor: anchor)
                          lookup = tapped
                          if glossAuto, CustomModel.active != nil || CloudToken.load() != nil { explain(tapped) }
                      },
                      missed: { fraction in pageTap(at: fraction) }) { excerpt, pencil in
            selectedQuote = "\(side) · \(excerpt)"
            notePlace = location
            quoteByPencil = pencil
            circleFinger = false
            sheet = .editor
        }
    }

    var body: some View {
        GeometryReader { geo in
            let short = geo.size.height < 420
            let padding: CGFloat = geo.size.width >= 750 ? 42 : 20
            let gutter: CGFloat = short ? 14 : 26
            // At least a status bar's height, so devices without a camera housing don't shift when it appears.
            let topInset = max(Self.deviceTopInset ?? geo.safeAreaInsets.top, 24)
            let content = min(geo.size.width - padding * 2, landscape ? 1220 : 640)
            let column = shown == .both ? (content - gutter * 2 - 1) / 2 : min(content, landscape ? 760 : 640)
            // Landscape keeps the portrait page and shrinks the type until the same passages fit.
            let reference = Pagination.portraitPage
            let room = geo.size.height - topInset - (short ? 24 : 60) - 24
            let size = landscape
                ? bodySize * min(1, max(0.55, 0.95 * ((room * column) / (reference.height * reference.width)).squareRoot()))
                : bodySize
            VStack(spacing: 0) {
                ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: short ? 12 : 24) {
                        // The chapter title opens a chapter; later pages start straight with the text.
                        if page.lowerBound == 0 {
                            Text(chapter.title).font(.system(short ? .title3 : .largeTitle, design: .serif, weight: .semibold))
                                .foregroundStyle(Paper.ink).padding(.bottom, short ? 4 : 12)
                        }
                        pageText(size: size, column: column, gutter: gutter)
                    }
                    // A single column sits in the middle of a wide screen, its title above it.
                    .frame(maxWidth: shown == .both ? 1220 : column, alignment: .leading)
                    .padding(.horizontal, padding)
                    .padding(.vertical, short ? 12 : 30)
                    .padding(.top, topInset)
                    .frame(maxWidth: .infinity)
                }
                .ignoresSafeArea(.container, edges: .top)
                // Taps on the page outside the text (margins, blank space) go to `pageTap`.
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .global) { point in
                    let frame = geo.frame(in: .global)
                    let fraction = (point.x - frame.minX) / max(frame.width, 1)
                    // A tap on the passage itself is handled by the passage (word lookup or page tap).
                    // Its recognizer waits for the hold gesture to fail, so it can land a moment after
                    // this one; wait briefly so it can claim the tap first.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        if CACurrentMediaTime() - PassageView.lastTap > 0.3 { pageTap(at: fraction) }
                    }
                }
                .id(Place(place.chapter, page.lowerBound))
                .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                        removal: .opacity))
                }
                .clipped()
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                    let dx = drag.translation.width, dy = drag.translation.height
                    // Swipe left for the next page, right for the previous one; vertical drags scroll.
                    // Not while marking or circling text, which also drags across the page.
                    guard !circleFinger, CACurrentMediaTime() - PassageView.lastSelection > 0.5,
                          abs(dx) > 60, abs(dx) > abs(dy) * 1.5 else { return }
                    turn(dx < 0 ? 1 : -1)
                })
                .onScrollPhaseChange { _, phase in
                    if phase != .idle { lookup = nil }
                    if phase == .interacting { setChrome(false) }
                }
                .overlay {
                    GeometryReader { viewport in
                        if let lookup {
                            // The card opens just above the tapped word, or below it when there is more room there.
                            let frame = viewport.frame(in: .global)
                            let word = lookup.anchor.offsetBy(dx: -frame.minX, dy: -frame.minY)
                            let gap: CGFloat = 6, margin: CGFloat = 12
                            let roomAbove = word.minY - gap - margin, roomBelow = frame.height - word.maxY - gap - margin
                            let above = roomAbove >= 230 || roomAbove >= roomBelow
                            let width = min(360, frame.width - margin * 2)
                            let x = min(max(word.midX - width / 2, margin), frame.width - width - margin)
                            let y = above ? max(margin, word.minY - gap - cardHeight) : word.maxY + gap
                            WordCard(lookup: lookup, bookTitle: book.title, chapterTitle: chapter.title,
                                     gloss: glosses[glossID(lookup)], room: max(above ? roomAbove : roomBelow, 160),
                                     explain: { explain(lookup) },
                                     replay: { pronunciation.play(lookup.word) },
                                     close: { self.lookup = nil })
                                .frame(width: width)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                                .offset(x: x, y: y)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
                if chrome { translationStatus.transition(.opacity) }
                if !chrome {
                    ReadingClock()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, geo.size.width >= 750 ? 42 : 20)
                        .padding(.bottom, 2)
                        .transition(.opacity)
                }
                if circleFinger {
                    HStack {
                        Text(L("用手指圈住要记的文字，抬手后开始写笔记。", "Circle the text with your finger, then lift to start writing.")).font(.caption)
                        Spacer()
                        Button(L("取消圈选", "Stop Circling")) { circleFinger = false }
                    }.padding(.horizontal).padding(.vertical, 6).background(Paper.card)
                }
                if chrome {
                Divider()
                HStack(spacing: 12) {
                    Button { turn(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                        .disabled(neighbor(-1) == nil)
                        .accessibilityLabel(L("上一页", "Previous Page")).keyboardShortcut(.leftArrow, modifiers: [])
                    let starts = pageStarts(place.chapter)
                    let number = pageIndex(starts, place.paragraph) + 1
                    Text(L("第 \(place.chapter + 1) 章 · \(number) / \(starts.count) 页", "Ch. \(place.chapter + 1) · \(number) / \(starts.count)"))
                        .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                    Button { turn(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                        .disabled(neighbor(1) == nil)
                        .accessibilityLabel(L("下一页", "Next Page")).keyboardShortcut(.rightArrow, modifiers: [])
                    Spacer()
                    Button { circleFinger.toggle() } label: {
                        Label(L("圈选", "Circle"), systemImage: "lasso").font(.subheadline.weight(.medium))
                            .frame(minHeight: 44).padding(.horizontal, 8)
                            .background(circleFinger ? Paper.card : .clear, in: Capsule())
                    }
                    .accessibilityHint(L("打开后用手指圈住文字，抬手即可写笔记", "Then circle text with your finger and lift to write a note"))
                    Button { selectedQuote = nil; notePlace = Place(place.chapter, page.lowerBound); sheet = .editor } label: {
                        Label(L("写笔记", "Write Note"), systemImage: "square.and.pencil").font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                    }.keyboardShortcut("n", modifiers: [.command])
                }.padding(.horizontal, 16).frame(maxWidth: 1220)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .background(Paper.background).navigationTitle(BookSource.shownTitle(key: book.id, title: book.title)).navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbarVisibility(chrome ? .visible : .hidden, for: .navigationBar)
        .toolbarBackground(Paper.background, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .statusBarHidden(!chrome)
        .onDisappear { pronunciation.stop() }
        .onChange(of: place) { _, _ in lookup = nil }
        .onChange(of: sheet) { _, _ in lookup = nil }
        .onChange(of: circleFinger) { _, _ in lookup = nil }
        .onChange(of: landscape) { _, _ in lookup = nil }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { sheet = .contents } label: { Label(L("目录", "Contents"), systemImage: "list.bullet") }
                Menu {
                    Button { sheet = .notebook } label: { Label(L("本书笔记", "Notes in This Book"), systemImage: "note.text") }
                    Button { sheet = .cloud } label: { Label(L("整本翻译", "Translate Whole Book"), systemImage: "character.book.closed.zh") }
                    Button { sheet = .exchange } label: { Label(L("译文导入导出", "Translation Files"), systemImage: "doc.on.doc") }
                    Picker(L("字号", "Text Size"), selection: $typeSize) {
                        ForEach(Array(ReadingOptions.sizes.enumerated()), id: \.offset) { index, name in
                            Text(name).tag(index)
                        }
                    }
                    if landscape {
                        Picker(L("显示内容", "Show"), selection: $landscapeText) {
                            ForEach(TextShown.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                        }
                    } else {
                        Picker(L("显示内容", "Show"), selection: $portraitText) {
                            ForEach([TextShown.original, .translation], id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                        }
                    }
                    Picker(L("纸色", "Paper"), selection: $theme) {
                        ForEach(ReadingOptions.papers, id: \.self) { Text(ReadingOptions.paperName($0)).tag($0) }
                    }
                    Picker(L("外观", "Appearance"), selection: $appearance) {
                        ForEach(Appearance.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                    }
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
                    List(book.chapters.indices, id: \.self) { index in Group {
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
                    }.paperRows() }.paperList().navigationTitle(L("目录", "Contents"))
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成", "Done")) { sheet = nil } } }
                }
            case .notebook:
                Notebook(book: book) { location in jump(location); sheet = nil }
            case .editor:
                NoteEditor(book: book, place: notePlace, selection: selectedQuote, startWithInk: quoteByPencil)
            case .exchange:
                ChapterFiles(book: book, index: place.chapter, volume: volume, versions: editions)
            case .gloss:
                NavigationStack {
                    CloudSettings()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成", "Done")) { sheet = nil } } }
                }
            case .cloud:
                if let custom = CustomModel.active {
                    LocalTranslation(volume: volume, book: book, config: custom)
                } else if CloudAPI.isConfigured {
                    CloudTranslation(volume: volume, book: book)
                } else {
                    // Standalone: whole-book translation runs on the reader's own model, so set one up first.
                    NavigationStack {
                        CloudSettings()
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成", "Done")) { sheet = nil } } }
                    }
                }
            }
        }
        .onAppear { volume.lastOpened = .now; rememberPage() }
        .onChange(of: typeSize) { _, _ in rememberPage() }
        .task(id: [place.chapter, autoTranslate ? 1 : 0, account.signedIn ? 1 : 0, sheet == nil ? 1 : 0]) {
            translateAhead()
        }
        .onDisappear { translator.stop() }
        .alert(L("进度保存失败", "Couldn’t Save Progress"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(L("好", "OK")) {}
        } message: { Text(message ?? "") }
    }

    private func translateAhead(confirmFree: Bool = false, retry: Bool = false) {
        guard autoTranslate || confirmFree || retry, sheet == nil else { return }
        translator.follow(place.chapter, book: book, volume: volume, context: context, confirmFree: confirmFree, retry: retry)
    }

    /// A slim line above the toolbar while the page on screen is being translated, or when translating needs a decision.
    @ViewBuilder private var translationStatus: some View {
        switch translator.state {
        case .idle:
            EmptyView()
        case .working(let done, let total):
            if !pageHasTranslation && shown != .original {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(total > 0 ? L("正在翻译本章… \(done) / \(total) 段", "Translating this chapter… \(done) of \(total)")
                                   : L("正在准备译文…", "Preparing the translation…"))
                        .font(.caption).monospacedDigit()
                    Spacer()
                }.padding(.horizontal).padding(.vertical, 6).background(Paper.card)
            }
        case .waiting(let message, let canStart):
            HStack(spacing: 8) {
                Text(verbatim: message).font(.caption)
                Spacer()
                if canStart {
                    Button(L("开始翻译", "Translate")) { translateAhead(confirmFree: true) }.font(.caption.weight(.medium))
                } else {
                    Button(L("订阅", "Subscribe")) { sheet = .gloss }.font(.caption.weight(.medium))
                }
            }.padding(.horizontal).padding(.vertical, 6).background(Paper.card)
        case .failed(let message):
            HStack(spacing: 8) {
                Text(verbatim: message).font(.caption).lineLimit(2)
                Spacer()
                Button(L("重试", "Retry")) { translateAhead(retry: true) }.font(.caption.weight(.medium))
            }.padding(.horizontal).padding(.vertical, 6).background(Paper.card)
        }
    }

    // The same word in the same sentence gets one request; the answer is reused on later taps
    // (and the server reuses it for every reader).
    private func glossID(_ lookup: WordLookup) -> String {
        [lookup.word.lowercased(), lookup.sentence].joined(separator: "\u{1f}")
    }

    private func explain(_ lookup: WordLookup) {
        let id = glossID(lookup)
        switch glosses[id] {
        case .loading, .text: return
        case .failed, nil: break
        }
        let custom = CustomModel.active
        guard custom != nil || CloudToken.load() != nil else { sheet = .gloss; return }
        glosses[id] = .loading
        let entryKey = lookup.key
        Task {
            do {
                let text = if let custom {
                    try await ModelClient(config: custom).explain(word: lookup.word, sentence: lookup.sentence)
                } else {
                    try await CloudAPI().explain(word: lookup.word, sentence: lookup.sentence)
                }
                glosses[id] = .text(text)
                attach(text, toVocabulary: entryKey)
            } catch CloudError.signedOut {
                CloudToken.delete()
                glosses[id] = nil
                sheet = .gloss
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
        guard let next = neighbor(offset) else { return }
        forward = offset > 0
        setChrome(false)
        withAnimation(.easeOut(duration: 0.25)) { jump(next) }
    }

    /// The window's own top inset (camera housing and status bar), without the navigation bar,
    /// so the text sits at the same height whether or not the bar is showing.
    private static var deviceTopInset: CGFloat? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.top
    }

    private func setChrome(_ shown: Bool) {
        guard chrome != shown else { return }
        withAnimation(.easeOut(duration: 0.2)) { chrome = shown }
    }

    /// The width of the strip along each side of the screen where a tap turns the page.
    private static let turnEdge: CGFloat = 0.25

    /// When `pageTap` last acted, so one tap reported by both the passage and the page counts once.
    private static var lastPageTap: CFTimeInterval = 0

    /// A tap that hits no word. One tap does exactly one thing, in this order:
    /// 1. dismiss whatever is open (a word card, a text mark, the menus);
    /// 2. in the strip along the left or right edge, turn the page;
    /// 3. anywhere else, show the menus.
    /// Swiping left or right also turns pages.
    private func pageTap(at fraction: CGFloat) {
        let now = CACurrentMediaTime()
        guard now - Self.lastPageTap > 0.35 else { return }
        Self.lastPageTap = now
        if lookup != nil { lookup = nil; return }
        if PassageView.clearAnyMark() { return }
        guard !circleFinger else { return }
        // While the menus show, a tap only hides them; it never also turns the page.
        if chrome { setChrome(false); return }
        if fraction < Self.turnEdge { turn(-1) } else if fraction > 1 - Self.turnEdge { turn(1) } else { setChrome(true) }
    }

    private func jump(_ location: Place) {
        guard book.contains(location) else { return }
        place = location
        volume.chapterIndex = location.chapter
        volume.passageIndex = location.paragraph
        volume.lastOpened = .now
        do { try context.save() } catch { message = error.localizedDescription }
        rememberPage()
    }

    /// Leaves the page number for the shelf, which has no book open to measure.
    private func rememberPage() {
        let starts = pageStarts(place.chapter)
        PageMemory.save(key: volume.key, page: pageIndex(starts, place.paragraph) + 1, of: starts.count)
    }
}

/// The page a book was left on, kept beside the passage so the shelf can show it.
enum PageMemory {
    private static func storageKey(_ key: String) -> String { "reader.page.\(key)" }
    static func save(key: String, page: Int, of count: Int) {
        UserDefaults.standard.set([page, count], forKey: storageKey(key))
    }
    static func load(key: String) -> (page: Int, count: Int)? {
        guard let pair = UserDefaults.standard.array(forKey: storageKey(key)) as? [Int], pair.count == 2 else { return nil }
        return (pair[0], pair[1])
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
    /// A whole-book import: chapter index -> passage index -> translation.
    @State private var pendingBook: [Int: [Int: String]] = [:]
    @State private var exportName = ""
    @State private var name = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    Button(L("导出本章原文…", "Export Chapter Text…")) {
                        document = ExchangeDocument(Data(ChapterExchange(book: book, index: index).text.utf8))
                        exportName = L("\(book.title)-第\(index + 1)章", "\(book.title)-Chapter \(index + 1)")
                        exporting = true
                    }
                    Button(L("导出整本原文…", "Export Whole Book Text…")) {
                        document = ExchangeDocument(Data(BookExchange(book: book).text.utf8))
                        exportName = L("\(book.title)-整本", "\(book.title)-Whole Book")
                        exporting = true
                    }
                } header: { Text(book.chapters[index].title) } footer: {
                    Text(L("不登录、不用大模型也能有译文：导出整本原文，交给 DeepL、谷歌翻译的文档翻译或任意工具，再把译好的 TXT 导回来，一次填满所有章节。",
                           "No account or model needed: export the whole book, translate the file with DeepL, Google Translate or any tool, then import the TXT back to fill every chapter at once."))
                }
                Section {
                    Text(L("请翻译工具保留开头两行及每段的 [p001]、[p1-001] 等编号，将原文替换为译文。可导回 TXT，或直接粘贴结果。", "Ask your translation tool to keep the first two lines and each [p001]-style number, replacing the original text with the translation. Import the TXT back or paste the result."))
                        .font(.callout)
                    Button(L("选择译文文件…", "Choose Translation File…")) { importing = true }
                    DisclosureGroup(L("粘贴带编号的译文", "Paste Numbered Translation")) {
                        TextEditor(text: $pasted).frame(minHeight: 120).accessibilityLabel(L("译文全文", "Full translation"))
                            .onChange(of: pasted) { _, _ in pending = [:]; pendingBook = [:] }
                        Button(L("核对段落", "Check Passages")) { preview(pasted) }
                    }
                } header: { Text(L("导回译文", "Import Translation")) }
                if !pendingBook.isEmpty {
                    Section {
                        TextField(L("译本名称，例如 DeepL", "Translation name, e.g. DeepL"), text: $name)
                        Button(L("保存整本译文", "Save Whole-Book Translation")) { saveBook() }.disabled(label.isEmpty)
                    } header: {
                        Text(L("已匹配 \(pendingBook.count) 章、\(pendingBook.values.map(\.count).reduce(0, +)) 段",
                               "Matched \(pendingBook.values.map(\.count).reduce(0, +)) passages in \(pendingBook.count) chapters"))
                    } footer: { Text(L("相同名称只更新本次匹配的段落。", "Using the same name updates only the matched passages.")) }
                }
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
            }.paperRows() }.paperList()
            .navigationTitle(L("译文导入导出", "Translation Files")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("关闭", "Close")) { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: document, contentType: .plainText,
                          defaultFilename: exportName) { result in
                if case .failure(let error) = result { report(error) }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText]) { result in
                do {
                    let url = try result.get()
                    pending = [:]
                    pendingBook = [:]
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    preview(try TextImport.decode(Data(contentsOf: url)))
                } catch { report(error) }
            }
        }
    }

    private func preview(_ input: String) {
        let head = input.prefix(400)
        if head.contains("[whole book]") {
            do {
                pendingBook = try BookExchange(book: book).translations(from: input)
                pending = [:]
                name = volume.preferredVersion ?? L("我的译文", "My Translation")
                message = nil
            } catch { pendingBook = [:]; report(error) }
            return
        }
        do {
            pendingBook = [:]
            pending = try ChapterExchange(book: book, index: index).translations(from: input)
            name = volume.preferredVersion ?? L("我的译文", "My Translation")
            message = nil
        } catch { pending = [:]; report(error) }
    }

    private var label: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func report(_ error: Error) {
        if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
    }
    private func saveBook() {
        do {
            let key = book.id, name = label
            let existing = try context.fetch(FetchDescriptor<ChapterVersion>(
                predicate: #Predicate { $0.bookKey == key && $0.name == name }))
            for (chapter, values) in pendingBook {
                let version = existing.first { $0.chapter == chapter } ?? {
                    let created = ChapterVersion(book: key, chapter: chapter, name: name)
                    context.insert(created)
                    return created
                }()
                var combined = version.values
                combined.merge(values) { _, new in new }
                version.payload = try JSONEncoder().encode(combined)
            }
            volume.preferredVersion = name
            try context.save()
            dismiss()
        } catch { context.rollback(); report(error) }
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

/// A selection handle: a thin bar along the line with a dot above (start) or below (end), like system text selection.
private final class SelectionHandle: UIView {
    let shape = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(shape)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func place(x: CGFloat, top: CGFloat, bottom: CGFloat, dotOnTop: Bool) {
        let dot: CGFloat = 10
        frame = CGRect(x: x - dot / 2, y: top - (dotOnTop ? dot : 0), width: dot, height: bottom - top + dot)
        let bar = CGRect(x: dot / 2 - 1, y: dotOnTop ? dot - 1 : 0, width: 2, height: bottom - top + 1)
        let path = UIBezierPath(rect: bar)
        path.append(UIBezierPath(ovalIn: CGRect(x: 0, y: dotOnTop ? 0 : bounds.height - dot, width: dot, height: dot)))
        shape.path = path.cgPath
    }
}

/// One labelled part of an explanation ("短语：…"). Answers in the older free-form style become a single section.
private struct GlossSection {
    let title: String
    let body: String

    private static let titles = ["本句": L("本句释义", "In This Sentence"), "解析": L("解析", "Why"),
                                 "短语": L("常用短语", "Phrases"), "例句": L("例句", "Example"),
                                 "同义词": L("同义词", "Synonyms")]

    static func parse(_ text: String) -> [GlossSection] {
        var sections: [(key: String, lines: [String])] = []
        var loose: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if let colon = line.firstIndex(where: { $0 == "：" || $0 == ":" }),
               case let key = line[..<colon].trimmingCharacters(in: .whitespaces), titles[key] != nil {
                sections.append((key, [line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)]))
            } else if sections.isEmpty {
                loose.append(line)
            } else {
                sections[sections.count - 1].lines.append(line)
            }
        }
        var result: [GlossSection] = []
        if !loose.isEmpty { result.append(GlossSection(title: L("本句释义", "In This Sentence"), body: loose.joined(separator: "\n"))) }
        for section in sections {
            var body = section.lines.joined(separator: "\n")
            if section.key == "短语" { body = body.replacingOccurrences(of: "；", with: "\n") }
            guard !body.isEmpty, body != "无" else { continue }
            result.append(GlossSection(title: titles[section.key]!, body: body))
        }
        return result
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
    /// The tapped word's rectangle in global (window) coordinates; the card opens next to it.
    let anchor: CGRect
}

private struct WordCard: View {
    // Paper colors are read from UserDefaults; observing the setting redraws this view when it changes.
    @AppStorage("reader.paper") private var paper = "暖纸"
    let lookup: WordLookup
    let bookTitle: String
    let chapterTitle: String
    let gloss: Gloss?
    /// Height available on the side of the word where the card opens; long explanations scroll within it.
    let room: CGFloat
    let explain: () -> Void
    @State private var contentHeight: CGFloat = 60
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
            // The dictionary entry and explanation scroll together when the card would not fit beside the word.
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    meaning
                    if case .text(let value) = gloss {
                        explanation(value).padding(.top, 6)
                    } else if case .failed(let message) = gloss {
                        Text(verbatim: message).font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(contentHeight, max(room - 108, 60)))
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
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(GlossSection.parse(value).enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: section.title).font(.caption.weight(.semibold)).foregroundStyle(Paper.tint)
                    Text(verbatim: section.body).font(.callout).foregroundStyle(Paper.ink)
                }
            }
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
                List(entries) { entry in Group {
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
                    }.padding(.vertical, 6)
                    .swipeActions {
                        Button(L("删除", "Delete"), systemImage: "trash", role: .destructive) {
                            context.delete(entry)
                            do { try context.save() } catch { context.rollback() }
                        }
                    }
                }.paperRows() }.scrollContentBackground(.hidden)
            }
        }
        .background(Paper.background)
        .navigationTitle(L("生词本", "Vocabulary"))
        .toolbar {
            if !entries.isEmpty, let file = try? csv() {
                ShareLink(item: file) { Label(L("导出 CSV", "Export CSV"), systemImage: "square.and.arrow.up") }
            }
        }
        .onDisappear { pronunciation.stop() }
    }

    /// Every word as a spreadsheet row, for Anki, Excel or Numbers.
    private func csv() throws -> URL {
        func field(_ value: String?) -> String { "\"" + (value ?? "").replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let header = [L("单词", "Word"), L("释义", "Meaning"), L("本句释义", "In Context"), L("原句", "Sentence"),
                      L("书名", "Book"), L("章节", "Chapter"), L("加入时间", "Added")]
        let rows = entries.map { e in
            [e.word, e.meaning, e.contextMeaning, e.sentence, e.bookTitle, e.chapterTitle,
             e.added.formatted(.iso8601)].map(field).joined(separator: ",")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(L("生词本.csv", "Vocabulary.csv"))
        // The byte-order mark makes Excel read the Chinese text as UTF-8.
        try Data(("\u{FEFF}" + ([header.map(field).joined(separator: ",")] + rows).joined(separator: "\r\n")).utf8).write(to: url, options: .atomic)
        return url
    }
}

private struct CirclePassage: UIViewRepresentable {
    let text: String
    let size: CGFloat
    let finger: Bool
    let color: UIColor
    let tint: UIColor
    let pronounce: (String, String, CGRect) -> Void
    let missed: (CGFloat) -> Void
    let selected: (String, Bool) -> Void

    func makeUIView(context: Context) -> PassageView {
        // A TextKit 1 stack built by hand and passed to the designated initializer: `init(usingTextLayoutManager:)`
        // skips this subclass's stored-property initializers, leaving its layers and handles unset.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let view = PassageView(frame: .zero, textContainer: container)
        view.storage = storage
        return view
    }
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

private final class PassageView: UITextView, UIEditMenuInteractionDelegate {
    /// The noted text, and whether it was marked with Pencil (the note then opens for handwriting).
    var selected: ((String, Bool) -> Void)?
    var pronounce: ((String, String, CGRect) -> Void)?
    /// Called with the tap's horizontal position as a fraction of the window width when no word was hit.
    var missed: ((CGFloat) -> Void)?
    /// When a passage last handled a tap, so the page-level tap handler can stand aside.
    static var lastTap: CFTimeInterval = 0
    /// When a finger or Pencil last marked text, so the page-level swipe doesn't also turn the page.
    static var lastSelection: CFTimeInterval = 0
    /// The passage holding the current mark, so a tap elsewhere on the page can clear it.
    private static weak var markedPassage: PassageView?

    /// Clears a mark on any passage; returns whether there was one.
    static func clearAnyMark() -> Bool {
        guard let view = markedPassage, view.marked != nil else { return false }
        view.clearMark()
        return true
    }
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(readWord(_:)))
    /// Hold a word to start marking: drag to extend the mark word by word, or draw a loop to mark what it
    /// encloses. On lift a menu offers “Write Note” and “Copy”.
    private lazy var hold = UILongPressGestureRecognizer(target: self, action: #selector(mark(_:)))
    private lazy var menu = UIEditMenuInteraction(delegate: self)
    private var markColor = UIColor.clear
    /// The passage as configured, without the mark's background color.
    private var content: NSAttributedString?
    private var marked: NSRange?
    private var anchor: NSRange?
    private var holdPath = UIBezierPath()
    private var holdStart = CGPoint.zero
    private let trace = CAShapeLayer()
    /// Selection handles at both ends of the mark; drag one to adjust the mark, as with system text selection.
    private let handles = (start: SelectionHandle(), end: SelectionHandle())
    private lazy var grab = UIPanGestureRecognizer(target: self, action: #selector(adjust(_:)))
    private var grabbing: (fixed: Int, movingStart: Bool)?
    private lazy var circle = LoopGesture(target: self, action: #selector(track(_:)))
    private var installed = false
    /// The layout manager only references its text storage weakly; the view keeps it alive.
    var storage: NSTextStorage?

    func configure(_ string: String, size: CGFloat, color: UIColor, tint: UIColor, finger: Bool) {
        if !installed {
            isEditable = false
            isSelectable = false
            isScrollEnabled = false
            // No safe-area insets: text, touches and the mark layer then share one coordinate space.
            contentInsetAdjustmentBehavior = .never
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
            hold.minimumPressDuration = 0.35
            hold.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            addGestureRecognizer(hold)
            // A hold that turns into marking is not also a word lookup.
            tap.require(toFail: hold)
            addInteraction(menu)
            // Above the text view's own text layers, which it may add later.
            trace.zPosition = 10
            for handle in [handles.start, handles.end] { handle.isHidden = true; addSubview(handle) }
            clipsToBounds = false  // a handle's dot may sit just outside the first or last line
            grab.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            addGestureRecognizer(grab)
            circle.delegate = circle
            isAccessibilityElement = true
            accessibilityTraits = .staticText
            installed = true
        }
        circle.allowedTouchTypes = (finger ? [UITouch.TouchType.pencil, .direct] : [.pencil]).map { NSNumber(value: $0.rawValue) }
        tap.isEnabled = !finger
        hold.isEnabled = !finger
        markColor = tint.withAlphaComponent(0.25)
        for handle in [handles.start, handles.end] { handle.shape.fillColor = tint.resolvedColor(with: traitCollection).cgColor }
        trace.strokeColor = tint.resolvedColor(with: traitCollection).cgColor
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 8
        let font = UIFont(name: "Georgia", size: size) ?? UIFont.systemFont(ofSize: size)
        let fresh = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        if content?.isEqual(to: fresh) != true {
            if marked != nil { clearMark() }
            content = fresh
            attributedText = fresh
        }
        accessibilityLabel = string
    }


    @objc private func readWord(_ gesture: UITapGestureRecognizer) {
        PassageView.lastTap = CACurrentMediaTime()
        // A tap while text is marked (in this passage or another) just clears the mark.
        if PassageView.clearAnyMark() { return }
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
        pronounce?(word, sentence, convert(rect(of: wordRange(at: index)) ?? box, to: nil))
    }

    @objc private func track(_ gesture: LoopGesture) {
        PassageView.lastSelection = CACurrentMediaTime()
        let path = gesture.path
        trace.path = path.cgPath
        guard gesture.state == .ended || gesture.state == .cancelled else { return }
        trace.path = nil
        guard gesture.state == .ended, gesture.closed else { return }
        if let excerpt = enclosed(by: path) { selected?(excerpt, gesture.pencil) }
    }

    // MARK: Marking text with a finger

    @objc private func mark(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: self)
        PassageView.lastSelection = CACurrentMediaTime()
        switch gesture.state {
        case .began:
            guard let index = characterIndex(at: point) else { gesture.state = .cancelled; return }
            menu.dismissMenu()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            holdStart = point
            holdPath = UIBezierPath()
            holdPath.move(to: point)
            anchor = phraseRange(around: wordRange(at: index))
            show(anchor)
        case .changed:
            holdPath.addLine(to: point)
            trace.path = holdPath.cgPath
            // Dragging away from the held word extends the phrase to the word under the finger.
            if let anchor, hypot(point.x - holdStart.x, point.y - holdStart.y) > 12, let index = characterIndex(at: point) {
                show(NSUnionRange(anchor, wordRange(at: index)))
            }
        case .ended:
            trace.path = nil
            holdPath.addLine(to: point)
            let box = holdPath.bounds
            let loop = box.width > 30 && box.height > 20 &&
                hypot(point.x - holdStart.x, point.y - holdStart.y) <= min(40, max(14, min(box.width, box.height) * 0.65))
            if loop, let enclosed = enclosedRange(by: holdPath) { show(enclosed) }
            guard marked != nil else { return }
            menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: menuPoint ?? point))
        default:
            trace.path = nil
            clearMark()
        }
    }

    /// The menu avoids the whole mark (opening above it when there is room) rather than just a point.
    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        guard let marked, let first = rect(of: NSRange(location: marked.location, length: 1)),
              let last = rect(of: NSRange(location: NSMaxRange(marked) - 1, length: 1)) else {
            return CGRect(origin: configuration.sourcePoint, size: .zero)
        }
        if abs(first.minY - last.minY) < 1 { return first.union(last) }
        return CGRect(x: bounds.minX, y: first.minY, width: bounds.width, height: last.maxY - first.minY)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let marked else { return nil }
        let excerpt = (text as NSString).substring(with: marked).trimmingCharacters(in: .whitespacesAndNewlines)
        let note = UIAction(title: L("写笔记", "Write Note"), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
            self?.clearMark()
            self?.selected?(excerpt, false)
        }
        let copy = UIAction(title: L("复制", "Copy"), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            UIPasteboard.general.string = excerpt
            self?.clearMark()
        }
        return UIMenu(children: [note, copy])
    }

    /// Marks text by giving it a background color, so the mark sits exactly on the drawn text.
    private func show(_ range: NSRange?) {
        let length = textStorage.length
        textStorage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: length))
        marked = range.flatMap { $0.length > 0 && NSMaxRange($0) <= length ? $0 : nil }
        if let marked {
            textStorage.addAttribute(.backgroundColor, value: markColor, range: marked)
            // One mark on the page at a time.
            if PassageView.markedPassage !== self { _ = PassageView.clearAnyMark() }
            PassageView.markedPassage = self
        }
        placeHandles()
    }

    /// Draws each handle as a thin bar along the line with a dot: on top at the start, below at the end.
    private func placeHandles() {
        guard let marked, let first = rect(of: NSRange(location: marked.location, length: 1)),
              let last = rect(of: NSRange(location: NSMaxRange(marked) - 1, length: 1)) else {
            handles.start.isHidden = true
            handles.end.isHidden = true
            return
        }
        handles.start.place(x: first.minX, top: first.minY, bottom: first.maxY, dotOnTop: true)
        handles.end.place(x: last.maxX, top: last.minY, bottom: last.maxY, dotOnTop: false)
        for handle in [handles.start, handles.end] { handle.isHidden = false; bringSubviewToFront(handle) }
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === grab else { return super.gestureRecognizerShouldBegin(gesture) }
        // Only a drag that starts on a handle adjusts the mark; anything else scrolls or turns the page.
        guard let marked, !handles.start.isHidden else { return false }
        let start = handles.start.frame, end = handles.end.frame
        // Where the drag started: a pan is only asked once the finger has already moved.
        let moved = grab.translation(in: self)
        let now = gesture.location(in: self)
        let point = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
        func near(_ box: CGRect) -> Bool { box.insetBy(dx: -18, dy: -12).contains(point) }
        if near(start) && (!near(end) || hypot(point.x - start.midX, point.y - start.midY) <= hypot(point.x - end.midX, point.y - end.midY)) {
            grabbing = (NSMaxRange(marked), true)
        } else if near(end) {
            grabbing = (marked.location, false)
        } else {
            return false
        }
        return true
    }

    @objc private func adjust(_ gesture: UIPanGestureRecognizer) {
        PassageView.lastSelection = CACurrentMediaTime()
        guard let grabbing else { return }
        switch gesture.state {
        case .began:
            menu.dismissMenu()
        case .changed:
            guard let index = characterIndex(at: gesture.location(in: self)) else { return }
            let word = wordRange(at: index)
            if grabbing.movingStart {
                let start = min(word.location, grabbing.fixed - 1)
                show(NSRange(location: start, length: grabbing.fixed - start))
            } else {
                let end = max(NSMaxRange(word), grabbing.fixed + 1)
                show(NSRange(location: grabbing.fixed, length: end - grabbing.fixed))
            }
        default:
            self.grabbing = nil
            if marked != nil {
                menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: menuPoint ?? gesture.location(in: self)))
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Let a drag on a handle win over the page's scroll view.
        var view = superview
        while let current = view, !(current is UIScrollView) { view = current.superview }
        (view as? UIScrollView)?.panGestureRecognizer.require(toFail: grab)
    }

    private func clearMark() {
        show(nil)
        anchor = nil
        menu.dismissMenu()
    }

    private func characterIndex(at point: CGPoint) -> Int? {
        let layout = layoutManager
        layout.ensureLayout(for: textContainer)
        guard layout.numberOfGlyphs > 0 else { return nil }
        let glyph = layout.glyphIndex(for: point, in: textContainer)
        guard glyph < layout.numberOfGlyphs else { return nil }
        return layout.characterIndexForGlyph(at: glyph)
    }

    /// The rectangle (in this view) of a character range that sits on one line, as the mark draws it.
    private func rect(of range: NSRange) -> CGRect? {
        let layout = layoutManager
        layout.ensureLayout(for: textContainer)
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0, NSMaxRange(glyphs) <= layout.numberOfGlyphs else { return nil }
        let box = layout.boundingRect(forGlyphRange: glyphs, in: textContainer)
        return box.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
    }

    /// Where the edit menu points: the top of the mark, so the menu opens above the marked text.
    private var menuPoint: CGPoint? {
        guard let marked, let first = rect(of: NSRange(location: marked.location, length: 1)) else { return nil }
        let last = rect(of: NSRange(location: NSMaxRange(marked) - 1, length: 1)) ?? first
        let x = abs(first.minY - last.minY) < 1 ? (first.minX + last.maxX) / 2 : bounds.midX
        return CGPoint(x: x, y: first.minY)
    }

    /// A short phrase around a word, like the system's long-press selection: up to four words on each side,
    /// stopping at punctuation that ends a clause.
    private func phraseRange(around word: NSRange) -> NSRange {
        let string = text as NSString
        let stops = CharacterSet(charactersIn: ",;:.!?()\"“”—–\n")
        func stop(_ i: Int) -> Bool { UnicodeScalar(string.character(at: i)).map(stops.contains) ?? true }
        func isWord(_ i: Int) -> Bool { wordRange(at: i).length > 1 || (UnicodeScalar(string.character(at: i)).map(CharacterSet.alphanumerics.contains) ?? false) }
        var lower = word.location, upper = NSMaxRange(word), count = 0
        var i = lower - 1
        while i >= 0, !stop(i), count < 4 {
            if isWord(i) { let found = wordRange(at: i); lower = found.location; count += 1; i = found.location - 1 } else { i -= 1 }
        }
        i = upper; count = 0
        while i < string.length, !stop(i), count < 4 {
            if isWord(i) { let found = wordRange(at: i); upper = NSMaxRange(found); count += 1; i = upper } else { i += 1 }
        }
        return NSRange(location: lower, length: upper - lower)
    }

    /// The word around a character (or the character itself when it isn't part of a word).
    private func wordRange(at index: Int) -> NSRange {
        let string = text as NSString
        let word = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'’-"))
        func isWord(_ i: Int) -> Bool { UnicodeScalar(string.character(at: i)).map(word.contains) ?? false }
        guard index < string.length, isWord(index) else { return NSRange(location: min(index, max(string.length - 1, 0)), length: 1) }
        var lower = index, upper = index + 1
        while lower > 0, isWord(lower - 1) { lower -= 1 }
        while upper < string.length, isWord(upper) { upper += 1 }
        return NSRange(location: lower, length: upper - lower)
    }

    private func enclosed(by original: UIBezierPath) -> String? {
        enclosedRange(by: original).map { (text as NSString).substring(with: $0) }
    }

    private func enclosedRange(by original: UIBezierPath) -> NSRange? {
        let path = original.copy() as! UIBezierPath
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
        guard let first else { return nil }
        let range = layout.characterRange(forGlyphRange: NSRange(location: first, length: last-first+1), actualGlyphRange: nil)
        // A loop rarely lands on word edges; take whole words at both ends.
        return NSUnionRange(wordRange(at: range.location), wordRange(at: NSMaxRange(range) - 1))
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
    private(set) var pencil = false
    var closed: Bool {
        let box = path.bounds
        let end = path.currentPoint
        return count >= 5 && box.width > 8 && box.height > 8 &&
            hypot(end.x-start.x, end.y-start.y) <= min(32, max(10, min(box.width, box.height) * 0.65))
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, state == .possible, let touch = touches.first else { state = state == .possible ? .failed : .cancelled; return }
        start = touch.location(in: view)
        pencil = touch.type == .pencil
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

/// The time and battery, small and faint in the corner while the status bar is hidden for reading.
private struct ReadingClock: View {
    @State private var battery = ReadingClock.level

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 10) {
                Text(context.date, format: .dateTime.hour().minute())
                if let battery { Text(battery, format: .percent) }
            }
            .font(.caption2).monospacedDigit()
            .foregroundStyle(Paper.ink.opacity(0.6))
        }
        .onAppear { UIDevice.current.isBatteryMonitoringEnabled = true; battery = Self.level }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in battery = Self.level }
        .accessibilityElement(children: .combine)
    }

    /// Nil where the level is unknown, as in the simulator.
    private static var level: Double? {
        let value = UIDevice.current.batteryLevel
        return value < 0 ? nil : Double(value)
    }
}

/// What the page shows: the original, the translation, or both side by side (landscape only).
enum TextShown: String, CaseIterable {
    case both, original, translation
    static let portraitKey = "reader.portraitText"
    static let landscapeKey = "reader.landscapeText"

    var name: String {
        switch self {
        case .both: L("原文与译文", "Original and Translation")
        case .original: L("只看原文", "Original Only")
        case .translation: L("只看译文", "Translation Only")
        }
    }
}

/// Splits chapters into pages that fill a portrait screen. Pages are always measured for portrait, so a page
/// holds the same passages in either orientation; landscape shrinks the type to fit them.
@MainActor final class Pagination {
    private var cache: [String: [Int]] = [:]

    /// The text area of a portrait page on this device, whichever way it is held now.
    static var portraitPage: CGSize {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let screen = window?.windowScene?.screen.bounds.size ?? CGSize(width: 390, height: 844)
        let width = min(screen.width, screen.height), height = max(screen.width, screen.height)
        let insets = window?.safeAreaInsets ?? .zero
        let top = max(insets.top, insets.left, insets.right)
        let bottom: CGFloat = top > 24 ? 34 : 0
        // Margins, the page's top and bottom padding, and the clock row.
        return CGSize(width: min(width - (width >= 750 ? 84 : 40), 640), height: height - top - bottom - 60 - 24)
    }

    func starts(for chapter: Chapter, index: Int, size: CGFloat, page: CGSize, spacing: CGFloat) -> [Int] {
        let key = "\(index)|\(size)|\(page.width)|\(page.height)"
        if let known = cache[key] { return known }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 8
        let font = UIFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
        // The chapter title sits above the first page's text.
        let title = UIFont.preferredFont(forTextStyle: .largeTitle).lineHeight + 36
        var starts = [0]
        var used = title
        for (number, paragraph) in chapter.paragraphs.enumerated() {
            let height = ceil((paragraph as NSString).boundingRect(
                with: CGSize(width: page.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font, .paragraphStyle: style], context: nil).height)
            if number == starts.last! { used += height; continue }
            // A passage taller than a page gets a page of its own and scrolls.
            if used + spacing + height > page.height { starts.append(number); used = height }
            else { used += spacing + height }
        }
        cache[key] = starts
        return starts
    }
}
