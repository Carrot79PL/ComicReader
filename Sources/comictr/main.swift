import ComicKit
import CoreGraphics
import Foundation

let a = CommandLine.arguments
if a.count >= 2, a[1] == "ramtest" {
    SecureWorkspace.cleanupLeftovers()
    guard let d = SecureWorkspace.shared.makeFolder() else { print("RAM-dysk: BŁĄD"); exit(1) }
    try Data(repeating: 1, count: 1 << 20).write(to: d.appendingPathComponent("x.bin"))
    print("folder:", d.path, "w RAM:", SecureWorkspace.shared.contains(d), "użycie:", SecureWorkspace.shared.usage() ?? (0, 0))
    SecureWorkspace.shared.destroy()
    print("po wyrzuceniu istnieje:", FileManager.default.fileExists(atPath: d.path))
    exit(0)
}
if a.count >= 3, a[1] == "extract" {   // diagnostyka: comictr extract plik – wypisuje liczbę i rozmiary wyciągniętych stron
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("extract-test", isDirectory: true)
    try? FileManager.default.removeItem(at: d); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    let r = ComicBook.extract(URL(fileURLWithPath: a[2]), into: d) ?? []
    print(a[2], "→", r.count, "stron:", r.map { (try? Data(contentsOf: $0).count) ?? 0 })
    let ti = ComicBook.textInfo(URL(fileURLWithPath: a[2])); print("tekst:", ti.isText, "tytuł:", ti.title ?? "-", "autor:", ti.author ?? "-")
    if ProcessInfo.processInfo.environment["EXTRACT_KEEP"] != nil { print("zostawiono:", d.path) } else { try? FileManager.default.removeItem(at: d) }
    exit(0)
}
if a.count >= 3, a[1] == "panels" {   // diagnostyka: comictr panels obraz.png [rtl]
    guard let img = ComicTranslator.load(URL(fileURLWithPath: a[2])) else { print("brak obrazu"); exit(1) }
    for r in PanelDetector.detect(img, rightToLeft: a.count > 3) { print(String(format: "%.3f %.3f %.3f %.3f", r.minX, r.minY, r.width, r.height)) }
    exit(0)
}
if a.count >= 4, a[1] == "fetch" {
    guard let url = URL(string: a[2]) else { print("zły URL"); exit(1) }
    let files = try await ComicDownloader().fetch(url, into: URL(fileURLWithPath: a[3])) { p, m in
        print(String(format: "%3.0f%%  %@", p * 100, m))
    }
    print("Pobrano \(files.count) plików:"); files.forEach { print(" ", $0.lastPathComponent) }
    exit(0)
}
if a.count >= 4, a[1] == "panels" {
    do {
        guard let img = ComicTranslator.load(URL(fileURLWithPath: a[2])) else { print("brak obrazu"); exit(1) }
        let ps = PanelDetector.detect(img, rightToLeft: a.count > 4 && a[4] == "rtl")
        print("kadry:", ps.count)
        let W = img.width, H = img.height
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setLineWidth(max(4, CGFloat(W) / 160))
        for (i, p) in ps.enumerated() {
            let pal: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 0.7, 0), (0, 0.3, 1), (1, 0.6, 0), (0.7, 0, 1), (0, 0.8, 0.8)]
            let c = CGColor(red: pal[i % pal.count].0, green: pal[i % pal.count].1, blue: pal[i % pal.count].2, alpha: 1)
            ctx.setStrokeColor(c); ctx.setFillColor(c.copy(alpha: 0.18)!)
            let r = CGRect(x: p.minX * CGFloat(W), y: CGFloat(H) - p.maxY * CGFloat(H), width: p.width * CGFloat(W), height: p.height * CGFloat(H))
            ctx.fill(r); ctx.stroke(r)
        }
        ComicTranslator.save(ctx.makeImage()!, to: URL(fileURLWithPath: a[3]))
        exit(0)
    }
}
guard a.count >= 3 else { print("użycie:\n  comictr wejscie.jpg wyjscie.png [src=en] [dst=pl]\n  comictr fetch URL folder"); exit(1) }
guard let img = ComicTranslator.load(URL(fileURLWithPath: a[1])) else { print("Nie można wczytać obrazu"); exit(1) }
let eng = ComicTranslator(source: a.count > 3 ? a[3] : "en", target: a.count > 4 ? a[4] : "pl")
let (out, bubbles) = try await eng.translate(img)
ComicTranslator.save(out, to: URL(fileURLWithPath: a[2]))
for b in bubbles { print("• \(b.text)  =>  \(b.translated)") }
