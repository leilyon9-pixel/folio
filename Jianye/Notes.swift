import CoreText
import SwiftUI
import SwiftData
import PencilKit
import ReaderKit

struct Notebook: View {
    let book: Book
    let onJump: (Place) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var failure: String?
    @Query private var notes: [MarginNote]
    @State private var yesterday = false
    @State private var editing: MarginNote?

    init(book: Book, onJump: @escaping (Place) -> Void) {
        self.book = book
        self.onJump = onJump
        let key = book.id
        _notes = Query(filter: #Predicate<MarginNote> { $0.bookKey == key }, sort: \MarginNote.modified, order: .reverse)
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("日期", selection: $yesterday) {
                    Text("全部").tag(false)
                    Text("昨天").tag(true)
                }.pickerStyle(.segmented)
                let filtered = notes.filter { !yesterday || Calendar.current.isDateInYesterday($0.modified) }
                if filtered.isEmpty { Text(yesterday ? "昨天没有修改过笔记" : "圈出想记的文字，就可以写下第一条笔记。").foregroundStyle(.secondary) }
                ForEach(filtered) { note in
                    let place = Place(note.chapterIndex, note.passageIndex)
                    if book.contains(place) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(note.modified.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                            Text(note.excerpt ?? book.chapters[place.chapter].title).font(.headline).lineLimit(2)
                            if !note.text.isEmpty { Text(note.text).lineLimit(2) }
                            if note.ink != nil { Label("含手写", systemImage: "pencil.tip").font(.caption) }
                            HStack {
                                Button("编辑") { editing = note }
                                Button("回到原段") { onJump(place) }
                                PDFShare(book: book, note: note)
                            }.buttonStyle(.borderless)
                        }.padding(.vertical, 5)
                        .swipeActions(allowsFullSwipe: false) {
                            Button("删除", systemImage: "trash", role: .destructive) { delete(note) }
                        }
                    }
                }
            }
            .navigationTitle("本书笔记")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(item: $editing) { note in
                NoteEditor(book: book, place: Place(note.chapterIndex, note.passageIndex), editing: note)
            }
            .alert("笔记未删除", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好") {}
            } message: { Text(failure ?? "") }
        }
    }

    private func delete(_ note: MarginNote) {
        let file = try? NotePDF.location(book: book, note: note)
        context.delete(note)
        do { try context.save() } catch {
            context.rollback()
            failure = error.localizedDescription
            return
        }
        if let file { try? FileManager.default.removeItem(at: file) }
    }
}

