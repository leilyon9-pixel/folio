<div align="center">

<img src="docs/images/icon.png" width="96" alt="Folio">

# Folio · 一页

**Read an English book, one page a day.**<br>
The original and a translation side by side, a dictionary one tap away, and notes in the margin.

[简体中文](README.md) · **English**

![iOS 18+](https://img.shields.io/badge/iOS%20%2F%20iPadOS-18%2B-3f5f4f) ![Swift](https://img.shields.io/badge/Swift-SwiftUI-c96f3b) ![License](https://img.shields.io/badge/license-MIT-7a7262)

<img src="docs/images/hero.png" width="860" alt="Folio: the shelf, a word lookup, and night reading">

</div>

## What it is

Reading a book in a language you're still learning is rarely hard because of the whole book. It's the page in front of you: a word you don't know, a long sentence you can't untangle, a line you want to keep.

Folio is an iPhone and iPad reader built for that page. It puts the translation next to the original, the dictionary right above the word, and a notebook at hand, so you stay in the book instead of switching between apps.

Your books, progress, notes and words stay on your device. No account needed.

> The interface is in Chinese and English. Translations and definitions are in Chinese, so Folio is made for Chinese speakers reading English.

## What it does

### The original and the translation, paragraph by paragraph

Turn your phone or iPad sideways. The original is on the left, the translation on the right, paragraph by paragraph. Glance across when you're stuck, then go back to the original. In portrait, read just the original, or just the translation.

You choose where translations come from:
- Add your own model API key, and each chapter is translated as you reach it. Works with Claude, OpenAI, Gemini, DeepSeek, Grok, a local Ollama, and others.
- Or export a chapter, translate it with any tool you like, and import it back.

<p align="center"><img src="docs/images/bilingual.png" width="860" alt="Original and translation side by side in landscape"></p>

### Tap to understand, hold to remember

- **Tap a word** to hear it in an American voice and see its meaning in a card right beside it. The dictionary is built in and works offline.
- **Explain in Sentence** tells you what the word means in this sentence, with the sentence's meaning, a grammar note, common phrases and examples. This one needs a model.
- **Save Word** keeps the word with its sentence and where you found it, for review later.
- **Mark and note**: hold a word to select its phrase and drag the ends to adjust, or draw a loop around a passage. Tap **Write Note** and type or write by hand. Each note is saved as a PDF you can find and share in the Files app.

<p align="center"><img src="docs/images/lookup-and-notes.png" width="640" alt="Tapping a word, and holding to select text for a note"></p>

### Quiet, like paper

Paper colors, a serif typeface, real pages, and nothing on screen but the text. Swipe or tap either side to turn the page; tap the middle for the menus. Choose Warm Paper or Sage, and switch to dark at night.

<p align="center"><img src="docs/images/themes.png" width="640" alt="Warm paper and night reading"></p>

## Getting started

1. **Add a book**: on the shelf, tap **Add Book** and choose a DRM-free EPUB, MOBI, TXT or PDF from Files. Or open the bundled *Walden*.
2. **Read**: swipe to turn pages. Tap the middle of the screen for the menu, where you set the text size and paper color and choose the original or the translation.
3. **Meet a new word**: tap it. If it's worth keeping, tap **Save Word**.
4. **Keep a passage**: hold or circle it, then tap **Write Note**.
5. **Get a translation**: add an API key in **Settings → AI Model**, and translations appear as you read in landscape.

## Run it from source

You need a Mac with Xcode 16 or later. The app runs on iOS / iPadOS 18 or later.

```bash
git clone https://github.com/leilyon9-pixel/folio.git
open folio/Jianye.xcodeproj
```

Pick a simulator and press ⌘R.

To install on your own iPhone, copy `Config/Private.example.xcconfig` to `Config/Private.xcconfig` and fill in your team ID and a bundle ID. That file is never committed.

The `试读书架/` folder has two English EPUBs to try importing: *Walden* and *Pride and Prejudice*.

## Credits and license

- The code is released under the [MIT License](LICENSE).
- The offline English–Chinese dictionary is [ECDICT](https://github.com/skywind3000/ECDICT) (MIT).
- The text of *Walden* is from [Project Gutenberg](https://www.gutenberg.org/ebooks/205); the title page is a public-domain scan of the 1854 first edition.
