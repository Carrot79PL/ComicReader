import CoreGraphics
import CoreText
import Foundation

public enum Renderer {
    static func font(_ size: CGFloat) -> CTFont {
        for n in ["ComicSansMS-Bold", "ComicNeue-Bold", "ChalkboardSE-Bold", "HelveticaNeue-Bold"] {
            let f = CTFontCreateWithName(n as CFString, size, nil)
            if (CTFontCopyPostScriptName(f) as String) == n { return f }
        }
        return CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    }

    /// Dominujący kolor w pierścieniu wokół ramki (kwantyzacja 4-bit).
    static func dominantColor(_ px: [UInt8], W: Int, H: Int, rect: CGRect, pad: Int = 4) -> (CGFloat, CGFloat, CGFloat) {
        let x0 = max(Int(rect.minX) - pad, 0), y0 = max(Int(rect.minY) - pad, 0)
        let x1 = min(Int(rect.maxX) + pad, W), y1 = min(Int(rect.maxY) + pad, H)
        var cnt = [Int](repeating: 0, count: 4096)
        var sum = [(Int, Int, Int)](repeating: (0, 0, 0), count: 4096)
        for y in y0..<max(y1, y0) {
            for x in x0..<max(x1, x0) {
                if CGFloat(x) >= rect.minX, CGFloat(x) < rect.maxX, CGFloat(y) >= rect.minY, CGFloat(y) < rect.maxY { continue }
                let i = (y * W + x) * 4
                let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
                let k = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4)
                cnt[k] += 1; sum[k] = (sum[k].0 + r, sum[k].1 + g, sum[k].2 + b)
            }
        }
        guard let k = cnt.indices.max(by: { cnt[$0] < cnt[$1] }), cnt[k] > 0 else { return (1, 1, 1) }
        let n = CGFloat(cnt[k]) * 255
        return (CGFloat(sum[k].0) / n, CGFloat(sum[k].1) / n, CGFloat(sum[k].2) / n)
    }


    /// Odchylenie standardowe jasności w pierścieniu wokół ramki: duże = tło to grafika (nie dymek).
    static func ringStdDev(_ px: [UInt8], W: Int, H: Int, rect: CGRect, pad: Int = 6) -> CGFloat {
        let x0 = max(Int(rect.minX) - pad, 0), y0 = max(Int(rect.minY) - pad, 0)
        let x1 = min(Int(rect.maxX) + pad, W), y1 = min(Int(rect.maxY) + pad, H)
        var n = 0.0, sum = 0.0, sq = 0.0
        for y in y0..<max(y1, y0) {
            for x in x0..<max(x1, x0) {
                if CGFloat(x) >= rect.minX, CGFloat(x) < rect.maxX, CGFloat(y) >= rect.minY, CGFloat(y) < rect.maxY { continue }
                let i = (y * W + x) * 4
                let l = 0.299 * Double(px[i]) + 0.587 * Double(px[i + 1]) + 0.114 * Double(px[i + 2])
                n += 1; sum += l; sq += l * l
            }
        }
        guard n > 0 else { return 0 }
        let m = sum / n
        return CGFloat(max(sq / n - m * m, 0).squareRoot())
    }

    /// Udział dominującego koloru (kwantyzacja 4-bit) w pierścieniu: niski = tło to szumiąca grafika.
    static func dominantShare(_ px: [UInt8], W: Int, H: Int, rect: CGRect, pad: Int = 5) -> CGFloat {
        let x0 = max(Int(rect.minX) - pad, 0), y0 = max(Int(rect.minY) - pad, 0)
        let x1 = min(Int(rect.maxX) + pad, W), y1 = min(Int(rect.maxY) + pad, H)
        var cnt = [Int](repeating: 0, count: 4096); var total = 0
        for y in y0..<max(y1, y0) {
            for x in x0..<max(x1, x0) {
                if CGFloat(x) >= rect.minX, CGFloat(x) < rect.maxX, CGFloat(y) >= rect.minY, CGFloat(y) < rect.maxY { continue }
                let i = (y * W + x) * 4
                cnt[(Int(px[i]) >> 4) << 8 | (Int(px[i + 1]) >> 4) << 4 | (Int(px[i + 2]) >> 4)] += 1; total += 1
            }
        }
        return total == 0 ? 1 : CGFloat(cnt.max() ?? 0) / CGFloat(total)
    }

    /// Zamalowuje prostokąt gładkim przejściem barw z jego otoczenia (interpolacja Coonsa z czterech krawędzi).
    /// Zwraca średni kolor wypełnienia.
    @discardableResult
    static func smoothFill(_ px: [UInt8], data: UnsafeMutablePointer<UInt8>, W: Int, H: Int, region: CGRect) -> (CGFloat, CGFloat, CGFloat) {
        let x0 = max(Int(region.minX), 0), y0 = max(Int(region.minY), 0)
        let x1 = min(Int(region.maxX), W), y1 = min(Int(region.maxY), H)
        let w = x1 - x0, h = y1 - y0
        guard w > 2, h > 2 else { return (0.5, 0.5, 0.5) }
        typealias C = (Double, Double, Double)
        func at(_ x: Int, _ y: Int) -> C {
            let cx = min(max(x, 0), W - 1), cy = min(max(y, 0), H - 1)
            let i = (cy * W + cx) * 4
            return (Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
        }
        func avg(_ pts: [(Int, Int)]) -> C {
            var r = 0.0, g = 0.0, b = 0.0
            for (x, y) in pts { let c = at(x, y); r += c.0; g += c.1; b += c.2 }
            let n = Double(pts.count); return (r / n, g / n, b / n)
        }
        let top = (0..<w).map { i in avg((1...3).map { (x0 + i, y0 - $0) }) }
        let bot = (0..<w).map { i in avg((0..<3).map { (x0 + i, y1 + $0) }) }
        let lef = (0..<h).map { j in avg((1...3).map { (x0 - $0, y0 + j) }) }
        let rig = (0..<h).map { j in avg((0..<3).map { (x1 + $0, y0 + j) }) }
        let tl = top[0], tr = top[w - 1], bl = bot[0], br = bot[w - 1]
        var sr = 0.0, sg = 0.0, sb = 0.0
        for j in 0..<h {
            let v = Double(j) / Double(h - 1)
            for i in 0..<w {
                let u = Double(i) / Double(w - 1)
                func ch(_ k: KeyPath<C, Double>) -> Double {
                    let a = (1 - v) * top[i][keyPath: k] + v * bot[i][keyPath: k] + (1 - u) * lef[j][keyPath: k] + u * rig[j][keyPath: k]
                    let c = (1 - u) * (1 - v) * tl[keyPath: k] + u * (1 - v) * tr[keyPath: k] + (1 - u) * v * bl[keyPath: k] + u * v * br[keyPath: k]
                    return min(max(a - c, 0), 255)
                }
                let r = ch(\.0), g = ch(\.1), b = ch(\.2)
                let o = ((y0 + j) * W + (x0 + i)) * 4
                data[o] = UInt8(r); data[o + 1] = UInt8(g); data[o + 2] = UInt8(b); data[o + 3] = 255
                sr += r; sg += g; sb += b
            }
        }
        let n = Double(w * h) * 255
        return (CGFloat(sr / n), CGFloat(sg / n), CGFloat(sb / n))
    }

    static func attributed(_ text: String, size: CGFloat, color: CGColor, stroke: CGColor? = nil) -> NSAttributedString {
        var align = CTTextAlignment.center
        var lead: CGFloat = size * 0.1
        let ps = withUnsafePointer(to: &align) { a in
            withUnsafePointer(to: &lead) { l in
                CTParagraphStyleCreate([
                    CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: a),
                    CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: l),
                ], 2)
            }
        }
        var attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): ps,
        ]
        if let stroke {   // przejście obrysu (sam obrys, bez wypełnienia); wypełnienie rysujemy osobno na wierzchu
            attrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = stroke
            attrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = 14.0
        }
        return NSAttributedString(string: text, attributes: attrs)
    }

    /// Największy rozmiar czcionki, przy którym tekst mieści się w w×h.
    static func fit(_ text: String, w: CGFloat, h: CGFloat, color: CGColor, stroke: CGColor? = nil, maxSize: Int = 56) -> (CTFramesetter, CGSize, CGFloat) {
        var lo = 9, hi = max(maxSize, 10)
        var best: (CTFramesetter, CGSize, CGFloat)?
        while lo <= hi {
            let mid = (lo + hi) / 2
            let fs = CTFramesetterCreateWithAttributedString(attributed(text, size: CGFloat(mid), color: color, stroke: stroke))
            let s = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRange(), nil, CGSize(width: w, height: .greatestFiniteMagnitude), nil)
            if s.height <= h { best = (fs, s, CGFloat(mid)); lo = mid + 1 } else { hi = mid - 1 }
        }
        if let b = best { return b }
        let fs = CTFramesetterCreateWithAttributedString(attributed(text, size: 8, color: color, stroke: stroke))
        return (fs, CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRange(), nil, CGSize(width: w, height: .greatestFiniteMagnitude), nil), 8)
    }

    /// Dominujący kolor wewnątrz prostokąta (kwantyzacja 4-bit) – tło, bo tekst to mniejszość pikseli.
    static func modeColor(_ px: [UInt8], W: Int, H: Int, rect: CGRect) -> (CGFloat, CGFloat, CGFloat) {
        let x0 = max(Int(rect.minX), 0), y0 = max(Int(rect.minY), 0), x1 = min(Int(rect.maxX), W), y1 = min(Int(rect.maxY), H)
        var cnt = [Int](repeating: 0, count: 4096)
        var sum = [(Int, Int, Int)](repeating: (0, 0, 0), count: 4096)
        for y in y0..<max(y1, y0) {
            for x in x0..<max(x1, x0) {
                let i = (y * W + x) * 4
                let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
                let k = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4)
                cnt[k] += 1; sum[k] = (sum[k].0 + r, sum[k].1 + g, sum[k].2 + b)
            }
        }
        guard let k = cnt.indices.max(by: { cnt[$0] < cnt[$1] }), cnt[k] > 0 else { return (1, 1, 1) }
        let n = CGFloat(cnt[k]) * 255
        return (CGFloat(sum[k].0) / n, CGFloat(sum[k].1) / n, CGFloat(sum[k].2) / n)
    }

    /// Usuwa tylko piksele liter: wykrywa je jako odchylenie od koloru tła, powiększa maskę o 2 px
    /// i wypełnia je średnią z otoczenia (rozchodzenie od brzegów). Reszta balonu/grafiki zostaje nietknięta.
    static func eraseText(_ px: [UInt8], data: UnsafeMutablePointer<UInt8>, W: Int, H: Int, rect: CGRect) {
        let pad = 3
        let x0 = max(Int(rect.minX) - pad, 0), y0 = max(Int(rect.minY) - pad, 0)
        let x1 = min(Int(rect.maxX) + pad, W), y1 = min(Int(rect.maxY) + pad, H)
        let w = x1 - x0, h = y1 - y0
        guard w > 2, h > 2 else { return }
        // tło = dominujący kolor w pierścieniu WOKÓŁ tekstu (wewnątrz tekst bywa większością pikseli, np. biały napis na grafice)
        let bgc = dominantColor(px, W: W, H: H, rect: rect, pad: 6)
        let br = Int(bgc.0 * 255), bg = Int(bgc.1 * 255), bb = Int(bgc.2 * 255)
        var mask = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let i = ((y0 + y) * W + x0 + x) * 4
            let d = max(abs(Int(px[i]) - br), abs(Int(px[i + 1]) - bg), abs(Int(px[i + 2]) - bb))
            if d > 36 { mask[y * w + x] = true }
        } }
        // litery to mniejszość pikseli; jeśli maska pokrywa większość prostokąta, to nie tekst (grafika) – nic nie zamalowuj
        if Double(mask.filter { $0 }.count) > Double(w * h) * 0.55 { return }
        for _ in 0..<2 {   // dylatacja 3×3: łapie antyaliasing i poświatę liter
            var m2 = mask
            for y in 0..<h { for x in 0..<w where mask[y * w + x] {
                for dy in -1...1 { for dx in -1...1 {
                    let nx = x + dx, ny = y + dy
                    if nx >= 0, ny >= 0, nx < w, ny < h { m2[ny * w + nx] = true }
                } }
            } }
            mask = m2
        }
        // kolory robocze: znane = piksele spoza maski
        var col = [(Float, Float, Float)](repeating: (0, 0, 0), count: w * h)
        var known = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let k = y * w + x
            if !mask[k] { let i = ((y0 + y) * W + x0 + x) * 4; col[k] = (Float(px[i]), Float(px[i + 1]), Float(px[i + 2])); known[k] = true }
        } }
        if !known.contains(true) { for k in 0..<(w * h) { col[k] = (Float(br), Float(bg), Float(bb)); known[k] = true } }
        var remaining = known.filter { !$0 }.count
        var guardN = 0
        while remaining > 0, guardN < 80 {
            guardN += 1
            var upd: [(Int, (Float, Float, Float))] = []
            for y in 0..<h { for x in 0..<w where !known[y * w + x] {
                var n = 0; var r: Float = 0, g: Float = 0, b: Float = 0
                for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                    let nx = x + dx, ny = y + dy
                    if nx >= 0, ny >= 0, nx < w, ny < h, known[ny * w + nx] { let c = col[ny * w + nx]; r += c.0; g += c.1; b += c.2; n += 1 }
                } }
                if n > 0 { upd.append((y * w + x, (r / Float(n), g / Float(n), b / Float(n)))) }
            } }
            if upd.isEmpty { break }
            for (k, c) in upd { col[k] = c; known[k] = true }
            remaining -= upd.count
        }
        for y in 0..<h { for x in 0..<w where mask[y * w + x] {
            let k = y * w + x, o = ((y0 + y) * W + x0 + x) * 4, c = col[k]
            data[o] = UInt8(min(max(c.0, 0), 255)); data[o + 1] = UInt8(min(max(c.1, 0), 255)); data[o + 2] = UInt8(min(max(c.2, 0), 255)); data[o + 3] = 255
        } }
    }

    public static func render(_ image: CGImage, bubbles: [Bubble]) -> CGImage? {
        let W = image.width, H = image.height
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: W, height: H))
        let px = Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: W * H * 4))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let page = CGRect(x: 0, y: 0, width: W, height: H)
        for b in bubbles where !b.translated.isEmpty {
            if b.rect.height > CGFloat(H) * 0.4 || b.rect.width * b.rect.height > CGFloat(W * H) * 0.15 { continue }   // błąd wykrycia, nie dymek
            let lineH = b.rect.height / CGFloat(max(b.lines.count, 1))
            // 1) zetrzyj tylko litery oryginału (linia po linii)
            for l in (b.lines.isEmpty ? [TextLine(rect: b.rect, text: "", confidence: 1)] : b.lines) {
                // zabezpieczenie: prostokąt „linii” większy niż rozsądny wiersz tekstu to błąd wykrycia – nie zamalowuj
                if l.rect.height > CGFloat(H) * 0.12 || l.rect.width * l.rect.height > CGFloat(W * H) * 0.04 { continue }
                eraseText(px, data: data, W: W, H: H, rect: l.rect)
            }
            // 2) kolor tła pod tekstem → kolor tekstu o największym kontraście (WCAG) + obrys
            let base = (b.region ?? b.rect).union(b.rect)
            let r = base.insetBy(dx: -3, dy: -3).intersection(page)
            let (cr, cg, cb) = dominantColor(px, W: W, H: H, rect: r, pad: 6)
            func lin(_ c: CGFloat) -> CGFloat { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            let L = 0.2126 * lin(cr) + 0.7152 * lin(cg) + 0.0722 * lin(cb)
            let light = 1.05 / (L + 0.05) > (L + 0.05) / 0.05
            let txt = light ? CGColor(gray: 1, alpha: 1) : CGColor(gray: 0, alpha: 1)
            let outline = light ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
            let cgRect = CGRect(x: r.minX, y: CGFloat(H) - r.maxY, width: r.width, height: r.height)   // odwrócenie osi Y
            let (fs, size, fontSize) = fit(b.translated, w: cgRect.width * 0.94, h: cgRect.height * 0.94, color: txt, maxSize: Int(lineH * 1.5))
            let box = CGRect(x: cgRect.midX - cgRect.width * 0.47, y: cgRect.midY - size.height / 2,
                             width: cgRect.width * 0.94, height: size.height)
            let path = CGPath(rect: box, transform: nil)
            // najpierw obrys, potem wypełnienie – litery nie chudną
            let sfs = CTFramesetterCreateWithAttributedString(attributed(b.translated, size: fontSize, color: txt, stroke: outline))
            ctx.setTextDrawingMode(.stroke); ctx.setLineJoin(.round)
            CTFrameDraw(CTFramesetterCreateFrame(sfs, CFRange(), path, nil), ctx)
            ctx.setTextDrawingMode(.fill)
            CTFrameDraw(CTFramesetterCreateFrame(fs, CFRange(), path, nil), ctx)
        }
        return ctx.makeImage()
    }
}
