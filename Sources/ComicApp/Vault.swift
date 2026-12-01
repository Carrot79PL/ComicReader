import Foundation
import CryptoKit
import ComicKit

/// Jedno zaszyfrowane archiwum (plik) ze wszystkimi komiksami z biblioteki, niezależnie od źródła (plik, katalog, adres w sieci).
/// Format: nagłówek „TMVAULT1”, potem dopisywane rekordy: [„TMR1”][u32 długość nagłówka][nagłówek zaszyfrowany AES-256-GCM: op/id/tytuł/rozszerzenie]
/// [kolejne bloki danych po ≤4 MB, każdy: u32 długość + AES-GCM][u32 0 = koniec]. Usunięcie = rekord „del”; miejsce odzyskuje kompaktowanie.
/// Klucz (256 bit, losowy) leży w vault.key obok archiwum (prawa 0600) – bez niego archiwum jest nie do odczytania; zrób kopię obu plików.
final class Vault: @unchecked Sendable {
    static let shared = Vault()
    struct Entry { var headerStart: UInt64; var dataStart: UInt64; var end: UInt64; var ext: String; var title: String }
    private struct Hdr: Codable { var op: String; var id: String; var title: String; var ext: String }

    static let chunk = 4 << 20
    private let magic = Data("TMVAULT1".utf8), recMagic = Data("TMR1".utf8)
    private let lock = NSLock()          // indeks w pamięci
    private let io = NSLock()            // operacje na pliku (jedna naraz)
    private var index: [String: Entry] = [:]
    private var dead: UInt64 = 0
    private var loaded = false
    private var key: SymmetricKey?
    let dir: URL, url: URL, keyURL: URL

    convenience init() { self.init(dir: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ComicReader", isDirectory: true)) }
    init(dir: URL) {
        self.dir = dir
        url = dir.appendingPathComponent("Biblioteka.tmvault"); keyURL = dir.appendingPathComponent("vault.key")
    }

    // MARK: publiczne (bezpieczne z dowolnego wątku)
    func contains(_ id: String) -> Bool { prepare(); lock.lock(); defer { lock.unlock() }; return index[id] != nil }
    var count: Int { prepare(); lock.lock(); defer { lock.unlock() }; return index.count }
    var fileSize: Int64 { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0 }
    func title(_ id: String) -> String? { lock.lock(); defer { lock.unlock() }; return index[id]?.title }
    func ext(_ id: String) -> String? { lock.lock(); defer { lock.unlock() }; return index[id]?.ext }
    /// Wczytuje indeks w tle (przy starcie), żeby galeria nie czekała.
    func prepare() {
        lock.lock(); let l = loaded; lock.unlock()
        if l { return }                                   // indeks gotowy: nie czekaj na trwający zapis
        io.lock(); defer { io.unlock() }; loadLocked()
    }

    /// Dodaje komiks: `next` zwraca kolejne porcje danych (nil = koniec). Zwraca false przy błędzie (plik wraca do stanu sprzed zapisu).
    @discardableResult
    func add(id: String, title: String, ext: String, next: () throws -> Data?) -> Bool {
        io.lock(); defer { io.unlock() }
        loadLocked()
        guard let key else { return false }
        lock.lock(); let exists = index[id] != nil; lock.unlock()
        if exists { return true }
        guard let fh = openForWrite() else { return false }
        defer { try? fh.close() }
        guard let start = try? fh.seekToEnd() else { return false }
        func fail() -> Bool { try? fh.truncate(atOffset: start); return false }
        do {
            let hdr = try JSONEncoder().encode(Hdr(op: "add", id: id, title: title, ext: ext))
            let sealed = try AES.GCM.seal(hdr, using: key, authenticating: Data("hdr".utf8)).combined!
            try fh.write(contentsOf: recMagic + u32(sealed.count) + sealed)
            let dataStart = start + UInt64(recMagic.count + 4 + sealed.count)
            var n = 0
            while let plain = try next(), !plain.isEmpty {
                let box = try AES.GCM.seal(plain, using: key, authenticating: Data("\(id)#\(n)".utf8)).combined!
                try fh.write(contentsOf: u32(box.count) + box); n += 1
            }
            guard n > 0 else { return fail() }
            try fh.write(contentsOf: u32(0))
            try fh.synchronize()
            let end = try fh.offset()
            lock.lock(); index[id] = Entry(headerStart: start, dataStart: dataStart, end: end, ext: ext, title: title); lock.unlock()
            return true
        } catch { return fail() }
    }

    /// Odszyfrowuje komiks do pliku `dest` (np. w RAM-dysku).
    func extract(id: String, to dest: URL) -> Bool {
        io.lock(); defer { io.unlock() }
        loadLocked()
        lock.lock(); let e = index[id]; lock.unlock()
        guard let e, let key, let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        FileManager.default.createFile(atPath: dest.path, contents: nil)
        guard let out = try? FileHandle(forWritingTo: dest) else { return false }
        defer { try? out.close() }
        do {
            try fh.seek(toOffset: e.dataStart)
            var n = 0
            while true {
                guard let l = try fh.read(upToCount: 4), l.count == 4 else { return false }
                let len = Int(rd32(l))
                if len == 0 { break }
                guard let c = try fh.read(upToCount: len), c.count == len else { return false }
                let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: c), using: key, authenticating: Data("\(id)#\(n)".utf8))
                try out.write(contentsOf: plain); n += 1
            }
            return n > 0
        } catch { return false }
    }

