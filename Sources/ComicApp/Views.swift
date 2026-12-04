import SwiftUI
import SceneKit
import Translation
import UniformTypeIdentifiers
import ComicKit

extension View {
    @ViewBuilder func glassCapsule() -> some View {
        if #available(macOS 26.0, *) { self.glassEffect(.regular, in: .capsule) }
        else { self.background(.ultraThinMaterial, in: Capsule()) }
    }
}

/// Zamknięcie ostatniego okna kończy program (razem z czyszczeniem RAM-dysku i procesów pomocniczych).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct ComicApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var reader = ReaderModel()
    @State private var guardian = SessionGuard()
    var body: some Scene {
        WindowGroup("Comic Reader") {
            ContentView().environment(model).environment(reader).environment(guardian).frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1280, height: 820)
        .commands { CommandGroup(replacing: .appInfo) { AboutMenuButton() } }
        Window("O programie Comic Reader", id: "about") { AboutView() }
            .windowResizability(.contentSize).windowStyle(.hiddenTitleBar)
    }
}

struct AboutMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Button("O programie Comic Reader") { openWindow(id: "about") } }
}

struct AboutView: View {
    @State private var shown = false
    var version: String {
        let i = Bundle.main.infoDictionary
        return "Wersja \(i?["CFBundleShortVersionString"] as? String ?? "1.0") (\(i?["CFBundleVersion"] as? String ?? "1"))"
    }
    var logo: NSImage? { Bundle.main.url(forResource: "Logo", withExtension: "png").flatMap { NSImage(contentsOf: $0) } }
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                .scaleEffect(shown ? 1 : 0.6).opacity(shown ? 1 : 0)
            Text("Comic Reader").font(.system(size: 26, weight: .bold, design: .rounded))
            Text(version).font(.callout).foregroundStyle(.secondary)
            Text("Czytnik i tłumacz komiksów – lokalnie, w RAM-dysku.").font(.callout).multilineTextAlignment(.center)
            if let l = logo {
                Image(nsImage: l).renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 210).foregroundStyle(.primary).padding(.top, 8)
                    .opacity(shown ? 0.9 : 0)
            }
            Text("Autor: TM Studio · © 2026").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 36).padding(.vertical, 28).frame(width: 340)
        .background(.ultraThinMaterial)
        .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { shown = true } }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) var model
    @Environment(ReaderModel.self) var reader
    @Environment(SessionGuard.self) var guardian
    @State private var importing = false
    @State private var editing = false
    @State private var targeted = false
    @AppStorage("app.autoReader") private var autoReader = true
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            Group {
                if reader.active { ReaderView().transition(.opacity.combined(with: .scale(scale: 0.985))) }
                else { Detail().transition(.opacity.combined(with: .scale(scale: 1.01))) }
            }
            .animation(.snappy(duration: 0.3), value: reader.active)
            .ignoresSafeArea(.container, edges: reader.active && reader.fullscreen ? .top : [])   // pełny ekran: czytnik zajmuje całą wysokość (po ukrytym pasku narzędzi nie zostaje pas)
            .overlay { CoverFlightView() }
            .overlay { if model.intro.active { LoadIntroView(intro: model.intro).transition(.opacity) } }
            .overlay(alignment: .top) {
                if let op = model.operation {
                    OperationCard(op: op, progress: op.kind == .downloading ? model.progress : nil)
                        .padding(.top, 14).transition(.move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.9)))
                }
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: model.operation?.id)
            .safeAreaInset(edge: .bottom) { if !reader.active { StatusBar().padding(10) } }
        }
        .toolbar(reader.active && reader.fullscreen ? .hidden : .automatic, for: .windowToolbar)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in reader.fullscreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in reader.fullscreen = false }
        .onChange(of: reader.active && reader.fullscreen) { _, immersive in withAnimation(.snappy) { columns = immersive ? .detailOnly : .all } }
        .toolbar {
            ToolbarItemGroup {
                RecentMenu()
                GalleryButton(action: goToGallery)
                Button { Task { var st: String?; let b = Binding<String?>(get: { st }, set: { st = $0; if let t = $0 { model.status = t } }); await importToLibrary(model: model, status: b) } } label: { Label("Dodaj wiele", systemImage: "books.vertical.fill") }
                    .help("Dodaj wiele książek lub komiksów do biblioteki naraz (każdy osobno, bez otwierania)")
                Button { importing = true } label: { Label("Otwórz", systemImage: "folder.badge.plus") }
                    .help("Otwórz skany lub folder")
                Button { model.showURLSheet = true } label: { Label("Z adresu URL", systemImage: "link.badge.plus") }
                    .help("Pobierz komiks z adresu URL (⌘L)").keyboardShortcut("l")
                Picker("Z", selection: $model.source) {
                    ForEach(languageNames, id: \.code) { Text($0.name).tag($0.code) }
                }
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Picker("Na", selection: $model.target) {
                    ForEach(targetNames, id: \.code) { Text($0.name).tag($0.code) }
                }
                Picker("Silnik", selection: $model.eng) {
                    ForEach(AppModel.Engine.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).frame(width: 230)
                if model.eng == .ai {
                    Picker("Model AI", selection: $model.llm) {
                        ForEach(LocalLLM.models, id: \.id) { Text($0.name).tag($0.id) }
                    }.help("Model lokalny używany przez silnik AI i korektę dymków")
                }
                Toggle(isOn: $model.aiFixOCR) { Label("Korekta OCR (AI)", systemImage: "text.badge.checkmark") }
                    .help("Lokalny model poprawia oczywiste błędy odczytu przed tłumaczeniem (wymaga Ollamy; wolniej)")
                Toggle(isOn: $model.colorize) { Label("Koloruj", systemImage: "paintpalette") }
                    .help("Koloruje czarno-białe strony (manga-colorization-v2, lokalnie, tylko w RAM-dysku). Kolory bywają niespójne między stronami; wolniej.")
                Picker("Kolory", selection: $model.colorGain) {
                    Text("Delikatne").tag(1.0); Text("Normalne").tag(1.8); Text("Mocne").tag(2.6); Text("Bardzo mocne").tag(3.5)
                }.pickerStyle(.menu).help("Intensywność kolorów przy kolorowaniu (nowe strony)")
                Toggle(isOn: $model.fastOCR) { Label("Szybki OCR", systemImage: "hare") }
                    .help("Szybszy, ale wyraźnie mniej dokładny odczyt tekstu (słabo radzi sobie z małym tekstem i tekstem na grafice).")
            }
            ToolbarItemGroup {
                Button { if let id = model.selection { Task { await model.translate(ids: [id]) } } } label: {
                    Label("Tłumacz stronę", systemImage: "character.bubble")
                }.disabled(model.running || model.current == nil)
                Button { Task { await model.translate(ids: model.pages.map(\.id)) } } label: {
                    Label("Tłumacz wszystko", systemImage: "wand.and.stars")
                }.disabled(model.running || model.pages.isEmpty)
                Button { editing = true } label: { Label("Edytuj dymki", systemImage: "pencil.and.list.clipboard") }
                    .help("Popraw teksty dymków ręcznie lub lokalnym modelem AI")
                    .disabled(model.current?.items.isEmpty ?? true)
                OpenToggles()
                Button { toggleReader() } label: {
                    Label(reader.active ? "Lista" : "Czytaj", systemImage: reader.active ? "rectangle.split.2x1" : "book")
                }
                    .help("Czytnik z rozkładówką, przewracaniem kartki i autozoomem / powrót do listy (⌘R)")
                    .keyboardShortcut("r").disabled(model.pages.isEmpty)
                Menu {
                    Button("Zapisz ZIP (Archiwum)") { Task { await model.archive(open: .none) } }
                    Button("Zapisz ZIP – oryginały, bez tłumaczenia") { Task { await model.archive(open: .none, originals: true) } }
                        .disabled(model.pages.isEmpty)
                    Button("Zapisz zaszyfrowany ZIP – oryginały (hasło)…") {
                        if let pw = askPassword() { Task { await model.archive(open: .none, password: pw, originals: true) } }
                    }.disabled(model.pages.isEmpty)
                    Button("Zapisz zaszyfrowany ZIP (hasło)…") {
                        if let pw = askPassword() { Task { await model.archive(open: .none, password: pw) } }
                    }
                    Button("Zapisz ZIP i otwórz w Archiwum") { Task { await model.archive(open: .archiwum) } }
                    Button("Zapisz ZIP i otwórz w Migawce") { Task { await model.archive(open: .migawka) } }
                    Divider()
                    Menu("Zapisz jako…") {
                        ForEach(AppModel.ExportFormat.allCases, id: \.self) { f in
                            Button(f.rawValue) { Task { await model.export(f) } }
                        }
                    }.disabled(model.pages.isEmpty)
                    Button("Zapisz stronę…") { model.saveCurrent() }.disabled(model.current?.result == nil)
                    Button("Zapisz wszystkie…") { model.saveAll() }
                } label: { Label("Zapisz / archiwizuj", systemImage: "archivebox") }
            }
        }
        .background { ZStack { GlassBackground(); WindowGlass() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .folder, .pdf, .zip, .archive] + ["cbz", "cbr", "cb7", "cbt", "rar", "7z", "epub", "mobi", "azw", "azw3", "azw4", "prc", "fb2", "doc", "docx", "rtf"].compactMap { UTType(filenameExtension: $0) }, allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { model.add(urls: urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in model.add(urls: urls); return true } isTargeted: { targeted = $0 }
        .overlay { if targeted { DropHighlight().transition(.opacity).allowsHitTesting(false) } }
        .animation(.easeInOut(duration: 0.2), value: targeted)
        // Sesja tłumaczenia Apple (pobranie pakietu językowego pokaże systemowe okno)
        .translationTask(model.config) { session in
            do { try await session.prepareTranslation(); model.status = "Sesja Apple Translation gotowa." }
            catch { model.status = "Apple Translation: \(error.localizedDescription)" }
            for await job in model.jobStream {
                do {
                    let reqs = job.texts.enumerated().map {
                        TranslationSession.Request(sourceText: $1, clientIdentifier: "\($0)")
                    }
                    let res = try await session.translations(from: reqs)
                    var out = job.texts
                    for r in res { if let i = Int(r.clientIdentifier ?? "") { out[i] = r.targetText } }
                    job.finish(.success(out))
                } catch { job.finish(.failure(error)) }
            }
        }
        .sheet(isPresented: $model.showURLSheet) { URLSheet() }
        .sheet(isPresented: $editing) { BubbleEditor() }
        .onChange(of: model.selection) { _, id in
            if reader.active, let id, let i = model.pages.firstIndex(where: { $0.id == id }) { reader.jump(toPage: i) }
        }
        .onChange(of: reader.currentPage) { _, p in
            if reader.active, model.pages.indices.contains(p), model.selection != model.pages[p].id { model.selection = model.pages[p].id }
        }
        .onChange(of: model.pages.map { $0.result.map { ObjectIdentifier($0) } }) { _, _ in if reader.active { reader.sync(model.pages) } }
        .onChange(of: model.running) { _, r in if !r { ensureReaderTranslated() } }
        .onChange(of: model.colorize) { _, on in if on { Task { model.status = "Ładuję model kolorowania (ok. minuty przy pierwszym użyciu)…"; await Upscaler.colorizer.prewarm(); await model.colorizeDone() } } }
        .onChange(of: model.pages.count) { _, _ in model.scheduleHistory() }
        .onChange(of: reader.index) { _, _ in ensureReaderTranslated() }
        .onChange(of: reader.twoPage) { _, _ in ensureReaderTranslated() }
        .onChange(of: reader.active) { _, _ in ensureReaderTranslated() }
        .onChange(of: reader.autoTranslate) { _, _ in ensureReaderTranslated() }
        .task {
            Task.detached(priority: .utility) { Vault.shared.prepare(); await MainActor.run { Library.shared.refreshTextCovers() } }      // indeks archiwum w tle, zanim galeria zapyta
            guardian.onWipe = { msg in
                guard !model.pages.isEmpty || SecureWorkspace.shared.usage()?.used ?? 0 > 0 else { return }
                reader.reset(); model.clear(); SecureWorkspace.shared.destroy()
                model.status = msg
            }
            model.intro.onDone = { if !reader.active, !model.pages.isEmpty { toggleReader() } }
            model.onLoaded = {
                guard autoReader, !reader.active, !model.pages.isEmpty, ProcessInfo.processInfo.environment["COMIC_DIR"] == nil else { return }
                if model.intro.active { model.intro.finish(); return }            // pobieranie: strony już wlatują, animacja sama się domknie
                if IntroModel.enabled {
                    model.intro.begin()
                    for p in IntroModel.sample(model.pages) { model.intro.push(p.url) }
                    model.intro.finish()
                } else { toggleReader() }
            }
            guardian.start()
            await autoTest()
        }
    }

    /// W czytniku tłumaczy na bieżąco obie strony rozkładówki (i następną rozkładówkę z wyprzedzeniem).
    func ensureReaderTranslated() {
        guard reader.active, reader.autoTranslate, !model.running else { return }
        let ids = reader.pagesNeeded().compactMap { i -> UUID? in
            guard model.pages.indices.contains(i) else { return nil }
            let p = model.pages[i]
            if p.result != nil { return nil }
            if case .failed = p.status { return nil }
            return p.id
        }
        guard !ids.isEmpty else { return }
        reader.note = "Tłumaczę strony…"
        Task { await model.translate(ids: ids) }
    }

    /// Zamyka bieżący komiks (zapamiętując miejsce) i pokazuje galerię okładek; strony znikają z RAM-dysku.
    func goToGallery() {
        CoverFlight.shared.play(.closing, image: model.pages.first.flatMap { model.original($0) })
        reader.savePosition(); reader.reset(); model.clear()
        model.status = "Galeria – wybierz komiks."
    }

    func toggleReader() {
        if reader.active { reader.active = false; return }
        var start = model.pages.firstIndex { $0.id == model.selection }
        if start ?? 0 == 0, let saved = reader.savedPosition(for: model.pages, title: model.sourceTitle), model.pages.indices.contains(saved) { start = saved }
        reader.load(model.pages, start: start, title: model.sourceTitle, path: model.sourcePath, url: model.sourceURL)
        reader.active = true
    }

    /// Tryb testowy: COMIC_DIR=folder COMIC_SHOT=plik.png [COMIC_ENGINE=google]
    func autoTest() async {
        let env = ProcessInfo.processInfo.environment
        if let dir = env["COMIC_IMPORT_TEST"] {   // test zbiorczego dodawania: importuje folder, sprawdza wpisy i sprząta po sobie
            let lib = Library.shared
            let before = lib.recents.count, vb = Vault.shared.count
            var st: String?
            let b = Binding<String?>(get: { st }, set: { st = $0; if let t = $0 { print(t); fflush(stdout) } })
            await importURLs([URL(fileURLWithPath: dir)], model: model, status: b)
            let mine = lib.recents.filter { ($0.path ?? "").hasPrefix(dir) }
            print("wpisów +\(lib.recents.count - before), archiwum +\(Vault.shared.count - vb)")
            for r in mine { print(" -", r.title, "| stron:", r.count, "| w archiwum:", Vault.shared.contains(r.id), "| okładka:", lib.cover(r.id).map { "\($0.width)x\($0.height)" } ?? "brak") }
            lib.remove(ids: Set(mine.map(\.id)))
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            print("po sprzątaniu: wpisów \(lib.recents.count - before), archiwum \(Vault.shared.count - vb)")
            NSApp.terminate(nil); return
        }
        if env["COMIC_VAULT_ALL"] != nil {   // bez okna: dopisz całą historię do archiwum i wypisz postęp
            var st: String?
            let b = Binding<String?>(get: { st }, set: { st = $0; if let t = $0 { print(t); fflush(stdout) } })
            await archiveAllToVault(model: model, status: b)
            print("Archiwum:", Vault.shared.count, "komiksów,", Vault.shared.fileSize / 1_048_576, "MB"); fflush(stdout)
            NSApp.terminate(nil); return
        }
        if let out = env["COMIC_COVER_SHEET"] {     // arkusz okładek typograficznych: 9 układów × różne tytuły (geny z nazwy zmieniają czcionki, gradient i obrys)
            let titles = ["J.R.R. Tolkien - Władca Pierścieni - 1 - Drużyna Pierścienia - 1", "Stanisław Lem - Solaris", "Frank Herbert - Diuna", "Isaac Asimov - Fundacja i Imperium", "Terry Pratchett - Kolor magii", "Andrzej Sapkowski - Ostatnie życzenie",
                          "Philip K. Dick - Ubik", "Ursula K. Le Guin - Ziemiomorze", "Neal Stephenson - Zamieć", "William Gibson - Neuromancer", "Bram Stoker - Dracula", "Dmitry Glukhovsky - Metro 2033", "Stephen King - Lśnienie", "Mary Shelley - Frankenstein", "Jules Verne - Podróż do wnętrza Ziemi"]
            let w = 240, h = 348
            let sheet = CGContext(data: nil, width: w * 5, height: h * 3, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let tpls = env["COMIC_COVER_AUTO"] != nil ? [Int?](repeating: nil, count: 15) : (0..<15).map { Optional($0) }
            for i in 0..<15 { sheet.draw(typographicCover(title: titles[i], template: tpls[i]), in: CGRect(x: (i % 5) * w, y: (2 - i / 5) * h, width: w, height: h)) }
            if let img = sheet.makeImage(), let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil) { CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d) }
            NSApp.terminate(nil); return
        }
        if let out = env["COMIC_SPINE_SHEET"] {     // próbnik grzbietów: 14 losowych stylów obok siebie
            let names = ["Władca Pierścieni", "Solaris", "Diuna", "Fundacja i Imperium", "Kolor magii", "Ostatnie życzenie", "Ubik", "Ziemiomorze", "Zamieć", "Neuromancer", "Hobbit", "Lśnienie", "Dracula", "Metro 2033"]
            let colors: [NSColor] = [.systemBlue, .systemRed, .systemGreen, .systemOrange, .systemPurple, .systemTeal, .systemPink, .brown, .darkGray, .systemIndigo, .systemYellow, .systemMint, .black, .systemCyan]
            let w = 96, h = 1160
            let sheet = CGContext(data: nil, width: (w + 12) * 14, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            sheet.setFillColor(NSColor(white: 0.5, alpha: 1).cgColor); sheet.fill(CGRect(x: 0, y: 0, width: (w + 12) * 14, height: h))
            for i in 0..<14 { sheet.draw(ComicBook3D.spineImage(title: names[i], color: colors[i], seed: stableHash(names[i])), in: CGRect(x: 6 + i * (w + 12), y: 0, width: w, height: h)) }
            if let img = sheet.makeImage(), let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil) { CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d) }
            NSApp.terminate(nil); return
        }
        if let t = env["COMIC_COVER_TEST"], let out = env["COMIC_COVER_OUT"] {   // podgląd okładki typograficznej
            let cg = typographicCover(title: t)
            if let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil) { CGImageDestinationAddImage(d, cg, nil); CGImageDestinationFinalize(d) }
            NSApp.terminate(nil); return
        }
        if let out = env["COMIC_FOLDER_COVER"] {    // podgląd kafelka „Ukryte pozycje” w obu stanach
            let sheet = CGContext(data: nil, width: 1000, height: 725, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            sheet.draw(hiddenFolderCover(count: 33, shown: false), in: CGRect(x: 0, y: 0, width: 500, height: 725)); sheet.draw(hiddenFolderCover(count: 33, shown: true), in: CGRect(x: 500, y: 0, width: 500, height: 725))
            if let img = sheet.makeImage(), let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil) { CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d) }
            NSApp.terminate(nil); return
        }
        if env["COMIC_VAULT_TEST"] != nil { Vault.selfTest(); NSApp.terminate(nil); return }
        if let out = env["COMIC_GALLERY_SHOT"] {   // zrzut samej sceny 3D galerii (własny widok, bez przechwytywania ekranu)
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let v = w.contentView {
                func findSCN(_ x: NSView) -> SCNView? { if let s = x as? SCNView { return s }; for c in x.subviews { if let f = findSCN(c) { return f } }; return nil }
                if let sv = findSCN(v), let t = sv.snapshot().tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out)) }
                else { print("brak widoku 3D") }
            }
            NSApp.terminate(nil); return
        }
        if let u = env["COMIC_URL"] {
            if env["COMIC_ENGINE"] == "google" { model.eng = .google } else if env["COMIC_ENGINE"] == "ai" { model.eng = .ai }
            await model.download(urlString: u, translateAfter: env["COMIC_NOTRANS"] == nil, forceWeb: env["COMIC_WEB"] != nil)
            if env["COMIC_URL_WAIT"] != nil {   // test przepływu pobierania z animacją wejścia: czekaj i zgłoś stan
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                print("AFTER: czytnik aktywny=\(reader.active) stron=\(model.pages.count) intro=\(model.intro.active) zamykanie=\(model.intro.closing) status=\(model.status)"); fflush(stdout)
            }
            try? await Task.sleep(nanoseconds: 800_000_000)
            if let out = env["COMIC_SHOT"], let w = NSApp.windows.first(where: { $0.isVisible }) {
                let pr = Process(); pr.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                pr.arguments = ["-x", "-o", "-l", String(w.windowNumber), out]; try? pr.run(); pr.waitUntilExit()
            }
        if env["COMIC_ARCHIVE"] != nil { let z = await model.archive(open: .none); print("ZIP:", z?.path ?? "-", model.status) }
            print("STATUS:", model.status, model.pages.map { "\($0.name):\($0.status)" }); fflush(stdout); NSApp.terminate(nil); return
        }
        if env["COMIC_NAV_TEST"] != nil, let d = env["COMIC_DIR"] {   // test wszystkich metod zmiany strony (syntetyczne zdarzenia)
            model.add(urls: [URL(fileURLWithPath: d)])
            try? await Task.sleep(nanoseconds: 800_000_000)
            reader.load(model.pages, start: 0, title: "nav", path: nil); reader.active = true
            reader.curlEnabled = false; reader.sound = false; reader.twoPage = false; reader.panelMode = false; reader.rtl = false
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { print("NAV brak okna"); NSApp.terminate(nil); return }
            w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            func pause(_ s: Double = 0.25) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            func key(_ ch: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = []) {
                for down in [true, false] {
                    if let e = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: w.windowNumber, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code) { w.sendEvent(e) }
                }
            }
            func fk(_ n: Int) -> String { String(UnicodeScalar(UInt16(n))!) }
            func scroll(dx: Int32, dy: Int32, precise: Bool) {
                if let c = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0), let e = NSEvent(cgEvent: c) { NSApp.sendEvent(e) }
            }
            func click(xFrac: Double) {
                let vp = reader.viewport; let side = w.contentView!.bounds.width - vp.width
                let x = side + vp.width * xFrac, y = w.contentView!.bounds.height / 2
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
                }
            }
            func drag(from a: Double, to b: Double) {
                let vp = reader.viewport; let side = w.contentView!.bounds.width - vp.width; let y = w.contentView!.bounds.height / 2
                let pts = (0...8).map { side + vp.width * (a + (b - a) * Double($0) / 8) }
                for (i, x) in pts.enumerated() {
                    let t: NSEvent.EventType = i == 0 ? .leftMouseDown : (i == pts.count - 1 ? .leftMouseUp : .leftMouseDragged)
                    if let e = NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
                }
            }
            var fails = 0
            func check(_ name: String, _ expect: Int) { let got = reader.currentPage; let ok = got == expect; if !ok { fails += 1 }; print("NAV \(ok ? "OK  " : "FAIL") \(name): strona \(got) (oczekiwano \(expect))") }
            func reset(_ p: Int) { reader.jump(toPage: p); reader.panelIndex = 0 }
            print("NAV start: stron \(reader.pages.count), spreads \(reader.spreads.count), viewport \(reader.viewport)")
            // --- LTR, jedna strona
            reset(3); key(fk(0xF703), 124); await pause(); check("prawa strzałka", 4)
            key(fk(0xF702), 123); await pause(); check("lewa strzałka", 3)
            key(fk(0xF701), 125); await pause(); check("strzałka w dół", 4)
            key(fk(0xF700), 126); await pause(); check("strzałka w górę", 3)
            key(" ", 49); await pause(); check("spacja", 4)
            key(" ", 49, .shift); await pause(); check("Shift+spacja", 3)
            key(fk(0xF72D), 121); await pause(); check("Page Down", 4)
            key(fk(0xF72C), 116); await pause(); check("Page Up", 3)
            key(fk(0xF72B), 119); await pause(); check("End", reader.pages.count - 1)
            key(fk(0xF729), 115); await pause(); check("Home", 0)
            scroll(dx: 0, dy: -1, precise: false); await pause(0.7); check("kółko w dół (dalej)", 1)
            scroll(dx: 0, dy: 1, precise: false); await pause(0.7); check("kółko w górę (wstecz)", 0)
            scroll(dx: -120, dy: 0, precise: true); await pause(0.7); check("gładzik: dwa palce w lewo (dalej)", 1)
            scroll(dx: 120, dy: 0, precise: true); await pause(0.7); check("gładzik: dwa palce w prawo (wstecz)", 0)
            click(xFrac: 0.9); await pause(); check("klik prawa krawędź", 1)
            click(xFrac: 0.1); await pause(); check("klik lewa krawędź", 0)
            drag(from: 0.75, to: 0.25); await pause(); check("przeciągnięcie w lewo (dalej)", 1)
            drag(from: 0.25, to: 0.75); await pause(); check("przeciągnięcie w prawo (wstecz)", 0)
            reader.jump(toPage: 7); await pause(); check("suwak/skok na stronę 8", 7)
            // --- RTL
            reader.rtl = true; await pause(0.5); reset(5)
            key(fk(0xF703), 124); await pause(); check("RTL: prawa strzałka (wstecz)", 4)
            key(fk(0xF702), 123); await pause(); check("RTL: lewa strzałka (dalej)", 5)
            click(xFrac: 0.1); await pause(); check("RTL: klik lewa krawędź (dalej)", 6)
            click(xFrac: 0.9); await pause(); check("RTL: klik prawa krawędź (wstecz)", 5)
            scroll(dx: -120, dy: 0, precise: true); await pause(0.7); check("RTL: dwa palce w lewo (wstecz)", 4)
            drag(from: 0.75, to: 0.25); await pause(); check("RTL: przeciągnięcie w lewo (wstecz)", 3)
            key(fk(0xF729), 115); await pause(); check("RTL: Home", 0)
            // --- rozkładówka (2 strony), LTR
            reader.rtl = false; reader.twoPage = true; await pause(0.6); reset(2)
            let before = reader.index
            key(fk(0xF703), 124); await pause(); print("NAV rozkładówka: indeks \(before) → \(reader.index), strona \(reader.currentPage), spreads \(reader.spreads.count)"); if reader.index != before + 1 { fails += 1; print("NAV FAIL rozkładówka: prawa strzałka") }
            key(fk(0xF702), 123); await pause(); if reader.index != before { fails += 1; print("NAV FAIL rozkładówka: lewa strzałka") } else { print("NAV OK   rozkładówka: wstecz") }
            key(fk(0xF72B), 119); await pause(); if reader.index != reader.spreads.count - 1 { fails += 1; print("NAV FAIL rozkładówka: End") } else { print("NAV OK   rozkładówka: End") }
            key(fk(0xF729), 115); await pause(); if reader.index != 0 { fails += 1; print("NAV FAIL rozkładówka: Home") } else { print("NAV OK   rozkładówka: Home") }
            // --- z animacją 3D (kartka): przewraca i kończy
            reader.twoPage = false; reader.curlEnabled = true; await pause(0.6); reset(2)
            key(fk(0xF703), 124); await pause(1.6); check("animacja 3D: prawa strzałka", 3)
            key(fk(0xF702), 123); await pause(1.6); check("animacja 3D: lewa strzałka", 2)
            // --- adaptacyjne tempo: szybkie naciskanie nie gubi stron
            reader.twoPage = false; reader.curlEnabled = true; await pause(0.8); reset(2); await pause(2.5)
            key(fk(0xF703), 124); await pause(0.45); key(fk(0xF703), 124); await pause(2.2); check("szybkie 2 naciśnięcia (0,45 s)", 4)
            reset(2); await pause(2.5)
            key(fk(0xF703), 124); await pause(0.3); key(fk(0xF703), 124); await pause(0.3); key(fk(0xF703), 124); await pause(2.2); check("3 naciśnięcia co 0,3 s", 5)
            reset(2); await pause(2.5)
            for _ in 0..<4 { key(fk(0xF703), 124); await pause(0.05) }; await pause(1.0); check("przytrzymany klawisz (4× co 50 ms)", 6)
            print("NAV tempo: czas animacji przy 0,35 s = \(ReaderModel.adaptiveDuration(interval: 0.35)), 1,0 s = \(ReaderModel.adaptiveDuration(interval: 1.0)), ≥2,2 s = \(ReaderModel.adaptiveDuration(interval: 3))")
            print("NAV podsumowanie: błędów \(fails)"); fflush(stdout)
            NSApp.terminate(nil); return
        }
        if let out = env["COMIC_CURL_TEST"], let d = env["COMIC_DIR"] {   // zrzuty faz animacji kartki: COMIC_TWO, COMIC_RTL, COMIC_START (strona), COMIC_FWD, COMIC_CURL_STYLE
            model.add(urls: [URL(fileURLWithPath: d)])
            try? await Task.sleep(nanoseconds: 800_000_000)
            reader.load(model.pages, start: 0, title: "curl", path: nil); reader.active = true
            reader.sound = false; reader.panelMode = false
            reader.twoPage = env["COMIC_TWO"] == "1"; reader.rtl = env["COMIC_RTL"] == "1"
            reader.curlEnabled = true
            reader.curlStyle = CurlStyle(rawValue: env["COMIC_CURL_STYLE"] ?? "Kartka") ?? .book
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { NSApp.terminate(nil); return }
            w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            let startPage = Int(env["COMIC_START"] ?? "4") ?? 4
            let fwd = env["COMIC_FWD"] != "0"
            func shoot(_ name: String) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
                func findSCN(_ x: NSView) -> SCNView? { if let s = x as? SCNView { return s }; for c in x.subviews { if let f = findSCN(c) { return f } }; return nil }
                if let sv = findSCN(v), let t = sv.snapshot().tiffRepresentation, let r2 = NSBitmapImageRep(data: t) {
                    try? r2.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name)_3d.png"))
                }
            }
            reader.jump(toPage: startPage); try? await Task.sleep(nanoseconds: 500_000_000)
            let idx0 = reader.index
            print("CURL start index \(idx0) / \(reader.spreads.count), pages \(reader.readingPages(reader.spreads[idx0]))"); fflush(stdout)
            for (i, t) in [0.12, 0.35, 0.6, 0.85].enumerated() {
                reader.freezeCurl = t
                reader.go(forward: fwd)
                try? await Task.sleep(nanoseconds: 700_000_000)
                print("CURL t=\(t) curl=\(reader.curl != nil) solo=\(reader.curl?.solo ?? false)"); fflush(stdout)
                shoot("p\(i)")
                reader.curl = nil; reader.index = idx0; reader.turning = false
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            NSApp.terminate(nil); return
        }
        if let out = env["COMIC_FS_TEST"], let d = env["COMIC_DIR"] {   // pełny ekran: pomiary i zrzuty (okno zwykłe → pełny ekran)
            model.add(urls: [URL(fileURLWithPath: d)])
            try? await Task.sleep(nanoseconds: 800_000_000)
            reader.load(model.pages, start: 0, title: "fs", path: nil); reader.active = true
            reader.sound = false; reader.curlEnabled = env["COMIC_FS_CURL"] != nil; reader.twoPage = env["COMIC_TWO"] == "1"; reader.rtl = false
            reader.rtl = env["COMIC_RTL"] == "1"
            print("SPREADS", reader.spreads.map { sp in sp.solo.map { "S\($0)" } ?? "\(sp.left.map(String.init) ?? "-")|\(sp.right.map(String.init) ?? "-")" }); fflush(stdout)
            if let st = env["COMIC_START"], let n = Int(st) { reader.jump(toPage: n) }
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { NSApp.terminate(nil); return }
            w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            func shoot(_ name: String) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
            }
            func info(_ tag: String) {
                let sc = w.screen ?? NSScreen.main!
                print("FS \(tag): okno \(w.frame.size) content \(w.contentView!.bounds.size) layoutRect \(w.contentLayoutRect.size) viewport \(reader.viewport) safeAreaInsets(contentView) \(w.contentView!.safeAreaInsets) ekran \(sc.frame.size) ekranSafe \(sc.safeAreaInsets) fullscreen \(reader.fullscreen) styl \(w.styleMask.contains(.fullScreen))")
                fflush(stdout)
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            info("zwykłe"); shoot("windowed")
            w.toggleFullScreen(nil)
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            info("pełny ekran"); shoot("fullscreen")
            NSApp.terminate(nil); return
        }
        if let out = env["COMIC_INTRO_SHOT"], let d = env["COMIC_DIR"] {   // test animacji wejścia: zrzut po COMIC_INTRO_T sekundach
            model.add(urls: [URL(fileURLWithPath: d)])
            try? await Task.sleep(nanoseconds: 600_000_000)
            model.intro.begin(); for p in IntroModel.sample(model.pages) { model.intro.push(p.url) }; model.intro.finish(); print("INTRO strony: \(model.pages.count), kartek: \(model.intro.urls.count)"); fflush(stdout)
            try? await Task.sleep(nanoseconds: UInt64((Double(env["COMIC_INTRO_T"] ?? "1.6") ?? 1.6) * 1e9))
            if let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/i.png"))
                func findSCN(_ x: NSView) -> SCNView? { if let s = x as? SCNView { return s }; for c in x.subviews { if let f = findSCN(c) { return f } }; return nil }
                if let sv = findSCN(v), let t = sv.snapshot().tiffRepresentation, let r2 = NSBitmapImageRep(data: t) {
                    try? r2.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/i3d.png"))
                }
            }
            NSApp.terminate(nil); return
        }
        if let out = env["COMIC_GALLERY_SHOT"] {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/g.png"))
                func findSCN(_ x: NSView) -> SCNView? { if let s = x as? SCNView { return s }; for c in x.subviews { if let f = findSCN(c) { return f } }; return nil }
                if let sv = findSCN(v), let t = sv.snapshot().tiffRepresentation, let r2 = NSBitmapImageRep(data: t) {
                    try? r2.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/g3d.png"))
                }
            }
            NSApp.terminate(nil); return
        }
        if let ex = env["COMIC_EXPORT"], let d = env["COMIC_DIR"] {   // "pdf|/ścieżka/wyjścia"
            model.add(urls: [URL(fileURLWithPath: d)])
            let parts = ex.split(separator: "|", maxSplits: 1).map(String.init)
            if let f = AppModel.ExportFormat.allCases.first(where: { $0.ext == parts[0] }) { await model.export(f, to: URL(fileURLWithPath: parts[1])) }
            print("EXPORT:", model.status); fflush(stdout); NSApp.terminate(nil); return
        }
        if let bp = env["COMIC_BOOK"] {
            await model.loadBooks([URL(fileURLWithPath: bp)])
            print("BOOK:", model.pages.count, model.pages.map { "\($0.name):\((try? FileManager.default.attributesOfItem(atPath: $0.url.path)[.size] as? Int) ?? 0)" }, model.status); fflush(stdout); NSApp.terminate(nil); return
        }
        guard let dir = env["COMIC_DIR"] else { return }
        if let sl = env["COMIC_SOURCE"] { model.source = sl }
        if env["COMIC_COLORIZE"] != nil { model.colorize = true }
        if env["COMIC_ENGINE"] == "google" { model.eng = .google } else if env["COMIC_ENGINE"] == "ai" { model.eng = .ai }
        model.add(urls: [URL(fileURLWithPath: dir)])
        try? await Task.sleep(nanoseconds: 800_000_000)
        if env["COMIC_READER_DEMO"] == nil { await model.translate(ids: model.pages.map(\.id)) }
        try? await Task.sleep(nanoseconds: 800_000_000)
        if let out = env["COMIC_SHOT"], let w = NSApp.windows.first(where: { $0.isVisible }) {
            let pr = Process()
            pr.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            pr.arguments = ["-x", "-o", "-l", String(w.windowNumber), out]
            try? pr.run(); pr.waitUntilExit()
        }
        if env["COMIC_ARCHIVE"] != nil { let z = await model.archive(open: .none); print("ZIP:", z?.path ?? "-", model.status) }
        if env["COMIC_READER_DEMO"] != nil {
            reader.load(model.pages, start: 0, title: model.sourceTitle, path: model.sourcePath, url: model.sourceURL); reader.active = true; return
        }
            if let sd = env["COMIC_SAVE_RESULT"] { for p in model.pages { if let r = p.result { ComicTranslator.save(r, to: URL(fileURLWithPath: sd).appendingPathComponent(p.url.deletingPathExtension().lastPathComponent + "_out.png")) } } }
        print("STATUS:", model.status, model.pages.map { "\($0.name):\($0.status)" }); fflush(stdout)
        if env["COMIC_PRINT"] != nil {
            for p in model.pages { if let r = p.result, let d = r.dataProvider?.data as Data?, r.bitsPerPixel >= 24 {
                let bpp = r.bitsPerPixel / 8; var sum = 0, n = 0
                for k in stride(from: 0, to: d.count - bpp, by: bpp * 97) { sum += Int(max(d[k], d[k+1], d[k+2])) - Int(min(d[k], d[k+1], d[k+2])); n += 1 }
                print("CHROMA", Double(sum) / Double(max(n, 1)), "colored:", p.colored)
            } }
        }
        if env["COMIC_PRINT"] != nil { for p in model.pages { print(p.items.map { "\($0.text) => \($0.translated)" }) }; fflush(stdout) }
        NSApp.terminate(nil)
    }
}

