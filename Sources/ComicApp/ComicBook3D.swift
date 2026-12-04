import SwiftUI
import SceneKit

/// Fotorealistyczny zeszyt komiksowy w 3D: okładki z lakierem i zagięciem przy grzbiecie, blok kartek z widocznymi krawędziami,
/// zszywki na grzbiecie. Materiały PBR – odbicia „softboxów” przesuwają się razem z ruchem kamery.
enum ComicBook3D {
    static let W: CGFloat = 1.0, H: CGFloat = 1.45, T: CGFloat = 0.12

    /// Okładka z „życiem”: zagięcie przy grzbiecie, delikatne przetarcia krawędzi, drobne ziarno papieru.
    static func realisticCover(_ img: CGImage, seed: Int) -> CGImage {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        let R = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(img, in: R)
        let fw = CGFloat(w), fh = CGFloat(h)
        // zagięcie przy grzbiecie: ciemna wąska linia i miękki cień, tuż obok jasna krawędź
        let crease = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0, alpha: 0.55), CGColor(gray: 0, alpha: 0.22), CGColor(gray: 0, alpha: 0),
                                                                                        CGColor(gray: 1, alpha: 0.10), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 0.35, 0.7, 0.85, 1])!
        ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: 0, width: fw * 0.075, height: fh))
        ctx.drawLinearGradient(crease, start: .zero, end: CGPoint(x: fw * 0.075, y: 0), options: []); ctx.restoreGState()
        // ogólny „lakier”: lekkie rozjaśnienie od góry, przyciemnienie na dole
        let sheen = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 1, alpha: 0.07), CGColor(gray: 0, alpha: 0.10)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: fh), end: .zero, options: [])
        // przetarcia krawędzi i rogów (jasne ubytki farby), deterministycznie z seeda
        var rng = SeededRNG(seed: UInt64(bitPattern: Int64(seed)) &+ 0x9E37)
        for _ in 0..<70 {
            let edge = Int(rng.next() % 4), t = CGFloat(rng.unit())
            let len = 2 + CGFloat(rng.unit()) * fw * 0.025, thick = 0.6 + CGFloat(rng.unit()) * 1.4
            var rect: CGRect
            switch edge {
            case 0: rect = CGRect(x: t * fw, y: 0, width: len, height: thick)
            case 1: rect = CGRect(x: t * fw, y: fh - thick, width: len, height: thick)
            case 2: rect = CGRect(x: fw - thick, y: t * fh, width: thick, height: len)
            default: rect = CGRect(x: 0, y: t * fh, width: thick * 0.7, height: len)
            }
            ctx.setFillColor(CGColor(red: 0.93, green: 0.91, blue: 0.86, alpha: 0.55 + CGFloat(rng.unit()) * 0.35)); ctx.fill(rect)
        }
        // zgniecione rogi: jaśniejsze trójkąty na dwóch rogach
        for (cx, cy, sx, sy) in [(fw, fh, -1.0, -1.0), (fw, 0.0, -1.0, 1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            let s = fw * 0.03
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 0.97, alpha: 0.16))
            ctx.move(to: CGPoint(x: cx, y: cy)); ctx.addLine(to: CGPoint(x: cx + sx * s, y: cy)); ctx.addLine(to: CGPoint(x: cx, y: cy + sy * s)); ctx.closePath(); ctx.fillPath()
        }
        // ziarno papieru
        for _ in 0..<(w * h / 90) {
            let x = CGFloat(rng.unit()) * fw, y = CGFloat(rng.unit()) * fh
            ctx.setFillColor(CGColor(gray: rng.unit() > 0.5 ? 1 : 0, alpha: 0.035)); ctx.fill(CGRect(x: x, y: y, width: 1.2, height: 1.2))
        }
        return ctx.makeImage() ?? img
    }

    /// Krawędź bloku kartek: drobne, nieregularne prążki (kartki) na kremowym tle, lekko zażółcone przy brzegach.
    static func pageEdgeImage(horizontal: Bool, base: NSColor = NSColor(red: 0.93, green: 0.89, blue: 0.79, alpha: 1), gilded: Bool = false) -> CGImage {
        let w = horizontal ? 8 : 256, h = horizontal ? 256 : 8     // prążki biegną równolegle do okładek
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(base.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var rng = SeededRNG(seed: 77)
        let n = 256
        for i in 0..<n {
            let t = CGFloat(i) / CGFloat(n)
            let shade = 0.80 + 0.17 * CGFloat(rng.unit())
            let bc = base.usingColorSpace(.sRGB) ?? base
            let c = gilded ? CGColor(red: 0.95 * shade, green: 0.80 * shade, blue: 0.40 * shade, alpha: 0.5 + CGFloat(rng.unit()) * 0.3) : CGColor(red: bc.redComponent * shade * 1.05, green: bc.greenComponent * shade * 1.02, blue: bc.blueComponent * shade * 1.0, alpha: 0.55 + CGFloat(rng.unit()) * 0.3)
            ctx.setFillColor(c)
            if horizontal { ctx.fill(CGRect(x: 0, y: t * CGFloat(h), width: CGFloat(w), height: 0.9)) } else { ctx.fill(CGRect(x: t * CGFloat(w), y: 0, width: 0.9, height: CGFloat(h))) }
        }
        return ctx.makeImage()!
    }

    /// Studyjne oświetlenie dla PBR: jasne softboxy odbijane w lakierze okładki.
    static let environment: CGImage = {
        let w = 1024, h = 512
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0.62, alpha: 1), CGColor(gray: 0.85, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: CGFloat(h)), options: [])
        func box(_ r: CGRect, _ a: CGFloat) {
            for k in stride(from: 5, through: 1, by: -1) {                 // stopniowane halo = miękkie brzegi odbicia
                ctx.setFillColor(CGColor(gray: 1, alpha: a * 0.22)); ctx.fill(r.insetBy(dx: -CGFloat(k) * 14, dy: -CGFloat(k) * 14))
            }
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.9)); ctx.fill(r)
        }
        box(CGRect(x: 330, y: 330, width: 140, height: 120), 0.3)     // górny lewy softbox (przed sceną)
        box(CGRect(x: 600, y: 300, width: 220, height: 90), 0.25)     // górny prawy, szeroki
        box(CGRect(x: 120, y: 190, width: 60, height: 160), 0.2)      // pasek z lewej
        return ctx.makeImage()!
    }()

    static func pbr(_ contents: Any, roughness: CGFloat, metalness: CGFloat = 0) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased
        m.diffuse.contents = contents; m.roughness.contents = roughness; m.metalness.contents = metalness
        m.diffuse.mipFilter = .linear; m.diffuse.minificationFilter = .linear; m.diffuse.magnificationFilter = .linear
        return m
    }

    /// Siatka okładki z niedoskonałościami: wygięcie ku krawędzi bocznej (przy grzbiecie płasko), uniesiony narożnik, łagodne fale papieru.
    static func coverMesh(seed: Int) -> SCNGeometry {
        var rng = SeededRNG(seed: UInt64(bitPattern: Int64(seed)) &+ 4242)
        let bow = 0.010 + CGFloat(rng.unit()) * 0.014                      // wygięcie krawędzi bocznej
        let curlAmp = CGFloat(rng.unit()) * 0.034                           // uniesienie rogu
        let curlTop = rng.unit() > 0.5                                      // który róg
        let ph1 = CGFloat(rng.unit()) * 6.28, ph2 = CGFloat(rng.unit()) * 6.28
        let sag = (CGFloat(rng.unit()) - 0.5) * 0.012                       // lekkie wygięcie wzdłuż wysokości
        func f(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            let u = x + W / 2, v = y / H + 0.5                              // u: 0 (grzbiet) … 1 (krawędź), v: 0 dół … 1 góra
            var z = bow * u * u + sag * sin(.pi * v) * u
            let d = max(0, u + (curlTop ? v : 1 - v) - 1.35) / 0.65         // odległość od przekątnej przy wybranym rogu
            z += curlAmp * d * d
            z += 0.0022 * sin(4.2 * u + ph1) * cos(3.1 * v + ph2) * u       // fale papieru
            return z
        }
        let nx = 22, ny = 32
        var pos: [SCNVector3] = [], nrm: [SCNVector3] = [], uv: [CGPoint] = [], idx: [UInt32] = []
        let e: CGFloat = 0.002
        for j in 0...ny {
            for i in 0...nx {
                let x = -W / 2 + W * CGFloat(i) / CGFloat(nx), y = -H / 2 + H * CGFloat(j) / CGFloat(ny)
                pos.append(SCNVector3(x, y, f(x, y)))
                let fx = (f(x + e, y) - f(x - e, y)) / (2 * e), fy = (f(x, y + e) - f(x, y - e)) / (2 * e)
                let l = sqrt(fx * fx + fy * fy + 1)
                nrm.append(SCNVector3(-fx / l, -fy / l, 1 / l))
                uv.append(CGPoint(x: CGFloat(i) / CGFloat(nx), y: 1 - CGFloat(j) / CGFloat(ny)))
            }
        }
        for j in 0..<ny { for i in 0..<nx {
            let a = UInt32(j * (nx + 1) + i), b = a + 1, c = a + UInt32(nx + 1), d = c + 1
            idx += [a, b, d, a, d, c]
        } }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nrm), SCNGeometrySource(textureCoordinates: uv)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        return g
    }

    /// Zbiera cały zeszyt w jeden węzeł o tych samych wymiarach co dotychczasowe pudełko (1 × 1,45 × 0,05).
    static func make(cover: CGImage, name: String, seed: Int, title: String = "") -> SCNNode {
        let root = SCNNode(); root.name = name
        let body = SCNNode(); body.name = name; root.addChildNode(body)
        // drobne odchylenie egzemplarza: lekko przekręcony i skręcony, jak ręcznie ułożony
        var rr = SeededRNG(seed: UInt64(bitPattern: Int64(seed)) &+ 99)
        body.eulerAngles = SCNVector3((CGFloat(rr.unit()) - 0.5) * 0.012, (CGFloat(rr.unit()) - 0.5) * 0.03, (CGFloat(rr.unit()) - 0.5) * 0.02)
        func add(_ g: SCNGeometry, _ pos: SCNVector3) { let n = SCNNode(geometry: g); n.name = name; n.position = pos; body.addChildNode(n) }
        let ct: CGFloat = 0.005
        // okładka przednia: falista siatka z lakierem (niska chropowatość, wyraźny połysk)
        let front = coverMesh(seed: seed)
        let fm = pbr(realisticCover(cover, seed: seed), roughness: 0.36); fm.isDoubleSided = true
        front.materials = [fm]
        add(front, SCNVector3(0, 0, T / 2 - ct / 2))
        let edge = pbr(NSColor(white: 0.82, alpha: 1), roughness: 0.7)
        // okładka tylna: ciemniejsza, matowa, lekko wygięta w przeciwną stronę
        let back = coverMesh(seed: seed &+ 7)
        let bm = pbr(NSColor(white: 0.30, alpha: 1), roughness: 0.55); bm.isDoubleSided = true
        back.materials = [bm]
        let bn = SCNNode(geometry: back); bn.name = name; bn.position = SCNVector3(0, 0, -(T / 2 - ct / 2)); bn.scale = SCNVector3(1, 1, -1); body.addChildNode(bn)
        // blok kartek
        let bt = T - 2 * ct
        let block = SCNBox(width: W - 0.012, height: H - 0.012, length: bt, chamferRadius: 0)
        // odmiana krawędzi z hasha: kremowa, biała, pożółkła, złocona, barwiona na czerwono lub niebiesko
        var er = SeededRNG(seed: UInt64(bitPattern: Int64(seed)) &+ 515)
        let variant = Int(er.next() % 8)
        let edgeBase: NSColor = [NSColor(red: 0.93, green: 0.89, blue: 0.79, alpha: 1), NSColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1), NSColor(red: 0.88, green: 0.80, blue: 0.58, alpha: 1),
                                 NSColor(red: 0.93, green: 0.89, blue: 0.79, alpha: 1), NSColor(red: 0.62, green: 0.14, blue: 0.14, alpha: 1), NSColor(red: 0.16, green: 0.26, blue: 0.52, alpha: 1)][min(variant, 5)]
        let gilded = variant == 3
        let vEdge = pbr(pageEdgeImage(horizontal: false, base: edgeBase, gilded: gilded), roughness: gilded ? 0.35 : 0.9)      // prawa krawędź (prążki pionowe)
        let hEdge = pbr(pageEdgeImage(horizontal: true, base: edgeBase, gilded: gilded), roughness: gilded ? 0.35 : 0.9)       // góra/dół
        if gilded { vEdge.metalness.contents = 0.85; hEdge.metalness.contents = 0.85 }
        let paper = pbr(NSColor(red: 0.93, green: 0.89, blue: 0.80, alpha: 1), roughness: 0.9)
        block.materials = [paper, vEdge, paper, paper, hEdge, hEdge]
        add(block, SCNVector3(-0.004 + (CGFloat(rr.unit()) - 0.5) * 0.006, (CGFloat(rr.unit()) - 0.5) * 0.008, 0))
        // grzbiet: wąski pasek w kolorze okładki z dwiema zszywkami
        let spine = SCNBox(width: 0.012, height: H, length: T, chamferRadius: 0.004)
        let base = dominantColor(cover)
        let sm = pbr(base.blended(withFraction: 0.25, of: .black) ?? base, roughness: 0.4)
        let label = pbr(spineImage(title: title, color: base, seed: seed), roughness: 0.4)       // lewa ściana = grzbiet z tytułem
        spine.materials = [sm, sm, sm, label, sm, sm]
        add(spine, SCNVector3(-W / 2 + 0.002, 0, 0))
        for y in [-0.66, 0.66] as [CGFloat] {
            let st = SCNBox(width: 0.0025, height: 0.085, length: 0.014, chamferRadius: 0.0008)
            let sm2 = pbr(NSColor(white: 0.78, alpha: 1), roughness: 0.28, metalness: 1)
            st.materials = [sm2, sm2, sm2, sm2, sm2, sm2]
            add(st, SCNVector3(-W / 2 - 0.0048, y, 0))
        }
        if er.next() % 3 == 0 {                                              // wstążka-zakładka wystająca z dołu bloku
            let rb = SCNBox(width: 0.016, height: 0.20, length: 0.004, chamferRadius: 0)
            let rc = NSColor(hue: CGFloat(er.unit()), saturation: 0.75, brightness: 0.78, alpha: 1)
            let rm = pbr(rc, roughness: 0.45); rb.materials = [rm, rm, rm, rm, rm, rm]
            let rn = SCNNode(geometry: rb); rn.name = name; rn.position = SCNVector3(-0.12 + CGFloat(er.unit()) * 0.1, -H / 2 - 0.085, 0.004); rn.eulerAngles = SCNVector3(0, 0, (CGFloat(er.unit()) - 0.5) * 0.12)
            body.addChildNode(rn)
        }
        return root
    }

    /// Dominujący kolor okładki: najczęstszy „kubełek” barwy, z preferencją dla nasyconych (biel/czerń/szarość tła liczą się słabiej).
    static func dominantColor(_ img: CGImage) -> NSColor {
        let s = 48
        guard let ctx = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let d = { ctx in ctx.interpolationQuality = .medium; ctx.draw(img, in: CGRect(x: 0, y: 0, width: s, height: s)); return ctx.data?.assumingMemoryBound(to: UInt8.self) }(ctx) else { return .darkGray }
        var bins: [Int: (w: Double, r: Double, g: Double, b: Double)] = [:]
        for i in 0..<(s * s) {
            let r = Double(d[i * 4]) / 255, g = Double(d[i * 4 + 1]) / 255, b = Double(d[i * 4 + 2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b), sat = mx == 0 ? 0 : (mx - mn) / mx
            let w = 0.15 + sat * sat * 2 * (mx > 0.15 ? 1 : 0.2)            // nasycone jasne kolory ważą najwięcej
            let k = Int(r * 5.99) * 36 + Int(g * 5.99) * 6 + Int(b * 5.99)
            var e = bins[k] ?? (0, 0, 0, 0); e.w += w; e.r += r * w; e.g += g * w; e.b += b * w; bins[k] = e
        }
        guard let top = bins.values.max(by: { $0.w < $1.w }) else { return .darkGray }
        return NSColor(red: top.r / top.w, green: top.g / top.w, blue: top.b / top.w, alpha: 1)
    }

    /// Tekstura grzbietu: sześć stylów (klasyczny, blok z godłem, złota folia, dwa kolory, etykieta biblioteczna, godło u dołu),
    /// losowa czcionka z pełnej palety (niezależna od okładki) i kolor tuszu dopasowany do tła. Tytuł czytany z góry na dół.
    static func spineImage(title: String, color: NSColor, seed: Int) -> CGImage {
        let w = 96, h = 1160                                              // proporcje 0,12 : 1,45
        let fw = CGFloat(w), fh = CGFloat(h)
        var rng = SeededRNG(seed: UInt64(bitPattern: Int64(seed)) &+ 31)
        let style = Int(rng.next() % 6)
        let fam = CoverFonts.spine[Int(rng.next() % UInt64(CoverFonts.spine.count))]
        let bold = rng.unit() > 0.35
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let c = (color.usingColorSpace(.sRGB) ?? color)
        let dark = c.blended(withFraction: 0.45, of: .black) ?? c
        let gold = NSColor(red: 0.93, green: 0.80, blue: 0.45, alpha: 1)
        func lum(_ x: NSColor) -> CGFloat { let y = x.usingColorSpace(.sRGB) ?? x; return 0.299 * y.redComponent + 0.587 * y.greenComponent + 0.114 * y.blueComponent }
        func ink(on bg: NSColor) -> NSColor { lum(bg) > 0.55 ? NSColor(white: 0.08, alpha: 1) : NSColor(white: 0.97, alpha: 1) }
        func fill(_ col: NSColor, _ r: CGRect) { ctx.setFillColor(col.cgColor); ctx.fill(r) }
        func band(_ y: CGFloat, _ t: CGFloat, _ col: NSColor) { fill(col, CGRect(x: 0, y: y, width: fw, height: t)) }
        func label(_ s: String, in r: CGRect, col: NSColor, size: CGFloat) {     // tytuł obrócony: czytany z góry na dół, wpisany w prostokąt r (współrzędne grzbietu)
            ctx.saveGState(); ctx.translateBy(x: r.minX, y: r.maxY); ctx.rotate(by: -.pi / 2)
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail; para.alignment = .left
            var fs = size; var attr = NSAttributedString()
            while fs > 18 {
                let f = NSFontManager.shared.font(withFamily: fam, traits: bold ? .boldFontMask : [], weight: bold ? 9 : 5, size: fs) ?? NSFont.systemFont(ofSize: fs, weight: .bold)
                attr = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: col, .paragraphStyle: para])
                if attr.size().height <= r.width { break }; fs -= 3                 // wysokość znaków musi mieścić się w szerokości grzbietu
            }
            let sz = attr.size()
            attr.draw(in: CGRect(x: 0, y: (r.width - sz.height) / 2, width: r.height, height: sz.height + 2))
            NSGraphicsContext.restoreGraphicsState(); ctx.restoreGState()
        }
        let t = title.isEmpty ? "Komiks" : title
        switch style {
        case 0:   // klasyczny: kolor, dwa pasy u góry i dołu
            fill(c, CGRect(x: 0, y: 0, width: fw, height: fh)); let k = ink(on: c)
            for y in [fh - 34, fh - 50, 34, 50] { band(y - 3, 4, k.withAlphaComponent(0.6)) }
            label(t, in: CGRect(x: 0, y: 110, width: fw, height: fh - 220), col: k, size: 62)
        case 1:   // blok z godłem u góry
            fill(c, CGRect(x: 0, y: 0, width: fw, height: fh)); fill(dark, CGRect(x: 0, y: fh - 230, width: fw, height: 230)); let k = ink(on: c), kd = ink(on: dark)
            ctx.setStrokeColor(kd.withAlphaComponent(0.85).cgColor); ctx.setLineWidth(4); ctx.strokeEllipse(in: CGRect(x: 16, y: fh - 160, width: fw - 32, height: fw - 32))
            let letter = String(t.prefix(1)).uppercased()
            let la = NSAttributedString(string: letter, attributes: [.font: NSFont.systemFont(ofSize: 44, weight: .heavy), .foregroundColor: kd])
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            la.draw(at: CGPoint(x: (fw - la.size().width) / 2, y: fh - 160 + (fw - 32 - la.size().height) / 2 + 6)); NSGraphicsContext.restoreGraphicsState()
            label(t, in: CGRect(x: 0, y: 40, width: fw, height: fh - 290), col: k, size: 64)
        case 2:   // złota folia na przyciemnionym tle, szerokie pasy i romby
            fill(dark.blended(withFraction: 0.3, of: .black) ?? dark, CGRect(x: 0, y: 0, width: fw, height: fh))
            for y in [fh - 30, 30] { band(y - 8, 12, gold) }
            ctx.setFillColor(gold.cgColor); for y in [fh - 96, 96] { ctx.saveGState(); ctx.translateBy(x: fw / 2, y: y); ctx.rotate(by: .pi / 4); ctx.fill(CGRect(x: -9, y: -9, width: 18, height: 18)); ctx.restoreGState() }
            label(t, in: CGRect(x: 0, y: 150, width: fw, height: fh - 300), col: gold, size: 58)
        case 3:   // dwa kolory: pas wzdłuż grzbietu
            fill(c, CGRect(x: 0, y: 0, width: fw, height: fh)); fill(dark, CGRect(x: fw * 0.5, y: 0, width: fw * 0.5, height: fh)); let k = ink(on: dark)
            label(t, in: CGRect(x: 0, y: 70, width: fw, height: fh - 140), col: lum(c) > 0.55 && lum(dark) > 0.55 ? .black : .white, size: 60)
            band(fh - 44, 14, k.withAlphaComponent(0.55)); band(30, 14, k.withAlphaComponent(0.55))
        case 4:   // etykieta biblioteczna: papierowy prostokąt z tytułem
            fill(c, CGRect(x: 0, y: 0, width: fw, height: fh)); let paper = NSColor(red: 0.96, green: 0.93, blue: 0.84, alpha: 1)
            fill(paper, CGRect(x: 10, y: 160, width: fw - 20, height: fh - 320)); ctx.setStrokeColor(NSColor(white: 0.15, alpha: 0.8).cgColor); ctx.setLineWidth(3); ctx.stroke(CGRect(x: 15, y: 165, width: fw - 30, height: fh - 330))
            label(t, in: CGRect(x: 16, y: 190, width: fw - 32, height: fh - 380), col: NSColor(white: 0.1, alpha: 1), size: 52)
            let k = ink(on: c); band(fh - 90, 5, k.withAlphaComponent(0.7)); band(85, 5, k.withAlphaComponent(0.7))
        default:  // godło u dołu: tytuł u góry, okrąg z gwiazdką
            fill(c, CGRect(x: 0, y: 0, width: fw, height: fh)); let k = ink(on: c)
            label(t, in: CGRect(x: 0, y: 230, width: fw, height: fh - 270), col: k, size: 62)
            ctx.setStrokeColor(k.withAlphaComponent(0.9).cgColor); ctx.setLineWidth(4); ctx.strokeEllipse(in: CGRect(x: 18, y: 70, width: fw - 36, height: fw - 36))
            ctx.setFillColor(k.cgColor); ctx.saveGState(); ctx.translateBy(x: fw / 2, y: 70 + (fw - 36) / 2)
            for i in 0..<5 { let a = CGFloat(i) * 2 * .pi / 5 - .pi / 2, a2 = a + .pi / 5; if i == 0 { ctx.move(to: CGPoint(x: cos(a) * 22, y: sin(a) * 22)) } else { ctx.addLine(to: CGPoint(x: cos(a) * 22, y: sin(a) * 22)) }; ctx.addLine(to: CGPoint(x: cos(a2) * 9, y: sin(a2) * 9)) }
            ctx.closePath(); ctx.fillPath(); ctx.restoreGState()
            band(fh - 36, 4, k.withAlphaComponent(0.6)); band(fh - 24, 4, k.withAlphaComponent(0.6))
        }
        // cieniowanie walca: ciemniejsze brzegi
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0, alpha: 0.35), CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.35)] as CFArray, locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: fw, y: 0), options: [])
        return ctx.makeImage()!
    }

    static func averageColor(_ img: CGImage) -> NSColor {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return .gray }
        return NSColor(red: CGFloat(d[0]) / 255, green: CGFloat(d[1]) / 255, blue: CGFloat(d[2]) / 255, alpha: 1)
    }
}

/// Deterministyczny generator (te same przetarcia przy każdym wejściu do galerii).
struct SeededRNG {
    var s: UInt64
    init(seed: UInt64) { s = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 11 }
    mutating func unit() -> Double { Double(next() % 1_000_000) / 1_000_000 }
}
