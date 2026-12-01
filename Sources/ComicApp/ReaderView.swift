import SwiftUI
import SceneKit
import ComicKit

struct SpreadStatic: View {
    @Environment(ReaderModel.self) var rm
    let si: Int
    var custom: [PageRect]? = nil
    var spine: Bool? = nil
    var body: some View {
        let v = rm.viewport
        ZStack(alignment: .topLeading) {
            ForEach(custom ?? rm.rects(si), id: \.page) { pr in
                if let img = rm.ns(pr.page) {
                    Image(nsImage: img).resizable()
                        .frame(width: pr.rect.width, height: pr.rect.height)
                        .offset(x: pr.rect.minX, y: pr.rect.minY)
                }
            }
            if spine ?? !(rm.spreads.indices.contains(si) && rm.spreads[si].isSolo) {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black.opacity(0.38)], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                    LinearGradient(colors: [.black.opacity(0.38), .clear], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                }
                .frame(width: 52, height: v.height).offset(x: v.width / 2 - 26).allowsHitTesting(false)
            }
        }
        .frame(width: v.width, height: v.height, alignment: .topLeading)
    }
}

final class ScrollNav { var acc: CGFloat = 0; var lastEvent = Date.distantPast; var lastTurn = Date.distantPast }

/// Suwak numeru strony (w manga odwrócony).
struct PageSlider: View {
    @Environment(ReaderModel.self) var rm
    var body: some View {
        Slider(value: Binding(get: { Double(rm.currentPage) }, set: { rm.jump(toPage: Int($0.rounded())) }), in: 0...Double(max(rm.pages.count - 1, 1)), step: 1)
            .frame(width: 150).scaleEffect(x: rm.rtl ? -1 : 1).disabled(rm.pages.count < 2).help("Przejdź do strony")
    }
}

