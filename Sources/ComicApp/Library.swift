import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Ostatnio czytane i zakładki. Zapisywane są wyłącznie: tytuł (nazwa pliku/rozdziału), numer strony, liczba stron,
/// ścieżka pliku lokalnego (jeśli był) i data. Żadnej treści stron. Historię można w całości wyczyścić.
struct RecentComic: Codable, Identifiable, Equatable {
    var id: String          // klucz komiksu
    var title: String
    var page: Int
    var count: Int
    var path: String?
    var url: String?        // adres strony, z której pobrano komiks
    var adult: Bool?        // oznaczony jako 18+ (okładka rozmyta w galerii i menu)
    var fav: Bool?          // ulubiony: w galerii zawsze na początku
    var date: Date
}

@MainActor @Observable
final class Library {
    static let shared = Library()
    private(set) var recents: [RecentComic] = []
    var hiddenShown = false          // pozycje 18+ są w osobnym „folderze”; odsłonięte tylko do wyjścia z galerii lub zamknięcia programu
    private(set) var bookmarks: [String: [Int]] = [:]

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "library.recents"), let r = try? JSONDecoder().decode([RecentComic].self, from: data) { recents = r }
        if let data = d.data(forKey: "library.bookmarks"), let b = try? JSONDecoder().decode([String: [Int]].self, from: data) { bookmarks = b }
    }
    private func persist() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(recents), forKey: "library.recents")
        d.set(try? JSONEncoder().encode(bookmarks), forKey: "library.bookmarks")
    }

    func touch(key: String, title: String, page: Int, count: Int, path: String?, url: String? = nil) {
        guard !key.isEmpty, count > 0 else { return }
        var r = RecentComic(id: key, title: title.isEmpty ? "Komiks" : title, page: page, count: count, path: path, url: url, date: Date())
        if let i = recents.firstIndex(where: { $0.id == key }) { if r.path == nil { r.path = recents[i].path }; if r.url == nil { r.url = recents[i].url }; r.adult = recents[i].adult; r.fav = recents[i].fav; recents.remove(at: i) }
        if r.adult == nil, !recents.contains(where: { $0.id == key }), UserDefaults.standard.bool(forKey: "library.autoAdult") { r.adult = true }
        recents.insert(r, at: 0)
        if recents.count > 500 { for d in recents.suffix(recents.count - 500) { try? FileManager.default.removeItem(at: coverURL(d.id)) }; recents.removeLast(recents.count - 500) }
        persist()
    }
    func remove(_ id: String) { Task.detached { Vault.shared.remove([id]) }; recents.removeAll { $0.id == id }; bookmarks[id] = nil; try? FileManager.default.removeItem(at: coverURL(id)); persist() }
    func setAdult(_ id: String, _ on: Bool) { if let i = recents.firstIndex(where: { $0.id == id }) { recents[i].adult = on ? true : nil; persist() } }
    /// Operacje grupowe (jeden zapis na końcu).
    func setAdult(ids: Set<String>, _ on: Bool) { for i in recents.indices where ids.contains(recents[i].id) { recents[i].adult = on ? true : nil }; persist() }
    func setFav(ids: Set<String>, _ on: Bool) { for i in recents.indices where ids.contains(recents[i].id) { recents[i].fav = on ? true : nil }; persist() }
    func remove(ids: Set<String>) {
        Task.detached { Vault.shared.remove(ids) }
        for id in ids { bookmarks[id] = nil; try? FileManager.default.removeItem(at: coverURL(id)) }
        recents.removeAll { ids.contains($0.id) }; persist()
    }
    func toggleFav(_ id: String) { if let i = recents.firstIndex(where: { $0.id == id }) { recents[i].fav = recents[i].fav == true ? nil : true; persist() } }
    func isAdult(_ id: String) -> Bool { recents.first(where: { $0.id == id })?.adult == true }
    func rename(_ id: String, to title: String) {
        guard let i = recents.firstIndex(where: { $0.id == id }), !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        recents[i].title = title.trimmingCharacters(in: .whitespaces); persist()
    }
    func clearAll(includingVault: Bool = false) { if includingVault { Task.detached { Vault.shared.removeAll() } }; recents = []; bookmarks = [:]; try? FileManager.default.removeItem(at: Self.coverDir); persist() }

    // MARK: okładki (małe miniatury pierwszej strony, na dysku w Application Support; usuwane razem z historią)
    nonisolated static var coverDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ComicReader/Covers", isDirectory: true)
    }
    func coverURL(_ key: String) -> URL { Self.coverDir.appendingPathComponent(key + ".jpg") }
    /// Okładka z pliku strony – bezpieczna do wywołania z tła (nie dotyka stanu biblioteki).
    nonisolated static func coverFromPage(_ src: URL, key: String) {
        let dst = coverDir.appendingPathComponent(key + ".jpg")
        guard !FileManager.default.fileExists(atPath: dst.path), let s = CGImageSourceCreateWithURL(src as CFURL, nil),
              let th = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 520] as CFDictionary) else { return }
        try? FileManager.default.createDirectory(at: coverDir, withIntermediateDirectories: true)
        guard let d = CGImageDestinationCreateWithURL(dst as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, th, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(d)
    }
    func ensureCover(key: String, from src: URL) {
        let dst = coverURL(key)
        guard !FileManager.default.fileExists(atPath: dst.path),
              let s = CGImageSourceCreateWithURL(src as CFURL, nil),
              let th = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 520] as CFDictionary)
        else { return }
        try? FileManager.default.createDirectory(at: Self.coverDir, withIntermediateDirectories: true)
        guard let d = CGImageDestinationCreateWithURL(dst as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, th, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(d)
    }
    func cover(_ key: String) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(coverURL(key) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }

    func marks(_ key: String) -> [Int] { bookmarks[key] ?? [] }
    func isMarked(_ key: String, _ page: Int) -> Bool { marks(key).contains(page) }
    func toggleMark(_ key: String, _ page: Int) {
        var m = marks(key)
        if let i = m.firstIndex(of: page) { m.remove(at: i) } else { m.append(page); m.sort() }
        bookmarks[key] = m.isEmpty ? nil : m
        persist()
    }
}
