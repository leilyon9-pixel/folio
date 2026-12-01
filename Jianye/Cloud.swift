import SwiftUI
import SwiftData
import AuthenticationServices
import StoreKit
import ReaderKit

/// The signed-in Folio account and its App Store subscription.
@MainActor
final class CloudAccount: ObservableObject {
    static let shared = CloudAccount()
    static let productID = "app.jianye.reader.monthly"

    @Published private(set) var profile: CloudAPI.Profile?
    @Published private(set) var product: Product?
    @Published var message: String?
    @Published private(set) var busy = false
    var signedIn: Bool { profile != nil || CloudToken.load() != nil }
    private var updates: Task<Void, Never>?

    private init() {
        // Renewals and purchases finished outside the app (Ask to Buy, another device) arrive here.
        updates = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                await self?.handle(result)
            }
        }
    }

    func refresh() async {
        guard CloudToken.load() != nil else { profile = nil; return }
        do { profile = try await CloudAPI().profile() } catch CloudError.signedOut {
            CloudToken.delete()
            profile = nil
        } catch {}
        if product == nil { product = try? await Product.products(for: [Self.productID]).first }
    }

    func signIn(_ result: Result<ASAuthorization, Error>) async {
        do {
            guard let credential = try result.get().credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                throw CloudError.rejected(L("Apple 没有返回登录凭证。", "Apple didn’t return a sign-in token."))
            }
            busy = true
            defer { busy = false }
            profile = try await CloudAPI().signIn(identityToken: token)
            message = nil
            await refresh()
        } catch let error as ASAuthorizationError where error.code == .canceled {
        } catch { message = error.localizedDescription }
    }

    func signOut() async {
        await CloudAPI().signOut()
        profile = nil
    }

    func subscribe() async {
        guard let product, let profile, let token = UUID(uuidString: profile.accountToken) else { return }
        busy = true
        defer { busy = false }
        do {
            // appAccountToken ties the purchase to this account, so the server's renewal notices find it.
            switch try await product.purchase(options: [.appAccountToken(token)]) {
            case .success(let result): await handle(result)
            case .pending: message = L("购买等待批准。", "The purchase is waiting for approval.")
            case .userCancelled: break
            @unknown default: break
            }
        } catch { message = error.localizedDescription }
    }

    func restore() async {
        busy = true
        defer { busy = false }
        try? await AppStore.sync()
        for await result in StoreKit.Transaction.currentEntitlements where (try? result.payloadValue.productID) == Self.productID {
            await handle(result)
        }
        await refresh()
    }

    private func handle(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let transaction) = result, transaction.productID == Self.productID else { return }
        do {
            profile = try await CloudAPI().verify(signedTransaction: result.jwsRepresentation)
            await transaction.finish()
        } catch { message = error.localizedDescription }
    }
}

/// Settings > Account: sign in, quota, subscription, and the server address used while testing.
struct CloudSettings: View {
    @StateObject private var account = CloudAccount.shared
    @AppStorage("gloss.auto") private var automatic = false
    @AppStorage(CloudAPI.serverKey) private var server = ""

