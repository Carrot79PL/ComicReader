import SwiftUI
import CoreImage
import ImageIO
import CoreImage.CIFilterBuiltins
import ComicKit

/// Rozkładówka: strony na ekranie (lewa/prawa) albo jedna strona (solo).
struct Spread: Equatable {
    var left: Int?
    var right: Int?
    var solo: Int?
    var isSolo: Bool { solo != nil }
}

struct PageRect { var page: Int; var rect: CGRect }   // rect w punktach widoku, początek w lewym górnym rogu

enum SpreadCompose {
    static let bg = CGColor(red: 0.09, green: 0.09, blue: 0.09, alpha: 1)
    static let clear = CGColor(gray: 0, alpha: 0)
    static let paper = CGColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1)

    /// Rewers kartki: papier tylko tam, gdzie leży strona (marginesy zostają ciemne), z delikatnie prześwitującym drukiem.
    static func paperBack(rects: [PageRect], images: [Int: CGImage], view: CGSize, pixels: CGSize, mirrored: Bool) -> CGImage? {
        guard let c = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let k = pixels.width / view.width
        c.clear(CGRect(origin: .zero, size: pixels))   // marginesy przezroczyste – nie zawijają się jako szare/ciemne płachty
        c.interpolationQuality = .high
        if mirrored { c.translateBy(x: pixels.width, y: 0); c.scaleBy(x: -1, y: 1) }
        for pr in rects {
            let r = pr.rect
            let d = CGRect(x: r.minX * k, y: (view.height - r.maxY) * k, width: r.width * k, height: r.height * k)
            c.setFillColor(paper); c.fill(d)
            if let img = images[pr.page] { c.setAlpha(0.07); c.draw(img, in: d); c.setAlpha(1) }
        }
        return c.makeImage()
    }

    /// Składa rozkładówkę do bitmapy (tylko w pamięci). `mirrored` – lustrzane odbicie poziome (rewers kartki).
    static func image(rects: [PageRect], images: [Int: CGImage], view: CGSize, pixels: CGSize,
                      empty: CGColor, mirrored: Bool, spine: Bool) -> CGImage? {
        guard let c = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let k = pixels.width / view.width
        c.setFillColor(empty); c.fill(CGRect(origin: .zero, size: pixels))
        c.interpolationQuality = .high
        if mirrored { c.translateBy(x: pixels.width, y: 0); c.scaleBy(x: -1, y: 1) }
        for pr in rects {
            guard let img = images[pr.page] else { continue }
            let r = pr.rect
            c.draw(img, in: CGRect(x: r.minX * k, y: (view.height - r.maxY) * k, width: r.width * k, height: r.height * k))
        }
        if spine {
            let w = 26 * k, mid = pixels.width / 2
            let g = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0, alpha: 0.38), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1])!
            for (x0, x1) in [(mid, mid + w), (mid, mid - w)] {
                c.saveGState(); c.clip(to: CGRect(x: min(x0, x1), y: 0, width: w, height: pixels.height))
                c.drawLinearGradient(g, start: CGPoint(x: x0, y: 0), end: CGPoint(x: x1, y: 0), options: [])
                c.restoreGState()
            }
        }
        return c.makeImage()
    }
}

/// Renderuje klatki przewracania kartki (Core Image, GPU). Rewers = lustrzane odbicie docelowej rozkładówki.
final class CurlRenderer {
    static let ctx = CIContext()
    let front: CIImage, target: CIImage, back: CIImage
    let extent: CGRect
    let fromRight: Bool, solo: Bool

    init(front: CGImage, target: CGImage, back: CGImage, fromRight: Bool, solo: Bool) {
        extent = CGRect(x: 0, y: 0, width: front.width, height: front.height)
        self.front = CIImage(cgImage: front); self.target = CIImage(cgImage: target); self.back = CIImage(cgImage: back)
        self.fromRight = fromRight; self.solo = solo
    }

