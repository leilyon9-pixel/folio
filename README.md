<div align="center">

<img src="docs/images/icon.png" width="96" alt="一页">

# 一页 · Folio

**每天读一页英文原著。**<br>
原文与译文逐段对照，点词即查，随手记笔记。

**简体中文** · [English](README.en.md)

![iOS 18+](https://img.shields.io/badge/iOS%20%2F%20iPadOS-18%2B-3f5f4f) ![Swift](https://img.shields.io/badge/Swift-SwiftUI-c96f3b) ![License](https://img.shields.io/badge/license-MIT-7a7262)

<img src="docs/images/hero.png" width="860" alt="一页：书架、点词查义、夜读">

</div>

## 一页是什么

读英文原著，最难的往往不是整本书，而是眼前这一页：一个不认识的词，一句绕不过去的长句，一段想记下来的话。

一页是为这一页准备的 iPhone 和 iPad 阅读器。它把译文放在原文旁边，把词典放在单词上方，把笔记本放在手边，让你一直停留在书里，不用在几个 App 之间来回切换。

所有书、进度、笔记和生词都只保存在你的设备上。不需要注册账户。

## 它能做什么

### 原文和译文，一段对一段

横过手机或 iPad，左边是原文，右边是译文，段落一一对齐。看不懂时往右瞥一眼，看懂了就回到原文。竖屏时只显示原文，或者只看译文。

译文从哪来，由你决定：
- 填入自己的大模型 API Key，读到哪一章就翻译哪一章。支持 Claude、OpenAI、Gemini、DeepSeek、Grok、本地 Ollama 等。
- 或者导出章节原文，用任何翻译工具翻好，再导回来。

<p align="center"><img src="docs/images/bilingual.png" width="860" alt="横屏原文译文逐段对照"></p>

### 点一下就懂，按住就能记

- **点词**：轻点任意单词，会读出美式发音，释义卡片直接弹在单词旁边。词库内置，离线可用。
- **本句释义**：想知道这个词在这句话里到底什么意思，点「本句释义」，会给出句意、语法解析、常用搭配和例句。这一项需要配置大模型。
- **生词本**：收藏的单词会连同原句和出处一起保存，方便以后复习。
- **划线笔记**：按住一个词会选中整个短语，拖动两端调整范围；也可以直接画个圈，圈住一段话。松手后点「写笔记」，打字或手写都行。每条笔记会存成一份 PDF，在「文件」App 里随时找到和分享。

<p align="center"><img src="docs/images/lookup-and-notes.png" width="640" alt="点词查义与按住选中写笔记"></p>

### 像纸一样安静

纸张般的配色，衬线字体，按页翻动，屏幕上只有文字。左右滑动翻页，或者点屏幕两侧；点中间才会出现菜单。暖纸、灰绿两种纸色，夜里可以切换深色。

<p align="center"><img src="docs/images/themes.png" width="640" alt="暖纸与夜读"></p>

## 开始使用

1. **添加一本书**：在书架点「添加书籍」，从「文件」里选一本 EPUB、MOBI、TXT 或 PDF（需要无 DRM 的文字版）。也可以直接打开内置的《瓦尔登湖》。
2. **开始读**：左右滑动翻页；点屏幕中间呼出菜单，在里面调字号、切换纸色、选择显示原文还是译文。
3. **遇到生词**：点一下这个词。觉得有用，就点「加入生词本」。
4. **想记一笔**：按住或圈住一段文字，点「写笔记」。
5. **想要译文**：在「设置 → AI 模型」里填入 API Key，横屏阅读时译文会自动出现。

## 从源码运行

需要一台装有 Xcode 16 或更高版本的 Mac，App 支持 iOS / iPadOS 18 及以上。

```bash
git clone https://github.com/leilyon9-pixel/folio.git
open folio/Jianye.xcodeproj
```

选择一台模拟器，按 ⌘R 运行。

如果要装到自己的 iPhone 上，把 `Config/Private.example.xcconfig` 复制为 `Config/Private.xcconfig`，填上你的开发团队 ID 和 Bundle ID。这个文件不会被提交到仓库。

`试读书架/` 目录里有两本可以直接导入的英文 EPUB：《瓦尔登湖》和《傲慢与偏见》。

## 致谢与许可

- 代码以 [MIT](LICENSE) 协议开源。
- 离线英汉词库来自 [ECDICT](https://github.com/skywind3000/ECDICT)（MIT）。
- 《瓦尔登湖》正文来自 [Project Gutenberg](https://www.gutenberg.org/ebooks/205)，扉页插图为 1854 年首版的公有领域扫描。
