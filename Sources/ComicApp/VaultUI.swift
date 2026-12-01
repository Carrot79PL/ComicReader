import SwiftUI
import ComicKit

/// Dopisuje do archiwum wszystkie komiksy z historii, które mają jeszcze tylko ścieżkę lub adres (po kolei; błędne są pomijane).
@MainActor func archiveAllToVault(model: AppModel, status: Binding<String?>) async {
    let todo = Library.shared.recents.filter { !Vault.shared.contains($0.id) }
    guard !todo.isEmpty else { status.wrappedValue = "Wszystko już w archiwum"; try? await Task.sleep(nanoseconds: 1_800_000_000); status.wrappedValue = nil; return }
    var done = 0, skipped = 0
    for (i, r) in todo.enumerated() {
        status.wrappedValue = "Archiwizuję \(i + 1) z \(todo.count): \(r.title)"
        var ok = false
        if let p = r.path, FileManager.default.fileExists(atPath: p) {
            let u = URL(fileURLWithPath: p)
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: p, isDirectory: &isDir)
            if isDir.boolValue {
                let pages = ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [])
                    .filter { AppModel.exts.contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                ok = await Task.detached(priority: .utility) { Vault.shared.addPages(id: r.id, title: r.title, pages: pages) }.value
            } else if ComicBook.isBook(u) {
                ok = await Task.detached(priority: .utility) { Vault.shared.addFile(id: r.id, title: r.title, file: u) }.value
            } else if AppModel.exts.contains(u.pathExtension.lowercased()) {
                ok = await Task.detached(priority: .utility) { Vault.shared.addPages(id: r.id, title: r.title, pages: [u]) }.value
            }
        } else if let s = r.url, let url = URL(string: s) {
            ok = await Task.detached(priority: .utility) { () -> Bool in
                guard let dir = SecureWorkspace.shared.makeFolder() else { return false }
                defer { try? FileManager.default.removeItem(at: dir) }
                guard let files = try? await ComicDownloader().fetch(url, into: dir, progress: { _, _ in }), !files.isEmpty else { return false }
                return Vault.shared.addPages(id: r.id, title: r.title, pages: files)
            }.value
        }
        if ok { done += 1; model.vaultTick += 1 } else { skipped += 1 }
    }
    status.wrappedValue = "Zarchiwizowano \(done)" + (skipped > 0 ? ", pominięto \(skipped) (źródło niedostępne)" : "")
    try? await Task.sleep(nanoseconds: 3_500_000_000)
    status.wrappedValue = nil
}
