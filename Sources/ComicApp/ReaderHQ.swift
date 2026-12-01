import SwiftUI
import ComicKit

/// Doostrzanie powiększonego widoku w czytniku (kadr z autozoomu ORAZ ręczny zoom): widoczny wycinek strony (z zapasem)
/// przechodzi przez Real-ESRGAN (RAM-dysk) i po chwili płynnie zastępuje rozmyty, powiększony oryginał.
/// Działa przy włączonym przełączniku „Popraw jakość”.
struct HQItem: Identifiable {
    let id = UUID()
    var page: Int
    var showOriginal: Bool
    var translated: Bool
    var frac: CGRect          // ułamek strony (0…1, początek w lewym górnym rogu)
    var image: NSImage
}

extension ReaderModel {
    static var hqEnabled: Bool { false }

    /// Obszar zawartości (współrzędne widoku przed transformacjami) aktualnie widoczny na ekranie.
    func visibleContentRect() -> CGRect {
        let v = viewport, c = CGPoint(x: v.width / 2, y: v.height / 2)
        let (z, off) = transform()
        func inv(_ s: CGPoint) -> CGPoint {
            let q = CGPoint(x: c.x + (s.x - c.x - pan.width) / zoom, y: c.y + (s.y - c.y - pan.height) / zoom)
            return CGPoint(x: c.x + (q.x - c.x - off.width) / z, y: c.y + (q.y - c.y - off.height) / z)
        }
        let a = inv(.zero), b = inv(CGPoint(x: v.width, y: v.height))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    var effectiveScale: CGFloat { transform().0 * zoom }

    private func isTranslated(_ p: Int) -> Bool { pages.indices.contains(p) && pages[p].translated != nil }

    /// Regiony stron do doostrzenia (ułamki) dla bieżącego widoku; puste, gdy powiększenie jest małe.
    func hqRegions(margin: CGFloat) -> [(page: Int, frac: CGRect)] {
        guard active, curl == nil, viewport.width > 10, effectiveScale >= 1.3 else { return [] }
        let vis = visibleContentRect()
        var out: [(Int, CGRect)] = []
        for pr in rects(index) where pr.rect.width > 1 && pr.rect.height > 1 {
            let inter = vis.intersection(pr.rect)
            guard !inter.isNull, inter.width > 8, inter.height > 8 else { continue }
            var f = CGRect(x: (inter.minX - pr.rect.minX) / pr.rect.width, y: (inter.minY - pr.rect.minY) / pr.rect.height,
                           width: inter.width / pr.rect.width, height: inter.height / pr.rect.height)
            f = f.insetBy(dx: -f.width * margin, dy: -f.height * margin).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            out.append((pr.page, f))
        }
        return out
    }

    /// Nakładki do narysowania: (obraz, prostokąt w współrzędnych widoku) dla gotowych doostrzonych wycinków bieżących stron.
    func hqOverlays() -> [(id: UUID, image: NSImage, rect: CGRect)] {
        guard !hqItems.isEmpty, active, curl == nil else { return [] }
        var out: [(UUID, NSImage, CGRect)] = []
        for pr in rects(index) {
            for it in hqItems where it.page == pr.page && it.showOriginal == showOriginal && it.translated == isTranslated(pr.page) {
                out.append((it.id, it.image, CGRect(x: pr.rect.minX + it.frac.minX * pr.rect.width, y: pr.rect.minY + it.frac.minY * pr.rect.height,
                                                    width: it.frac.width * pr.rect.width, height: it.frac.height * pr.rect.height)))
            }
        }
        return out
    }

    func loadHQ() async {
        guard Self.hqEnabled, Upscaler.shared.available else { return }
        let first = hqRegions(margin: 0)
        // widok już pokryty gotowym wycinkiem → nic do roboty
        func covered(_ r: (page: Int, frac: CGRect)) -> Bool {
            hqItems.contains { $0.page == r.page && $0.showOriginal == showOriginal && $0.translated == isTranslated(r.page) && $0.frac.insetBy(dx: -0.002, dy: -0.002).contains(r.frac) }
        }
        guard first.contains(where: { !covered($0) }) else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)                 // nie ostrz widoków mijanych w przelocie
        guard !Task.isCancelled else { return }
        let now = hqRegions(margin: 0.25)
        let need = hqRegions(margin: 0)
        for (i, r) in now.enumerated() where i < need.count && !covered(need[i]) {
            guard !Task.isCancelled, let c = cg(r.page) else { return }
            let W = CGFloat(c.width), H = CGFloat(c.height)
            let px = CGRect(x: floor(r.frac.minX * W), y: floor(r.frac.minY * H), width: ceil(r.frac.width * W) + 1, height: ceil(r.frac.height * H) + 1)
                .intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
            guard max(px.width, px.height) <= 1200, px.width > 8, px.height > 8, let crop = c.cropping(to: px) else { continue }   // większy wycinek jest już ostry
            if hqDir == nil { hqDir = await Task.detached { SecureWorkspace.shared.makeFolder() }.value }
            guard let dir = hqDir else { return }
            let src = dir.appendingPathComponent(UUID().uuidString + ".png")
            ComicTranslator.save(crop, to: src)
            let out = await Upscaler.shared.enhance(src, into: dir)
            try? FileManager.default.removeItem(at: src)
            guard let out else { continue }
            let img = ComicTranslator.load(out)
            try? FileManager.default.removeItem(at: out)
            guard let img else { continue }
            if hqItems.count > 16 { hqItems.removeFirst(hqItems.count - 12) }
            hqItems.append(HQItem(page: r.page, showOriginal: showOriginal, translated: isTranslated(r.page),
                                  frac: CGRect(x: px.minX / W, y: px.minY / H, width: px.width / W, height: px.height / H),
                                  image: NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))))
        }
    }
}