    var body: some View {
        Form {
            if let profile = account.profile {
                Section(L("账户", "Account")) {
                    LabeledContent(L("身份", "Status"), value: status(profile))
                    if !profile.quota.unlimited {
                        LabeledContent(L("本月免费整书翻译", "Free Books This Month"),
                                       value: "\(profile.quota.freeBooksUsed) / \(profile.quota.freeBooksLimit)")
                    }
                    Button(L("退出登录", "Sign Out"), role: .destructive) { Task { await account.signOut() } }
                }
                if !profile.isAdmin {
                    Section {
                        if profile.subscribed {
                            Label(L("已订阅，可翻译任意书籍", "Subscribed: translate any book"), systemImage: "checkmark.seal")
                        } else if let product = account.product {
                            Button(L("订阅 \(product.displayPrice)/月", "Subscribe for \(product.displayPrice)/month")) {
                                Task { await account.subscribe() }
                            }.disabled(account.busy)
                        } else {
                            Text(L("暂时无法读取订阅信息。", "Subscription details are unavailable right now.")).foregroundStyle(.secondary)
                        }
                        Button(L("恢复购买", "Restore Purchases")) { Task { await account.restore() } }.disabled(account.busy)
                    } header: { Text(L("订阅", "Subscription")) } footer: {
                        Text(L("免费用户每月可整本翻译一本书；订阅后可翻译任意书籍，本句释义额度也更高。已有译文的书籍直接读取，不占额度。",
                               "Free accounts can translate one book a month. Subscribers can translate any book and get more explanations. Books that already have translations load without using your allowance."))
                    }
                }
            } else {
                Section {
                    SignInWithAppleButton(.signIn) { $0.requestedScopes = [] } onCompletion: { result in
                        Task { await account.signIn(result) }
                    }
                    .signInWithAppleButtonStyle(.black).frame(height: 48).disabled(account.busy)
                } footer: {
                    Text(L("登录后可使用本句释义、整本翻译和公版书库。每月免费整本翻译一本书。",
                           "Sign in to explain words, translate whole books and browse the public-domain library. One free book translation every month."))
                }
            }
            Section {
                Toggle(L("点词时自动获取本句释义", "Explain on Tap"), isOn: $automatic)
            } footer: {
                Text(L("本句释义会把所点的单词和它所在的句子发送到一页的服务器；相同的词和句子会直接使用已有解释。",
                       "Explanations send the tapped word and its sentence to Folio’s server. A word already explained in the same sentence is reused."))
            }
            Section {
                TextField(CloudAPI.defaultServer, text: $server)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            } header: { Text(L("服务器", "Server")) } footer: {
                Text(L("测试用。留空使用默认地址。", "For testing. Leave empty for the default."))
            }
            if let message = account.message {
                Section { Text(verbatim: message).font(.callout).foregroundStyle(.secondary) }
            }
        }
        .scrollContentBackground(.hidden).background(Paper.background)
        .navigationTitle(L("账户与云端", "Account & Cloud"))
        .task { await account.refresh() }
    }

    private func status(_ profile: CloudAPI.Profile) -> String {
        if profile.isAdmin { return L("管理员（无限制）", "Admin (unlimited)") }
        if profile.subscribed { return L("订阅用户", "Subscriber") }
        return L("免费用户", "Free")
    }
}

/// Reader > Translate Whole Book: checks the cache and allowance, queues the rest, and saves the result
/// as the “Cloud” translation of every chapter.
struct CloudTranslation: View {
    let volume: Volume
    let book: Book
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @StateObject private var account = CloudAccount.shared
    @State private var preview: CloudAPI.Submission?
    @State private var job: CloudAPI.Job?
    @State private var message: String?
    @State private var working = false
    static let versionName = "云端译文"

