import SwiftUI
import ComicKit

/// Zbiorcze dodawanie do biblioteki: każda książka/komiks z wybranych plików i folderów trafia do biblioteki OSOBNO
/// (okładka, wpis w historii, kopia w zaszyfrowanym archiwum) – bez otwierania czytnika i bez sklejania w jeden tytuł.
@MainActor func importToLibrary(model: AppModel, status: Binding<String?>) async {
    let p = NSOpenPanel()
    p.title = "Dodaj do biblioteki"; p.message = "Zaznacz wiele plików (⌘A albo Shift) lub foldery – każdy trafi do biblioteki osobno."
    p.allowsMultipleSelection = true; p.canChooseFiles = true; p.canChooseDirectories = true
    p.prompt = "Dodaj"
    guard p.runModal() == .OK, !p.urls.isEmpty else { return }
    await importURLs(p.urls, model: model, status: status)
}

/// Rozwija foldery (rekurencyjnie) do listy plików-książek; folder z samymi obrazami liczy się jako jeden komiks.
func expandBookURLs(_ urls: [URL]) -> (books: [URL], imageFolders: [[URL]]) {
    var books: [URL] = [], folders: [[URL]] = []
    let fm = FileManager.default
    for u in urls {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
        if !isDir.boolValue {
            if ComicBook.isBook(u) { books.append(u) }
            else if AppModel.exts.contains(u.pathExtension.lowercased()) { folders.append([u]) }
            continue
        }
        var imgs: [URL] = [], found: [URL] = []
        if let en = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let f as URL in en {
                if ComicBook.isBook(f) { found.append(f) } else if AppModel.exts.contains(f.pathExtension.lowercased()) { imgs.append(f) }
            }
        }
        if found.isEmpty, !imgs.isEmpty { folders.append(imgs.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) }
        books += found
    }
    books.sort { $0.deletingPathExtension().lastPathComponent.localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending }
    return (books, folders)
}

@MainActor func importURLs(_ urls: [URL], model: AppModel, status: Binding<String?>) async {
    let (books, folders) = expandBookURLs(urls)
    let total = books.count + folders.count
    guard total > 0 else { status.wrappedValue = "Nie znaleziono książek ani komiksów"; try? await Task.sleep(nanoseconds: 2_500_000_000); status.wrappedValue = nil; return }
    let lib = Library.shared
    var added = 0, skipped = 0, failed = 0
    for (i, b) in books.enumerated() {
        let title = b.deletingPathExtension().lastPathComponent
        status.wrappedValue = "Dodaję \(i + 1) z \(total): \(title)"
        if lib.recents.contains(where: { $0.path == b.path }) { skipped += 1; continue }
        // rozpakowanie do RAM-dysku w tle: klucz, liczba stron i okładka zależą od stron
        let res: (key: String, count: Int, cover: URL?, info: (isText: Bool, title: String?, author: String?))? = await Task.detached(priority: .userInitiated) {
            guard let dir = SecureWorkspace.shared.makeFolder() else { return nil }
            defer { try? FileManager.default.removeItem(at: dir) }
            guard let files = ComicBook.extract(b, into: dir), !files.isEmpty else { return nil }
            let key = ReaderModel.rawKey(files.map { Page(url: $0) }, title: title)
            if Vault.shared.contains(key) { return (key, -files.count, nil, (false, nil, nil)) }                     // już jest w archiwum
            let info = ComicBook.textInfo(b)
            // okładka z pierwszej strony zapisujemy tu (plik zniknie razem z RAM-dyskiem)
            if !info.isText { Library.coverFromPage(files[0], key: key) }
            return (key, files.count, nil, info)
        }.value
        guard let r = res else { failed += 1; continue }
        let count = abs(r.count)
        await MainActor.run {
            lib.touch(key: r.key, title: title, page: 0, count: count, path: b.path)
            if r.info.isText { lib.writeTypographicCover(key: r.key, title: r.info.title ?? title, author: r.info.author) }
            else if let cg = lib.cover(r.key), isBlankLikePage(cg) { lib.writeTypographicCover(key: r.key, title: title) }
        }
        let ok = r.count < 0 ? true : await Task.detached(priority: .utility) { Vault.shared.addFile(id: r.key, title: title, file: b) }.value
        if ok { added += 1; model.vaultTick += 1 } else { failed += 1 }
    }
    for (j, pages) in folders.enumerated() {
        let title = pages.first.map { $0.deletingLastPathComponent().lastPathComponent } ?? "Komiks"
        status.wrappedValue = "Dodaję \(books.count + j + 1) z \(total): \(title)"
        let key = ReaderModel.rawKey(pages.map { Page(url: $0) }, title: title)
        if lib.recents.contains(where: { $0.id == key }) { skipped += 1; continue }
        await Task.detached(priority: .utility) { Library.coverFromPage(pages[0], key: key) }.value
        lib.touch(key: key, title: title, page: 0, count: pages.count, path: pages.count == 1 ? pages[0].path : pages[0].deletingLastPathComponent().path)
        let ok = await Task.detached(priority: .utility) { Vault.shared.addPages(id: key, title: title, pages: pages) }.value
        if ok { added += 1; model.vaultTick += 1 } else { failed += 1 }
    }
    status.wrappedValue = "Dodano \(added)" + (skipped > 0 ? ", pominięto \(skipped) (już w bibliotece)" : "") + (failed > 0 ? ", błąd: \(failed)" : "")
    try? await Task.sleep(nanoseconds: 4_000_000_000)
    status.wrappedValue = nil
}