private struct PDFShare: View {
    let book: Book
    let note: MarginNote
    @State private var file: URL?
    @State private var failure: String?
    var body: some View {
        Group {
            if let file { ShareLink(item: file) { Label("分享 PDF", systemImage: "square.and.arrow.up") } }
            else if let failure { Text(failure).font(.caption) }
            else { ProgressView().accessibilityLabel("准备 PDF") }
        }.task(id: note.modified) {
            do {
                let url = try NotePDF.location(book: book, note: note)
                if !FileManager.default.fileExists(atPath: url.path) {
                    try NotePDF.write(book: book, note: note, to: url)
                }
                file = url
            } catch { failure = error.localizedDescription }
        }
    }
}
struct NoteEditor: View {
    // Paper colors are read from UserDefaults; observing the setting redraws this view when it changes.
    @AppStorage("reader.paper") private var paper = "暖纸"
    let book: Book
    let place: Place
    var selection: String? = nil
    var editing: MarginNote? = nil
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var drawing = InkSession()
    @State private var existing: MarginNote?
    @State private var text = ""
    @State private var initialText = ""
    @State private var mode = 0
    @State private var erasing = false
    @AppStorage("notes.fingerDrawing") private var fingers = false
    @State private var loaded = false
    @State private var discard = false
    @State private var message: String?
    private var dirty: Bool { text != initialText || drawing.changed }
    private var quote: String { selection ?? editing?.excerpt ?? book.chapters[place.chapter].paragraphs[place.paragraph] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("\(book.chapters[place.chapter].title) · 第 \(place.paragraph + 1) 段")
                        .font(.caption.weight(.semibold)).foregroundStyle(Paper.tint)
                    Text(verbatim: quote).font(.system(.callout, design: .serif)).lineLimit(3).foregroundStyle(.secondary)
                    Picker("输入方式", selection: $mode) {
                        Label("键盘", systemImage: "keyboard").tag(0)
                        Label("手写", systemImage: "pencil.tip").tag(1)
                    }.pickerStyle(.segmented)
                    if mode == 0 {
                        TextEditor(text: $text)
                            .accessibilityLabel("笔记内容")
                            .font(.body).scrollContentBackground(.hidden)
                            .frame(minHeight: 190).padding(10)
                            .background(.background, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Paper.divider))
                    } else {
                        HStack {
                            Picker("手写工具", selection: $erasing) {
                                Label("钢笔", systemImage: "pencil.tip").tag(false)
                                Label("橡皮", systemImage: "eraser").tag(true)
                            }.pickerStyle(.segmented).frame(maxWidth: 180)
                            Spacer()
                            if UIDevice.current.userInterfaceIdiom == .pad {
                                Toggle("手指", isOn: $fingers).fixedSize().font(.footnote)
                            }
                        }
                        Color.white.aspectRatio(InkCanvas.size.width / InkCanvas.size.height, contentMode: .fit)
                            .overlay {
                                GeometryReader { geo in
                                    InkCanvas(session: drawing, erasing: erasing, fingers: fingers)
                                        .frame(width: InkCanvas.size.width, height: InkCanvas.size.height)
                                        .scaleEffect(geo.size.width / InkCanvas.size.width, anchor: .topLeading)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Paper.divider).allowsHitTesting(false))
                            .accessibilityLabel("手写笔记画布")
                    }
                }.padding(20).frame(maxWidth: 800).frame(maxWidth: .infinity)
            }
            .background(Paper.background)
            .disabled(!loaded)
            .navigationTitle("段落笔记").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { if dirty { discard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save(close: true) }.disabled(!loaded)
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
            .interactiveDismissDisabled(dirty)
            .confirmationDialog("放弃未保存的修改？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .alert("笔记读写失败", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") {}
            } message: { Text(message ?? "") }
            .onAppear { if !loaded { restore() } }
            .onChange(of: phase) { _, new in
                if new == .background && loaded && dirty { save(close: false) }
            }
        }
    }

    private func restore() {
        do {
            existing = editing
            if selection != nil { mode = 1 }
            text = existing?.text ?? ""
            initialText = text
            if let ink = existing?.ink {
                drawing.canvas.drawing = try PKDrawing(data: ink)
                if text.isEmpty { mode = 1 }
            }
            drawing.changed = false
            loaded = true
        } catch { message = error.localizedDescription }
    }

    private func save(close: Bool) {
        do {
            let picture = drawing.canvas.drawing
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && picture.strokes.isEmpty {
                if existing != nil { message = "请保留文字或手写内容。"; return }
                if close { dismiss() }
                return
            }
            let note = existing ?? MarginNote(bookKey: book.id, place: place)
            if existing == nil { context.insert(note) }
            note.excerpt = quote
            note.text = text
            note.ink = picture.strokes.isEmpty ? nil : picture.dataRepresentation()
            note.modified = .now
            let url = try NotePDF.location(book: book, note: note)
            let previous = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
            try NotePDF.write(book: book, note: note, to: url)
            do { try context.save() }
            catch {
                if let previous { try previous.write(to: url, options: .atomic) }
                else { try FileManager.default.removeItem(at: url) }
                throw error
            }
            existing = note
            initialText = text
            drawing.changed = false
            if close { dismiss() }
        } catch { context.rollback(); message = error.localizedDescription }
    }
}

