import SwiftUI
import SwiftData
import AuthenticationServices
import StoreKit
import ReaderKit

/// The signed-in Folio account and its App Store subscription.
@MainActor
final class CloudAccount: ObservableObject {
    static let shared = CloudAccount()
    static var productID: String { (Bundle.main.bundleIdentifier ?? "folio") + ".monthly" }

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

    #if DEBUG
    /// Debug builds signed by a free developer team can't use Sign in with Apple.
    func signIn(password: String) async {
        busy = true
        defer { busy = false }
        do {
            profile = try await CloudAPI().signIn(password: password)
            message = nil
            await refresh()
        } catch { message = error.localizedDescription }
    }
    #endif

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
    @Environment(\.colorScheme) private var scheme
    @AppStorage("gloss.auto") private var automatic = false
    @AppStorage(ChapterTranslator.autoKey) private var autoTranslate = true
    @AppStorage(CloudAPI.serverKey) private var server = ""
    @AppStorage(CustomModel.storageKey) private var customModelData: Data?
    private var customModel: CustomModel? { _ = customModelData; return CustomModel.active }
    #if DEBUG
    @State private var password = ""
    #endif

    var body: some View {
        Form { Group {
            Section {
                NavigationLink {
                    CustomModelSettings()
                } label: {
                    LabeledContent(L("自定义模型", "Custom Model"),
                                   value: customModel?.model ?? L("未使用", "Off"))
                }
            } footer: {
                Text(L("填入自己的大模型 API Key 后，本句释义和整本翻译直接调用你的模型，无需登录。",
                       "With your own model API key, explanations and whole-book translation call your model directly. No sign-in needed."))
            }
            if !CloudAPI.isConfigured {
            } else if let profile = account.profile {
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
                    .signInWithAppleButtonStyle(scheme == .dark ? .white : .black).id(scheme).frame(height: 48).disabled(account.busy)
                } footer: {
                    Text(L("登录后可使用本句释义、整本翻译和公版书库。每月免费整本翻译一本书。",
                           "Sign in to explain words, translate whole books and browse the public-domain library. One free book translation every month."))
                }
                #if DEBUG
                Section {
                    SecureField(L("密码", "Password"), text: $password)
                    Button(L("用密码登录", "Sign In with Password")) { Task { await account.signIn(password: password); password = "" } }
                        .disabled(account.busy || password.isEmpty)
                } header: { Text(L("开发登录", "Developer Sign-In")) } footer: {
                    Text(L("仅调试版本显示。密码设置在服务器的 DEV_LOGIN_PASSWORD。", "Debug builds only. The password is DEV_LOGIN_PASSWORD on the server."))
                }
                #endif
            }
            Section {
                Toggle(L("阅读时自动翻译", "Translate While Reading"), isOn: $autoTranslate)
            } footer: {
                if CloudAPI.isConfigured {
                    Text(L("打开一本书就开始翻译当前这一章，并提前翻好下一章；翻好的页陆续出现（横屏对照显示）。只翻你读到的章节，节省用量。免费用户第一次翻译某本书前会先询问，因为会用掉本月的免费额度。",
                           "Opening a book starts translating the current chapter and the next one; pages appear as they’re done (side by side in landscape). Only chapters you reach are translated. Free accounts are asked before a book uses the monthly free translation."))
                } else {
                    Text(L("设置自定义模型后，打开一本书就用它翻译当前这一章，并提前翻好下一章；翻好的页陆续出现（横屏对照显示）。只翻你读到的章节，节省用量。",
                           "With a custom model set, opening a book translates the current chapter and the next one with it; pages appear as they’re done (side by side in landscape). Only chapters you reach are translated."))
                }
            }
            Section {
                Toggle(L("点词时自动获取本句释义", "Explain on Tap"), isOn: $automatic)
            } footer: {
                Text(CloudAPI.isConfigured
                     ? L("本句释义会把所点的单词和它所在的句子发送到自定义模型（如已设置）或一页的服务器。",
                         "Explanations send the tapped word and its sentence to your custom model if set, otherwise to Folio’s server.")
                     : L("本句释义会把所点的单词和它所在的句子发送到你设置的自定义模型。",
                         "Explanations send the tapped word and its sentence to your custom model."))
            }
            if CloudAPI.isConfigured {
                Section {
                    TextField(CloudAPI.configuredServer, text: $server)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                } header: { Text(L("服务器", "Server")) } footer: {
                    Text(L("测试用。留空使用默认地址。", "For testing. Leave empty for the default."))
                }
            }
            if let message = account.message {
                Section { Text(verbatim: message).font(.callout).foregroundStyle(.secondary) }
            }
        }.paperRows() }
        .scrollContentBackground(.hidden).background(Paper.background)
        .navigationTitle(CloudAPI.isConfigured ? L("账户与云端", "Account & Cloud") : L("AI 模型", "AI Model"))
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
            Form { Group {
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
            }.paperRows() }.paperList()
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
        List { Group {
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
        }.paperRows() }.paperList()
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

/// Settings > Custom Model: provider, address, model name and API key for calling a model directly.
struct CustomModelSettings: View {
    @State private var config = CustomModel.load()
    @State private var key = ""
    @State private var hasKey = ModelKey.load() != nil
    @State private var testing = false
    @State private var result: String?

