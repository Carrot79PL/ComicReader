# Comic Reader

**EN:** A native macOS reader for comics and e-books with built-in translation, a 3D library and an encrypted local vault. Swift, SwiftUI, SceneKit, Vision. Everything runs on your Mac.
**PL:** Natywny czytnik komiksów i e-booków na macOS z wbudowanym tłumaczeniem, biblioteką 3D i zaszyfrowanym archiwum lokalnym.

<p align="center"><img src="docs/covers.png" width="720" alt="Generated covers for text-only books"></p>

## Features · Funkcje

**Reading · Czytanie**
- Formats: CBZ/ZIP, CBR/RAR, CB7/7z, CBT/TAR, EPUB, MOBI/AZW, FB2, PDF, images, and **DOC/DOCX/RTF**. Text-only books (DOC/DOCX/RTF, text EPUB, text PDF) are typeset into pages. · Formaty komiksowe i e-booki; książki tekstowe są składane w strony.
- Single page or spread, manga right-to-left, panel-by-panel mode, zoom, a page-turn effect with several styles, and a ribbon bookmark.
- Opening animation made from the real pages while a comic loads.

**Translation · Tłumaczenie**
- Local OCR (Apple Vision), then translation with Apple, Google, or a **local AI model through Ollama**. The local engine is meant for adult comics, where cloud engines refuse vulgar text; it uses a glossary so such text is translated faithfully.
- Bubbles are re-typeset into the page. Optional colorization (needs a local Python model).

**Library · Biblioteka**
- A 3D gallery (Cover Flow, carousel, deck, fan, shelf, grid) with photoreal comic books: curved covers, page edges, staples and a spine with the title in the dominant cover colour.
- Generated covers for books that have none: 15 layouts plus per-title fonts (about 40 families), gradients, border patterns and paper textures, so no two look alike.
- Books have their own spines: six styles with a random font, edges of the pages in several finishes (cream, gilt, red or blue), and sometimes a silk ribbon.
- Batch import of many books and folders at once, multi-select with group actions (18+, favourites, delete).
- Titles marked 18+ are not blurred: they sit in a separate "Hidden items" folder that you open and close on demand, and that re-hides itself when you leave the gallery.
- **Encrypted vault:** every comic you open or download is copied into one AES-256-GCM file, and the library opens from it, whatever the original source was.

**Privacy · Prywatność**
- Pages are unpacked to a RAM disk and never written to disk in plain form. The vault key is stored next to the vault file with 0600 permissions, so back up both files together. No accounts, no cloud, no telemetry.

## Requirements · Wymagania
macOS 15+ on Apple Silicon. Optional: [Ollama](https://ollama.com) with `gemma3:4b` for the local AI engine.

## Download · Pobieranie
Get the DMG from the [latest release](../../releases/latest). The app is ad-hoc signed: on first launch right-click it, choose **Open**, then **Open** again.

## Build · Budowanie
```bash
./build_app.sh      # builds "Comic Reader.app"
./make_dmg.sh       # builds the app and packs dist/Comic-Reader-<version>.dmg
```
Swift 6 toolchain, no third-party dependencies. `swift run comictr extract <file>` is a small diagnostic that prints how many pages a file yields.

## Notes
The vault stores full copies of the comics you add. Deleting a title in the library also deletes its copy from the vault.