/// Okno z polem hasła (hasło nigdzie nie jest zapisywane).
@MainActor func askPassword() -> String? {
    let a = NSAlert()
    a.messageText = "Hasło do ZIP (AES-256)"
    a.informativeText = "Archiwum zostanie zaszyfrowane. Bez hasła nie da się go otworzyć – nie jest nigdzie zapisywane."
    let f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    a.accessoryView = f
    a.addButton(withTitle: "Zaszyfruj"); a.addButton(withTitle: "Anuluj")
    guard a.runModal() == .alertFirstButtonReturn, !f.stringValue.isEmpty else { return nil }
    return f.stringValue
}

struct URLSheet: View {
    @Environment(AppModel.self) var model
    @State private var url = ""
    @AppStorage("dl.translateAfter2") private var translateAfter = false
    @AppStorage("dl.forceWeb") private var forceWeb = false
    @AppStorage("dl.archiveAfter") private var archiveAfter = true
    @AppStorage("dl.openMigawka") private var openMigawka = false
    @AppStorage("dl.saveOriginalZip") private var saveOriginalZip = true
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Pobierz komiks z adresu", systemImage: "link.badge.plus").font(.title3.bold())
            Text("Wklej adres strony z rozdziałem (lub bezpośredni adres obrazu). Program pobierze wszystkie strony po kolei. Używaj tylko treści, do których masz prawo.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("https://…", text: $url).textFieldStyle(.roundedBorder).onSubmit(go)
            Toggle("Zapisz pobrany komiks od razu jako ZIP (Dokumenty ▸ Komiksy PL)", isOn: $saveOriginalZip)
            Toggle("Przetłumacz od razu po pobraniu", isOn: $translateAfter)
            Toggle("Zapisz ZIP w Archiwum po tłumaczeniu (Dokumenty ▸ Komiksy PL)", isOn: $archiveAfter)
            Toggle("…i otwórz w Migawce", isOn: $openMigawka).disabled(!archiveAfter || !translateAfter).padding(.leading, 18)
            Toggle("Strona ładuje obrazy skryptem (wymuś przeglądarkę)", isOn: $forceWeb)
                .help("Domyślnie program sam przełącza się na przeglądarkę, gdy nie znajdzie obrazów w kodzie strony.")
            if model.downloading { ProgressView(value: model.progress); Text(model.status).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Anuluj") { model.showURLSheet = false }.keyboardShortcut(.cancelAction)
                Button("Pobierz", action: go).keyboardShortcut(.defaultAction)
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || model.downloading)
            }
        }
        .padding(22).frame(width: 480)
        .onAppear { if let s = NSPasteboard.general.string(forType: .string), s.hasPrefix("http") { url = s } }
    }
    func go() {
        let u = url, t = translateAfter, w = forceWeb, a = archiveAfter, m = openMigawka, z = saveOriginalZip
        Task { @MainActor in
            model.showURLSheet = false
            await model.download(urlString: u, translateAfter: t, forceWeb: w, archiveAfter: a, openIn: m ? .migawka : .none, saveOriginalZip: z)
        }
    }
}