struct ReaderView: View {
    @Environment(ReaderModel.self) var rm
    @FocusState private var focused: Bool
    @State private var pinchBase: CGFloat = 1
    @State private var controlsVisible = true
    @State private var lastMove = Date()
    @State private var panBase: CGSize = .zero
    @State private var scrollNav = ScrollNav()
    @State private var scrollMonitor: Any?

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color(white: 0.09).ignoresSafeArea()
                if rm.pages.isEmpty {
                    ContentUnavailableView("Brak stron", systemImage: "book.closed",
                                           description: Text("Otwórz komiks i kliknij „Czytaj”."))
                } else if let job = rm.curl {
                    CurlFrameView(job: job, frozen: rm.freezeCurl)
                } else {
                    let (z, off) = rm.transform()
                    let focus = rm.panelMode ? rm.panels(rm.index).indices.contains(rm.panelIndex) ? rm.panels(rm.index)[rm.panelIndex] : nil : nil
                    ZStack {
                        SpreadStatic(si: rm.index)
                            .overlay(alignment: .topLeading) {
                                ForEach(rm.hqOverlays(), id: \.id) { o in   // doostrzony wycinek (Real-ESRGAN) nad powiększonym oryginałem
                                    Image(nsImage: o.image).resizable().interpolation(.high)
                                        .frame(width: o.rect.width, height: o.rect.height)
                                        .offset(x: o.rect.minX, y: o.rect.minY)
                                        .transition(.opacity)
                                }
                            }
                            .animation(.easeInOut(duration: 0.4), value: rm.hqItems.count)
                        // „reflektor”: reszta strony lekko przyciemniona, kadr jasny – otwór płynnie wędruje do następnego kadru
                        SpotlightShape(rect: focus.map { CGRect(x: $0.minX * g.size.width, y: $0.minY * g.size.height, width: $0.width * g.size.width, height: $0.height * g.size.height) } ?? CGRect(x: -g.size.width, y: -g.size.height, width: g.size.width * 3, height: g.size.height * 3))
                            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                            .frame(width: g.size.width, height: g.size.height)
                            .opacity(focus == nil ? 0 : 1)
                            .allowsHitTesting(false)
                    }
                    .frame(width: g.size.width, height: g.size.height)
                    .scaleEffect(z).offset(off)
                    // ruch „kamery”: sprężyna z miękkim dojazdem + krótkie odjechanie (dolly) w trakcie przejścia
                    .animation(.spring(response: 0.78, dampingFraction: 0.88), value: rm.panelIndex)
                    .animation(.spring(response: 0.78, dampingFraction: 0.88), value: rm.panelMode)
                    .keyframeAnimator(initialValue: 1.0, trigger: rm.panelIndex) { content, s in content.scaleEffect(s) } keyframes: { _ in
                        CubicKeyframe(0.955, duration: 0.32)
                        CubicKeyframe(1.0, duration: 0.46)
                    }
                    .scaleEffect(rm.zoom).offset(rm.pan)
                }
            }
            .overlay {   // winieta w trybie kadrów: ciemniejsze brzegi ekranu, uwaga na środku
                RadialGradient(colors: [.clear, .clear, .black.opacity(0.35), .black.opacity(0.7)],
                               center: .center, startRadius: min(g.size.width, g.size.height) * 0.30,
                               endRadius: max(g.size.width, g.size.height) * 0.78)
                    .opacity(rm.panelMode && rm.curl == nil ? 1 : 0)
                    .animation(.easeInOut(duration: 0.6), value: rm.panelMode)
                    .allowsHitTesting(false)
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
            .task(id: "\(rm.index)-\(rm.panelIndex)-\(rm.panelMode)-\(rm.showOriginal)-\(Int(rm.zoom * 8))-\(Int(rm.pan.width / 25))-\(Int(rm.pan.height / 25))") { await rm.loadHQ() }
            .onChange(of: rm.zoom) { _, z in if z == 1 { pinchBase = 1; panBase = .zero } }
            .onAppear { rm.viewport = g.size }
            .onChange(of: g.size) { _, n in rm.viewport = n }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { t in
                focused = true
                guard rm.zoom <= 1.02 else { return }       // przy powiększeniu klik nie przewraca stron
                let x = t.location.x / max(g.size.width, 1)
                if x < 0.33 { rm.go(forward: rm.rtl) } else if x > 0.67 { rm.go(forward: !rm.rtl) }
            })
            // dwuklik: przybliż w tym miejscu / wróć do widoku całości (w skrajnych strefach dwuklik to dwa przewrócenia)
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { t in
                let x = t.location.x / max(g.size.width, 1)
                if rm.zoom > 1.02 { withAnimation(.smooth(duration: 0.3)) { rm.zoom = 1; rm.pan = .zero }; pinchBase = 1; panBase = .zero }
                else if x >= 0.33 && x <= 0.67 {
                    let s: CGFloat = 2.5
                    let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
                    withAnimation(.smooth(duration: 0.3)) {
                        rm.zoom = s; rm.pan = CGSize(width: -(t.location.x - c.x) * s, height: -(t.location.y - c.y) * s); rm.clampPan()
                    }
                    pinchBase = s; panBase = rm.pan
                }
            })
            .simultaneousGesture(MagnifyGesture().onChanged { v in
                rm.zoom = min(max(pinchBase * v.magnification, 1), 6); rm.clampPan()
            }.onEnded { _ in
                if rm.zoom < 1.03 { withAnimation(.smooth(duration: 0.25)) { rm.zoom = 1; rm.pan = .zero } }
                pinchBase = rm.zoom; panBase = rm.pan
            })
            .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { v in
                guard rm.zoom > 1.02 else { return }
                rm.pan = CGSize(width: panBase.width + v.translation.width, height: panBase.height + v.translation.height); rm.clampPan()
            }.onEnded { v in
                panBase = rm.pan
                // przeciągnięcie myszą/palcem poziomo przewraca stronę: w lewo = dalej (w manga – wstecz)
                guard rm.zoom <= 1.02, abs(v.translation.width) > 70, abs(v.translation.width) > abs(v.translation.height) * 1.6 else { return }
                rm.go(forward: (v.translation.width < 0) != rm.rtl)
            })
        }
        .overlay(alignment: .topTrailing) { BookmarkRibbon() }
        .overlay(alignment: .bottom) {
            ReaderControls().padding(14)
                .opacity(controlsVisible ? 1 : 0).offset(y: controlsVisible ? 0 : 24)      // wysuwa się po ruchu myszy, chowa po bezruchu
                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: controlsVisible)
        }
        .onContinuousHover { phase in
            if case .active = phase { lastMove = Date(); if !controlsVisible { controlsVisible = true } }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if controlsVisible, Date().timeIntervalSince(lastMove) > 3.5 { controlsVisible = false }
            }
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onAppear { focused = true; installScrollMonitor() }
        .onDisappear { if let m = scrollMonitor { NSEvent.removeMonitor(m); scrollMonitor = nil } }
        .onKeyPress(.leftArrow) { rm.go(forward: rm.rtl); return .handled }
        .onKeyPress(.rightArrow) { rm.go(forward: !rm.rtl); return .handled }
        .onKeyPress(.downArrow) { rm.go(forward: true); return .handled }
        .onKeyPress(.upArrow) { rm.go(forward: false); return .handled }
        .onKeyPress(keys: [.space]) { p in rm.go(forward: !p.modifiers.contains(.shift)); return .handled }     // Shift+Spacja = wstecz
        .onKeyPress(.pageDown) { rm.go(forward: true); return .handled }
        .onKeyPress(.pageUp) { rm.go(forward: false); return .handled }
        .onKeyPress(.home) { rm.goEdge(first: true); return .handled }
        .onKeyPress(.end) { rm.goEdge(first: false); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "pPoOmMcCfFbB+=-0")) { k in
            switch k.characters.lowercased() {
            case "p": rm.panelMode.toggle()
            case "o": rm.showOriginal.toggle()
            case "m": rm.rtl.toggle()
            case "c": rm.curlEnabled.toggle()
            case "b": Library.shared.toggleMark(rm.comicKey, rm.currentPage)
            case "+", "=": withAnimation(.smooth(duration: 0.25)) { rm.zoom = min(rm.zoom * 1.4, 6); rm.clampPan() }; pinchBase = rm.zoom
            case "-": withAnimation(.smooth(duration: 0.25)) { rm.zoom = max(rm.zoom / 1.4, 1); rm.clampPan() }; pinchBase = rm.zoom
            case "0": withAnimation(.smooth(duration: 0.25)) { rm.zoom = 1; rm.pan = .zero }; pinchBase = 1; panBase = .zero
            default: NSApp.keyWindow?.toggleFullScreen(nil)
            }
            return .handled
        }
        .task { await demo() }
    }

    /// Kółko myszy i przesunięcie dwoma palcami na gładziku: przewracanie stron (przy powiększeniu – przesuwanie obrazu).
    func installScrollMonitor() {
        if scrollMonitor != nil { return }
        let nav = scrollNav
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard rm.active, !rm.pages.isEmpty, rm.curl == nil || rm.zoom > 1.02 else { return e }
            if rm.zoom > 1.02 {
                rm.pan = CGSize(width: rm.pan.width + e.scrollingDeltaX, height: rm.pan.height + e.scrollingDeltaY); rm.clampPan(); panBase = rm.pan
                return nil
            }
            if e.momentumPhase != [] { return nil }                          // bezwładność po geście nie przewraca kolejnej strony
            let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
            let horizontal = abs(dx) > abs(dy)
            if e.phase == .began || Date().timeIntervalSince(nav.lastEvent) > 0.35 { nav.acc = 0 }
            nav.lastEvent = Date()
            nav.acc += horizontal ? dx : dy
            let th: CGFloat = e.hasPreciseScrollingDeltas ? 70 : 0.9
            if abs(nav.acc) >= th, Date().timeIntervalSince(nav.lastTurn) > 0.5 {
                // palce w lewo = dalej (w manga – wstecz); kółko/gest w dół = dalej
                let forward = horizontal ? ((nav.acc < 0) != rm.rtl) : (nav.acc < 0)
                nav.acc = 0; nav.lastTurn = Date()
                rm.go(forward: forward)
            }
            return nil
        }
    }

    /// Tryb testowy: COMIC_READER_DEMO=katalog_na_zrzuty
    func demo() async {
        guard let out = ProcessInfo.processInfo.environment["COMIC_READER_DEMO"] else { return }
        func shot(_ name: String) {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { print("brak okna"); return }
            w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
            func findSCN(_ x: NSView) -> SCNView? { if let s = x as? SCNView { return s }; for c in x.subviews { if let f = findSCN(c) { return f } }; return nil }
            if let sv = findSCN(v) {   // widok SceneKit nie trafia do cacheDisplay – zapisz osobno (przezroczysta warstwa 3D)
                let im = sv.snapshot()
                if let t = im.tiffRepresentation, let r2 = NSBitmapImageRep(data: t) { try? r2.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name)_3d.png")) }
            }
        }
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        await wait(1.5)
        print("SPREADS:", rm.spreads.count, "viewport:", rm.viewport); fflush(stdout)
        rm.curlEnabled = false
        rm.go(forward: true); await wait(0.8)            // rozkładówka 2–3
        shot("spread")
        rm.panelMode = true; await wait(0.8)
        print("PANELS spread:", rm.panels(rm.index).count); fflush(stdout)
        if ReaderModel.hqEnabled {      // test: poczekaj na doostrzony kadr
            var t = 0.0; while rm.hqItems.isEmpty, t < 150 { await wait(1); t += 1 }
            print("HQ panel after", t, "s; items:", rm.hqItems.count); fflush(stdout)
            rm.panelMode = false; rm.hqItems = []; await wait(0.8)
            rm.zoom = 3; await wait(0.3)
            t = 0; while rm.hqItems.isEmpty, t < 150 { await wait(1); t += 1 }
            print("HQ zoom after", t, "s; items:", rm.hqItems.count, "overlays:", rm.hqOverlays().count); fflush(stdout)
            shot("hq")
            rm.pan = CGSize(width: 40, height: 30); rm.clampPan(); await wait(0.5)
            print("pan within cached region -> overlays:", rm.hqOverlays().count, "items:", rm.hqItems.count); fflush(stdout)
            rm.zoom = 1; rm.pan = .zero; rm.panelMode = true; await wait(0.5)
        }
        rm.go(forward: true); rm.go(forward: true); rm.go(forward: true); rm.go(forward: true); await wait(1.0)
        print("panelIndex after 4:", rm.panelIndex); fflush(stdout)
        let n = rm.panels(rm.index).count, before = rm.index
        for _ in 0..<(n - rm.panelIndex) { rm.go(forward: true); await wait(0.15) }
        await wait(0.5)
        print("AUTO-ADVANCE: spread \(before) -> \(rm.index), panelIndex \(rm.panelIndex), panele=\(n)"); fflush(stdout)
        shot("panel")
        rm.panelMode = false; rm.curlEnabled = true; rm.freezeCurl = Double(ProcessInfo.processInfo.environment["COMIC_CURL_T"] ?? "") ?? 0.5; await wait(0.5)
        rm.go(forward: true); await wait(0.9)
        shot("curl")
        rm.curl = nil; rm.freezeCurl = 0.88; rm.rtl = true; await wait(0.5)
        rm.go(forward: true); await wait(0.9)
        shot("curl_rtl")
        print("DEMO done index=\(rm.index) curl=\(rm.curl != nil)"); fflush(stdout)
        NSApp.terminate(nil)
    }
}

