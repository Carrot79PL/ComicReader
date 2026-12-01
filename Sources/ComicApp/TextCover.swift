import ComicKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Okładka dla dokumentów tekstowych (DOC/DOCX/RTF/PDF/EPUB bez własnej okładki). Dziewięć układów (Klasyczna, Nowoczesna, Art Deco, Pulp, Bauhaus, Noir,
/// Sunset, Memphis, Wielka Litera), a do tego niezależnie z nazwy: schemat kolorów (analogowy/komplementarny/triada), rodzaj gradientu tła (5),
/// wzór obrysu (6) i rodzina czcionek (z trzech pul). Dzięki temu okładki różnią się czymś więcej niż kolorem i tekstem.
func typographicCover(title raw: String, author authorOverride: String? = nil, template forced: Int? = nil) -> CGImage {
    let W = 1000, H = 1450
    let clean = raw.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = clean.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let author = authorOverride ?? (parts.count >= 2 ? parts[0] : "")
    let rest = (authorOverride == nil && parts.count >= 2) ? Array(parts.dropFirst()) : parts
    let nums = rest.filter { $0.allSatisfy(\.isNumber) }                                   // same cyfry = numer tomu, nie tytuł
    let words = rest.filter { !$0.allSatisfy(\.isNumber) }
    let main = words.isEmpty ? (parts.first ?? "Dokument") : words.joined(separator: "\n")
    let volume = nums.first.map { "TOM \($0)" } ?? ""
    // stałe „geny” okładki z nazwy (FNV-1a): ta sama książka zawsze wygląda tak samo
    var h: UInt64 = 1469598103934665603
    for b in clean.lowercased().utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33; h = h &* 0xc4ceb9fe1a85ec53; h ^= h >> 33      // dodatkowe wymieszanie bitów: równomierny rozkład układów
    func bits(_ shift: UInt64, _ mod: UInt64) -> Int { Int((h >> shift) % mod) }
    let tpl = forced ?? bits(8, 9)
    let hue = CGFloat(h % 360) / 360
    let hue2 = (hue + [0.5, 0.12, 0.33][bits(16, 3)]).truncatingRemainder(dividingBy: 1)
    let gradKind = bits(20, 5), frameKind = bits(24, 6)
    let serifPool = ["Georgia", "Baskerville", "Didot", "Palatino", "Hoefler Text", "Bodoni 72", "Cochin"]
    let sansPool = ["Futura", "Avenir Next", "Optima", "Gill Sans", "Helvetica Neue", "Avenir Next Condensed"]
    let displayPool = ["Copperplate", "Rockwell", "American Typewriter", "Impact", "Futura", "Avenir Next Condensed", "Didot"]
    let serif = serifPool[bits(28, UInt64(serifPool.count))], sans = sansPool[bits(32, UInt64(sansPool.count))], display = displayPool[bits(36, UInt64(displayPool.count))]
    func ns(_ s: CGFloat, _ b: CGFloat, _ a: CGFloat = 1, alt: Bool = false) -> NSColor { NSColor(hue: alt ? hue2 : hue, saturation: s, brightness: b, alpha: a).usingColorSpace(.sRGB)! }
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let fW = CGFloat(W), fH = CGFloat(H)
    let cs = CGColorSpaceCreateDeviceRGB()
    func fill(_ c: NSColor, _ r: CGRect) { ctx.setFillColor(c.cgColor); ctx.fill(r) }
    func grad(_ colors: [NSColor], _ locs: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: cs, colors: colors.map(\.cgColor) as CFArray, locations: locs)! }
    /// Tło: jeden z pięciu gradientów (pion, przekątna, promienisty, trzy przystanki, miękkie „plamy” z rogów).
    func background(_ a: NSColor, _ b: NSColor, _ c: NSColor) {
        switch gradKind {
        case 0: ctx.drawLinearGradient(grad([a, c], [0, 1]), start: CGPoint(x: 0, y: fH), end: .zero, options: [])
        case 1: ctx.drawLinearGradient(grad([a, b, c], [0, 0.5, 1]), start: CGPoint(x: 0, y: fH), end: CGPoint(x: fW, y: 0), options: [])
        case 2: fill(c, CGRect(x: 0, y: 0, width: fW, height: fH)); ctx.drawRadialGradient(grad([a, c], [0, 1]), startCenter: CGPoint(x: fW / 2, y: fH * 0.72), startRadius: 0, endCenter: CGPoint(x: fW / 2, y: fH * 0.72), endRadius: fH * 0.95, options: .drawsAfterEndLocation)
        case 3: ctx.drawLinearGradient(grad([a, b, c], [0, 0.55, 1]), start: CGPoint(x: 0, y: fH), end: .zero, options: [])
        default:
            fill(c, CGRect(x: 0, y: 0, width: fW, height: fH))
            ctx.drawRadialGradient(grad([a, a.withAlphaComponent(0)], [0, 1]), startCenter: CGPoint(x: 0, y: fH), startRadius: 0, endCenter: CGPoint(x: 0, y: fH), endRadius: fH * 0.95, options: [])
            ctx.drawRadialGradient(grad([b, b.withAlphaComponent(0)], [0, 1]), startCenter: CGPoint(x: fW, y: 0), startRadius: 0, endCenter: CGPoint(x: fW, y: 0), endRadius: fH * 0.95, options: [])
        }
    }
    func vignette(_ a: CGFloat) {
        ctx.drawRadialGradient(grad([NSColor(white: 0, alpha: 0), NSColor(white: 0, alpha: a)], [0.45, 1]), startCenter: CGPoint(x: fW / 2, y: fH / 2), startRadius: 0, endCenter: CGPoint(x: fW / 2, y: fH / 2), endRadius: fH * 0.72, options: .drawsAfterEndLocation)
    }
    func diamond(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: NSColor) { ctx.saveGState(); ctx.translateBy(x: x, y: y); ctx.rotate(by: .pi / 4); fill(c, CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)); ctx.restoreGState() }
    func line(_ c: NSColor, _ w: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) { ctx.setStrokeColor(c.cgColor); ctx.setLineWidth(w); ctx.move(to: CGPoint(x: x1, y: y1)); ctx.addLine(to: CGPoint(x: x2, y: y2)); ctx.strokePath() }
    /// Obrys: sześć wzorów (podwójna linia, gruba+cienkie, kropkowany, meander, girlanda łuków, narożne klamry z rombami).
    func frame(_ inset: CGFloat, _ color: NSColor, thickness t: CGFloat = 4) {
        let r = CGRect(x: inset, y: inset, width: fW - 2 * inset, height: fH - 2 * inset)
        ctx.setStrokeColor(color.cgColor); ctx.setFillColor(color.cgColor)
        switch frameKind {
        case 0: ctx.setLineWidth(t); ctx.stroke(r); ctx.setLineWidth(1.5); ctx.stroke(r.insetBy(dx: 20, dy: 20)); for (x, y) in [(r.minX, r.minY), (r.maxX, r.minY), (r.minX, r.maxY), (r.maxX, r.maxY)] { diamond(x, y, 11, color) }
        case 1: ctx.setLineWidth(t * 2.2); ctx.stroke(r); ctx.setLineWidth(1.2); ctx.stroke(r.insetBy(dx: 18, dy: 18)); ctx.stroke(r.insetBy(dx: 28, dy: 28))
        case 2:
            ctx.setLineWidth(1.4); ctx.stroke(r.insetBy(dx: 22, dy: 22))
            var x = r.minX; while x <= r.maxX { for y in [r.minY, r.maxY] { ctx.fillEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)) }; x += 24 }
            var y = r.minY; while y <= r.maxY { for x in [r.minX, r.maxX] { ctx.fillEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)) }; y += 24 }
        case 3:   // meander: naprzemienne kwadraty wzdłuż krawędzi
            ctx.setLineWidth(2); ctx.stroke(r); ctx.stroke(r.insetBy(dx: 34, dy: 34))
            var i = 0; var x = r.minX + 6; while x < r.maxX - 22 { if i % 2 == 0 { for y in [r.minY + 6, r.maxY - 28] { ctx.fill(CGRect(x: x, y: y, width: 22, height: 22)) } }; x += 22; i += 1 }
            i = 0; var y = r.minY + 28; while y < r.maxY - 28 { if i % 2 == 0 { for x in [r.minX + 6, r.maxX - 28] { ctx.fill(CGRect(x: x, y: y, width: 22, height: 22)) } }; y += 22; i += 1 }
        case 4:   // girlanda łuków
            ctx.setLineWidth(3); ctx.stroke(r.insetBy(dx: 26, dy: 26))
            let rad: CGFloat = 16
            var x = r.minX + rad; while x < r.maxX { ctx.addArc(center: CGPoint(x: x, y: r.minY + 26), radius: rad, startAngle: 0, endAngle: .pi, clockwise: false); ctx.addArc(center: CGPoint(x: x, y: r.maxY - 26), radius: rad, startAngle: .pi, endAngle: 0, clockwise: false); x += rad * 2 }
            var y = r.minY + rad; while y < r.maxY { ctx.addArc(center: CGPoint(x: r.minX + 26, y: y), radius: rad, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: true); ctx.addArc(center: CGPoint(x: r.maxX - 26, y: y), radius: rad, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true); y += rad * 2 }
            ctx.setLineWidth(2); ctx.strokePath()
        default:  // klamry w rogach
            ctx.setLineWidth(t * 1.6); let L: CGFloat = 170
            for (cx, cy, sx, sy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                ctx.move(to: CGPoint(x: cx + sx * L, y: cy)); ctx.addLine(to: CGPoint(x: cx, y: cy)); ctx.addLine(to: CGPoint(x: cx, y: cy + sy * L)); ctx.strokePath()
                diamond(cx + sx * 30, cy + sy * 30, 9, color)
            }
            ctx.setLineWidth(1); ctx.setStrokeColor(color.withAlphaComponent(0.4).cgColor); ctx.stroke(r.insetBy(dx: 14, dy: 14))
        }
    }
    func font(_ family: String, _ size: CGFloat, bold: Bool = false) -> NSFont {
        NSFontManager.shared.font(withFamily: family, traits: bold ? .boldFontMask : [], weight: bold ? 9 : 5, size: size) ?? NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }
    /// Tekst dopasowany do prostokąta (zmniejsza czcionkę, aż się zmieści).
    func text(_ s: String, _ family: String, _ size: CGFloat, bold: Bool = false, _ color: NSColor, kern: CGFloat = 0, in rect: CGRect,
              align: NSTextAlignment = .center, valign: Int = 0, lineGap: CGFloat = 0.12, upper: Bool = false, extra: [NSAttributedString.Key: Any] = [:]) {
        var fs = size
        let para = NSMutableParagraphStyle(); para.alignment = align; para.lineBreakMode = .byWordWrapping
        var attr = NSAttributedString()
        let str = upper ? s.uppercased() : s
        while fs > 24 {
            para.lineSpacing = fs * lineGap
            var at: [NSAttributedString.Key: Any] = [.font: font(family, fs, bold: bold), .foregroundColor: color, .paragraphStyle: para, .kern: kern]
            at.merge(extra) { $1 }
            attr = NSAttributedString(string: str, attributes: at)
            let widest = str.components(separatedBy: .whitespacesAndNewlines).map { NSAttributedString(string: $0, attributes: at).size().width }.max() ?? 0      // żadne słowo nie może się łamać w środku
            if widest <= rect.width, attr.boundingRect(with: CGSize(width: rect.width, height: 4000), options: .usesLineFragmentOrigin).height <= rect.height { break }
            fs -= 3
        }
        let bh = attr.boundingRect(with: CGSize(width: rect.width, height: 4000), options: .usesLineFragmentOrigin).height
        let y = valign == 0 ? rect.midY - bh / 2 : (valign > 0 ? rect.maxY - bh : rect.minY)        // 0 środek, >0 góra, <0 dół
        attr.draw(in: CGRect(x: rect.minX, y: y, width: rect.width, height: bh))
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    switch tpl {
    case 0:   // Klasyczna: głęboki kolor, złoty obrys, romby
        let gold = NSColor(red: 0.93, green: 0.82, blue: 0.56, alpha: 1)
        background(ns(0.55, 0.52), ns(0.60, 0.40, alt: true), ns(0.60, 0.26)); vignette(0.45)
        frame(56, gold.withAlphaComponent(0.92))
        if !author.isEmpty { text(author, sans, 48, gold, kern: 7, in: CGRect(x: 130, y: fH - 380, width: fW - 260, height: 230), upper: true) }
        let oy = fH * 0.60
        line(gold.withAlphaComponent(0.85), 2, 260, oy, 460, oy); line(gold.withAlphaComponent(0.85), 2, 540, oy, 740, oy); diamond(500, oy, 12, gold)
        text(main, serif, 104, bold: true, gold, kern: 1, in: CGRect(x: 130, y: 330, width: fW - 260, height: fH * 0.60 - 370))
        if !volume.isEmpty { text(volume, serif, 46, gold, kern: 8, in: CGRect(x: 130, y: 170, width: fW - 260, height: 120)) }
    case 1:   // Nowoczesna: duży blok z gradientem, tytuł wyrównany do lewej
        fill(NSColor(white: 0.95, alpha: 1), CGRect(x: 0, y: 0, width: fW, height: fH))
        ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: fH * 0.34, width: fW, height: fH * 0.66))
        ctx.translateBy(x: 0, y: 0); background(ns(0.70, 0.58), ns(0.65, 0.50, alt: true), ns(0.80, 0.38)); ctx.restoreGState()
        fill(ns(0.55, 0.80, alt: true), CGRect(x: 0, y: fH * 0.34, width: 64, height: fH * 0.66))
        text(main, sans, 120, bold: true, .white, in: CGRect(x: 130, y: fH * 0.34 + 70, width: fW - 220, height: fH * 0.66 - 200), align: .left, valign: -1, lineGap: 0.04)
        if !author.isEmpty { text(author, sans, 54, ns(0.7, 0.30), kern: 3, in: CGRect(x: 130, y: fH * 0.34 - 230, width: fW - 220, height: 170), align: .left, valign: 1, upper: true) }
        line(ns(0.7, 0.30), 4, 130, fH * 0.34 - 250, 330, fH * 0.34 - 250)
        if !volume.isEmpty { text(volume, sans, 44, bold: true, NSColor(white: 0.45, alpha: 1), kern: 8, in: CGRect(x: 130, y: 90, width: fW - 220, height: 100), align: .left, valign: -1) }
    case 2:   // Art Deco: ciemne tło, złote promienie, łuk
        let gold = NSColor(red: 0.89, green: 0.74, blue: 0.40, alpha: 1)
        background(ns(0.62, 0.24), ns(0.70, 0.17, alt: true), ns(0.75, 0.09))
        ctx.saveGState(); ctx.translateBy(x: fW / 2, y: -80)
        for i in 0..<24 {
            let a0 = CGFloat(i) * .pi / 24 + 0.02, a1 = a0 + .pi / 48
            ctx.setFillColor(gold.withAlphaComponent(i % 2 == 0 ? 0.20 : 0.07).cgColor)
            ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: cos(a0) * 1700, y: sin(a0) * 1700)); ctx.addLine(to: CGPoint(x: cos(a1) * 1700, y: sin(a1) * 1700)); ctx.closePath(); ctx.fillPath()
        }
        ctx.restoreGState()
        let arch = CGMutablePath(); arch.move(to: CGPoint(x: 140, y: 150)); arch.addLine(to: CGPoint(x: 140, y: fH - 440)); arch.addArc(center: CGPoint(x: fW / 2, y: fH - 440), radius: fW / 2 - 140, startAngle: .pi, endAngle: 0, clockwise: true); arch.addLine(to: CGPoint(x: fW - 140, y: 150)); arch.closeSubpath()
        ctx.addPath(arch); ctx.setFillColor(ns(0.65, 0.14, 0.85).cgColor); ctx.fillPath()
        ctx.addPath(arch); ctx.setStrokeColor(gold.cgColor); ctx.setLineWidth(6); ctx.strokePath()
        ctx.saveGState(); ctx.setLineWidth(2); ctx.setStrokeColor(gold.withAlphaComponent(0.7).cgColor); ctx.translateBy(x: fW / 2, y: 150); ctx.scaleBy(x: 0.92, y: 0.94); ctx.translateBy(x: -fW / 2, y: -150); ctx.addPath(arch); ctx.strokePath(); ctx.restoreGState()
        text(main, display, 140, bold: true, gold, kern: 4, in: CGRect(x: 200, y: 520, width: fW - 400, height: 520), upper: true)
        if !author.isEmpty { text(author, sans, 40, gold, kern: 8, in: CGRect(x: 160, y: 200, width: fW - 320, height: 120), upper: true) }
        for x in [CGFloat(280), 500, 720] { diamond(x, 380, 8, gold) }
        if !volume.isEmpty { text(volume, sans, 36, gold, kern: 8, in: CGRect(x: 160, y: 80, width: fW - 320, height: 70)) }
    case 3:   // Pulp: kremowy papier, pasy koloru, gruby tytuł z cieniem
        fill(NSColor(red: 0.93, green: 0.87, blue: 0.73, alpha: 1), CGRect(x: 0, y: 0, width: fW, height: fH))
        fill(ns(0.75, 0.62), CGRect(x: 0, y: fH - 250, width: fW, height: 250)); fill(ns(0.75, 0.62), CGRect(x: 0, y: 0, width: fW, height: 150))
        for i in 0..<9 { fill(ns(0.5, 0.80, alt: true), CGRect(x: CGFloat(i) * 120 - 40, y: 150, width: 46, height: 42)) }
        let paper = NSColor(red: 0.97, green: 0.93, blue: 0.82, alpha: 1)
        if !author.isEmpty { text(author, display, 56, bold: true, paper, kern: 5, in: CGRect(x: 80, y: fH - 220, width: fW - 160, height: 170), upper: true) }
        let ink = ns(0.8, 0.28)
        text(main, display, 128, bold: true, NSColor(white: 0.1, alpha: 0.35), in: CGRect(x: 94, y: 232, width: fW - 160, height: fH - 560), lineGap: 0.02, upper: true)
        text(main, display, 128, bold: true, ink, in: CGRect(x: 80, y: 244, width: fW - 160, height: fH - 560), lineGap: 0.02, upper: true)
        if !volume.isEmpty { text(volume, display, 50, bold: true, paper, kern: 8, in: CGRect(x: 80, y: 40, width: fW - 160, height: 90)) }
    case 4:   // Bauhaus: pastelowe tło (gradient), koło i belka, tytuł małymi literami u dołu
        background(ns(0.14, 0.96), ns(0.18, 0.93, alt: true), ns(0.10, 0.98))
        ctx.setFillColor(ns(0.80, 0.85, alt: true).cgColor); ctx.fillEllipse(in: CGRect(x: fW - 640, y: fH - 760, width: 560, height: 560))
        ctx.saveGState(); ctx.translateBy(x: 120, y: fH - 520); ctx.rotate(by: -0.35); fill(NSColor(white: 0.08, alpha: 1), CGRect(x: 0, y: 0, width: 720, height: 70)); ctx.restoreGState()
        fill(ns(0.85, 0.80), CGRect(x: 90, y: fH - 330, width: 190, height: 190))
        if !author.isEmpty { text(author, sans, 50, NSColor(white: 0.1, alpha: 1), kern: 6, in: CGRect(x: 90, y: 560, width: fW - 180, height: 90), align: .left, valign: -1, upper: true) }
        text(main.lowercased(), sans, 118, bold: true, NSColor(white: 0.08, alpha: 1), in: CGRect(x: 90, y: 120, width: fW - 180, height: 420), align: .left, valign: -1, lineGap: 0.0)
        if !volume.isEmpty { text(volume, sans, 40, NSColor(white: 0.1, alpha: 0.7), kern: 8, in: CGRect(x: 90, y: 50, width: fW - 180, height: 60), align: .left, valign: -1) }
    case 5:   // Noir: czerń, obrys, wielki biały tytuł, jeden kolor akcentu
        background(NSColor(white: 0.14, alpha: 1), NSColor(white: 0.07, alpha: 1), NSColor(white: 0.03, alpha: 1)); vignette(0.5)
        let acc = ns(0.85, 0.95, alt: true)
        frame(70, NSColor(white: 1, alpha: 0.8), thickness: 2)
        if !author.isEmpty { text(author, sans, 46, NSColor(white: 1, alpha: 0.9), kern: 12, in: CGRect(x: 130, y: fH - 340, width: fW - 260, height: 160), upper: true) }
        fill(acc, CGRect(x: fW / 2 - 70, y: fH * 0.64, width: 140, height: 10))
        text(main, display, 170, bold: true, .white, kern: 2, in: CGRect(x: 130, y: 260, width: fW - 260, height: fH * 0.64 - 310), lineGap: 0.0, upper: true)
        if !volume.isEmpty { text(volume, sans, 40, acc, kern: 12, in: CGRect(x: 130, y: 150, width: fW - 260, height: 80)) }
    case 6:   // Sunset: neonowy zachód słońca z poziomymi szczelinami i siatką horyzontu
        let horizon = fH * 0.36
        background(ns(0.85, 0.42, alt: true), ns(0.90, 0.28), NSColor(white: 0.04, alpha: 1))
        let sunC = CGPoint(x: fW / 2, y: fH * 0.56), sunR: CGFloat = 300
        ctx.saveGState(); ctx.addEllipse(in: CGRect(x: sunC.x - sunR, y: sunC.y - sunR, width: sunR * 2, height: sunR * 2)); ctx.clip()
        ctx.drawLinearGradient(grad([NSColor(red: 1, green: 0.88, blue: 0.3, alpha: 1), NSColor(red: 1, green: 0.25, blue: 0.55, alpha: 1)], [0, 1]), start: CGPoint(x: 0, y: sunC.y + sunR), end: CGPoint(x: 0, y: sunC.y - sunR), options: [])
        for i in 0..<9 { fill(NSColor(white: 0.05, alpha: 1), CGRect(x: 0, y: sunC.y - sunR + 30 + CGFloat(i) * 34, width: fW, height: 3 + CGFloat(i) * 2.6)) }
        ctx.restoreGState()
        fill(NSColor(white: 0.04, alpha: 1), CGRect(x: 0, y: 0, width: fW, height: horizon))
        let neon = NSColor(red: 1, green: 0.3, blue: 0.75, alpha: 0.75)
        for i in -12...12 { line(neon, 2, fW / 2, horizon, fW / 2 + CGFloat(i) * 150, 0) }
        var gy = horizon, step: CGFloat = 8; while gy > 0 { line(neon, 2, 0, gy, fW, gy); gy -= step; step *= 1.45 }
        line(neon, 4, 0, horizon, fW, horizon)
        ctx.setShadow(offset: .zero, blur: 26, color: NSColor(red: 1, green: 0.3, blue: 0.75, alpha: 1).cgColor)
        text(main, display, 120, bold: true, .white, kern: 3, in: CGRect(x: 90, y: fH * 0.74, width: fW - 180, height: fH * 0.20), upper: true)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        if !author.isEmpty { text(author, sans, 44, NSColor(red: 1, green: 0.55, blue: 0.85, alpha: 1), kern: 10, in: CGRect(x: 90, y: 70, width: fW - 180, height: 90), upper: true) }
        if !volume.isEmpty { text(volume, sans, 38, .white, kern: 10, in: CGRect(x: 90, y: 180, width: fW - 180, height: 70)) }
    case 7:   // Memphis: pastelowe konfetti i tytuł na białej karcie z grubym obrysem
        background(ns(0.14, 0.98), ns(0.20, 0.96, alt: true), ns(0.10, 0.99))
        var rng = SeededRNG(seed: h)
        let palette = [ns(0.85, 0.95), ns(0.80, 0.95, alt: true), NSColor(white: 0.08, alpha: 1), ns(0.55, 1.0, alt: true), ns(0.9, 0.9)]
        for _ in 0..<30 {
            let x = CGFloat(rng.unit()) * fW, y = CGFloat(rng.unit()) * fH, sz = 40 + CGFloat(rng.unit()) * 90, c = palette[Int(rng.next() % UInt64(palette.count))]
            ctx.saveGState(); ctx.translateBy(x: x, y: y); ctx.rotate(by: CGFloat(rng.unit()) * 6.28)
            ctx.setFillColor(c.cgColor); ctx.setStrokeColor(c.cgColor); ctx.setLineWidth(10)
            switch rng.next() % 5 {
            case 0: ctx.fillEllipse(in: CGRect(x: -sz / 2, y: -sz / 2, width: sz, height: sz))
            case 1: ctx.strokeEllipse(in: CGRect(x: -sz / 2, y: -sz / 2, width: sz, height: sz))
            case 2: ctx.move(to: CGPoint(x: -sz / 2, y: -sz / 2)); ctx.addLine(to: CGPoint(x: sz / 2, y: -sz / 2)); ctx.addLine(to: CGPoint(x: 0, y: sz / 2)); ctx.closePath(); ctx.fillPath()
            case 3: ctx.move(to: CGPoint(x: -sz, y: 0)); for k in 0..<4 { ctx.addQuadCurve(to: CGPoint(x: -sz + CGFloat(k + 1) * sz / 2, y: 0), control: CGPoint(x: -sz + CGFloat(k) * sz / 2 + sz / 4, y: k % 2 == 0 ? 22 : -22)) }; ctx.strokePath()
            default: for i in 0..<3 { for j in 0..<3 { ctx.fillEllipse(in: CGRect(x: CGFloat(i) * 24, y: CGFloat(j) * 24, width: 9, height: 9)) } }
            }
            ctx.restoreGState()
        }
        let card = CGRect(x: 100, y: fH * 0.34, width: fW - 200, height: fH * 0.34)
        ctx.addPath(CGPath(roundedRect: card.offsetBy(dx: 18, dy: -18), cornerWidth: 28, cornerHeight: 28, transform: nil)); ctx.setFillColor(NSColor(white: 0.06, alpha: 1).cgColor); ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: 28, cornerHeight: 28, transform: nil)); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: 28, cornerHeight: 28, transform: nil)); ctx.setStrokeColor(NSColor(white: 0.06, alpha: 1).cgColor); ctx.setLineWidth(9); ctx.strokePath()
        text(main, display, 120, bold: true, NSColor(white: 0.06, alpha: 1), in: card.insetBy(dx: 40, dy: 40), lineGap: 0.04)
        if !author.isEmpty {
            let pill = CGRect(x: 140, y: fH * 0.34 - 150, width: fW - 280, height: 96)
            ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 48, cornerHeight: 48, transform: nil)); ctx.setFillColor(NSColor(white: 0.06, alpha: 1).cgColor); ctx.fillPath()
            text(author, sans, 44, bold: true, .white, kern: 4, in: pill.insetBy(dx: 30, dy: 10), upper: true)
        }
        if !volume.isEmpty { text(volume, sans, 42, bold: true, NSColor(white: 0.06, alpha: 1), kern: 8, in: CGRect(x: 100, y: 70, width: fW - 200, height: 80)) }
    default:  // Wielka Litera: ogromna kontur-inicjał, tytuł małymi kapitalikami przy dole
        background(ns(0.60, 0.40), ns(0.65, 0.30, alt: true), ns(0.70, 0.14))
        let letter = String(main.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
        let big = NSAttributedString(string: letter, attributes: [.font: font(serif, 1250, bold: true), .foregroundColor: NSColor(white: 1, alpha: 0.07), .strokeColor: NSColor(white: 1, alpha: 0.55), .strokeWidth: 2.5])
        let sz = big.size()
        big.draw(at: CGPoint(x: (fW - sz.width) / 2 + 20, y: fH * 0.20 - sz.height * 0.12))
        frame(54, NSColor(white: 1, alpha: 0.55), thickness: 3)
        if !author.isEmpty { text(author, sans, 44, NSColor(white: 1, alpha: 0.9), kern: 10, in: CGRect(x: 120, y: fH - 230, width: fW - 240, height: 110), align: .left, valign: 1, upper: true) }
        text(main, serif, 92, bold: true, .white, kern: 1, in: CGRect(x: 120, y: 180, width: fW - 240, height: 400), align: .left, valign: -1, lineGap: 0.05)
        if !volume.isEmpty { text(volume, sans, 38, NSColor(white: 1, alpha: 0.8), kern: 10, in: CGRect(x: 120, y: 100, width: fW - 240, height: 60), align: .left, valign: -1) }
    }
    NSGraphicsContext.restoreGraphicsState()
    // delikatne ziarno papieru na całości
    var rng = SeededRNG(seed: h)
    for _ in 0..<(W * H / 160) {
        ctx.setFillColor(CGColor(gray: rng.unit() > 0.5 ? 1 : 0, alpha: 0.03)); ctx.fill(CGRect(x: CGFloat(rng.unit()) * fW, y: CGFloat(rng.unit()) * fH, width: 1.4, height: 1.4))
    }
    return ctx.makeImage()!
}