    private var preset: CustomModel.Preset? { CustomModel.presets.first { $0.id == config.preset } }

    var body: some View {
        Form { Group {
            Section {
                Toggle(L("使用自定义模型", "Use Custom Model"), isOn: $config.enabled)
            } footer: {
                Text(CloudAPI.isConfigured
                     ? L("打开后，本句释义和整本翻译都直接调用这里的模型，不经过一页的服务器，费用由你的模型服务商收取。",
                         "When on, explanations and whole-book translation call this model directly, not Folio’s server. Your provider bills you.")
                     : L("打开后，本句释义和整本翻译都直接调用这里的模型，费用由你的模型服务商收取。",
                         "When on, explanations and whole-book translation call this model directly. Your provider bills you."))
            }
            Section(L("模型", "Model")) {
                Picker(L("服务商", "Provider"), selection: Binding(get: { config.preset }, set: choose)) {
                    ForEach(CustomModel.presets) { Text($0.name).tag($0.id) }
                }
                if config.preset == "custom" {
                    Picker(L("接口格式", "API Format"), selection: $config.format) {
                        Text("OpenAI").tag(CustomModel.Format.openai)
                        Text("Anthropic").tag(CustomModel.Format.anthropic)
                    }
                }
                TextField(L("接口地址", "API Address"), text: $config.baseURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField(L("模型名称，例如 \(placeholder)", "Model name, e.g. \(placeholder)"), text: $config.model)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Section {
                SecureField(hasKey ? L("已保存，输入新的以替换", "Saved. Type a new one to replace it") : "API Key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit(saveKey)
                if hasKey {
                    Button(L("删除 API Key", "Remove API Key"), role: .destructive) {
                        ModelKey.delete()
                        hasKey = false
                    }
                }
            } header: { Text("API Key") } footer: {
                Text(preset?.needsKey == false
                     ? L("本地模型（如 Ollama）通常不需要 Key。iPad 上访问电脑里的 Ollama，请把 localhost 换成电脑的局域网地址。",
                         "Local models such as Ollama usually need no key. To reach Ollama on your computer, replace localhost with its network address.")
                     : L("Key 只保存在这台设备的钥匙串里，不会上传。", "The key stays in this device’s keychain and is never uploaded."))
            }
            Section {
                Button {
                    Task { await test() }
                } label: {
                    HStack { Text(L("测试连接", "Test Connection")); Spacer(); if testing { ProgressView() } }
                }.disabled(testing)
                if let result { Text(verbatim: result).font(.callout).foregroundStyle(.secondary) }
            }
        }.paperRows() }
        .scrollContentBackground(.hidden).background(Paper.background)
        .navigationTitle(L("自定义模型", "Custom Model"))
        .onChange(of: config) { _, value in value.save() }
        .onDisappear(perform: saveKey)
    }

    private var placeholder: String {
        switch config.preset {
        case "anthropic": "claude-sonnet-5-5"
        case "deepseek": "deepseek-chat"
        case "ollama": "qwen3"
        default: "model-name"
        }
    }

    private func choose(_ id: String) {
        guard let chosen = CustomModel.presets.first(where: { $0.id == id }) else { return }
        config.preset = chosen.id
        config.format = chosen.format
        config.baseURL = chosen.baseURL
        config.model = chosen.model
    }

    private func saveKey() {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        ModelKey.save(key)
        key = ""
        hasKey = ModelKey.load() != nil
    }

    private func test() async {
        saveKey()
        config.save()
        testing = true
        defer { testing = false }
        do {
            let text = try await ModelClient(config: config).explain(word: "bank", sentence: "They sat on the bank of the river.")
            result = L("连接成功：", "Connected: ") + text
        } catch {
            result = error.localizedDescription
        }
    }
}

/// Reader > Translate Whole Book with a custom model: translates on the device in batches, saving after each
/// one so an interrupted translation continues where it stopped.
struct LocalTranslation: View {
    let volume: Volume
    let book: Book
    let config: CustomModel
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var plan: TranslationPlan?
    @State private var done = 0
    @State private var running: Task<Void, Never>?
    @State private var message: String?
    static let versionName = "模型译文"
    private static let parallel = 3

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    LabeledContent(L("模型", "Model"), value: config.model)
                } footer: {
                    Text(L("翻译在这台设备上进行，请保持一页在前台、屏幕常亮。中途停止后再次打开会接着翻译。",
                           "Translation runs on this device. Keep Folio open; the screen stays on. If it stops, open this again to continue."))
                }
                if let plan {
                    Section(L("进度", "Progress")) {
                        ProgressView(value: Double(done), total: Double(max(plan.total, 1)))
                        Text(L("\(done) / \(plan.total) 段", "\(done) of \(plan.total) passages")).monospacedDigit()
                    }
                    if running != nil {
                        Button(L("停止", "Stop"), role: .destructive) { running?.cancel() }
                    } else if done < plan.total {
                        Button(plan.alreadyDone > 0 ? L("继续翻译", "Continue") : L("开始翻译", "Start Translation")) { start() }
                    } else {
                        Label(L("已全部翻译", "Fully translated"), systemImage: "checkmark.circle")
                    }
                }
                if let message { Section { Text(verbatim: message).foregroundStyle(.secondary) } }
            }.paperRows() }.paperList()
            .navigationTitle(L("整本翻译", "Translate Book")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("关闭", "Close")) { running?.cancel(); dismiss() } } }
            .task { load() }
            .onDisappear { running?.cancel() }
        }
    }

    private func existing() throws -> [ChapterVersion] {
        let key = book.id, name = Self.versionName
        return try context.fetch(FetchDescriptor<ChapterVersion>(predicate: #Predicate { $0.bookKey == key && $0.name == name }))
    }

    private func load() {
        do {
            let versions = try existing()
            let done = book.chapters.indices.map { index in versions.first { $0.chapter == index }?.values ?? [:] }
            let plan = TranslationPlan(book: book, done: done)
            self.plan = plan
            self.done = plan.alreadyDone
        } catch { message = error.localizedDescription }
    }

    private func start() {
        guard let plan else { return }
        message = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let client = ModelClient(config: config)
        let title = book.title, author = book.author
        running = Task {
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                running = nil
            }
            do {
                try await withThrowingTaskGroup(of: [(TranslationPlan.Item, String)].self) { group in
                    var pending = plan.batches.makeIterator()
                    func addNext() {
                        guard let batch = pending.next() else { return }
                        group.addTask {
                            let out = try await client.translate(batch.map(\.text), title: title, author: author)
                            return Array(zip(batch, out))
                        }
                    }
                    for _ in 0..<Self.parallel { addNext() }
                    while let finished = try await group.next() {
                        try save(finished)
                        addNext()
                    }
                }
                volume.preferredVersion = Self.versionName
                try context.save()
                load()
            } catch is CancellationError {
                message = L("已停止，下次打开会接着翻译。", "Stopped. Open this again to continue.")
            } catch {
                message = error.localizedDescription + "\n" + L("已翻译的部分已保存，可以稍后继续。", "What’s translated so far is saved; you can continue later.")
            }
        }
    }

    private func save(_ results: [(TranslationPlan.Item, String)]) throws {
        let versions = try existing()
        for (chapter, items) in Dictionary(grouping: results, by: { $0.0.chapter }) {
            let version = versions.first { $0.chapter == chapter } ?? {
                let created = ChapterVersion(book: book.id, chapter: chapter, name: Self.versionName)
                context.insert(created)
                return created
            }()
            var values = version.values
            for (item, text) in items { values[item.index] = text }
            version.payload = try JSONEncoder().encode(values)
        }
        if volume.preferredVersion == nil { volume.preferredVersion = Self.versionName }
        try context.save()
        done += results.count
    }
}

