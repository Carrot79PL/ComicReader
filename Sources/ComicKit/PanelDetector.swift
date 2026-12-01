import CoreGraphics
import Foundation

/// Wykrywa kadry metodą XY-cut: rekurencyjnie tnie stronę po pustych rynnach (tło) między kadrami.
/// Zwraca prostokąty znormalizowane (0…1, początek w lewym górnym rogu) w kolejności czytania.
public enum PanelDetector {
    struct R { var x0: Int, y0: Int, x1: Int, y1: Int; var w: Int { x1 - x0 }; var h: Int { y1 - y0 } }

    public static func detect(_ image: CGImage, rightToLeft: Bool = false) -> [CGRect] {
        let sc = min(1.0, 900.0 / Double(max(image.width, image.height)))
        let W = max(Int(Double(image.width) * sc), 8), H = max(Int(Double(image.height) * sc), 8)
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: W, height: H))
        let px = Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: W * H))

        var border: [UInt8] = []
        for x in 0..<W { border.append(px[x]); border.append(px[(H - 1) * W + x]) }
        for y in 0..<H { border.append(px[y * W]); border.append(px[y * W + W - 1]) }
        border.sort()
        let bg = Int(border[border.count / 2])
        let ink = px.map { abs(Int($0) - bg) > 40 }

        let thr = 0.004                                  // wiersz/kolumna prawie pusta = rynna
        let minGutter = max(4, Int(0.006 * Double(max(W, H))))
        let minArea = Int(0.012 * Double(W * H))

        /// Rynna to linia (wiersz/kolumna) jednolita – dowolnego koloru tła: białego, czarnego, szarego, cienia przy grzbiecie
        /// albo koloru papieru. Zwraca udział pikseli odbiegających od koloru linii (dev), a 1 gdy kolor linii nie przypomina tła.
        var legacy = false   // drugi przebieg: klasyczny (piksel różny od koloru tła o >40)
        func lineScore(_ vals: [UInt8]) -> Double {
            if legacy { return Double(vals.filter { abs(Int($0) - bg) > 40 }.count) / Double(vals.count) }
            var hist = [Int](repeating: 0, count: 64)
            for v in vals { hist[Int(v) >> 2] += 1 }
            let k = hist.indices.max { hist[$0] < hist[$1] }!
            let mode = k * 4 + 2
            // piksele w sąsiednich przedziałach też są „tłem” (łagodny gradient cienia)
            var near = 0   // szum skanu/JPEG: ±5 przedziałów (±20 poziomów) wokół koloru linii
            for j in max(k - 5, 0)...min(k + 5, 63) { near += hist[j] }
            let dev = 1 - Double(near) / Double(vals.count)
            if abs(mode - bg) <= 28 { return dev }                       // kolor tła strony
            if mode < bg, bg - mode <= 130, dev <= 0.01 { return dev }   // cień przy grzbiecie (ciemniejszy, ale idealnie jednolity)
            return 1
        }
        func rowFrac(_ y: Int, _ r: R) -> Double { lineScore(Array(px[(y * W + r.x0)..<(y * W + r.x1)])) }
        func colFrac(_ x: Int, _ r: R) -> Double { lineScore((r.y0..<r.y1).map { px[$0 * W + x] }) }
        func trim(_ r: R) -> R? {
            var y0 = r.y0, y1 = r.y1, x0 = r.x0, x1 = r.x1
            while y0 < y1, rowFrac(y0, r) <= thr { y0 += 1 }
            while y1 > y0, rowFrac(y1 - 1, r) <= thr { y1 -= 1 }
            guard y1 > y0 else { return nil }
            let t = R(x0: x0, y0: y0, x1: x1, y1: y1)
            while x0 < x1, colFrac(x0, t) <= thr { x0 += 1 }
            while x1 > x0, colFrac(x1 - 1, t) <= thr { x1 -= 1 }
            guard x1 > x0 else { return nil }
            return R(x0: x0, y0: y0, x1: x1, y1: y1)
        }
        /// Segmenty treści rozdzielone rynnami ≥ minGutter.
        func segments(_ n: Int, _ empty: (Int) -> Bool) -> [(Int, Int)] {
            var out: [(Int, Int)] = [], start: Int? = nil, i = 0
            while i < n {
                if empty(i) {
                    var j = i; while j < n, empty(j) { j += 1 }
                    if j - i >= minGutter, let s = start { out.append((s, i)); start = nil }
                    else if j - i < minGutter, start == nil { start = i }
                    i = j
                } else { if start == nil { start = i }; i += 1 }
            }
            if let s = start { out.append((s, n)) }
            return out
        }
        func split(_ r0: R, _ depth: Int) -> [R] {
            guard let r = trim(r0), r.w * r.h >= minArea else { return [] }
            if depth < 8 {
                let rf = (r.y0..<r.y1).map { rowFrac($0, r) }, cf = (r.x0..<r.x1).map { colFrac($0, r) }
                // pełna rynna pozioma (nawet przy szumie skanu) ma pierwszeństwo – daje poprawną kolejność wierszy
                for t in [0.004, 0.015, 0.04] {
                    let hs = segments(r.h) { rf[$0] <= t }
                    if hs.count >= 2, t == 0.004 || hs.allSatisfy({ ($0.1 - $0.0) * r.w >= 2 * minArea }) {
                        return hs.flatMap { split(R(x0: r.x0, y0: r.y0 + $0.0, x1: r.x1, y1: r.y0 + $0.1), depth + 1) }
                    }
                }
                for t in [0.004, 0.015, 0.04, 0.08] {
                    let strict = t == 0.004
                    let hs = segments(r.h) { rf[$0] <= t }
                    if hs.count >= 2, strict || hs.allSatisfy({ ($0.1 - $0.0) * r.w >= 2 * minArea }) {
                        return hs.flatMap { split(R(x0: r.x0, y0: r.y0 + $0.0, x1: r.x1, y1: r.y0 + $0.1), depth + 1) }
                    }
                    var vs = segments(r.w) { cf[$0] <= t }
                    if vs.count >= 2, strict || vs.allSatisfy({ ($0.1 - $0.0) * r.h >= 2 * minArea }) {
                        if rightToLeft { vs.reverse() }
                        return vs.flatMap { split(R(x0: r.x0 + $0.0, y0: r.y0, x1: r.x0 + $0.1, y1: r.y1), depth + 1) }
                    }
                }
            }
            return [r]
        }
        var panels = split(R(x0: 0, y0: 0, x1: W, y1: H), 0)
        if panels.count < 2 { legacy = true; panels = split(R(x0: 0, y0: 0, x1: W, y1: H), 0); legacy = false }
        if panels.count < 2 { panels = components() }
        // drobne paski (resztki ramek, numery stron, stopki) nie są kadrami
        if panels.count >= 3 {
            let kept = panels.filter { Double($0.w) >= 0.06 * Double(W) && Double($0.h) >= 0.05 * Double(H) }
            if kept.count >= 2 { panels = kept }
        }
        guard panels.count >= 2 else { return [] }
        return panels.map { CGRect(x: Double($0.x0) / Double(W), y: Double($0.y0) / Double(H),
                                   width: Double($0.w) / Double(W), height: Double($0.h) / Double(H)) }

        /// Zapas dla ukośnych/nieregularnych układów: spójne obszary treści po pogrubieniu maski.
        func components() -> [R] {
            let rad = 2
            // tablica sum (integral image) -> szybkie pogrubienie
            var sat = [Int32](repeating: 0, count: (W + 1) * (H + 1))
            for y in 0..<H { var row: Int32 = 0
                for x in 0..<W { row += ink[y * W + x] ? 1 : 0; sat[(y + 1) * (W + 1) + x + 1] = sat[y * (W + 1) + x + 1] + row } }
            func any(_ x: Int, _ y: Int) -> Bool {
                let x0 = max(x - rad, 0), y0 = max(y - rad, 0), x1 = min(x + rad + 1, W), y1 = min(y + rad + 1, H)
                return sat[y1 * (W + 1) + x1] - sat[y0 * (W + 1) + x1] - sat[y1 * (W + 1) + x0] + sat[y0 * (W + 1) + x0] > 0
            }
            var mask = [Bool](repeating: false, count: W * H)
            for y in 0..<H { for x in 0..<W { mask[y * W + x] = any(x, y) } }
            var label = [Int32](repeating: 0, count: W * H)
            var boxes: [R] = [], next: Int32 = 0
            var stack: [Int] = []
            for start in 0..<(W * H) where mask[start] && label[start] == 0 {
                next += 1; label[start] = next; stack = [start]
                var b = R(x0: start % W, y0: start / W, x1: start % W + 1, y1: start / W + 1)
                while let p = stack.popLast() {
                    let x = p % W, y = p / W
                    b.x0 = min(b.x0, x); b.x1 = max(b.x1, x + 1); b.y0 = min(b.y0, y); b.y1 = max(b.y1, y + 1)
                    for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < W && ny < H {
                        let q = ny * W + nx
                        if mask[q], label[q] == 0 { label[q] = next; stack.append(q) }
                    }
                }
                let inset = R(x0: b.x0 + rad, y0: b.y0 + rad, x1: b.x1 - rad, y1: b.y1 - rad)
                if inset.w > 0, inset.h > 0, inset.w * inset.h >= minArea { boxes.append(inset) }
            }
            // kolejność czytania: wiersze (nakładanie w pionie), w wierszu lewo→prawo (lub odwrotnie)
            boxes.sort { $0.y0 < $1.y0 }
            var rows: [[R]] = []
            for b in boxes {
                if let i = rows.firstIndex(where: { row in
                    let top = row.map(\.y0).min()!, bot = row.map(\.y1).max()!
                    let ov = min(bot, b.y1) - max(top, b.y0)
                    return Double(ov) > 0.5 * Double(min(bot - top, b.h))
                }) { rows[i].append(b) } else { rows.append([b]) }
            }
            return rows.flatMap { $0.sorted { rightToLeft ? $0.x0 > $1.x0 : $0.x0 < $1.x0 } }
        }
    }
}
