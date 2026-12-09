# Folio 一页

**中文** · [English](#english)

一页是一款在 iPhone 和 iPad 上精读英文原著的原生 App。横屏时原文和译文逐段对照，竖屏时只看原文。点一个单词就能听发音、看释义；选一句话就能记笔记，手写、打字都可以。书、进度、笔记和生词本都保存在你自己的设备上。

名字取自“每天读一页书”。

<p align="center">
  <img src="docs/screenshots/bilingual-landscape.png" width="88%" alt="横屏中英逐段对照">
</p>
<p align="center">
  <img src="docs/screenshots/bookshelf-dark.png" width="24%" alt="书架（深色）">
  <img src="docs/screenshots/reading-warm.png" width="24%" alt="竖屏阅读（暖纸）">
  <img src="docs/screenshots/reading-night.png" width="24%" alt="竖屏阅读（深色）">
</p>
<p align="center">
  <img src="docs/screenshots/word-lookup.png" width="88%" alt="点词查义，释义卡片弹在单词上方">
</p>

## 适合谁

- 想读英文原著，又需要中文帮一把的人。
- 喜欢边读边划线、做笔记，读完还想回头复习单词的人。
- 用 iPad 和 Apple Pencil 读书、想直接在书上圈画的人。

## 特色功能

**对照阅读**
- iPad 和 iPhone 横屏时左边原文、右边译文，一段对一段。竖屏可以选只看原文或只看译文。
- 按页排版，左右滑动翻页。点屏幕左右两侧各四分之一也能翻页，点中间呼出菜单。一次点击只做一件事，不会出现菜单和翻页同时触发的情况。
- 暖纸、灰绿两种纸色，配合浅色、深色或跟随系统，深色就是夜读；四档字号。
- 下次打开会回到上次读到的那一段。

**点词查义**
- 轻点任意英文单词：用系统美式发音朗读，释义卡片弹在单词上方。
- 内置离线英汉词库（ECDICT），飞行模式下也能查。
- 「本句释义」解释这个词在这一句里的意思，并给出句子大意、语法解析、常用短语、例句和同义词。这个功能需要联网和大模型。
- 「加入生词本」会把单词、释义、原句和出处一起存下来，方便以后复习。

**笔记与手写**
- 按住一个词，会自动选中它所在的短语，拖动两端的手柄可以调整范围；也可以按住后画一个圈，圈住一段文字。
- Apple Pencil 随时可以直接圈；用手指圈要先点底栏的「圈选」。
- 同一条笔记里可以混用手写和打字。每条笔记会生成一份独立的 PDF，带书名、章节、引文和笔迹，在系统「文件」App 里就能找到和分享。

**翻译**
- **整本翻译**：登录一页账户，每月可免费翻译一本书，订阅后不限本数。也可以在设置里填自己的大模型 API Key，直接调用你自己的模型，不用登录。支持 Claude、OpenAI、Gemini、Grok、DeepSeek、本地 Ollama，以及任何兼容 OpenAI 接口的服务。
- **手动导入**：导出某一章的原文 TXT，交给任意翻译工具，再把译文导回来。可以分批导入，一本书也可以保存多个译本。

**书从哪来**
- 从「文件」导入文字版、无 DRM 的 EPUB、TXT、MOBI / AZW / AZW3 / PRC。PDF 按原版式逐页显示。
- 内置《瓦尔登湖》，打开就能读。
- 登录后可以搜索公版书库，一键下载；已经有人翻译过的书会标出「已有译文」。

**其他**
- 界面支持中文和 English，在 **设置 → 界面语言** 中切换。

## 怎么用

1. **加书**：在书架点 **添加书籍**，从「文件」选择，或搜索公版书库。也可以直接打开内置的《瓦尔登湖》。
2. **读**：左右滑动翻页，点中间显示菜单。菜单右上角的 **⋯** 里可以调字号、切换原文/译文、换纸色、开始整本翻译或导入导出译文。
3. **查词**：点单词查义，点喇叭重听，点「本句释义」看这个词在句中的意思，点「加入生词本」收藏。点空白处关闭卡片。
4. **记笔记**：按住或圈选文字后点 **写笔记**；也可以点底栏的 **写笔记**（⌘N）记下整页。写完点 **保存**（⌘S）。
5. **复习**：书架右上角 **我的 → 生词本** 查看收藏的单词；阅读菜单里的 **本书笔记** 可以按时间筛选笔记、跳回原文、分享 PDF。

笔记 PDF 位置：**文件 → 我的 iPhone（或我的 iPad）→ 一页 → 间页笔记**。

## 从源码构建

需要 Xcode 16 或更高版本，设备运行 iOS 18 / iPadOS 18 及以上。

1. 克隆仓库，用 Xcode 打开 `Jianye.xcodeproj`。首次打开时 Xcode 会联网拉取依赖 ZIPFoundation。
2. 选择 Jianye 目标，在 **Signing & Capabilities** 里把 **Team** 改成你自己的开发团队。如果提示标识符已被占用，把 **Bundle Identifier** 改成你自己的。
3. 选择设备或模拟器，按 **⌘R** 运行。

运行测试：

```bash
swift test --package-path ReaderKit
```

`试读书架/` 目录里有《瓦尔登湖》和《傲慢与偏见》两本英文 EPUB，可以用来试导入。

## 项目结构

| 目录 | 内容 |
|---|---|
| `Jianye/` | iOS / iPadOS App（SwiftUI + SwiftData） |
| `ReaderKit/` | Swift Package：EPUB / TXT / MOBI 解析、章节导入导出、离线词库、云端与自定义模型客户端，以及对应测试 |
| `server/` | 可选的后端（Python / FastAPI）：Apple 登录、订阅、公版书库、翻译与释义缓存。部署方法见 [server/README.md](server/README.md) |

不连后端也能用：本地导入、点词查义、离线词库、手动导入译文、笔记，以及用自己的 API Key 做整本翻译和本句释义，都不需要服务器。

## 隐私

- 书、阅读进度、译文、笔记和生词本只保存在本机。
- 用「本句释义」时，只会把所点的单词和它所在的句子发给你选择的模型服务。
- 自己填的 API Key 只保存在本机钥匙串里。

## 开源协议

本项目以 [MIT License](LICENSE) 开源。

第三方内容：
- 英汉释义来自 [ECDICT](https://github.com/skywind3000/ECDICT)（MIT），许可证随词库一起打包在 `ReaderKit/Sources/ReaderKit/Dictionary/`。
- 《瓦尔登湖》正文取自 Project Gutenberg 第 205 号电子书（[原始存档](https://github.com/GITenberg/Walden-and-On-The-Duty-Of-Civil-Disobedience_205)），扉页图取自 1854 年首版的公开扫描（[来源](https://commons.wikimedia.org/wiki/File:Walden_Thoreau.jpg)）。

---

<a id="english"></a>

# Folio

[中文](#folio-一页) · **English**

Folio is a native iPhone and iPad app for reading English books closely. In landscape it shows the original and a Chinese translation side by side, paragraph by paragraph. In portrait you read just the original. Tap a word to hear it and see what it means. Select a sentence to take a note, by hand or by keyboard. Your books, progress, notes and vocabulary stay on your device.

The Chinese name, 一页 ("one page"), comes from the habit of reading a page a day.

## Who it's for

- Chinese speakers who want to read English books in the original, with help close at hand.
- Readers who mark passages, write notes, and want to review new words later.
- iPad and Apple Pencil users who like to circle and write right on the page.

## Features

**Side-by-side reading**
- In landscape on iPad and iPhone, the original is on the left and the translation on the right, paragraph by paragraph. In portrait, choose the original or the translation.
- Paginated layout. Swipe to turn pages, or tap the left or right quarter of the screen. Tap the middle to show the menus. One tap does one thing, so a menu tap never also turns the page.
- Two paper colors (Warm Paper and Sage), light, dark or system appearance for night reading, and four text sizes.
- Picks up at the paragraph where you left off.

**Tap a word**
- Tap any English word to hear it in an American voice. A card with its meaning opens just above the word.
- Offline English–Chinese dictionary (ECDICT), so lookups work in airplane mode.
- **Explain in Sentence** says what the word means in this particular sentence, with the sentence's meaning, a grammar note, common phrases, examples and synonyms. It needs a network connection and a language model.
- **Save Word** saves the word, its meaning, the sentence and where it came from, for review later.

**Notes and handwriting**
- Hold a word to select its phrase and drag the handles to adjust, or hold and draw a loop around a passage.
- Circle with Apple Pencil any time. To circle with a finger, tap **Circle** in the bottom bar first.
- Mix handwriting and typing in the same note. Each note is saved as its own PDF with the book, chapter, quote and your ink, so you can find and share it in the Files app.

**Translation**
- **Whole-book translation**: sign in to get one free book a month, or subscribe for unlimited books. Or add your own model API key in Settings to call your model directly, with no account needed. Supported: Claude, OpenAI, Gemini, Grok, DeepSeek, local Ollama, and any OpenAI-compatible service.
- **Bring your own translation**: export a chapter as a TXT file, translate it with any tool, and import it back. You can import in batches and keep several translations of the same book.

**Where books come from**
- Import DRM-free EPUB, TXT, MOBI, AZW, AZW3 and PRC files from Files. PDFs are shown page by page in their original layout.
- *Walden* is included, so you can start reading right away.
- Sign in to search a public-domain library and download in one tap. Books someone has already translated are marked **Translation available**.

**Also**
- The interface is in Chinese or English. Switch in **Settings → Interface Language**.

## How to use it

1. **Add a book**: on the shelf, tap **Add Book → Choose from Files**, or search the public-domain library. Or open the bundled *Walden*.
2. **Read**: swipe to turn pages and tap the middle to show the menus. The **⋯** menu at the top right sets the text size, original or translation, and paper color, and opens **Translate Whole Book** and **Translation Files**.
3. **Look up words**: tap a word. Tap the speaker to hear it again, **Explain in Sentence** for its meaning in the sentence, and **Save Word** to save it. Tap blank space to close the card.
4. **Take notes**: hold or circle text, then tap **Write Note**. Or tap **Write Note** in the bottom bar (⌘N) for the whole page. Tap **Save** (⌘S) when you're done.
5. **Review**: **Me → Vocabulary** on the shelf lists your saved words. **Notes in This Book** in the reading menu filters notes by date, jumps back to the passage, and shares the PDF.

Note PDFs are in **Files → On My iPhone (or iPad) → 一页 → 间页笔记**.

## Building from source

You need Xcode 16 or later. The app runs on iOS 18 / iPadOS 18 or later.

1. Clone the repository and open `Jianye.xcodeproj` in Xcode. On first open, Xcode fetches the ZIPFoundation dependency.
2. Select the Jianye target, open **Signing & Capabilities**, and set **Team** to your own team. If the identifier is taken, change the **Bundle Identifier**.
3. Pick a device or simulator and press **⌘R**.

Run the tests:

```bash
swift test --package-path ReaderKit
```

`试读书架/` holds English EPUBs of *Walden* and *Pride and Prejudice* to try importing.

## Layout

| Folder | Contents |
|---|---|
| `Jianye/` | The iOS / iPadOS app (SwiftUI + SwiftData) |
| `ReaderKit/` | Swift package: EPUB / TXT / MOBI parsing, chapter import and export, the offline dictionary, cloud and custom-model clients, and their tests |
| `server/` | Optional backend (Python / FastAPI): Sign in with Apple, subscriptions, the public-domain library, and shared translation and gloss caches. See [server/README.md](server/README.md) to deploy it |

The app works without the backend. Importing books, word lookup, the offline dictionary, importing translations, notes, and whole-book translation or explanations with your own API key all run without a server.

## Privacy

- Books, progress, translations, notes and vocabulary are stored only on your device.
- **Explain in Sentence** sends only the tapped word and its sentence to the model service you choose.
- An API key you enter is kept only in the device keychain.

## License

Folio is released under the [MIT License](LICENSE).

Third-party content:
- English–Chinese definitions come from [ECDICT](https://github.com/skywind3000/ECDICT) (MIT). Its license ships with the dictionary in `ReaderKit/Sources/ReaderKit/Dictionary/`.
- The text of *Walden* is Project Gutenberg eBook #205 ([source archive](https://github.com/GITenberg/Walden-and-On-The-Duty-Of-Civil-Disobedience_205)). The title page is a public scan of the 1854 first edition ([source](https://commons.wikimedia.org/wiki/File:Walden_Thoreau.jpg)).