    /// p ∈ 0…1 (po wygładzeniu). W rozkładówce filtr kończy w chwili, gdy kartka leży na drugiej połowie (t≈0,56).
    func frame(_ p: Double) -> CGImage? {
        let f = CIFilter.pageCurlWithShadowTransition()
        f.inputImage = front; f.targetImage = target; f.backsideImage = back
        let t = solo ? 0.002 + min(p, 1) * 0.996 : 0.02 + min(p / 0.86, 1) * 0.54
        let tilt = 0.24 * (1 - min(p, 1))
        f.time = Float(t)
        f.angle = Float(fromRight ? Double.pi - tilt : tilt)
        f.radius = Float(extent.width * (solo ? 0.12 : 0.05))
        f.extent = extent
        f.shadowSize = 0.5; f.shadowAmount = 0.7; f.shadowExtent = extent
        guard let out = f.outputImage?.cropped(to: extent) else { return nil }
        return Self.ctx.createCGImage(out, from: extent)
    }
}

/// Animacja kartki 3D: opis obracanej kartki + strony leżące pod spodem; sama siatka liczona jest co klatkę (Curl3DView).
final class CurlJob: @unchecked Sendable {
    var start = Date()
    var duration = 1.9            // ustawiane adaptacyjnie: szybkie naciskanie = szybsza animacja
    let view: CGSize
    let target: Int, targetPanel: Int
    let leaf: LeafSpec
    let solo: Bool
    let stay: [PageRect]          // strony, które zostają na miejscu (znikają dopiero pod lądującą kartką)
    let reveal: [PageRect]        // strony odsłaniane pod podnoszoną kartką
    let startRect: CGRect         // prostokąt kartki na starcie – odsłaniana strona „rośnie” z niego do swojego rozmiaru
    init(view: CGSize, leaf: LeafSpec, solo: Bool, stay: [PageRect], reveal: [PageRect], startRect: CGRect, target: Int, targetPanel: Int) {
        self.view = view; self.leaf = leaf; self.solo = solo; self.stay = stay; self.reveal = reveal; self.startRect = startRect; self.target = target; self.targetPanel = targetPanel
    }
    /// smootherstep: łagodny start i dojazd
    static func ease(_ r: Double) -> Double { r * r * r * (r * (r * 6 - 15) + 10) }
}

@MainActor @Observable
final class ReaderModel {
    struct RPage { var url: URL; var translated: CGImage? }

    var active = false
    var pages: [RPage] = []
    var index = 0 { didSet { savePosition(); resetZoom() } }   // numer rozkładówki
    var comicKey = ""
    var hqItems: [HQItem] = []
    var hqDir: URL?
    var title = ""
    var sourcePath: String?
    var sourceURL: String?
    var panelIndex = 0 { didSet { if panelIndex != oldValue { resetZoom() } } }
    /// Powiększenie użytkownika (szczypanie / dwuklik) nałożone na autozoom kadrów.
    var zoom: CGFloat = 1
    var pan: CGSize = .zero
    func resetZoom() { if zoom != 1 || pan != .zero { zoom = 1; pan = .zero } }
    func clampPan() {
        let mx = (zoom - 1) * viewport.width / 2, my = (zoom - 1) * viewport.height / 2
        pan = CGSize(width: min(max(pan.width, -mx), mx), height: min(max(pan.height, -my), my))
    }
    var anchor = 0