enum SidebarStyle: String, CaseIterable, Identifiable {
    case list, compact, grid, large
    var id: String { rawValue }
    var title: String { switch self { case .list: "Lista"; case .compact: "Kompaktowa"; case .grid: "Siatka"; case .large: "Duże miniatury" } }
    var icon: String { switch self { case .list: "list.bullet.rectangle"; case .compact: "list.bullet"; case .grid: "square.grid.2x2"; case .large: "rectangle.grid.1x2" } }
}

struct Sidebar: View {
    @Environment(AppModel.self) var model
    @State private var appeared = false
    @AppStorage("sidebar.style") private var style: SidebarStyle = .list
    var body: some View {
        @Bindable var model = model
        Group {
        if style == .grid || style == .large { gridView } else {
        List(selection: $model.selection) {
            ForEach(Array(model.pages.enumerated()), id: \.element.id) { idx, p in
                rowContent(p)
                .tag(p.id)
                .padding(.vertical, 3)
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(model.selection == p.id
                              ? AnyShapeStyle(LinearGradient(colors: Palette.blue.map { $0.opacity(0.55) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                              : AnyShapeStyle(Color.clear))
                        .padding(.horizontal, 4)
                        .animation(.snappy(duration: 0.2), value: model.selection)
                )
                .transition(.scale(scale: 0.96).combined(with: .opacity))
                .opacity(appeared ? 1 : 0).offset(x: appeared ? 0 : -14)          // kaskadowe wejście wierszy
                .animation(.spring(response: 0.45, dampingFraction: 0.8).delay(min(Double(idx), 14) * 0.035), value: appeared)
            }
        }
        }
        }
        .onAppear { appeared = true }
        .scrollContentBackground(.hidden)
        .animation(.snappy, value: model.pages.map(\.status))
        .safeAreaInset(edge: .top) {
            if !model.pages.isEmpty {
                VStack(spacing: 8) {
                    Picker("Widok stron", selection: $style.animation(.snappy)) {
                        ForEach(SidebarStyle.allCases) { Image(systemName: $0.icon).help($0.title).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                    CompletionCard()
                }.padding(.horizontal, 10).padding(.top, 6).transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .safeAreaInset(edge: .bottom) { RamCard().padding(8) }
        .overlay {
            if model.pages.isEmpty {
                VStack(spacing: 12) {
                    GlyphBadge(symbol: "books.vertical", colors: Palette.blue, size: 64)
                    Text("Brak stron").font(.headline)
                    Text("Przeciągnij tutaj skany lub folder.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.padding().transition(.opacity)
            }
        }
    }
    func thumbView(_ p: Page, w: CGFloat, h: CGFloat, r: CGFloat) -> some View {
        Group {
            if let t = model.thumb(p) { Image(nsImage: t).resizable().scaledToFill() } else { Color.gray.opacity(0.2) }
        }
        .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: r))
        .overlay(RoundedRectangle(cornerRadius: r).strokeBorder(.white.opacity(0.25), lineWidth: 1))
        .overlay { if p.status == .working { WorkingGlow() } }
        .scaleEffect(p.status == .done ? 1 : 0.97)
        .animation(.spring(response: 0.4, dampingFraction: 0.55), value: p.status == .done)
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
    }
    @ViewBuilder func statusDot(_ p: Page) -> some View {
        switch p.status {
        case .waiting: Image(systemName: "circle").foregroundStyle(.secondary)
        case .working: Image(systemName: "sparkles").symbolEffect(.variableColor.iterative.reversing, isActive: true).foregroundStyle(.tint)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }
    @ViewBuilder func rowContent(_ p: Page) -> some View {
        if style == .compact {
            HStack(spacing: 8) {
                thumbView(p, w: 26, h: 36, r: 5)
                Text(p.name).lineLimit(1).font(.system(size: 12))
                Spacer(minLength: 0)
                statusDot(p).font(.caption)
            }
        } else {
            HStack(spacing: 10) {
                thumbView(p, w: 44, h: 60, r: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).lineLimit(1).font(.system(size: 13, weight: .semibold))
                    statusLabel(p).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
    var gridView: some View {
        let large = style == .large
        return ScrollView {
            LazyVGrid(columns: large ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 62), spacing: 8)], spacing: 10) {
                ForEach(Array(model.pages.enumerated()), id: \.element.id) { idx, p in
                    VStack(spacing: 3) {
                        thumbView(p, w: large ? 170 : 62, h: large ? 236 : 86, r: 8)
                            .overlay(alignment: .topTrailing) { statusDot(p).font(.caption2).padding(3).background(.ultraThinMaterial, in: Circle()).padding(3) }
                        Text("\(idx + 1)").font(.caption2.monospacedDigit()).foregroundStyle(model.selection == p.id ? .primary : .secondary)
                    }
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(model.selection == p.id ? AnyShapeStyle(LinearGradient(colors: Palette.blue.map { $0.opacity(0.55) }, startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(Color.clear)))
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.snappy(duration: 0.2)) { model.selection = p.id } }
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }.padding(8)
        }
    }
    @ViewBuilder func statusLabel(_ p: Page) -> some View {
        switch p.status {
        case .waiting: Text("Oczekuje")
        case .working: HStack(spacing: 4) { Image(systemName: "sparkles").symbolEffect(.variableColor.iterative.reversing, isActive: true).foregroundStyle(.tint); Text("Tłumaczę…") }
        case .done: Label("\(p.bubbles) dymków", systemImage: "checkmark.circle.fill").foregroundStyle(.green).symbolEffect(.bounce, value: p.status == .done)
        case .failed(let e): Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }
}

struct Detail: View {
    @Environment(AppModel.self) var model
    var body: some View {
        if let p = model.current, let before = model.original(p) {
            Group {
                if let after = p.resultImage { pane("Po", after) }
                else { pane("Przed (jeszcze nie przetłumaczono)", before) }
            }.padding(14)
        } else if model.pages.isEmpty && !Library.shared.recents.isEmpty {
            CoverGallery()
        } else {
            VStack(spacing: 14) {
                GlyphBadge(symbol: "photo.on.rectangle.angled", colors: Palette.orange, size: 88)
                Text("Wybierz stronę").font(.title2.bold())
                Text("Otwórz skany przyciskiem w pasku narzędzi lub przeciągnij je do okna.").foregroundStyle(.secondary)
            }
        }
    }
    func pane(_ title: String, _ img: NSImage) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Image(nsImage: img).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 8)).shadow(radius: 6, y: 2)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StatusBar: View {
    @Environment(AppModel.self) var model
    var body: some View {
        HStack(spacing: 10) {
            if model.running { GradientBar(value: model.progress).frame(width: 120) }
            Text(model.status).lineLimit(1).font(.callout).contentTransition(.opacity).animation(.easeInOut(duration: 0.25), value: model.status)
            if let u = SecureWorkspace.shared.usage(), u.used > 0 {
                Label(String(format: "RAM %.0f MB", Double(u.used) / 1_048_576), systemImage: "memorychip").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).glassCapsule()
        .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 1))
        .animation(.snappy, value: model.running)
    }
}

/// Karta „Dysk RAM” (jak w Migawce): zajętość RAM-dysku z roboczymi stronami.
struct RamCard: View {
    @Environment(SessionGuard.self) var guardian
    @Environment(AppModel.self) var model
    var body: some View {
        @Bindable var guardian = guardian
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let usage = SecureWorkspace.shared.usage()
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "lock.fill").foregroundStyle(.green)
                    Text("Sesja chroniona").fontWeight(.medium)
                    Spacer()
                    Menu {
                        Picker("Czyść po bezczynności", selection: $guardian.idleMinutes) {
                            Text("Wyłączone").tag(0); Text("5 min").tag(5); Text("10 min").tag(10)
                            Text("30 min").tag(30); Text("60 min").tag(60)
                        }
                        Toggle("Czyść po blokadzie ekranu / uśpieniu", isOn: $guardian.wipeOnLock)
                        Divider()
                        Picker("Rozmiar RAM-dysku (od następnego utworzenia)", selection: $guardian.ramMB) {
                            ForEach(SecureWorkspace.sizeChoices, id: \.self) { Text($0 >= 1024 ? "\($0 / 1024) GB" : "\($0) MB").tag($0) }
                        }
                    } label: { Image(systemName: "gearshape") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    Button { guardian.onWipe("Sesja wyczyszczona.") } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).keyboardShortcut("w", modifiers: [.command, .shift])
                        .help("Zamknij i wyczyść dane teraz (⇧⌘W)")
                }
                if let usage, usage.total > 0 {
                    let f = Double(usage.used) / Double(usage.total)
                    GradientBar(value: f, colors: f > 0.9 ? [.red, .orange] : f > 0.7 ? Palette.orange : Palette.green)
                    Text("Dysk RAM: \(Self.fmt(usage.used)) z \(Self.fmt(usage.total)), wolne \(Self.fmt(usage.total - usage.used))")
                        .monospacedDigit().foregroundStyle(.secondary)
                    if f > 0.9 { Text("Dysk RAM jest prawie pełny").foregroundStyle(.red) }
                } else {
                    Text("Dysk RAM: przygotowuję…").foregroundStyle(.secondary)
                }
                Text(guardian.idleMinutes == 0 ? "Automatyczne czyszczenie wyłączone"
                     : guardian.secondsLeft.map { String(format: "Wyczyszczę za %d:%02d bez ruchu", $0 / 60, $0 % 60) }
                       ?? "Czyści po \(guardian.idleMinutes) min bezczynności")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.caption).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .help("Pobrane strony i pliki tymczasowe są wyłącznie w pamięci RAM i znikają przy zamknięciu aplikacji.")
        }
    }
    static func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .memory) }
}