@MainActor private final class InkSession: NSObject, ObservableObject, PKCanvasViewDelegate {
    let canvas = PKCanvasView()
    @Published var changed = false
    override init() {
        super.init()
        canvas.delegate = self
        canvas.isScrollEnabled = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .white
        canvas.tool = PKInkingTool(.pen, color: .black, width: 3)
    }
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        if !changed { changed = true }
    }
}

private struct InkCanvas: UIViewRepresentable {
    static let size = CGSize(width: 760, height: 430)
    let session: InkSession
    let erasing: Bool
    let fingers: Bool
    func makeUIView(context: Context) -> PKCanvasView { session.canvas }
    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        canvas.drawingPolicy = UIDevice.current.userInterfaceIdiom == .pad && !fingers ? .pencilOnly : .anyInput
        if erasing {
            if !(canvas.tool is PKEraserTool) { canvas.tool = PKEraserTool(.vector) }
        } else if !(canvas.tool is PKInkingTool) {
            canvas.tool = PKInkingTool(.pen, color: .black, width: 3)
        }
    }
}

@MainActor enum NotePDF {
    /// The folder in Files that holds one book's note PDFs.
    static func folder(title: String, key: String) -> URL {
        let safe = String(title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-").prefix(48))
        return URL.documentsDirectory.appendingPathComponent("间页笔记", isDirectory: true)
            .appendingPathComponent("\(safe)-\(String(key.prefix(8)))", isDirectory: true)
    }

    static func location(book: Book, note: MarginNote) throws -> URL {
        let directory = folder(title: book.title, key: book.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = note.key.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent("第\(note.chapterIndex+1)章-第\(note.passageIndex+1)段-\(key).pdf")
    }

    static func write(book: Book, note: MarginNote, to url: URL) throws {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let chapter = book.chapters[note.chapterIndex]
        let quote = note.excerpt ?? chapter.paragraphs[note.passageIndex]
        let ink = try note.ink.map { try PKDrawing(data: $0) }
        let body = NSMutableAttributedString(string: "")
        func append(_ text: String, _ font: UIFont) {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 4
            body.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.black, .paragraphStyle: style]))
        }
        append("\(book.title)\n", .boldSystemFont(ofSize: 22))
        append("\(chapter.title) · 第 \(note.passageIndex + 1) 段\n\(note.modified.formatted())\n\n", .systemFont(ofSize: 12))
        append("\(quote)\n\n", .italicSystemFont(ofSize: 14))
        append(note.text, .systemFont(ofSize: 16))
        let framesetter = CTFramesetterCreateWithAttributedString(body as CFAttributedString)
        let page = CGPath(rect: bounds.insetBy(dx: 44, dy: 52), transform: nil)
        var incomplete = false
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { output in
            var offset = 0
            while offset < body.length {
                output.beginPage()
                let cg = output.cgContext
                cg.saveGState()
                cg.textMatrix = .identity
                cg.translateBy(x: 0, y: bounds.height)
                cg.scaleBy(x: 1, y: -1)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), page, nil)
                CTFrameDraw(frame, cg)
                cg.restoreGState()
                let count = CTFrameGetVisibleStringRange(frame).length
                guard count > 0 else { incomplete = true; break }
                offset += count
            }
            if let ink, !ink.strokes.isEmpty {
                output.beginPage()
                ("手写笔记 · \(book.title)" as NSString).draw(at: CGPoint(x: 44, y: 50),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 18), .foregroundColor: UIColor.black])
                let canvas = CGRect(origin: .zero, size: InkCanvas.size)
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                    ink.image(from: canvas, scale: 2).draw(in: CGRect(x: 44, y: 96, width: 507, height: 507 * canvas.height / canvas.width))
                }
            }
        }
        guard !incomplete else { throw ExchangeError("笔记排版失败，请重试。") }
        try data.write(to: url, options: .atomic)
    }
}