    func remove(_ ids: Set<String>) {
        io.lock(); defer { io.unlock() }
        loadLocked()
        guard let key else { return }
        lock.lock(); let present = ids.filter { index[$0] != nil }; lock.unlock()
        guard !present.isEmpty, let fh = openForWrite() else { return }
        defer { try? fh.close() }
        for id in present {
            guard let start = try? fh.seekToEnd(),
                  let hdr = try? JSONEncoder().encode(Hdr(op: "del", id: id, title: "", ext: "")),
                  let sealed = try? AES.GCM.seal(hdr, using: key, authenticating: Data("hdr".utf8)).combined else { continue }
            if (try? fh.write(contentsOf: recMagic + u32(sealed.count) + sealed)) == nil { try? fh.truncate(atOffset: start); continue }
            lock.lock(); if let e = index[id] { dead += e.end - e.headerStart }; index[id] = nil; lock.unlock()
        }
        try? fh.synchronize()
        if dead > 64 << 20, dead * 2 > fileSize { compactLocked() }
    }

    func removeAll() {
        io.lock(); defer { io.unlock() }
        try? FileManager.default.removeItem(at: url)
        lock.lock(); index = [:]; dead = 0; lock.unlock()
    }

    func compact() { io.lock(); defer { io.unlock() }; loadLocked(); compactLocked() }

    // MARK: wnętrze
    private func u32(_ n: Int) -> Data { var v = UInt32(n).littleEndian; return Data(bytes: &v, count: 4) }
    private func rd32(_ d: Data) -> UInt32 { d.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian }

    private func loadKeyLocked() -> SymmetricKey? {
        if let k = key { return k }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: keyURL), d.count == 32 { key = SymmetricKey(data: d); return key }
        if FileManager.default.fileExists(atPath: url.path), fileSize > 8 { return nil }      // archiwum jest, a klucza brak – nie nadpisuj, nie twórz nowego
        let k = SymmetricKey(size: .bits256)
        let data = k.withUnsafeBytes { Data($0) }
        guard (try? data.write(to: keyURL, options: .atomic)) != nil else { return nil }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        key = k; return k
    }

    private func openForWrite() -> FileHandle? {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: url.path, contents: magic, attributes: [.posixPermissions: 0o600]) else { return nil }
        }
        return try? FileHandle(forUpdating: url)
    }

    /// Wczytuje indeks, skanując rekordy (nagłówki odszyfrowane, dane pomijane przez długości). Urwany ogon po awarii jest obcinany.
    private func loadLocked() {
        lock.lock(); let was = loaded; loaded = true; lock.unlock()
        guard !was else { return }
        guard loadKeyLocked() != nil else { return }
        guard let key, let fh = try? FileHandle(forUpdating: url) else { return }
        defer { try? fh.close() }
        guard let size = try? fh.seekToEnd(), size >= 8 else { return }
        try? fh.seek(toOffset: 0)
        guard (try? fh.read(upToCount: 8)) == magic else { return }
        var pos: UInt64 = 8, good: UInt64 = 8
        var idx: [String: Entry] = [:], deadBytes: UInt64 = 0
        func read(_ n: Int) -> Data? { guard let d = try? fh.read(upToCount: n), d.count == n else { return nil }; pos += UInt64(n); return d }
        scan: while pos < size {
            let recStart = pos
            guard read(4) == recMagic, let l = read(4) else { break }
            let hl = Int(rd32(l))
            guard hl > 28, hl < 1 << 20, let hb = read(hl),
                  let sb = try? AES.GCM.SealedBox(combined: hb), let plain = try? AES.GCM.open(sb, using: key, authenticating: Data("hdr".utf8)),
                  let h = try? JSONDecoder().decode(Hdr.self, from: plain) else { break }
            if h.op == "del" {
                if let e = idx[h.id] { deadBytes += e.end - e.headerStart; idx[h.id] = nil }
                good = pos; continue
            }
            let dataStart = pos
            while true {
                guard let lb = read(4) else { break scan }
                let len = UInt64(rd32(lb))
                if len == 0 { break }
                guard pos + len <= size else { break scan }
                pos += len; try? fh.seek(toOffset: pos)
            }
            if let old = idx[h.id] { deadBytes += old.end - old.headerStart }
            idx[h.id] = Entry(headerStart: recStart, dataStart: dataStart, end: pos, ext: h.ext, title: h.title)
            good = pos
        }
        if good < size { try? fh.truncate(atOffset: good) }             // niedokończony rekord po awarii
        lock.lock(); index = idx; dead = deadBytes; lock.unlock()
    }

    /// Przepisuje tylko żywe rekordy (bez ponownego szyfrowania) i podmienia plik.
    private func compactLocked() {
        let tmp = url.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: tmp)
        guard FileManager.default.createFile(atPath: tmp.path, contents: magic, attributes: [.posixPermissions: 0o600]),
              let src = try? FileHandle(forReadingFrom: url), let dst = try? FileHandle(forWritingTo: tmp) else { return }
        lock.lock(); let live = index.values.sorted { $0.headerStart < $1.headerStart }; lock.unlock()
        defer { try? src.close(); try? dst.close() }
        do {
            try dst.seekToEnd()
            for e in live {
                try src.seek(toOffset: e.headerStart)
                var left = e.end - e.headerStart
                while left > 0 {
                    guard let d = try src.read(upToCount: Int(min(UInt64(Self.chunk), left))), !d.isEmpty else { throw CocoaError(.fileReadUnknown) }
                    try dst.write(contentsOf: d); left -= UInt64(d.count)
                }
            }
            try dst.synchronize()
        } catch { try? FileManager.default.removeItem(at: tmp); return }
        try? src.close(); try? dst.close()
        if (try? FileManager.default.replaceItemAt(url, withItemAt: tmp)) != nil { lock.lock(); loaded = false; lock.unlock(); loadLocked() }
    }
}

// MARK: źródła danych dla archiwum
extension Vault {
    /// Kopiuje plik (CBZ, PDF, DOCX…) do archiwum bez zmian.
    @discardableResult
    func addFile(id: String, title: String, file: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? fh.close() }
        return add(id: id, title: title, ext: file.pathExtension.lowercased()) { try fh.read(upToCount: Vault.chunk) }
    }

    /// Pakuje strony (obrazy) do ZIP-a „w locie” (bez zapisu jawnego pliku) i dodaje do archiwum.
    @discardableResult
    func addPages(id: String, title: String, pages: [URL]) -> Bool {
        let files = pages.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty, let stage = SecureWorkspace.shared.makeFolder() else { return false }
        defer { try? FileManager.default.removeItem(at: stage) }
        var names: [String] = []
        for (i, f) in files.enumerated() {                      // dowiązania w RAM-dysku, nazwy w kolejności czytania
            let n = String(format: "%05d.", i + 1) + (f.pathExtension.isEmpty ? "jpg" : f.pathExtension.lowercased())
            guard (try? FileManager.default.createSymbolicLink(at: stage.appendingPathComponent(n), withDestinationURL: f)) != nil else { return false }
            names.append(n)
        }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        p.arguments = ["--format", "zip", "--options", "zip:compression=store", "-h", "-cf", "-", "-C", stage.path] + names
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        let rd = pipe.fileHandleForReading
        var failed = false
        let ok = add(id: id, title: title, ext: "zip") {
            var buf = Data()
            while buf.count < Vault.chunk {
                guard let d = try rd.read(upToCount: Vault.chunk - buf.count), !d.isEmpty else { break }
                buf += d
            }
            return buf.isEmpty ? nil : buf
        }
        p.waitUntilExit()
        failed = p.terminationStatus != 0
        if failed && ok { remove([id]) }
        return ok && !failed
    }
}