/// Strona prawie biała i bezbarwna (zwykły tekst na papierze) – miniatura takiej strony jest niewidoczna na jasnym tle galerii.
func isBlankLikePage(_ img: CGImage) -> Bool {
    let n = 16
    guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          (ctx.interpolationQuality = .medium) == (),
          { ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n)); return true }(),
          let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return false }
    var lum = 0.0, sat = 0.0
    for i in 0..<(n * n) {
        let r = Double(d[i * 4]), g = Double(d[i * 4 + 1]), b = Double(d[i * 4 + 2])
        lum += (r + g + b) / 3; sat += max(r, g, b) - min(r, g, b)
    }
    return lum / Double(n * n) > 232 && sat / Double(n * n) < 14
}

extension Library {
    /// Zapisuje okładkę typograficzną jako okładkę komiksu (nadpisuje miniaturę pierwszej strony tekstowej).
    func writeTypographicCover(key: String, title: String, author: String? = nil) {
        try? FileManager.default.createDirectory(at: Self.coverDir, withIntermediateDirectories: true)
        guard let d = CGImageDestinationCreateWithURL(coverURL(key) as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, typographicCover(title: title, author: author), [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        CGImageDestinationFinalize(d)
    }
    /// Dokumenty tekstowe w bibliotece (po rozszerzeniu ścieżki albo kopii w archiwum) dostają okładkę typograficzną.
    func refreshTextCovers() {
        let items = recents.map { ($0.id, $0.title, $0.path) }
        Task.detached(priority: .utility) {
            var found: [(String, String, String?)] = []
            for (id, title, path) in items {
                if let p = path, FileManager.default.fileExists(atPath: p) {
                    let i = ComicBook.textInfo(URL(fileURLWithPath: p))
                    if i.isText { found.append((id, i.title ?? title, i.author)) }
                } else if ["doc", "docx", "rtf"].contains(Vault.shared.ext(id) ?? "") { found.append((id, title, nil)) }
            }
            await MainActor.run {
                let lib = Library.shared
                for (id, t, a) in found { lib.writeTypographicCover(key: id, title: t, author: a) }
                let done = Set(found.map(\.0))
                for r in lib.recents where !done.contains(r.id) {            // biała strona tekstowa jako okładka (np. PDF/EPUB, którego źródło jest poza ścieżką)
                    if let cg = lib.cover(r.id), isBlankLikePage(cg) { lib.writeTypographicCover(key: r.id, title: r.title) }
                }
            }
        }
    }
}
