import SwiftUI
import Translation
import ComicKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum PageStatus: Equatable { case waiting, working, done, failed(String) }

struct Page: Identifiable {
    let id = UUID()
    let url: URL
    var result: CGImage?
    var resultImage: NSImage?
    var status: PageStatus = .waiting
    var bubbles = 0
    var items: [Bubble] = []
    var colored = false
    var name: String { url.lastPathComponent }
}

final class Job {
    let texts: [String]
    private var cont: CheckedContinuation<[String], Error>?
    init(texts: [String], cont: CheckedContinuation<[String], Error>) { self.texts = texts; self.cont = cont }
    func finish(_ r: Result<[String], Error>) { guard let c = cont else { return }; cont = nil; c.resume(with: r) }
}

struct AppleTimeout: LocalizedError {
    var errorDescription: String? { "Sesja tłumaczenia Apple nie odpowiada (sprawdź, czy pakiety językowe są pobrane i okno aplikacji jest widoczne)." }
}

/// Próbuje najpierw Apple; przy błędzie lub braku odpowiedzi przełącza się na Google i dalej już go używa.
final class FallbackTranslator: TextTranslator {
    let primary: TextTranslator, secondary: TextTranslator
    var usingSecondary = false
    var onFallback: (String) -> Void
    init(primary: TextTranslator, secondary: TextTranslator, onFallback: @escaping (String) -> Void) {
        self.primary = primary; self.secondary = secondary; self.onFallback = onFallback
    }
    func translate(_ texts: [String]) async throws -> [String] {
        if !usingSecondary {
            do {
                let r = try await primary.translate(texts)
                // brak jakiegokolwiek tłumaczenia = cicha porażka
                let same = zip(texts, r).filter { $0 == $1 }.count
                if texts.count >= 4, same == texts.count { throw URLError(.cannotParseResponse) }
                return r
            } catch {
                usingSecondary = true
                onFallback(error.localizedDescription)
            }
        }
        return try await secondary.translate(texts)
    }
}

/// Pomost: TextTranslator, którego praca wykonuje się w sesji `translationTask` (okno SwiftUI).
final class BridgeTranslator: TextTranslator {
    let submit: ([String]) async throws -> [String]
    init(_ submit: @escaping ([String]) async throws -> [String]) { self.submit = submit }
    func translate(_ texts: [String]) async throws -> [String] { try await submit(texts) }
}

let languageNames: [(code: String, name: String)] = [
    ("auto", "Wykryj automatycznie"), ("en", "Angielski"), ("ja", "Japoński"), ("ko", "Koreański"), ("zh", "Chiński"),
    ("de", "Niemiecki"), ("fr", "Francuski"), ("es", "Hiszpański"),
]
let targetNames: [(code: String, name: String)] = [("pl", "Polski"), ("en", "Angielski")]

@MainActor @Observable
final class AppModel {
    var pages: [Page] = []
    var selection: UUID?
    var source = UserDefaults.standard.string(forKey: "app.source") ?? "en" { didSet { updateConfig(); UserDefaults.standard.set(source, forKey: "app.source") } }
    var target = UserDefaults.standard.string(forKey: "app.target") ?? "pl" { didSet { updateConfig(); UserDefaults.standard.set(target, forKey: "app.target") } }
    enum Engine: String, CaseIterable, Identifiable { case apple = "Apple", google = "Google", ai = "AI (lokalny)"; var id: String { rawValue } }
    var eng: Engine = Engine(rawValue: UserDefaults.standard.string(forKey: "app.engine2") ?? "") ?? .apple { didSet { UserDefaults.standard.set(eng.rawValue, forKey: "app.engine2") } }
    var useApple: Bool { get { eng == .apple } set { eng = newValue ? .apple : .google } }
    var fastOCR = UserDefaults.standard.bool(forKey: "app.fastOCR") { didSet { UserDefaults.standard.set(fastOCR, forKey: "app.fastOCR") } }
    var aiFixOCR = UserDefaults.standard.bool(forKey: "app.aiFixOCR") { didSet { UserDefaults.standard.set(aiFixOCR, forKey: "app.aiFixOCR") } }
    let enhance = false   // poprawa jakości usunięta
    var colorize = UserDefaults.standard.bool(forKey: "app.colorize") { didSet { UserDefaults.standard.set(colorize, forKey: "app.colorize") } }
    var colorGain = UserDefaults.standard.object(forKey: "app.colorGain") as? Double ?? 1.8 { didSet { UserDefaults.standard.set(colorGain, forKey: "app.colorGain") } }
    var llm = LocalLLM.model { didSet { LocalLLM.model = llm } }
    var running = false
    var progress = 0.0
    var status = "Przeciągnij skany lub folder do okna."
    var config: TranslationSession.Configuration?
    var showURLSheet = false
    var downloading = false
    let intro = IntroModel()
    var downloadedFolder: URL?
    var extractedDirs: [URL] = []
    @ObservationIgnored var vaultBusy: Set<String> = []
    var vaultTick = 0                      // zmienia się po dopisaniu komiksu do archiwum (odświeża galerię)
    var operation: Operation?
    func beginOp(_ k: Operation.Kind, _ title: String) { operation = Operation(kind: k, title: title) }
    func endOp(_ detail: String, failed: Bool = false) {
        guard var o = operation else { return }
        o.done = true; o.detail = detail; o.failed = failed; operation = o
        let id = o.id
        Task { try? await Task.sleep(nanoseconds: 1_800_000_000); if operation?.id == id { operation = nil } }
    }
    var sourceTitle = ""
    var sourcePath: String?
    var sourceURL: String?
    private var historyTask: Task<Void, Never>?
    @ObservationIgnored var onLoaded: (() -> Void)?
    var chapterTitle: String?
    var lastZip: URL?