extension Vault {
    /// Samotest na osobnym archiwum w katalogu tymczasowym (nie rusza prawdziwego): COMIC_VAULT_TEST=1.
    static func selfTest() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("vault-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        func check(_ name: String, _ ok: Bool) { print(ok ? "OK  " : "FAIL", name) }
        var big = Data(count: 10 << 20); big.withUnsafeMutableBytes { for i in 0..<$0.count { $0[i] = UInt8(truncatingIfNeeded: i &* 31 &+ i >> 9) } }
        let f1 = d.appendingPathComponent("a.cbz"), f2 = d.appendingPathComponent("b.pdf")
        try? big.write(to: f1); try? Data("male dane".utf8).write(to: f2)
        let v = Vault(dir: d.appendingPathComponent("v"))
        check("dodanie 10 MB", v.addFile(id: "A", title: "Komiks A", file: f1))
        check("dodanie małego", v.addFile(id: "B", title: "Komiks B", file: f2))
        check("duplikat ignorowany", v.addFile(id: "A", title: "x", file: f2) && v.count == 2)
        let out = d.appendingPathComponent("out.cbz")
        check("odczyt = oryginał", v.extract(id: "A", to: out) && (try? Data(contentsOf: out)) == big)
        // zwykły tekst nie może leżeć w pliku archiwum
        check("zaszyfrowane (brak jawnego tekstu)", !((try? Data(contentsOf: v.url))?.range(of: Data("male dane".utf8)) != nil))
        let v2 = Vault(dir: d.appendingPathComponent("v"))
        check("ponowne wczytanie indeksu", v2.contains("A") && v2.contains("B") && v2.title("B") == "Komiks B" && v2.ext("A") == "cbz")
        // strony → ZIP
        let imgs = (0..<3).map { i -> URL in let u = d.appendingPathComponent("p\(i).jpg"); try? Data(repeating: UInt8(i + 1), count: 5000).write(to: u); return u }
        check("strony jako ZIP", v2.addPages(id: "C", title: "Komiks C", pages: imgs))
        let zout = d.appendingPathComponent("c.zip")
        check("ZIP odczytany i poprawny", v2.extract(id: "C", to: zout) && ((try? Data(contentsOf: zout))?.prefix(2) == Data("PK".utf8)))
        // usuwanie i kompaktowanie
        v2.remove(["A"]); let before = v2.fileSize; v2.compact()
        check("usunięcie + kompaktowanie", !v2.contains("A") && v2.fileSize < before && v2.contains("B") && v2.contains("C"))
        let out2 = d.appendingPathComponent("c2.zip")
        check("dane po kompaktowaniu", v2.extract(id: "C", to: out2) && (try? Data(contentsOf: out2)) == (try? Data(contentsOf: zout)))
        // awaria: urwany ogon
        if let fh = try? FileHandle(forUpdating: v2.url) { _ = try? fh.seekToEnd(); try? fh.write(contentsOf: Data("TMR1".utf8) + Data([200, 0, 0, 0, 1, 2, 3])); try? fh.close() }
        let v3 = Vault(dir: d.appendingPathComponent("v"))
        check("urwany rekord obcięty, reszta cała", v3.contains("B") && v3.contains("C") && v3.count == 2)
        // zły klucz
        try? Data(repeating: 7, count: 32).write(to: v3.keyURL)
        let v4 = Vault(dir: d.appendingPathComponent("v"))
        check("zły klucz: nic nie odczytuje", v4.count == 0)
    }
}