    var body: some View {
        NavigationStack {
            Form {
                if !account.signedIn {
                    Section { NavigationLink(L("登录后使用整本翻译", "Sign In to Translate")) { CloudSettings() } }
                } else if let job {
                    Section(L("翻译进度", "Progress")) {
                        ProgressView(value: Double(job.done), total: Double(max(job.total, 1)))
                        Text(L("\(job.done) / \(job.total) 段", "\(job.done) of \(job.total) passages")).monospacedDigit()
                        if job.status == "failed" {
                            Text(verbatim: job.error ?? L("翻译失败", "Translation failed")).foregroundStyle(.red)
                            Button(L("重试", "Retry")) { Task { await start() } }
                        } else if job.status != "done" {
                            Text(L("可以关闭这个窗口，翻译会在服务器上继续；回来后再次打开即可取回译文。",
                                   "You can close this; translation continues on the server. Open it again later to collect the result."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } else if let preview {
                    Section {
                        LabeledContent(L("段落", "Passages"), value: "\(preview.paragraphs)")
                        LabeledContent(L("已有译文", "Already translated"), value: "\(preview.cached)")
                        LabeledContent(L("需要翻译", "To translate"), value: "\(preview.missing)")
                    } footer: { Text(summary(preview)) }
                    if preview.missing == 0 {
                        Button(L("取回译文", "Get Translation")) { Task { await collect(bookID: preview.bookId) } }.disabled(working)
                    } else if preview.quotaExceeded == true {
                        NavigationLink(L("订阅以翻译这本书", "Subscribe to Translate This Book")) { CloudSettings() }
                    } else {
                        Button(L("开始翻译", "Start Translation")) { Task { await start() } }.disabled(working)
                    }
                } else if message == nil {
                    ProgressView()
                }
                if let message { Section { Text(verbatim: message).foregroundStyle(.secondary) } }
            }
            .navigationTitle(L("整本翻译", "Translate Book")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("关闭", "Close")) { dismiss() } } }
            .task(id: account.signedIn) { if account.signedIn { await check() } }
        }
    }

    private func summary(_ preview: CloudAPI.Submission) -> String {
        if preview.missing == 0 { return L("这本书已全部翻译好，取回不占额度。", "This book is already translated. Getting it is free.") }
        if preview.quotaExceeded == true { return CloudError.quotaExceeded.localizedDescription }
        if preview.usesFreeQuota { return L("将使用本月的免费整书翻译额度。", "This uses your free book for this month.") }
        return L("不占用免费额度。", "This doesn’t use your free allowance.")
    }

    private func check() async {
        do {
            let result = try await CloudAPI().submit(book, gutenbergID: volume.gutenbergID, dryRun: true)
            preview = result
            if let running = result.job { await follow(running) }
        } catch { message = error.localizedDescription }
    }

    private func start() async {
        working = true
        defer { working = false }
        do {
            let result = try await CloudAPI().submit(book, gutenbergID: volume.gutenbergID, dryRun: false)
            preview = result
            if let started = result.job { await follow(started) } else { await collect(bookID: result.bookId) }
            await account.refresh()
        } catch { message = error.localizedDescription }
    }

    private func follow(_ started: CloudAPI.Job) async {
        job = started
        while let current = job, !current.finished, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            if let next = try? await CloudAPI().job(current.id) { job = next }
        }
        if job?.status == "done" { await collect(bookID: started.bookId) }
    }

    private func collect(bookID: Int) async {
        working = true
        defer { working = false }
        do {
            let chapters = try await CloudAPI().translations(bookID: bookID, book: book)
            let key = book.id, name = Self.versionName
            let existing = try context.fetch(FetchDescriptor<ChapterVersion>(
                predicate: #Predicate { $0.bookKey == key && $0.name == name }))
            for (index, values) in chapters.enumerated() where !values.isEmpty {
                let version = existing.first { $0.chapter == index } ?? {
                    let created = ChapterVersion(book: key, chapter: index, name: name)
                    context.insert(created)
                    return created
                }()
                version.payload = try JSONEncoder().encode(values)
            }
            volume.preferredVersion = name
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            message = error.localizedDescription
        }
    }
}

/// Add Book > Public-Domain Library: search, download and shelve a Project Gutenberg book.
struct CatalogSearch: View {
    @Environment(\.modelContext) private var context
    let onOpen: (String) -> Void
    @StateObject private var account = CloudAccount.shared
    @State private var query = ""
    @State private var results: [CloudAPI.CatalogBook] = []
    @State private var searching = false
    @State private var downloading: Int?
    @State private var message: String?

    var body: some View {
        List {
            if !account.signedIn {
                NavigationLink(L("登录后使用公版书库", "Sign In to Use the Library")) { CloudSettings() }
            }
            if let message { Text(verbatim: message).foregroundStyle(.secondary) }
            ForEach(results) { book in
                Button { Task { await open(book) } } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(book.title).foregroundStyle(.primary)
                            Text(book.author).font(.subheadline).foregroundStyle(.secondary)
                            if book.translatedParagraphs > 0 {
                                Label(L("已有译文", "Translation available"), systemImage: "character.book.closed.zh")
                                    .font(.caption).foregroundStyle(Paper.tint)
                            }
                        }
                        Spacer()
                        if downloading == book.id { ProgressView() }
                    }
                }.disabled(downloading != nil)
            }
        }
        .overlay { if searching { ProgressView() } }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: L("书名或作者（英文）", "Title or author"))
        .onSubmit(of: .search) { Task { await search() } }
        .navigationTitle(L("公版书库", "Public-Domain Library"))
        .task { await account.refresh() }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searching = true
        defer { searching = false }
        do {
            results = try await CloudAPI().search(text)
            message = results.isEmpty ? L("没有找到。公版书库只收录作者去世 70 年以上的英文书。", "Nothing found. The library only has English books whose authors died over 70 years ago.") : nil
        } catch { message = error.localizedDescription }
    }

    private func open(_ entry: CloudAPI.CatalogBook) async {
        downloading = entry.id
        defer { downloading = nil }
        do {
            let data = try await CloudAPI().epub(entry.id)
            let book = try await Task.detached(priority: .userInitiated) {
                try BookSource.epub(data, name: "\(entry.title).epub")
            }.value
            let volume = try shelve(book, in: context)
            volume.gutenbergID = entry.id
            try context.save()
            onOpen(volume.key)
        } catch { message = error.localizedDescription }
    }
}