/// Translates the book a chapter at a time as it is read: opening a book (or reaching a chapter) queues that
/// chapter and the next one as one server job, translated in multi-page batches so names and tone stay
/// consistent and the prompt overhead is paid once per batch. Finished pages are then fetched a page at a time
/// (only the ones not on this device yet) and saved as they arrive.
/// Uses the custom model if one is on, otherwise the Folio server. On the server, a book that would use the
/// monthly free allowance waits for the reader to agree.
@MainActor
final class ChapterTranslator: ObservableObject {
    enum State: Equatable {
        case idle
        case working(done: Int, total: Int)
        /// Waiting for the reader: the message explains why, `canStart` says whether a button may start it.
        case waiting(String, canStart: Bool)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private var task: Task<Void, Never>?
    private var chapter: Int?
    private var confirmed = false

    static let autoKey = "translate.auto"
    /// Chapters translated from the one being read: this one and the next.
    static let ahead = 2

    func stop() {
        task?.cancel()
        task = nil
        chapter = nil
        state = .idle
    }

    /// Called when the reader opens a book or reaches another chapter. `confirmFree` is the reader's go-ahead
    /// to spend the free book; `retry` starts again after an error.
    func follow(_ index: Int, book: Book, volume: Volume, context: ModelContext, confirmFree: Bool = false, retry: Bool = false) {
        if confirmFree { confirmed = true }
        if chapter == index, task != nil, !confirmFree, !retry { return }
        stop()
        let chapters = Array(index..<min(index + Self.ahead, book.chapters.count))
        guard !chapters.isEmpty, CustomModel.active != nil || CloudToken.load() != nil else { return }
        guard !missing(in: chapters, book: book, context: context).isEmpty else { return }
        chapter = index
        task = Task { [weak self] in
            guard let self else { return }
            do {
                if let custom = CustomModel.active {
                    try await self.translateLocally(chapters, book: book, volume: volume, context: context, config: custom)
                } else {
                    try await self.translateOnServer(chapters, book: book, volume: volume, context: context)
                }
                if self.chapter == index, case .working = self.state { self.state = .idle }
            } catch is CancellationError {
                return
            } catch CloudError.signedOut {
                CloudToken.delete()
                if self.chapter == index { self.state = .idle }
            } catch {
                if self.chapter == index { self.state = .failed(error.localizedDescription) }
            }
            if self.chapter == index { self.task = nil }
        }
    }