/// Edycja dymków bieżącej strony: ręcznie albo propozycja lokalnego modelu (do zatwierdzenia).
struct BubbleEditor: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss
    @State private var items: [Bubble] = []
    @State private var original: [String] = []
    @State private var busy = false
    @State private var msg = ""
    @State private var pageID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Dymki: \(model.current?.name ?? "")", systemImage: "pencil.and.list.clipboard").font(.title3.bold())
                Spacer()
                Button { Task { await ai(only: nil) } } label: { Label("Popraw AI (wszystkie)", systemImage: "sparkles") }
                    .disabled(busy || !LocalLLM.installed)
                    .help(LocalLLM.installed ? "Lokalny model \(LocalLLM.model) proponuje poprawki z kontekstu strony" : "Zainstaluj Ollamę: brew install ollama")
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(items.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(items[i].text).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            HStack {
                                TextField("Tłumaczenie", text: $items[i].translated, axis: .vertical)
                                    .textFieldStyle(.roundedBorder).lineLimit(1...4)
                                Button { Task { await ai(only: i) } } label: { Image(systemName: "sparkles") }
                                    .disabled(busy || !LocalLLM.installed).help("Popraw ten dymek (AI)")
                                Button { items[i].translated = original[i] } label: { Image(systemName: "arrow.uturn.backward") }
                                    .disabled(items[i].translated == original[i]).help("Przywróć")
                            }
                        }
                    }
                }
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(msg).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zastosuj i przerysuj") {
                    if let id = pageID { model.rerender(id: id, bubbles: items) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(busy)
            }
        }
        .padding(20).frame(width: 620, height: 560)
        .onAppear {
            if let p = model.current { items = p.items; original = p.items.map(\.translated); pageID = p.id }
        }
    }

    func ai(only idx: Int?) async {
        busy = true; msg = "Model AI pracuje (pierwsze uruchomienie trwa dłużej)…"
        defer { busy = false }
        do {
            let out = try await LocalLLM.correct(source: items.map(\.text), translated: items.map(\.translated),
                                                 from: languageNames.first { $0.code == model.source }?.name ?? model.source,
                                                 to: "polski")
            var changed = 0
            for i in items.indices where idx == nil || idx == i {
                if items[i].translated != out[i] { items[i].translated = out[i]; changed += 1 }
            }
            msg = changed == 0 ? "Model nie zaproponował zmian." : "Zmieniono \(changed) dymków – sprawdź i zatwierdź."
        } catch { msg = error.localizedDescription }
    }
}

