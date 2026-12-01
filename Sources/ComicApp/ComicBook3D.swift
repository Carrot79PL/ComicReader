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
    static func pageEdgeImage(horizontal: Bool) -> CGImage {
        let w = horizontal ? 8 : 256, h = horizontal ? 256 : 8     // prążki biegną równolegle do okładek
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.93, green: 0.89, blue: 0.79, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var rng = SeededRNG(seed: 77)
        let n = 256
        for i in 0..<n {
            let t = CGFloat(i) / CGFloat(n)
            let shade = 0.80 + 0.17 * CGFloat(rng.unit())
            let c = CGColor(red: shade * 1.0, green: shade * 0.96, blue: shade * 0.86, alpha: 0.55 + CGFloat(rng.unit()) * 0.3)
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
        let vEdge = pbr(pageEdgeImage(horizontal: false), roughness: 0.9)      // prawa krawędź (prążki pionowe)
        let hEdge = pbr(pageEdgeImage(horizontal: true), roughness: 0.9)       // góra/dół
        let paper = pbr(NSColor(red: 0.93, green: 0.89, blue: 0.80, alpha: 1), roughness: 0.9)
        block.materials = [paper, vEdge, paper, paper, hEdge, hEdge]
        add(block, SCNVector3(-0.004 + (CGFloat(rr.unit()) - 0.5) * 0.006, (CGFloat(rr.unit()) - 0.5) * 0.008, 0))
        // grzbiet: wąski pasek w kolorze okładki z dwiema zszywkami
        let spine = SCNBox(width: 0.012, height: H, length: T, chamferRadius: 0.004)
        let base = dominantColor(cover)
        let sm = pbr(base.blended(withFraction: 0.25, of: .black) ?? base, roughness: 0.4)
        let label = pbr(spineImage(title: title, color: base), roughness: 0.4)       // lewa ściana = grzbiet z tytułem
        spine.materials = [sm, sm, sm, label, sm, sm]
        add(spine, SCNVector3(-W / 2 + 0.002, 0, 0))
        for y in [-0.66, 0.66] as [CGFloat] {
            let st = SCNBox(width: 0.0025, height: 0.085, length: 0.014, chamferRadius: 0.0008)
            let sm2 = pbr(NSColor(white: 0.78, alpha: 1), roughness: 0.28, metalness: 1)
            st.materials = [sm2, sm2, sm2, sm2, sm2, sm2]
            add(st, SCNVector3(-W / 2 - 0.0048, y, 0))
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

    /// Tekstura grzbietu: kolor dominujący z lekkim cieniowaniem walca, pasy u góry i dołu oraz tytuł (pionowo, z wielokropkiem).
    static func spineImage(title: String, color: NSColor) -> CGImage {
        let w = 96, h = 1160                                              // proporcje 0,12 : 1,45
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let c = color.usingColorSpace(.sRGB) ?? color
        ctx.setFillColor(c.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let lum = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
        let ink: NSColor = lum > 0.55 ? NSColor(white: 0.08, alpha: 1) : NSColor(white: 0.97, alpha: 1)
        // pasy ozdobne (kolor tekstu, półprzezroczysty)
        ctx.setFillColor(ink.withAlphaComponent(0.55).cgColor)
        for y in [CGFloat(h) - 34, CGFloat(h) - 48, 34, 48] { ctx.fill(CGRect(x: 0, y: y - 4, width: CGFloat(w), height: 4)) }
        // tytuł: czytany z góry na dół
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail; para.alignment = .left
        let text = NSAttributedString(string: title.isEmpty ? "Komiks" : title, attributes: [
            .font: NSFont.systemFont(ofSize: 62, weight: .heavy), .foregroundColor: ink, .paragraphStyle: para])
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.rotate(by: -.pi / 2)    // oś x biegnie teraz w dół grzbietu
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let size = text.size()
        text.draw(in: CGRect(x: 110, y: (CGFloat(w) - size.height) / 2 - 2, width: CGFloat(h) - 220, height: size.height + 4))
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
        // cieniowanie walca: ciemniejsze brzegi
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0, alpha: 0.35), CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.35)] as CFArray, locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: CGFloat(w), y: 0), options: [])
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