    /// Pages in these chapters that have text but no translation on this device.
    private func missing(in chapters: [Int], book: Book, context: ModelContext) -> [Place] {
        var pages: [Place] = []
        for chapter in chapters {
            let key = book.id
            let done = ((try? context.fetch(FetchDescriptor<ChapterVersion>(
                predicate: #Predicate { $0.bookKey == key && $0.chapter == chapter }))) ?? [])
                .reduce(into: Set<Int>()) { $0.formUnion($1.values.keys) }
            for (index, text) in book.chapters[chapter].paragraphs.enumerated()
            where !done.contains(index) && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pages.append(Place(chapter, index))
            }
        }
        return pages
    }

    private func translateOnServer(_ chapters: [Int], book: Book, volume: Volume, context: ModelContext) async throws {
        // Sent as a book of just these chapters under the same title and author, so it shares the book's
        // cache and grant; the server queues them in reading order.
        let part = Book(id: book.id, title: book.title, author: book.author, language: book.language,
                        chapters: chapters.map { book.chapters[$0] })
        let api = CloudAPI()
        state = .working(done: 0, total: 0)
        for _ in 0..<3 {
            var preview = try await api.submit(part, gutenbergID: volume.gutenbergID, dryRun: true)
            if preview.missing > 0, preview.job == nil {
                if preview.quotaExceeded == true {
                    state = .waiting(CloudError.quotaExceeded.localizedDescription, canStart: false)
                    return
                }
                if preview.usesFreeQuota && !confirmed {
                    state = .waiting(L("翻译这本书会用掉本月的免费额度。", "Translating this book uses this month’s free book."), canStart: true)
                    return
                }
                preview = try await api.submit(part, gutenbergID: volume.gutenbergID, dryRun: false)
                Task { await CloudAccount.shared.refresh() }
            }
            var job = preview.job
            var fetched = -1
            repeat {
                if let current = job { state = .working(done: current.done, total: current.total) }
                // Fetch only when the server has finished more pages, and only pages not on this device.
                if job == nil || job!.done != fetched || job!.finished {
                    fetched = job?.done ?? 0
                    try await collect(chapters, bookID: preview.bookId, book: book, volume: volume, context: context)
                }
                guard let current = job, !current.finished else { break }
                try await Task.sleep(for: .seconds(4))
                job = try await api.job(current.id)
            } while true
            if job?.status == "failed" { throw CloudError.serverFailed(job?.error ?? L("翻译失败", "Translation failed")) }
            // A job for another part of the book may have been running; queue ours once it is done.
            if job == nil || missing(in: chapters, book: book, context: context).isEmpty { return }
        }
    }

    /// Downloads the translations of pages this device doesn't have yet and saves them page by page.
    private func collect(_ chapters: [Int], bookID: Int, book: Book, volume: Volume, context: ModelContext) async throws {
        let pages = missing(in: chapters, book: book, context: context)
        guard !pages.isEmpty else { return }
        let hashes = pages.map { CloudAPI.paragraphHash(book.chapters[$0.chapter].paragraphs[$0.paragraph]) }
        let found = try await CloudAPI().translations(bookID: bookID, hashes: hashes)
        try Task.checkCancellation()
        var byChapter: [Int: [Int: String]] = [:]
        for (page, hash) in zip(pages, hashes) {
            if let text = found[hash] { byChapter[page.chapter, default: [:]][page.paragraph] = text }
        }
        for (chapter, values) in byChapter {
            try save(values, chapter: chapter, name: CloudTranslation.versionName, book: book, volume: volume, context: context)
        }
    }

    private func translateLocally(_ chapters: [Int], book: Book, volume: Volume, context: ModelContext, config: CustomModel) async throws {
        let client = ModelClient(config: config)
        for chapter in chapters {
            let part = Book(id: book.id, title: book.title, author: book.author, language: book.language, chapters: [book.chapters[chapter]])
            // Pages already translated are marked done so only the rest are sent, in batches.
            let untranslated = Set(missing(in: [chapter], book: book, context: context).map(\.paragraph))
            let translated = Dictionary(uniqueKeysWithValues: part.chapters[0].paragraphs.indices
                .filter { !untranslated.contains($0) }.map { ($0, "-") })
            let plan = TranslationPlan(book: part, done: [translated])
            var finished = plan.alreadyDone
            state = .working(done: finished, total: plan.total)
            for batch in plan.batches {
                let out = try await client.translate(batch.map(\.text), title: book.title, author: book.author)
                try Task.checkCancellation()
                try save(Dictionary(uniqueKeysWithValues: zip(batch.map(\.index), out)), chapter: chapter,
                         name: LocalTranslation.versionName, book: book, volume: volume, context: context)
                finished += batch.count
                state = .working(done: finished, total: plan.total)
            }
        }
    }

    private func save(_ values: [Int: String], chapter: Int, name: String, book: Book, volume: Volume, context: ModelContext) throws {
        let values = values.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !values.isEmpty else { return }
        let key = book.id
        let existing = try context.fetch(FetchDescriptor<ChapterVersion>(
            predicate: #Predicate { $0.bookKey == key && $0.chapter == chapter && $0.name == name })).first
        let version = existing ?? ChapterVersion(book: key, chapter: chapter, name: name)
        if existing == nil { context.insert(version) }
        var merged = version.values
        merged.merge(values) { _, new in new }
        version.payload = try JSONEncoder().encode(merged)
        if volume.preferredVersion == nil { volume.preferredVersion = name }
        do { try context.save() } catch { context.rollback(); throw error }
    }
}