struct CurlFrameView: View {
    @Environment(ReaderModel.self) var rm
    let job: CurlJob
    let frozen: Double?

    static func smooth(_ x: Double) -> Double { let u = min(max(x, 0), 1); return u * u * (3 - 2 * u) }

    /// Strony pod kartką: zostająca strona znika dopiero pod lądującą kartką, a odsłaniana „wyrasta” z prostokąta kartki do swojego rozmiaru –
    /// dzięki temu przy różnych proporcjach stron żadne krawędzie nie wystają spod kartki.
    func underlay(_ p: Double) -> some View {
        let v = job.view
        let grow = Self.smooth(p / 0.8)
        let stayOpacity = 1 - Self.smooth((p - 0.55) / 0.4)
        return ZStack(alignment: .topLeading) {
            ForEach(job.stay, id: \.page) { pr in
                if let img = rm.ns(pr.page) {
                    Image(nsImage: img).resizable().frame(width: pr.rect.width, height: pr.rect.height).offset(x: pr.rect.minX, y: pr.rect.minY).opacity(stayOpacity)
                }
            }
            ForEach(job.reveal, id: \.page) { pr in
                if let img = rm.ns(pr.page) {
                    let s = job.startRect, e = pr.rect
                    let r = CGRect(x: s.minX + (e.minX - s.minX) * grow, y: s.minY + (e.minY - s.minY) * grow,
                                   width: s.width + (e.width - s.width) * grow, height: s.height + (e.height - s.height) * grow)
                    Image(nsImage: img).resizable().frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                }
            }
            if !job.solo {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black.opacity(0.38)], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                    LinearGradient(colors: [.black.opacity(0.38), .clear], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                }
                .frame(width: 52, height: v.height).offset(x: v.width / 2 - 26).allowsHitTesting(false)
            }
        }
        .frame(width: v.width, height: v.height, alignment: .topLeading)
    }

    var body: some View {
        TimelineView(.animation) { ctx in
            let raw = frozen ?? min(1, ctx.date.timeIntervalSince(job.start) / job.duration)
            let p = CurlJob.ease(raw)
            // pojedyncza strona odlatuje i znika pod koniec; w rozkładówce kartka ląduje na drugiej połowie
            let fade = job.solo ? 1 - min(max((p - 0.88) / 0.12, 0), 1) : 1
            ZStack {
                underlay(p)
                Curl3DView(leaf: job.leaf, view: job.view, t: p, fade: fade)
                    .frame(width: job.view.width, height: job.view.height)
            }
        }
        .frame(width: job.view.width, height: job.view.height)
    }
}