struct GalleryButton: View {
    var lib = Library.shared
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label("Galeria", systemImage: "square.stack.3d.up") }
            .help("Wróć do galerii ostatnio czytanych (⌘G) – bieżąca strona zostanie zapamiętana")
            .keyboardShortcut("g")
            .disabled(lib.recents.isEmpty)
    }
}

struct RecentMenu: View {
    @Environment(AppModel.self) var model
    @Environment(ReaderModel.self) var reader
    var lib = Library.shared
    var body: some View {
        Menu {
            if lib.recents.isEmpty { Text("Brak historii") }
            ForEach(lib.recents.filter { $0.adult != true || lib.hiddenShown }.prefix(15)) { r in
                Button {
                    openRecent(r, model: model, reader: reader)
                } label: {
                    Label { Text("\(r.title) — str. \(r.page + 1)/\(r.count)") } icon: {
                        if let cg = menuCover(r.id, lib: lib) {
                            let f = coverFill(cg)
                            Image(nsImage: NSImage(cgImage: f, size: NSSize(width: 26, height: 37.7)))
                        } else { Image(systemName: r.url != nil && r.path == nil ? "globe" : "doc") }
                    }
                }
            }
            if !lib.recents.isEmpty { Divider(); Button("Wyczyść historię i zakładki", role: .destructive) { lib.clearAll() } }
        } label: { Label("Ostatnio czytane", systemImage: "clock.arrow.circlepath") }
            .help("Ostatnio czytane komiksy (pamiętana jest tylko nazwa i numer strony, nie treść)")
    }
}

/// Pulsująca poświata wokół miniatury strony w trakcie tłumaczenia.
struct WorkingGlow: View {
    @State private var on = false
    var body: some View {
        RoundedRectangle(cornerRadius: 7).strokeBorder(LinearGradient(colors: Palette.blue + Palette.pink, startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
            .shadow(color: Palette.blue[1].opacity(on ? 0.9 : 0.2), radius: on ? 8 : 2)
            .opacity(on ? 1 : 0.55)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true } }
    }
}

/// Podświetlenie strefy upuszczania plików: przerywana, płynąca ramka i skaczący symbol.
struct DropHighlight: View {
    @State private var phase: CGFloat = 0
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.18))
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(.tint, style: StrokeStyle(lineWidth: 3, dash: [14, 9], dashPhase: phase))
            DropFloaters()
            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 44)).foregroundStyle(.tint)
                .symbolEffect(.bounce, options: .repeating)
        }
        .padding(6)
        .onAppear { withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = -46 } }
    }
}