    var twoPage = ReaderModel.pref("twoPage", true) { willSet { anchor = currentPage } didSet { relocate(); Self.save("twoPage", twoPage) } }
    var rtl = ReaderModel.pref("rtl", false) { willSet { anchor = currentPage } didSet { panelCache = [:]; pagePanelCache = [:]; relocate(); Self.save("rtl", rtl) } }
    var panelMode = false { didSet { panelIndex = 0; if panelMode { _ = panels(index) } } }
    var showOriginal = false { didSet { nsCache = [:] } }
    var curlStyle: CurlStyle = CurlStyle(rawValue: UserDefaults.standard.string(forKey: "reader.curlStyle") ?? "") ?? .random { didSet { UserDefaults.standard.set(curlStyle.rawValue, forKey: "reader.curlStyle") } }
    var curlEnabled = ReaderModel.pref("curl", true) { didSet { Self.save("curl", curlEnabled) } }
    var autoTranslate = ReaderModel.pref("auto2", false) { didSet { Self.save("auto2", autoTranslate) } }
    var sound = ReaderModel.pref("sound", false) { didSet { Self.save("sound", sound) } }
    var fullscreen = false
    var viewport = CGSize(width: 1000, height: 800) { didSet { if viewport != oldValue { panelCache = [:] } } }
    var curl: CurlJob?
    var freezeCurl: Double?                // tylko do testów
    var note = ""
    var turning = false

    @ObservationIgnored var panelCache: [Int: [CGRect]] = [:]
    @ObservationIgnored var pagePanelCache: [Int: [CGRect]] = [:]
    @ObservationIgnored var nsCache: [String: NSImage] = [:]
    @ObservationIgnored var origCache: [Int: CGImage] = [:]

    // MARK: ustawienia i pozycja (tylko liczby/flagi – bez nazw i treści)
    nonisolated static func pref(_ k: String, _ d: Bool) -> Bool {
        UserDefaults.standard.object(forKey: "reader.\(k)") as? Bool ?? d
    }
    static func save(_ k: String, _ v: Bool) { UserDefaults.standard.set(v, forKey: "reader.\(k)") }

    /// Identyfikator komiksu = skrót z liczby i nazw plików (nie z treści); sama liczba trafia do UserDefaults.
    /// Ustawiany przy otwarciu komiksu z archiwum: wtedy klucz biblioteki jest ten sam co przy pierwszym dodaniu.
    nonisolated(unsafe) static var keyOverride: String?
    static func key(_ pages: [Page], title: String = "") -> String {
        if let k = keyOverride { return k }
        return rawKey(pages, title: title)
    }
    nonisolated static func rawKey(_ pages: [Page], title: String = "") -> String {
        var h: UInt64 = 1469598103934665603
        for b in (title + "#" + pages.map(\.url.lastPathComponent).joined(separator: "|")).utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return "reader.pos.\(pages.count).\(h)"
    }
    func savePosition() {
        guard !comicKey.isEmpty, !pages.isEmpty else { return }
        UserDefaults.standard.set(currentPage, forKey: comicKey)
        if active { Library.shared.touch(key: comicKey, title: title, page: currentPage, count: pages.count, path: sourcePath, url: sourceURL) }
    }
    func savedPosition(for pages: [Page], title: String = "") -> Int? {
        UserDefaults.standard.object(forKey: Self.key(pages, title: title)) as? Int
    }

    /// Czyści wszystko z pamięci (wywoływane przy wyczyszczeniu sesji).
    func reset() {
        loadEpoch += 1; aspectCache = [:]
        active = false; pages = []; index = 0; panelIndex = 0; comicKey = ""; title = ""; sourcePath = nil; sourceURL = nil
        panelCache = [:]; pagePanelCache = [:]; nsCache = [:]; origCache = [:]; curl = nil; note = ""
        hqItems = []; if let d = hqDir { try? FileManager.default.removeItem(at: d); hqDir = nil }
    }

    // MARK: rozkładówki
    @ObservationIgnored var aspectCache: [Int: CGFloat] = [:]
    @ObservationIgnored var spreadCache: (key: String, list: [Spread]) = ("", [])
    @ObservationIgnored var loadEpoch = 0

    var spreads: [Spread] {
        let key = "\(loadEpoch)-\(pages.count)-\(twoPage)-\(rtl)"
        if spreadCache.key == key { return spreadCache.list }
        let l = buildSpreads(); spreadCache = (key, l); return l
    }