struct ReaderControls: View {
    @Environment(ReaderModel.self) var rm
    var pageLabel: String {
        guard rm.spreads.indices.contains(rm.index) else { return "–" }
        let ps = rm.readingPages(rm.spreads[rm.index]).sorted().map { $0 + 1 }
        let a = ps.count == 2 ? "\(ps[0])–\(ps[1])" : "\(ps.first ?? 0)"
        return "\(a) / \(rm.pages.count)"
    }
    var body: some View {
        @Bindable var rm = rm
        HStack(spacing: 12) {
            Button { rm.go(forward: rm.rtl) } label: { GlassButton(icon: "chevron.left", label: "Wstecz", colors: Palette.blue, compact: true) }
                .buttonStyle(PressStyle())
            Text(pageLabel).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .contentTransition(.numericText()).animation(.snappy, value: rm.index).frame(minWidth: 74)
            Button { rm.go(forward: !rm.rtl) } label: { GlassButton(icon: "chevron.right", label: "Dalej", colors: Palette.blue, compact: true) }
                .buttonStyle(PressStyle())
            PageSlider()
            Divider().frame(height: 18)
            Picker("", selection: $rm.panelMode) {
                Text("Strona").tag(false); Text("Kadry").tag(true)
            }.pickerStyle(.segmented).frame(width: 140).labelsHidden()
            Picker("", selection: $rm.twoPage) {
                Text("1 str.").tag(false); Text("2 str.").tag(true)
            }.pickerStyle(.segmented).frame(width: 104).labelsHidden().help("Jedna strona / rozkładówka")
            PillToggle(icon: "text.alignright", help: "Manga: czytanie od prawej (M)", on: $rm.rtl, colors: Palette.pink)
            PillToggle(icon: "book.pages", help: "Efekt przewracania kartki (C)", on: $rm.curlEnabled, colors: Palette.orange)
            Menu {
                Picker("Animacja przewracania", selection: $rm.curlStyle) {
                    ForEach(CurlStyle.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.inline)
            } label: { Image(systemName: "sparkles").font(.system(size: 14, weight: .semibold)) }
                .menuStyle(.borderlessButton).fixedSize().help("Styl animacji przewracania stron (Zwijanie i Odlot działają przy widoku jednej strony; w rozkładówce kartka zawsze obraca się wokół grzbietu)")
            PillToggle(icon: Library.shared.isMarked(rm.comicKey, rm.currentPage) ? "bookmark.fill" : "bookmark", help: "Zakładka na tej stronie (B)",
                       on: Binding(get: { Library.shared.isMarked(rm.comicKey, rm.currentPage) }, set: { _ in Library.shared.toggleMark(rm.comicKey, rm.currentPage) }), colors: Palette.pink)
            BookmarkList()
            PillToggle(icon: "speaker.wave.2", help: "Dźwięk przewracania kartek", on: $rm.sound, colors: Palette.blue)
            PillToggle(icon: "arrow.up.left.and.arrow.down.right", help: "Pełny ekran (F)",
                       on: Binding(get: { rm.fullscreen }, set: { _ in NSApp.keyWindow?.toggleFullScreen(nil) }), colors: Palette.gray)
            PillToggle(icon: "character.bubble", help: "Autotłumaczenie: strony rozkładówki i następnej", on: $rm.autoTranslate, colors: Palette.green)
            PillToggle(icon: "character.book.closed", help: "Pokaż oryginał (O)", on: $rm.showOriginal, colors: Palette.gray)
            if rm.panelMode, rm.panels(rm.index).isEmpty { Text("brak wykrytych kadrów").font(.caption).foregroundStyle(.secondary) }
            if !rm.note.isEmpty { Text(rm.note).font(.caption).foregroundStyle(.secondary).transition(.opacity) }
        }
        .animation(.snappy, value: rm.note)
        .padding(.horizontal, 16).padding(.vertical, 9).glassCapsule()
        .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }
}

struct BookmarkList: View {
    @Environment(ReaderModel.self) var rm
    var lib = Library.shared
    var body: some View {
        let marks = lib.marks(rm.comicKey)
        Menu {
            if marks.isEmpty { Text("Brak zakładek") }
            ForEach(marks, id: \.self) { p in Button("Strona \(p + 1)") { rm.jump(toPage: p) } }
        } label: { Image(systemName: "list.bullet") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22).help("Lista zakładek (\(marks.count))")
    }
}

/// Prostokąt-otwór w półprzezroczystej zasłonie; animowalny (płynna zmiana kadru).
struct SpotlightShape: Shape {
    var rect: CGRect
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(rect.origin.x, rect.origin.y), .init(rect.size.width, rect.size.height)) }
        set { rect = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second) }
    }
    func path(in bounds: CGRect) -> Path {
        var p = Path(); p.addRect(bounds.insetBy(dx: -4000, dy: -4000))
        p.addRoundedRect(in: rect.insetBy(dx: -6, dy: -6), cornerSize: CGSize(width: 10, height: 10)); return p
    }
}