    @ObservationIgnored let jobStream: AsyncStream<Job>
    @ObservationIgnored let jobCont: AsyncStream<Job>.Continuation
    @ObservationIgnored var engine: ComicTranslator?
    @ObservationIgnored var engineKey = ""
    @ObservationIgnored var originals: [UUID: NSImage] = [:]
    @ObservationIgnored var thumbs: [UUID: NSImage] = [:]

    init() {
        (jobStream, jobCont) = AsyncStream.makeStream(of: Job.self)
        updateConfig()
        let wl = source; Task.detached(priority: .utility) { OCR.warmUp(language: wl) }   // pierwsze użycie modelu OCR kompiluje go (długo)
        SecureWorkspace.cleanupLeftovers()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            Task { await Upscaler.shared.stop() }
            LocalLLM.shutdown()
            SecureWorkspace.shared.destroy()    // wyrzuć RAM-dysk z pobranymi stronami
        }
    }

    var current: Page? { pages.first { $0.id == selection } }

    func updateConfig() {
        config = .init(source: source == "auto" ? nil : Locale.Language(identifier: source), target: Locale.Language(identifier: target))
    }

    func submit(_ texts: [String]) async throws -> [String] {
        status = "Czekam na sesję tłumaczenia Apple…"
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<[String], Error>) in
            let job = Job(texts: texts, cont: c)
            jobCont.yield(job)
            Task { try? await Task.sleep(nanoseconds: 45_000_000_000); job.finish(.failure(AppleTimeout())) }
        }
    }

    // MARK: pliki
    static let exts: Set<String> = ["jpg", "jpeg", "png", "webp", "bmp", "heic", "tiff", "tif", "gif"]

    /// Komiksy (CBZ/CBR/CB7/ZIP/RAR/7z/EPUB/PDF) – rozpakowanie wyłącznie do RAM-dysku.
    func addBooks(_ books: [URL]) { Task { await loadBooks(books) } }
    func loadBooks(_ books: [URL]) async {
        beginOp(.opening, books.count == 1 ? "Otwieram \(books[0].lastPathComponent)" : "Otwieram \(books.count) plików")
        defer { if operation?.done == false { endOp(pages.isEmpty ? "Nie udało się otworzyć" : "Wczytano \(pages.count) stron", failed: pages.isEmpty) } }
        do {
            for b in books {
                status = "Rozpakowuję \(b.lastPathComponent) do RAM-dysku…"
                let r: [URL]? = await Task.detached(priority: .userInitiated) {
                    guard let dir = SecureWorkspace.shared.makeFolder() else { return nil }
                    let files = ComicBook.extract(b, into: dir)
                    if files == nil { try? FileManager.default.removeItem(at: dir) }
                    return files
                }.value
                guard let files = r else { status = "Nie udało się wczytać \(b.lastPathComponent) (zaszyfrowany, uszkodzony albo brak miejsca na RAM-dysku)."; continue }
                let known = Set(pages.map(\.url))
                pages += files.filter { !known.contains($0) }.map { Page(url: $0) }
                extractedDirs.append(files[0].deletingLastPathComponent())
                if selection == nil { selection = pages.first?.id }
                status = "Wczytano \(pages.count) stron z \(b.lastPathComponent)."
            }
        }
    }

    func add(urls: [URL]) {
        var found: [URL] = []
        var books: [URL] = []
        for u in urls {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
            if isDir.boolValue {
                let items = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []
                found += items.filter { Self.exts.contains($0.pathExtension.lowercased()) }
                books += items.filter { ComicBook.isBook($0) }
            } else if Self.exts.contains(u.pathExtension.lowercased()) { found.append(u) }
            else if ComicBook.isBook(u) { books.append(u) }
        }
        if urls.count == 1, pages.isEmpty {
            sourcePath = urls[0].path
            sourceTitle = urls[0].deletingPathExtension().lastPathComponent
        } else if pages.isEmpty, let f = urls.first { sourceTitle = f.deletingPathExtension().lastPathComponent; sourcePath = f.path }
        if !books.isEmpty { books.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }; addBooks(books) }
        found.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let known = Set(pages.map(\.url))
        pages += found.filter { !known.contains($0) }.map { Page(url: $0) }
        if selection == nil { selection = pages.first?.id }
        status = "Wczytano \(pages.count) stron."
        if !found.isEmpty && books.isEmpty { beginOp(.opening, "Otwieram skany"); endOp("Wczytano \(pages.count) stron") }
    }

    /// Kopiuje wczytany komiks do zaszyfrowanego archiwum (w tle). Pojedynczy plik-książka idzie bez zmian, reszta jako ZIP stron.
    func archiveToVault(key: String) {
        guard !key.isEmpty, !pages.isEmpty, !Vault.shared.contains(key), !vaultBusy.contains(key) else { return }
        vaultBusy.insert(key)
        let title = sourceTitle.isEmpty ? "Komiks" : sourceTitle
        let urls = pages.map(\.url)
        let single: URL? = {
            guard extractedDirs.count == 1, let p = sourcePath else { return nil }
            var isDir: ObjCBool = false
            let u = URL(fileURLWithPath: p)
            return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && !isDir.boolValue && ComicBook.isBook(u) ? u : nil
        }()
        Task.detached(priority: .utility) { [weak self] in
            let ok = single.map { Vault.shared.addFile(id: key, title: title, file: $0) } ?? Vault.shared.addPages(id: key, title: title, pages: urls)
            await MainActor.run { self?.vaultBusy.remove(key); if ok { self?.vaultTick += 1 } }
        }
    }

    /// Wpis do historii (tytuł, numer strony, ścieżka lub adres URL – bez treści stron); z opóźnieniem, by nie zapisywać stanów pośrednich.
    func scheduleHistory() {
        historyTask?.cancel()
        historyTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, !downloading, !pages.isEmpty else { return }
            let key = ReaderModel.key(pages, title: sourceTitle)
            let saved = UserDefaults.standard.object(forKey: key) as? Int ?? 0
            Library.shared.touch(key: key, title: sourceTitle, page: saved, count: pages.count, path: sourcePath, url: sourceURL)
            let info: (isText: Bool, title: String?, author: String?)? = sourcePath.flatMap { FileManager.default.fileExists(atPath: $0) ? ComicBook.textInfo(URL(fileURLWithPath: $0)) : nil }
            if info?.isText == true || (info == nil && ComicBook.docExts.contains(Vault.shared.ext(key) ?? "")) {       // dokument tekstowy: okładka typograficzna
                Library.shared.writeTypographicCover(key: key, title: info?.title ?? sourceTitle, author: info?.author)
            } else if let f = pages.first {
                Library.shared.ensureCover(key: key, from: f.url)
                if let cg = Library.shared.cover(key), isBlankLikePage(cg) { Library.shared.writeTypographicCover(key: key, title: sourceTitle) }   // biała strona tekstu zamiast okładki
            }
            archiveToVault(key: key)
            onLoaded?()
        }
    }

    func clear() {
        ReaderModel.keyOverride = nil
        pages = []; selection = nil; originals = [:]; thumbs = [:]; progress = 0
        sourceTitle = ""; sourcePath = nil; sourceURL = nil
        for d in extractedDirs { try? FileManager.default.removeItem(at: d) }; extractedDirs = []
        if let d = downloadedFolder { try? FileManager.default.removeItem(at: d); downloadedFolder = nil }   // wyczyść RAM
    }

    func original(_ p: Page) -> NSImage? {
        if let i = originals[p.id] { return i }
        // tylko pierwsza klatka przez ImageIO (animowane GIF/WebP/APNG nie wczytują wszystkich klatek ani nie animują się w widoku), rozmiar do 3600 px
        guard let src = CGImageSourceCreateWithURL(p.url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 3600,
                                                                   kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else {
            let i = NSImage(contentsOf: p.url); originals[p.id] = i; return i
        }
        let i = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)); originals[p.id] = i; return i
    }

    func thumb(_ p: Page) -> NSImage? {
        if let i = thumbs[p.id] { return i }
        guard let s = CGImageSourceCreateWithURL(p.url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(s, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 160,
                kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let i = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        thumbs[p.id] = i; return i
    }

    /// Przerysowuje stronę z poprawionymi tekstami dymków (z oryginału, tylko w pamięci).
    func rerender(id: UUID, bubbles: [Bubble]) {
        guard let i = pages.firstIndex(where: { $0.id == id }),
              let img = ComicTranslator.load(pages[i].url),
              let out = Renderer.render(img, bubbles: bubbles) else { return }
        pages[i].items = bubbles
        pages[i].colored = false
        pages[i].result = out
        pages[i].resultImage = NSImage(cgImage: out, size: NSSize(width: out.width, height: out.height))
        pages[i].status = .done
    }

    /// Koloruje już przetłumaczone strony (gdy przełącznik włączono po tłumaczeniu).
    func colorizeDone() async {
        guard !running else { return }
        guard Upscaler.colorizer.available else { status = "Kolorowanie niedostępne (brak modelu lub Pythona)."; return }
        let todo = pages.filter { $0.status == .done && !$0.colored && $0.result != nil }.map(\.id)
        guard !todo.isEmpty, let dir = await Task.detached(operation: { SecureWorkspace.shared.makeFolder() }).value else { return }
        running = true; progress = 0
        for (n, id) in todo.enumerated() {
            guard let i = pages.firstIndex(where: { $0.id == id }), let img = pages[i].result else { continue }
            status = "Koloruję \(pages[i].name) (\(n + 1)/\(todo.count))… (pierwsza strona ok. 30 s)"
            let tmp = dir.appendingPathComponent(UUID().uuidString + ".png")
            ComicTranslator.save(img, to: tmp)
            let col = await Upscaler.colorizer.enhance(tmp, into: dir, extra: String(colorGain))
            try? FileManager.default.removeItem(at: tmp)
            if let col, let ci = ComicTranslator.load(col), let j = pages.firstIndex(where: { $0.id == id }) {
                pages[j].result = ci; pages[j].colored = true
                pages[j].resultImage = NSImage(cgImage: ci, size: NSSize(width: ci.width, height: ci.height))
            } else { status = "Kolorowanie nie powiodło się (proces Pythona nie odpowiada)."; break }
            progress = Double(n + 1) / Double(todo.count)
        }
        running = false
        if !status.hasPrefix("Kolorowanie nie") { status = "Pokolorowano \(todo.count) stron." }
    }

    // MARK: tłumaczenie
    func ensureEngine() -> ComicTranslator {
        let key = "\(source)-\(target)-\(eng.rawValue)"
        if let e = engine, key == engineKey { return e }
        let e = ComicTranslator(source: source, target: target, log: { [weak self] m in
            Task { @MainActor in self?.status = m }
        })
        let google = GoogleFreeTranslator(from: source, to: target)
        let t: TextTranslator
        switch eng {
        case .ai: t = LocalLLMTranslator(from: source, to: target, fallback: google)
        case .google: t = google
        case .apple:
            t = FallbackTranslator(primary: BridgeTranslator { [weak self] t in try await self!.submit(t) },
                                   secondary: google) { [weak self] why in
                Task { @MainActor in self?.status = "Apple Translation zawiodło (\(why)) – używam Google." }
            }
        }
        e.translator = t
        engine = e; engineKey = key
        return e
    }

    func translate(ids: [UUID]) async {
        guard !running, !ids.isEmpty else { return }
        running = true; progress = 0
        let engine = ensureEngine()
        engine.fastOCR = fastOCR
        let lang = LangMap.name(source)
        engine.ocrFixer = aiFixOCR ? { texts in
            await LLMGate.shared.enter()
            defer { Task { await LLMGate.shared.leave() } }
            return (try? await LocalLLM.fixOCR(texts, language: lang)) ?? texts
        } : nil
        // OCR + tłumaczenie + rysowanie kilku stron równolegle (3 naraz)
        var hqDir: URL?
        if enhance {
            if Upscaler.shared.available { hqDir = await Task.detached { SecureWorkspace.shared.makeFolder() }.value }
            else { status = "Poprawa jakości niedostępna (brak modelu lub Pythona) – pomijam." }
        }
        var colDir: URL?
        if colorize {
            if Upscaler.colorizer.available { colDir = await Task.detached { SecureWorkspace.shared.makeFolder() }.value }
            else { status = "Kolorowanie niedostępne (brak modelu lub Pythona) – pomijam." }
        }
        let hq = hqDir, cd = colDir, gain = colorGain
        let items: [(UUID, URL)] = ids.compactMap { id in pages.first { $0.id == id }.map { (id, $0.url) } }
        typealias Out = (UUID, Result<(CGImage, [Bubble]), Error>)
        func work(_ id: UUID, _ url: URL) -> @Sendable () async -> Out {
            return {
                do {
                    var src = url
                    if let dir = hq, Self.maxSide(url) < 2200, let hq = await Upscaler.shared.enhance(url, into: dir) { src = hq }
                    guard let img = ComicTranslator.load(src) else { throw URLError(.cannotDecodeContentData) }
                    var (out, bubbles) = try await engine.translate(img)
                    if let cd {   // kolor: z wyniku (po tłumaczeniu), jasność/kreska zostają z obrazu
                        let tmp = cd.appendingPathComponent(UUID().uuidString + ".png")
                        ComicTranslator.save(out, to: tmp)
                        if let col = await Upscaler.colorizer.enhance(tmp, into: cd, extra: String(gain)), let ci = ComicTranslator.load(col) { out = ci }
                        try? FileManager.default.removeItem(at: tmp)
                    }
                    return (id, .success((out, bubbles)))
                } catch { return (id, .failure(error)) }
            }
        }
        var finished = 0
        await withTaskGroup(of: Out.self) { group in
            var iter = items.makeIterator()
            var active = 0
            @MainActor func launch(_ g: inout TaskGroup<Out>) {
                guard let (id, url) = iter.next() else { return }
                if let i = pages.firstIndex(where: { $0.id == id }) { pages[i].status = .working; status = "Tłumaczę \(pages[i].name) (\(finished + 1)/\(items.count))…" }
                g.addTask(operation: work(id, url)); active += 1
            }
            for _ in 0..<min(3, items.count) { launch(&group) }
            while let (id, res) = await group.next() {
                active -= 1; finished += 1
                if let i = pages.firstIndex(where: { $0.id == id }) {
                    switch res {
                    case .success(let (out, bubbles)):
                        pages[i].colored = cd != nil
                        pages[i].result = out
                        pages[i].resultImage = NSImage(cgImage: out, size: NSSize(width: out.width, height: out.height))
                        pages[i].bubbles = bubbles.count
                        pages[i].items = bubbles
                        pages[i].status = .done
                    case .failure(let e): pages[i].status = .failed(e.localizedDescription)
                    }
                }
                progress = Double(finished) / Double(items.count)
                launch(&group)
            }
        }
        running = false
        let ok = pages.filter { $0.status == .done }.count
        var via = eng == .ai ? "AI lokalne" : "Google"
        if let f = engine.translator as? FallbackTranslator { via = f.usingSecondary ? "Google – Apple zawiodło" : "Apple" }
        status = "Gotowe: \(ok)/\(pages.count) stron przetłumaczonych (\(via))."
    }

    nonisolated static func maxSide(_ url: URL) -> Int {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return 0 }
        return max(w, h)
    }

    // MARK: pobieranie z URL
    func download(urlString: String, translateAfter: Bool, forceWeb: Bool = false,
                  archiveAfter: Bool = false, openIn: OpenTarget = .none, saveOriginalZip: Bool = false) async {
        var t = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains("://") { t = "https://" + t }
        guard let url = URL(string: t), url.host != nil else { status = "Nieprawidłowy adres URL."; return }
        guard !downloading, !running else { return }
        downloading = true; progress = 0
        beginOp(.downloading, "Pobieram komiks")
        status = "Przygotowuję RAM-dysk…"
        guard let dir = await Task.detached(priority: .userInitiated, operation: { SecureWorkspace.shared.makeFolder() }).value else {
            status = "Nie udało się utworzyć RAM-dysku – pobieranie przerwane (nic nie jest zapisywane na dysku)."
            downloading = false; endOp("Brak RAM-dysku", failed: true); intro.cancel(); return
        }
        clear()                                   // poprzedni komiks znika, strony pojawiają się na bieżąco
        if IntroModel.enabled, UserDefaults.standard.object(forKey: "app.autoReader") as? Bool ?? true { intro.begin() }
        downloadedFolder = dir
        do {
            let dl = ComicDownloader()
            var live: [(Int, Page)] = []
            var finished = false
            dl.onPreview = { [weak self] i, url in
                Task { @MainActor in
                    guard let self, !finished else { return }
                    if ProcessInfo.processInfo.environment["COMIC_PRINT"] != nil { print("PREVIEW", i, "strony:", live.count + 1, "pobieranie trwa:", self.downloading); fflush(stdout) }
                    live.append((i, Page(url: url))); live.sort { $0.0 < $1.0 }
                    self.intro.push(url)
                    self.pages = live.map(\.1)
                    if self.selection == nil { self.selection = self.pages.first?.id }
                }
            }
            let files = try await dl.fetch(url, into: dir, forceWeb: forceWeb) { [weak self] p, m in
                Task { @MainActor in self?.progress = p; self?.status = m }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)       // dokończ ewentualne podglądy w kolejce
            finished = true
            pages = []; selection = nil; originals = [:]; thumbs = [:]
            chapterTitle = dl.pageTitle
            add(urls: [dir])
            sourceTitle = dl.pageTitle ?? "Komiks z sieci"; sourcePath = nil; sourceURL = url.absoluteString
            status = "Pobrano \(files.count) stron (tylko w RAM-dysku)."
            downloading = false
            endOp("Pobrano \(files.count) stron")
            if intro.active { for p in IntroModel.sample(pages).dropFirst(intro.urls.count) { intro.push(p.url) } }   // uzupełnij kartki o strony, których nie było w podglądzie
            intro.finish()
            if saveOriginalZip { _ = await archive(open: .none, originals: true) }
            if translateAfter { await translate(ids: pages.map(\.id)) }
            if archiveAfter, translateAfter { _ = await archive(open: openIn) }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            status = "Błąd pobierania: \(error.localizedDescription)"
            downloading = false
            endOp("Błąd pobierania", failed: true)
            intro.cancel()
        }
    }

    // MARK: archiwizacja (Archiwum) i podgląd (Migawka)
    enum OpenTarget { case none, archiwum, migawka }
    static let archiwumID = "pl.local.archiwum", migawkaID = "local.przegladarka.zdjec"

    static var zipFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Komiksy PL", isDirectory: true)
    }

    func openFile(_ url: URL, bundleID: String) {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            status = "Nie znaleziono aplikacji (\(bundleID)) – pokazuję plik w Finderze."
        }
    }

    /// Zapisuje przetłumaczone strony jako ZIP (silnik Archiwum) w ~/Documents/Komiksy PL.
    @discardableResult
    func archive(open target: OpenTarget, password: String? = nil, originals: Bool = false) async -> URL? {
        let done = originals ? pages : pages.filter { $0.result != nil }
        guard !done.isEmpty else { status = originals ? "Brak stron do zapisania." : "Najpierw przetłumacz strony."; return nil }
        let base = ArchiveTools.sanitize(chapterTitle ?? downloadedFolder?.lastPathComponent ?? "Komiks")
        let zip = Self.zipFolder.appendingPathComponent("\(base.isEmpty ? "Komiks" : base) (\(originals ? "oryginał" : "PL")).zip")
        status = "Archiwizuję \(done.count) stron…"
        beginOp(.saving, "Zapisuję ZIP")
        let images: [CGImage] = originals ? [] : done.map { $0.result! }
        let sources = done.map(\.url)
        guard let tmp = await Task.detached(operation: { SecureWorkspace.shared.makeFolder() }).value else {
            status = "Nie udało się utworzyć RAM-dysku – archiwizacja przerwana."; endOp("Brak RAM-dysku", failed: true); return nil
        }
        do {
            let engine = try await Task.detached { () throws -> String in
                defer { try? FileManager.default.removeItem(at: tmp) }
                var files: [URL] = []
                if originals {   // oryginalne pliki bez zmian, tylko z numeracją
                    for (i, u) in sources.enumerated() {
                        let f = tmp.appendingPathComponent(String(format: "%03d.%@", i + 1, u.pathExtension.lowercased()))
                        try FileManager.default.copyItem(at: u, to: f); files.append(f)
                    }
                } else {
                    for (i, img) in images.enumerated() {
                        let f = tmp.appendingPathComponent(String(format: "%03d.jpg", i + 1))
                        ComicTranslator.saveJPEG(img, to: f); files.append(f)
                    }
                }
                return try ArchiveTools.makeZip(files: files, to: zip, password: password)
            }.value
            lastZip = zip
            let mb = (try? zip.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map { Double($0) / 1_048_576 } ?? 0
            status = String(format: "Zapisano ZIP (%@, %.1f MB): %@", engine, mb, zip.lastPathComponent)
            endOp(String(format: "%@ · %.1f MB", zip.lastPathComponent, mb))
            switch target {
            case .none: break
            case .archiwum: openFile(zip, bundleID: Self.archiwumID)
            case .migawka: openFile(zip, bundleID: Self.migawkaID)
            }
            return zip
        } catch {
            status = error.localizedDescription
            endOp("Nie udało się zapisać", failed: true)
            return nil
        }
    }

    // MARK: zapis
    func saveCurrent() {
        guard let p = current, let r = p.result else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = p.url.deletingPathExtension().lastPathComponent + "_pl.png"
        panel.allowedContentTypes = [.png]
        if panel.runModal() == .OK, let u = panel.url { beginOp(.saving, "Zapisuję stronę"); ComicTranslator.save(r, to: u); status = "Zapisano \(u.lastPathComponent)"; endOp(u.lastPathComponent) }
    }

    enum ExportFormat: String, CaseIterable { case pdf = "PDF", cbz = "CBZ", epub = "EPUB", jpg = "JPEG", png = "PNG"
        var ext: String { self == .jpg ? "jpg" : rawValue.lowercased() } }

    /// Eksport do pliku wybranego przez użytkownika: PDF, CBZ, EPUB (jeden plik) albo JPEG/PNG (folder). Strony bez tłumaczenia – oryginały.
    func export(_ fmt: ExportFormat, to preset: URL? = nil) async {
        let items = pages.compactMap { p -> (CGImage?, URL)? in (p.result, p.url) }
        guard !items.isEmpty else { status = "Brak stron do zapisania."; return }
        let base = ArchiveTools.sanitize(chapterTitle ?? downloadedFolder?.lastPathComponent ?? "Komiks")
        var dest: URL
        if let preset { dest = preset }
        else if fmt == .jpg || fmt == .png {
            let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
            panel.prompt = "Zapisz tutaj"
            guard panel.runModal() == .OK, let d = panel.url else { return }
            dest = d
        } else {
            let panel = NSSavePanel(); panel.nameFieldStringValue = "\(base.isEmpty ? "Komiks" : base).\(fmt.ext)"
            panel.allowedContentTypes = [UTType(filenameExtension: fmt.ext)].compactMap { $0 }
            guard panel.runModal() == .OK, let d = panel.url else { return }
            dest = d
        }
        status = "Zapisuję \(fmt.rawValue)…"
        beginOp(.saving, "Zapisuję \(fmt.rawValue)")
        let out = dest
        let result: String? = await Task.detached(priority: .userInitiated) { () -> String? in
            func image(_ it: (CGImage?, URL)) -> CGImage? { it.0 ?? ComicTranslator.load(it.1) }
            switch fmt {
            case .pdf:
                let doc = PDFDocument()
                for it in items { if let c = image(it) { if let pg = PDFPage(image: NSImage(cgImage: c, size: NSSize(width: c.width, height: c.height))) { doc.insert(pg, at: doc.pageCount) } } }
                return doc.write(to: out) ? nil : "nie udało się zapisać PDF"
            case .jpg, .png:
                for (i, it) in items.enumerated() {
                    guard let c = image(it) else { continue }
                    let f = out.appendingPathComponent(String(format: "%03d.%@", i + 1, fmt.ext))
                    if fmt == .jpg { ComicTranslator.saveJPEG(c, to: f) } else { ComicTranslator.save(c, to: f) }
                }
                return nil
            case .cbz, .epub:
                guard let tmp = SecureWorkspace.shared.makeFolder() else { return "brak RAM-dysku" }
                defer { try? FileManager.default.removeItem(at: tmp) }
                let fm = FileManager.default
                let imgDir = fmt == .epub ? tmp.appendingPathComponent("OEBPS/images") : tmp
                try? fm.createDirectory(at: imgDir, withIntermediateDirectories: true)
                var names: [String] = []
                for (i, it) in items.enumerated() {
                    guard let c = image(it) else { continue }
                    let n = String(format: "%03d.jpg", i + 1); names.append(n)
                    ComicTranslator.saveJPEG(c, to: imgDir.appendingPathComponent(n))
                }
                try? fm.removeItem(at: out)
                if fmt == .cbz {
                    let zip = tmp.appendingPathComponent("book.zip")
                    guard (try? ArchiveTools.makeZip(files: names.map { imgDir.appendingPathComponent($0) }, to: zip)) != nil else { return "nie udało się spakować" }
                    do { try fm.copyItem(at: zip, to: out) } catch { return error.localizedDescription }
                    return nil
                }
                // EPUB: układ stały (jedna strona = jeden plik xhtml), mimetype pierwszy i bez kompresji
                try? "application/epub+zip".write(to: tmp.appendingPathComponent("mimetype"), atomically: true, encoding: .ascii)
                try? fm.createDirectory(at: tmp.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
                try? """
                <?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
                """.write(to: tmp.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)
                var manifest = "", spine = ""
                for (i, n) in names.enumerated() {
                    let id = "p\(i + 1)"
                    try? "<?xml version=\"1.0\" encoding=\"utf-8\"?><html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>\(i + 1)</title><style>body{margin:0}img{width:100%;height:auto}</style></head><body><img src=\"images/\(n)\" alt=\"\"/></body></html>"
                        .write(to: tmp.appendingPathComponent("OEBPS/\(id).xhtml"), atomically: true, encoding: .utf8)
                    manifest += "<item id=\"\(id)\" href=\"\(id).xhtml\" media-type=\"application/xhtml+xml\"/><item id=\"i\(i + 1)\" href=\"images/\(n)\" media-type=\"image/jpeg\"/>"
                    spine += "<itemref idref=\"\(id)\"/>"
                }
                try? """
                <?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">\(UUID().uuidString)</dc:identifier><dc:title>\(base)</dc:title><dc:language>pl</dc:language><meta property="rendition:layout" xmlns:r="http://www.idpf.org/2013/rendition">pre-paginated</meta></metadata><manifest>\(manifest)</manifest><spine>\(spine)</spine></package>
                """.write(to: tmp.appendingPathComponent("OEBPS/content.opf"), atomically: true, encoding: .utf8)
                for args in [["-X0", out.path, "mimetype"], ["-Xr9", out.path, "META-INF", "OEBPS"]] {
                    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.arguments = ["-q"] + args
                    p.currentDirectoryURL = tmp; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                    do { try p.run() } catch { return "brak /usr/bin/zip" }
                    p.waitUntilExit()
                    if p.terminationStatus != 0 { return "zip zwrócił błąd" }
                }
                return nil
            }
        }.value
        status = result.map { "Nie udało się zapisać: \($0)." } ?? "Zapisano \(fmt.rawValue): \(out.lastPathComponent)."
        endOp(result == nil ? out.lastPathComponent : "Nie udało się zapisać", failed: result != nil)
    }

    func saveAll() {
        let done = pages.filter { $0.result != nil }
        guard !done.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Zapisz tutaj"
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        beginOp(.saving, "Zapisuję \(done.count) stron")
        for p in done {
            ComicTranslator.save(p.result!, to: dir.appendingPathComponent(p.url.deletingPathExtension().lastPathComponent + "_pl.png"))
        }
        status = "Zapisano \(done.count) plików do \(dir.lastPathComponent)"
        endOp("\(done.count) plików → \(dir.lastPathComponent)")
    }
}