    /// Proporcje strony (szerokość/wysokość) z nagłówka pliku – bez dekodowania obrazu.
    func aspect(_ i: Int) -> CGFloat {
        if let a = aspectCache[i] { return a }
        var a: CGFloat = 0.7
        if pages.indices.contains(i), let s = CGImageSourceCreateWithURL(pages[i].url as CFURL, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
           let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat, h > 0 { a = w / h }
        aspectCache[i] = a; return a
    }

    /// Układ rozkładówek: strony poziome (szerokość > 1,12 × wysokość) zawsze na całą szerokość, pionowe łączone w pary;
    /// okładka i osamotniona strona pionowa (przed poziomą lub ostatnia) – na środku.
    func buildSpreads() -> [Spread] {
        let n = pages.count
        guard n > 0 else { return [] }
        if !twoPage { return (0..<n).map { Spread(solo: $0) } }
        let wide: CGFloat = 1.12
        var out: [Spread] = []
        var i = 0
        while i < n {
            if aspect(i) > wide { out.append(Spread(solo: i)); i += 1; continue }
            if i == 0 { out.append(Spread(solo: 0)); i += 1; continue }          // okładka stoi sama, na środku
            if i + 1 < n, aspect(i + 1) <= wide {
                out.append(rtl ? Spread(left: i + 1, right: i) : Spread(left: i, right: i + 1)); i += 2
            } else { out.append(Spread(solo: i)); i += 1 }
        }
        return out
    }

    /// Strony rozkładówki w kolejności czytania.
    func readingPages(_ s: Spread) -> [Int] {
        if let p = s.solo { return [p] }
        let order = rtl ? [s.right, s.left] : [s.left, s.right]
        return order.compactMap { $0 }
    }

    var currentPage: Int { spreads.indices.contains(index) ? (readingPages(spreads[index]).first ?? 0) : 0 }

    func spreadIndex(of page: Int) -> Int {
        spreads.firstIndex { readingPages($0).contains(page) } ?? 0
    }

    private func relocate() {
        index = spreadIndex(of: anchor); panelIndex = 0; panelCache = [:]; curl = nil
    }

    func load(_ pages: [Page], start: Int?, title: String = "", path: String? = nil, url: String? = nil) {
        loadEpoch += 1; aspectCache = [:]
        self.title = title; sourcePath = path; sourceURL = url
        comicKey = Self.key(pages, title: title)
        self.pages = pages.map { RPage(url: $0.url, translated: $0.result) }
        let s = min(max(start ?? 0, 0), max(pages.count - 1, 0))
        panelIndex = 0; panelCache = [:]; pagePanelCache = [:]; nsCache = [:]; origCache = [:]; curl = nil
        index = spreadIndex(of: s)
    }

    // MARK: obrazy
    func cg(_ i: Int) -> CGImage? {
        guard pages.indices.contains(i) else { return nil }
        if !showOriginal, let t = pages[i].translated { return t }
        if let o = origCache[i] { return o }
        if origCache.count > 8 { origCache = [:] }
        let o = ComicTranslator.load(pages[i].url); origCache[i] = o; return o
    }

    func ns(_ i: Int) -> NSImage? {
        let key = "\(i)-\(showOriginal)"
        if let n = nsCache[key] { return n }
        guard let c = cg(i) else { return nil }
        if nsCache.count > 10 { nsCache = [:] }
        let n = NSImage(cgImage: c, size: NSSize(width: c.width, height: c.height))
        nsCache[key] = n; return n
    }

    // MARK: układ
    func rects(_ si: Int) -> [PageRect] {
        let sp = spreads
        guard sp.indices.contains(si) else { return [] }
        let s = sp[si], v = viewport
        func fit(_ p: Int, in box: CGSize) -> CGSize? {
            guard let c = cg(p) else { return nil }
            let k = min(box.width / CGFloat(c.width), box.height / CGFloat(c.height))
            return CGSize(width: CGFloat(c.width) * k, height: CGFloat(c.height) * k)
        }
        if let p = s.solo, let z = fit(p, in: v) {
            return [PageRect(page: p, rect: CGRect(x: (v.width - z.width) / 2, y: (v.height - z.height) / 2, width: z.width, height: z.height))]
        }
        let half = CGSize(width: v.width / 2, height: v.height)
        var zl = s.left.flatMap { fit($0, in: half) }, zr = s.right.flatMap { fit($0, in: half) }
        // obie strony pary mają tę samą wysokość (jak w prawdziwej książce) i stykają się w grzbiecie – górne i dolne brzegi się zgadzają
        if let l = zl, let r = zr {
            let h = min(l.height, r.height)
            zl = CGSize(width: l.width * h / l.height, height: h); zr = CGSize(width: r.width * h / r.height, height: h)
        }
        var out: [PageRect] = []
        if let p = s.left, let z = zl {
            out.append(PageRect(page: p, rect: CGRect(x: half.width - z.width, y: (v.height - z.height) / 2, width: z.width, height: z.height)))
        }
        if let p = s.right, let z = zr {
            out.append(PageRect(page: p, rect: CGRect(x: half.width, y: (v.height - z.height) / 2, width: z.width, height: z.height)))
        }
        return out
    }

    // MARK: kadry (w obrębie rozkładówki, współrzędne ułamkowe widoku)
    func panels(_ si: Int) -> [CGRect] {
        if let p = panelCache[si] { return p }
        let sp = spreads
        guard sp.indices.contains(si) else { return [] }
        let rs = rects(si), v = viewport
        var out: [CGRect] = []
        for page in readingPages(sp[si]) {
            guard let pr = rs.first(where: { $0.page == page }) else { continue }
            let ps: [CGRect]
            if let c = pagePanelCache[page] { ps = c } else {
                ps = cg(page).map { PanelDetector.detect($0, rightToLeft: rtl) } ?? []
                pagePanelCache[page] = ps
            }
            for p in ps {
                let r = CGRect(x: pr.rect.minX + p.minX * pr.rect.width, y: pr.rect.minY + p.minY * pr.rect.height,
                               width: p.width * pr.rect.width, height: p.height * pr.rect.height)
                out.append(CGRect(x: r.minX / v.width, y: r.minY / v.height, width: r.width / v.width, height: r.height / v.height))
            }
        }
        panelCache[si] = out; return out
    }

    func transform() -> (CGFloat, CGSize) {
        guard panelMode else { return (1, .zero) }
        let ps = panels(index)
        guard ps.indices.contains(panelIndex) else { return (1, .zero) }
        let p = ps[panelIndex], v = viewport
        var z = min(0.94 / max(p.width, 0.001), 0.94 / max(p.height, 0.001))
        z = max(1, min(z, 6))
        return (z, CGSize(width: -(p.midX - 0.5) * v.width * z, height: -(p.midY - 0.5) * v.height * z))
    }

    // MARK: nawigacja
    @ObservationIgnored var lastTurn = Date.distantPast

    /// Czas animacji zależny od tempa naciskania: wolne naciśnięcia (≥ 2,2 s odstępu) = pełna, spokojna animacja,
    /// szybkie (≤ 0,35 s) = krótka; poniżej 0,15 s (przytrzymany klawisz) strony zmieniają się bez animacji.
    static func adaptiveDuration(interval dt: Double) -> Double {
        let slow = 1.9, fast = 0.35
        if dt >= 2.2 { return slow }
        if dt <= 0.35 { return fast }
        return fast + (dt - 0.35) / (2.2 - 0.35) * (slow - fast)
    }

    func go(forward: Bool) {
        guard !turning else { return }
        let now = Date(), dt = now.timeIntervalSince(lastTurn); lastTurn = now
        if curl != nil {
            guard freezeCurl == nil else { return }
            finishCurl()                                   // kolejne naciśnięcie w trakcie animacji: dokończ bieżącą od razu i zacznij następną
        }
        if panelMode {
            let ps = panels(index)
            if forward, panelIndex + 1 < ps.count { panelIndex += 1; return }
            if !forward, panelIndex > 0 { panelIndex -= 1; return }
        }
        let target = index + (forward ? 1 : -1)
        guard spreads.indices.contains(target) else { note = forward ? "To ostatnia strona." : "To pierwsza strona."; return }
        note = ""
        let tp = panelMode ? (forward ? 0 : max(panels(target).count - 1, 0)) : 0
        let structural = spreads[index].isSolo != spreads[target].isSolo && twoPage      // zmiana układu (poziomy ↔ para pionowych)
        if curlEnabled, dt >= 0.15, !structural, let job = makeCurl(to: target, forward: forward, targetPanel: tp) {
            turning = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 30_000_000)   // pozwól zbudować scenę 3D
                job.duration = Self.adaptiveDuration(interval: dt)
                job.start = Date()
                if self.sound { PageSound.play() }
                self.curl = job
                self.turning = false
                if self.freezeCurl == nil {
                    try? await Task.sleep(nanoseconds: UInt64((job.duration + 0.03) * 1e9))
                    if self.curl === job { self.finishCurl() }
                }
            }
        } else {
            if sound { PageSound.play() }
            if structural { withAnimation(.easeInOut(duration: 0.4)) { index = target; panelIndex = tp } } else { index = target; panelIndex = tp }
        }
    }

    private func makeCurl(to target: Int, forward: Bool, targetPanel: Int) -> CurlJob? {
        let sp = spreads
        let v = viewport
        guard v.width > 10, v.height > 10 else { return nil }
        let k = min(1.5, 1800 / max(v.width, v.height))
        let px = CGSize(width: v.width * k, height: v.height * k)
        var imgs: [Int: CGImage] = [:]
        for s in [sp[index], sp[target]] { for p in readingPages(s) { if let c = cg(p) { imgs[p] = c } } }
        let solo = sp[index].isSolo
        let fromRight = (forward != rtl)               // do przodu w LTR kartka leży po prawej; w manga (RTL) po lewej
        let dir: CGFloat = fromRight ? 1 : -1
        let cur = rects(index), tgt = rects(target)
        let mid = v.width / 2
        func crop(_ img: CGImage?, _ r: CGRect) -> CGImage? {
            img?.cropping(to: CGRect(x: (r.minX * k).rounded(), y: (r.minY * k).rounded(), width: max((r.width * k).rounded(), 1), height: max((r.height * k).rounded(), 1)))
        }
        let A = SpreadCompose.image(rects: cur, images: imgs, view: v, pixels: px, empty: SpreadCompose.clear, mirrored: false, spine: !solo)   // cień przy grzbiecie wypalony w teksturze kartki
        // rewers: w rozkładówce – prawdziwa strona, na którą przewracamy (pełne kolory); przy pojedynczej stronie – papier z delikatnym prześwitem
        let P = solo ? SpreadCompose.paperBack(rects: cur, images: imgs, view: v, pixels: px, mirrored: false)
                     : SpreadCompose.image(rects: tgt, images: imgs, view: v, pixels: px, empty: SpreadCompose.clear, mirrored: false, spine: true)
        let leafRect: CGRect, hinge: CGFloat, backRect: CGRect
        var stayPages: [PageRect] = [], revealPages: [PageRect] = [], startRect = CGRect.zero
        if solo {
            guard let pr = cur.first else { return nil }
            leafRect = pr.rect; backRect = pr.rect
            hinge = fromRight ? leafRect.minX : leafRect.maxX
            revealPages = tgt; startRect = pr.rect
        } else {
            let mine = cur.filter { fromRight ? $0.rect.midX > mid : $0.rect.midX < mid }
            let stay = cur.filter { fromRight ? $0.rect.midX <= mid : $0.rect.midX >= mid }
            let land = tgt.filter { fromRight ? $0.rect.midX <= mid : $0.rect.midX >= mid }    // strona, na której kartka wyląduje
            let reveal = tgt.filter { fromRight ? $0.rect.midX > mid : $0.rect.midX < mid }    // strona odsłaniana pod spodem
            guard !mine.isEmpty else { return nil }
            let boxes = (mine + land).map(\.rect)
            let hw = boxes.map { max(abs($0.minX - mid), abs($0.maxX - mid)) }.max() ?? 0
            let y0 = boxes.map(\.minY).min() ?? 0, y1 = boxes.map(\.maxY).max() ?? v.height
            guard hw > 10, y1 - y0 > 10 else { return nil }
            leafRect = CGRect(x: dir > 0 ? mid : mid - hw, y: y0, width: hw, height: y1 - y0)
            backRect = CGRect(x: dir > 0 ? mid - hw : mid, y: y0, width: hw, height: y1 - y0)
            hinge = mid
            stayPages = stay; revealPages = reveal; startRect = mine[0].rect
        }
        guard let front = crop(A, leafRect), let back = crop(P, backRect) else { return nil }
        // W rozkładówce kartka musi się obracać wokół grzbietu (bez odrywania od stosu): zwijanie i odlot tylko dla widoku jednej strony
        var style: CurlStyle = curlStyle == .random ? [CurlStyle.book, .book, .roll, .door, .fly].randomElement()! : curlStyle
        if !solo && (style == .roll || style == .fly) { style = curlStyle == .random ? [CurlStyle.book, .door].randomElement()! : .book }
        let skews: [Double] = [-0.65, -0.35, 0, 0.35, 0.65]               // losowy kąt przewracania: od rogu górnego, dolnego lub prosto
        let leaf = LeafSpec(hingeX: hinge, dir: dir, y0: leafRect.minY, y1: leafRect.maxY, length: leafRect.width, front: front, back: back,
                            skew: skews.randomElement() ?? 0, curl: Double.random(in: 0.75...1.15),
                            style: style)
        return CurlJob(view: v, leaf: leaf, solo: solo, stay: stayPages, reveal: revealPages, startRect: startRect, target: target, targetPanel: targetPanel)
    }

    func finishCurl() {
        guard let c = curl else { return }
        index = c.target; panelIndex = c.targetPanel; curl = nil
    }

    /// Podmienia wyniki tłumaczenia (bez zmiany strony/rozkładówki).
    func sync(_ src: [Page]) {
        guard src.count == pages.count else { return }
        var changed = false
        for i in src.indices where pages[i].translated !== src[i].result {
            pages[i].translated = src[i].result; changed = true
        }
        if changed { nsCache = [:]; panelCache = [:]; pagePanelCache = [:]; note = "" }
    }

    /// Strony bieżącej i następnej rozkładówki do przetłumaczenia (indeksy).
    func pagesNeeded() -> [Int] {
        let sp = spreads
        var out: [Int] = []
        for si in [index, index + 1] where sp.indices.contains(si) { out += readingPages(sp[si]) }
        return out
    }

    /// Home / End: pierwsza lub ostatnia rozkładówka.
    func goEdge(first: Bool) {
        guard curl == nil, !turning else { return }
        let t = first ? 0 : spreads.count - 1
        guard spreads.indices.contains(t), t != index || panelIndex != 0 else { note = first ? "To pierwsza strona." : "To ostatnia strona."; return }
        if sound { PageSound.play() }
        index = t; panelIndex = 0; note = ""
    }

    func jump(toPage page: Int) {
        guard curl == nil, pages.indices.contains(page) else { return }
        let s = spreadIndex(of: page)
        if s != index { index = s; panelIndex = 0 }
    }
}
