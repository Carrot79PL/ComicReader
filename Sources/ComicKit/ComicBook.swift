import Foundation
import PDFKit
import CoreText
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics

/// Wczytywanie popularnych formatów komiksów i e-booków: CBZ/ZIP, CBR/RAR, CB7/7z, CBT/TAR, EPUB (kolejność wg spine), MOBI/AZW/AZW3, FB2 (także .fb2.zip), PDF.
/// Z e-booków pobierane są strony-obrazy (komiksy/mangi w EPUB, Kindle, FB2); sam tekst bez obrazów nie jest wczytywany.
/// Wszystko jest rozpakowywane do podanego folderu (RAM-dysk), strony są numerowane 0001, 0002… w kolejności czytania.
public enum ComicBook {
    public static let archiveExts: Set<String> = ["zip", "cbz", "rar", "cbr", "7z", "cb7", "tar", "cbt", "epub"]
    public static let imageExts: Set<String> = ["jpg", "jpeg", "png", "webp", "bmp", "heic", "tiff", "tif", "gif", "avif"]
    public static let mobiExts: Set<String> = ["mobi", "azw", "azw3", "azw4", "prc", "kfx"]
    public static let docExts: Set<String> = ["doc", "docx", "rtf"]
    public static func isBook(_ url: URL) -> Bool {
        let e = url.pathExtension.lowercased()
        return archiveExts.contains(e) || mobiExts.contains(e) || e == "pdf" || e == "fb2" || docExts.contains(e)
    }

    /// Zwraca listę plików stron (posortowaną) lub nil przy błędzie. Wywołuj poza głównym wątkiem.
    public static func extract(_ url: URL, into dir: URL) -> [URL]? {
        let e = url.pathExtension.lowercased()
        if e == "pdf" { return renderPDF(url, into: dir) }
        if docExts.contains(e) { return extractDocument(url, into: dir) }
        if mobiExts.contains(e) { return extractMobi(url, into: dir) }
        if e == "fb2" { return (try? Data(contentsOf: url)).flatMap { extractFB2($0, into: dir) } }
        if e == "epub" {
            if let info = epubInfo(url), info.imageCount < 3, let t = epubText(url), let pages = renderTextPages(t, into: dir) { return pages }   // e-book tekstowy
            if let r = extractEPUB(url, into: dir) { return r }
        }
        return extractArchive(url, into: dir)
    }

    // MARK: DOC / DOCX / RTF: obrazy osadzone w dokumencie, w kolejności występowania (tekst nie jest wczytywany)
    static func extractDocument(_ url: URL, into dir: URL) -> [URL]? {
        let e = url.pathExtension.lowercased()
        if let pages = textPages(url, into: dir) { return pages }      // dokument z tekstem (książka): składamy strony z tekstu
        var blobs: [Data] = []
        if e == "docx" { blobs = docxImages(url, workDir: dir) }
        else if let d = try? Data(contentsOf: url, options: .mappedIfSafe) {
            if e == "rtf" || d.starts(with: Array("{\\rtf".utf8)) { blobs = rtfImages(d) }
            if blobs.isEmpty { blobs = carveImages(d) }       // .doc (OLE): obrazy JPEG/PNG wprost z bajtów pliku
            if blobs.isEmpty { blobs = oleStreams(d).flatMap { carveImages($0) } }   // .doc pofragmentowany: najpierw złóż strumienie OLE
            if blobs.isEmpty, e == "doc" || e == "rtf" { blobs = textutilImages(url, workDir: dir) }   // ostatnia deska: konwersja systemowa do DOCX
        }
        var out: [URL] = [], seen = Set<Int>()
        for d in blobs where d.count > 8_000 {
            guard let ext = imageExt(d), seen.insert(d.hashValue ^ d.count).inserted else { continue }
            let dst = dir.appendingPathComponent(String(format: "%04d.", out.count + 1) + ext)
            if (try? d.write(to: dst)) != nil { out.append(dst) }
        }
        return out.isEmpty ? nil : out
    }

    /// Dokument tekstowy → strony-obrazy (tekst z systemowego textutil, skład Core Text). Zwraca nil, gdy tekstu jest mało (wtedy brane są same obrazy).
    static func textPages(_ url: URL, into dir: URL) -> [URL]? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        p.arguments = ["-convert", "txt", "-encoding", "UTF-8", "-stdout", url.path]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0, let raw = String(data: data, encoding: .utf8) else { return nil }
        return renderTextPages(raw, into: dir)
    }

    /// Składa tekst w strony-obrazy (Core Text). Nil, gdy tekstu jest mało.
    static func renderTextPages(_ raw: String, into dir: URL) -> [URL]? {
        var text = raw
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{0C}", with: "\n")
        text = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        while text.contains("\n\n\n") { text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 3_000 else { return nil }
        let W = 1200, H = 1700, margin: CGFloat = 110
        let para = NSMutableParagraphStyle(); para.lineSpacing = 8; para.paragraphSpacing = 14; para.alignment = .natural
        let font = CTFontCreateWithName("Georgia" as CFString, 32, nil)
        let attr = NSAttributedString(string: text, attributes: [
            kCTFontAttributeName as NSAttributedString.Key: font,
            kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0.1, alpha: 1),
            kCTParagraphStyleAttributeName as NSAttributedString.Key: para])
        let setter = CTFramesetterCreateWithAttributedString(attr)
        let box = CGRect(x: margin, y: margin + 30, width: CGFloat(W) - 2 * margin, height: CGFloat(H) - 2 * margin - 30)
        let footer = CTFontCreateWithName("Georgia" as CFString, 24, nil)
        var out: [URL] = [], loc = 0
        let total = attr.length
        while loc < total, out.count < 3000 {
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: loc, length: 0), CGPath(rect: box, transform: nil), nil)
            let vis = CTFrameGetVisibleStringRange(frame)
            guard vis.length > 0 else { break }
            guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return out.isEmpty ? nil : out }
            ctx.setFillColor(CGColor(gray: 0.985, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
            CTFrameDraw(frame, ctx)
            let label = NSAttributedString(string: String(out.count + 1), attributes: [kCTFontAttributeName as NSAttributedString.Key: footer,
                kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0.45, alpha: 1)])
            let line = CTLineCreateWithAttributedString(label)
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.textPosition = CGPoint(x: (CGFloat(W) - CGFloat(w)) / 2, y: 60); CTLineDraw(line, ctx)
            guard let img = ctx.makeImage() else { break }
            let dst = dir.appendingPathComponent(String(format: "%04d.png", out.count + 1))
            guard let d = CGImageDestinationCreateWithURL(dst as CFURL, UTType.png.identifier as CFString, 1, nil) else { break }
            CGImageDestinationAddImage(d, img, nil)
            if CGImageDestinationFinalize(d) { out.append(dst) } else { break }
            loc = vis.location + vis.length
        }
        return out.isEmpty ? nil : out
    }

    // MARK: EPUB – metadane i tekst
    static func bsdtarOut(_ args: [String]) -> Data? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar"); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return p.terminationStatus == 0 ? d : nil
    }
    static func epubOPF(_ url: URL) -> (path: String, xml: String)? {
        guard let c = bsdtarOut(["-xOf", url.path, "META-INF/container.xml"]).flatMap({ String(data: $0, encoding: .utf8) }),
              let opfPath = ComicDownloader.matches("full-path\\s*=\\s*[\"']([^\"']+)[\"']", in: c, group: 1).first,
              let xml = bsdtarOut(["-xOf", url.path, opfPath]).flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        return (opfPath, xml)
    }
    /// Liczba obrazów w EPUB-ie oraz tytuł i autor z metadanych.
    public static func epubInfo(_ url: URL) -> (imageCount: Int, title: String?, author: String?)? {
        guard let list = bsdtarOut(["-tf", url.path]).flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        let n = list.split(separator: "\n").filter { imageExts.contains(($0 as NSString).pathExtension.lowercased()) }.count
        var title: String?, author: String?
        if let opf = epubOPF(url) {
            func first(_ tag: String) -> String? { ComicDownloader.matches("<dc:\(tag)\\b[^>]*>(.*?)</dc:\(tag)>", in: opf.xml, group: 1).first.map { htmlText($0).trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
            title = first("title"); author = first("creator")
        }
        return (n, title, author)
    }
    /// Zwykły tekst z XHTML (akapity → nowe linie, encje zdekodowane).
    static func htmlText(_ h: String) -> String {
        var t = h
        for tag in ["script", "style", "head"] { t = t.replacingOccurrences(of: "<\(tag)\\b.*?</\(tag)>", with: "", options: [.regularExpression, .caseInsensitive]) }
        t = t.replacingOccurrences(of: "</(p|div|h[1-6]|li|tr|blockquote)>|<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (k, v) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#8211;": "–", "&#8212;": "—", "&hellip;": "…"] { t = t.replacingOccurrences(of: k, with: v) }
        for m in ComicDownloader.matches("&#(x?[0-9a-fA-F]+);", in: t, group: 1) {
            let code = m.hasPrefix("x") ? UInt32(m.dropFirst(), radix: 16) : UInt32(m)
            if let c = code, let u = Unicode.Scalar(c) { t = t.replacingOccurrences(of: "&#\(m);", with: String(Character(u))) }
        }
        return t
    }
    /// Tekst całego EPUB-a w kolejności spine.
    static func epubText(_ url: URL) -> String? {
        guard let opf = epubOPF(url) else { return nil }
        let base = (opf.path as NSString).deletingLastPathComponent
        var manifest: [String: String] = [:]
        for it in ComicDownloader.matches("<item\\b[^>]*>", in: opf.xml) {
            if let id = ComicDownloader.attr("id", in: it), let h = ComicDownloader.attr("href", in: it) { manifest[id] = h }
        }
        var out = ""
        for ref in ComicDownloader.matches("<itemref\\b[^>]*>", in: opf.xml) {
            guard let idref = ComicDownloader.attr("idref", in: ref), let href = manifest[idref] else { continue }
            let rel = (href.removingPercentEncoding ?? href).components(separatedBy: "#")[0]
            let path = base.isEmpty ? rel : (base as NSString).appendingPathComponent(rel)
            guard let d = bsdtarOut(["-xOf", url.path, path]), let h = String(data: d, encoding: .utf8) else { continue }
            let t = htmlText(h).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out += t + "\n\n" }
            if out.count > 8_000_000 { break }
        }
        return out.isEmpty ? nil : out
    }

    /// Czy plik jest dokumentem tekstowym bez własnej okładki-obrazu (dla okładki typograficznej) + tytuł/autor z metadanych.
    public static func textInfo(_ url: URL) -> (isText: Bool, title: String?, author: String?) {
        switch url.pathExtension.lowercased() {
        case "doc", "docx", "rtf": return (true, nil, nil)
        case "pdf":
            guard let d = PDFDocument(url: url), let p = d.page(at: 0) else { return (false, nil, nil) }
            let attrs: [AnyHashable: Any] = d.documentAttributes ?? [:]
            func v(_ k: PDFDocumentAttribute) -> String? {
                guard let s = attrs[k] as? String else { return nil }
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            return ((p.string ?? "").count > 300, v(.titleAttribute), v(.authorAttribute))
        case "epub":
            guard let i = epubInfo(url) else { return (false, nil, nil) }
            return (i.imageCount < 3, i.title, i.author)
        default: return (false, nil, nil)
        }
    }

    /// Strumienie pliku OLE (Word 97–2003): składa je z łańcuchów sektorów; „Data” (obrazy) pierwszy.
    static func oleStreams(_ d: Data) -> [Data] {
        let b = [UInt8](d)
        guard b.count > 1024, b[0] == 0xD0, b[1] == 0xCF, b[2] == 0x11, b[3] == 0xE0 else { return [] }
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 | Int(b[o + 2]) << 16 | Int(b[o + 3]) << 24 }
        let ss = 1 << u16(30), cutoff = u32(56)
        guard ss == 512 || ss == 4096 else { return [] }
        func sector(_ n: Int) -> Range<Int>? { let a = (n + 1) * ss; return n >= 0 && a + ss <= b.count ? a..<(a + ss) : nil }
        var fat: [Int] = []
        var difat: [Int] = (0..<109).map { u32(76 + $0 * 4) }
        var nx = u32(68), guardN = 0
        while nx < 0xFFFFFFF0, let r = sector(nx), guardN < 100 {
            for i in 0..<(ss / 4 - 1) { difat.append(u32(r.lowerBound + i * 4)) }
            nx = u32(r.lowerBound + ss - 4); guardN += 1
        }
        for id in difat where id >= 0 && id < 0xFFFFFFF0 {
            guard let r = sector(id) else { continue }
            for i in 0..<(ss / 4) { fat.append(u32(r.lowerBound + i * 4)) }
        }
        func chain(_ start: Int) -> [UInt8] {
            var out: [UInt8] = [], n = start, steps = 0
            while n >= 0 && n < 0xFFFFFFF0, let r = sector(n), steps < 1_000_000 {
                out += b[r]; steps += 1
                n = n < fat.count ? fat[n] : -1
            }
            return out
        }
        let dir = chain(u32(48))
        var streams: [(String, Data)] = []
        var i = 0
        while i + 128 <= dir.count {
            let type = dir[i + 66]
            let nameLen = Int(dir[i + 64]) | Int(dir[i + 65]) << 8
            let name = String(decoding: stride(from: i, to: i + max(0, min(nameLen, 64) - 2), by: 2).map { UInt16(dir[$0]) | UInt16(dir[$0 + 1]) << 8 }, as: UTF16.self)
            let start = Int(dir[i + 116]) | Int(dir[i + 117]) << 8 | Int(dir[i + 118]) << 16 | Int(dir[i + 119]) << 24
            let size = Int(dir[i + 120]) | Int(dir[i + 121]) << 8 | Int(dir[i + 122]) << 16 | Int(dir[i + 123]) << 24
            if type == 2, size >= cutoff { streams.append((name, Data(chain(start).prefix(size)))) }
            i += 128
        }
        return streams.sorted { ($0.0 == "Data" ? 0 : 1) < ($1.0 == "Data" ? 0 : 1) }.map { $0.1 }
    }

    /// Zapasowo: systemowy textutil zamienia DOC/RTF na DOCX (z obrazami), a stamtąd bierzemy obrazy.
    static func textutilImages(_ url: URL, workDir: URL) -> [Data] {
        let tmp = workDir.appendingPathComponent("_conv.docx")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        p.arguments = ["-convert", "docx", url.path, "-output", tmp.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? docxImages(tmp, workDir: workDir) : []
    }

    /// DOCX = ZIP: obrazy z word/media w kolejności odwołań w document.xml (r:embed / r:id).
    static func docxImages(_ url: URL, workDir: URL) -> [Data] {
        let fm = FileManager.default
        let raw = workDir.appendingPathComponent("_docx", isDirectory: true)
        try? fm.createDirectory(at: raw, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: raw) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        p.arguments = ["-xf", url.path, "-C", raw.path, "--no-same-owner", "--no-same-permissions"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        p.waitUntilExit()
        func read(_ rel: String) -> String? { (try? Data(contentsOf: raw.appendingPathComponent(rel))).flatMap { String(data: $0, encoding: .utf8) } }
        var targets: [String: String] = [:]
        if let rels = read("word/_rels/document.xml.rels") {
            for t in ComicDownloader.matches("<Relationship\\b[^>]*>", in: rels) {
                if let id = ComicDownloader.attr("Id", in: t), let tg = ComicDownloader.attr("Target", in: t) { targets[id] = tg }
            }
        }
        var paths: [String] = []
        if let doc = read("word/document.xml") {
            for id in ComicDownloader.matches("(?:r:embed|r:id|r:link)\\s*=\\s*\"([^\"]+)\"", in: doc, group: 1) {
                if let tg = targets[id], !paths.contains(tg) { paths.append(tg) }
            }
        }
        var out: [Data] = []
        for tg in paths {
            let rel = tg.hasPrefix("/") ? String(tg.dropFirst()) : "word/" + tg
            let u = raw.appendingPathComponent(rel).standardizedFileURL
            guard u.path.hasPrefix(raw.standardizedFileURL.path), let d = try? Data(contentsOf: u) else { continue }
            out.append(d)
        }
        if out.isEmpty, let names = try? fm.contentsOfDirectory(atPath: raw.appendingPathComponent("word/media").path) {   // zapasowo: wszystko z word/media
            for n in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                if let d = try? Data(contentsOf: raw.appendingPathComponent("word/media/" + n)) { out.append(d) }
            }
        }
        return out
    }

    /// RTF: obrazy w grupach {\pict … \jpegblip / \pngblip … <hex>}.
    static func rtfImages(_ d: Data) -> [Data] {
        guard let text = String(data: d, encoding: .isoLatin1) else { return [] }
        var out: [Data] = []
        for g in ComicDownloader.matches("\\\\pict\\b((?:\\\\[a-zA-Z]+-?\\d*|\\s)*)([0-9a-fA-F\\s]{16000,})", in: text, group: 2) {
            let hex = g.filter { $0.isHexDigit }
            guard hex.count > 100 else { continue }
            var bytes = [UInt8](); bytes.reserveCapacity(hex.count / 2)
            var hi: UInt8?
            for c in hex.utf8 {
                let v: UInt8 = c <= 57 ? c - 48 : (c | 32) - 87
                if let h = hi { bytes.append(h << 4 | v); hi = nil } else { hi = v }
            }
            let data = Data(bytes)
            if imageExt(data) != nil { out.append(data) }
            else if let r = carveImages(data).first { out.append(r) }
        }
        return out
    }

    /// Wycina obrazy JPEG/PNG z surowych bajtów (np. strumień Data w pliku .doc), w kolejności występowania.
    static func carveImages(_ d: Data) -> [Data] {
        let b = [UInt8](d)
        var out: [Data] = []
        var i = 0
        while i + 8 < b.count {
            if b[i] == 0xFF, b[i + 1] == 0xD8, b[i + 2] == 0xFF, b[i + 3] >= 0xC0 {            // JPEG: przejdź po markerach do EOI
                var j = i + 2
                var end: Int?
                scan: while j + 4 < b.count {
                    guard b[j] == 0xFF else { break }
                    let m = b[j + 1]
                    if m == 0xDA {                                                          // dane entropii aż do EOI
                        var k = j + 2 + (Int(b[j + 2]) << 8 | Int(b[j + 3]))
                        while k + 1 < b.count {
                            if b[k] == 0xFF, b[k + 1] != 0, !(0xD0...0xD7).contains(b[k + 1]) {
                                if b[k + 1] == 0xD9 { end = k + 2 }
                                break scan
                            }
                            k += 1
                        }
                        break
                    }
                    if m == 0xD9 { end = j + 2; break }
                    if m >= 0xD0 && m <= 0xD8 || m == 0x01 { j += 2; continue }
                    j += 2 + (Int(b[j + 2]) << 8 | Int(b[j + 3]))
                }
                if let e = end { out.append(Data(b[i..<e])); i = e; continue }
            } else if b[i] == 0x89, b[i + 1] == 0x50, b[i + 2] == 0x4E, b[i + 3] == 0x47, b[i + 4] == 0x0D {   // PNG: do chunku IEND
                var j = i + 8
                while j + 12 <= b.count {
                    let len = Int(b[j]) << 24 | Int(b[j + 1]) << 16 | Int(b[j + 2]) << 8 | Int(b[j + 3])
                    let isEnd = b[j + 4] == 0x49 && b[j + 5] == 0x45 && b[j + 6] == 0x4E && b[j + 7] == 0x44
                    j += 12 + len
                    if isEnd { if j <= b.count { out.append(Data(b[i..<j])); i = j }; break }
                    if len < 0 || j > b.count { break }
                }
                if i < j, out.last != nil, i == j { continue }
            }
            i += 1
        }
        return out
    }

    // MARK: MOBI / AZW / AZW3 (PalmDB): obrazy z rekordów, w kolejności zapisu, bez duplikatów i miniatur
    static func extractMobi(_ url: URL, into dir: URL) -> [URL]? {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe), d.count > 100 else { return nil }
        func u16(_ o: Int) -> Int { Int(d[o]) << 8 | Int(d[o + 1]) }
        func u32(_ o: Int) -> Int { Int(d[o]) << 24 | Int(d[o + 1]) << 16 | Int(d[o + 2]) << 8 | Int(d[o + 3]) }
        let n = u16(76)
        guard n > 1, 78 + n * 8 <= d.count else { return nil }
        var offs = (0..<n).map { u32(78 + $0 * 8) }
        offs.append(d.count)
        var out: [URL] = []
        var seen = Set<Int>()
        for i in 0..<n {
            let a = offs[i], b = min(offs[i + 1], d.count)
            guard a >= 0, b - a > 8_000, a + 8 <= d.count else { continue }
            let h = [UInt8](d[a..<(a + 8)])
            let ext: String
            if h[0] == 0xFF, h[1] == 0xD8, h[2] == 0xFF { ext = "jpg" }
            else if h[0] == 0x89, h[1] == 0x50, h[2] == 0x4E, h[3] == 0x47 { ext = "png" }
            else if h[0] == 0x47, h[1] == 0x49, h[2] == 0x46, h[3] == 0x38 { ext = "gif" }
            else { continue }
            let chunk = d.subdata(in: a..<b)
            guard seen.insert(chunk.hashValue ^ chunk.count).inserted else { continue }   // okładka bywa zapisana dwa razy
            let dst = dir.appendingPathComponent(String(format: "%04d.", out.count + 1) + ext)
            if (try? chunk.write(to: dst)) != nil { out.append(dst) }
        }
        return out.isEmpty ? nil : out
    }

    // MARK: FB2: obrazy jako base64 w <binary>, kolejność wg odwołań <image href="#id">
    static func extractFB2(_ data: Data, into dir: URL) -> [URL]? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1250) else { return nil }
        var bins: [String: Data] = [:]
        for m in ComicDownloader.matches("<binary\\b[^>]*>(.*?)</binary>", in: text, group: 0) {
            guard let id = ComicDownloader.attr("id", in: m),
                  let body = ComicDownloader.matches("<binary\\b[^>]*>(.*?)</binary>", in: m, group: 1).first,
                  let bin = Data(base64Encoded: body.trimmingCharacters(in: .whitespacesAndNewlines), options: .ignoreUnknownCharacters) else { continue }
            bins[id] = bin
        }
        var order: [String] = []
        for r in ComicDownloader.matches("<image\\b[^>]*href\\s*=\\s*[\"']#([^\"']+)[\"']", in: text, group: 1) where bins[r] != nil && !order.contains(r) { order.append(r) }
        for k in bins.keys.sorted() where !order.contains(k) { order.append(k) }
        var out: [URL] = []
        for id in order {
            let b = bins[id]!
            guard b.count > 8_000, imageExt(b) != nil else { continue }
            let dst = dir.appendingPathComponent(String(format: "%04d.", out.count + 1) + imageExt(b)!)
            if (try? b.write(to: dst)) != nil { out.append(dst) }
        }
        return out.isEmpty ? nil : out
    }
    static func imageExt(_ b: Data) -> String? {
        if b.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if b.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if b.count > 12, String(decoding: b[8..<12], as: UTF8.self) == "WEBP" { return "webp" }
        return nil
    }

    // MARK: EPUB: kolejność stron wg spine (OPF), obrazy z <img>/<image> w kolejnych plikach XHTML
    static func extractEPUB(_ url: URL, into dir: URL) -> [URL]? {
        let fm = FileManager.default
        let raw = dir.appendingPathComponent("_epub", isDirectory: true)
        try? fm.createDirectory(at: raw, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: raw) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        p.arguments = ["-xf", url.path, "-C", raw.path, "--no-same-owner", "--no-same-permissions"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        func read(_ u: URL) -> String? { (try? Data(contentsOf: u)).flatMap { String(data: $0, encoding: .utf8) } }
        guard let cont = read(raw.appendingPathComponent("META-INF/container.xml")),
              let opfRel = ComicDownloader.matches("full-path\\s*=\\s*[\"']([^\"']+)[\"']", in: cont, group: 1).first,
              let opf = read(raw.appendingPathComponent(opfRel)) else { return nil }
        let opfDir = raw.appendingPathComponent(opfRel).deletingLastPathComponent()
        var manifest: [String: String] = [:]
        for it in ComicDownloader.matches("<item\\b[^>]*>", in: opf) {
            if let id = ComicDownloader.attr("id", in: it), let h = ComicDownloader.attr("href", in: it) { manifest[id] = h }
        }
        var files: [URL] = [], seen = Set<String>()
        func add(_ rel: String, base: URL) {
            let clean = (rel.removingPercentEncoding ?? rel).components(separatedBy: "#")[0].components(separatedBy: "?")[0]
            let u = URL(fileURLWithPath: clean, relativeTo: base).standardizedFileURL
            guard u.path.hasPrefix(raw.standardizedFileURL.path), imageExts.contains(u.pathExtension.lowercased()),
                  fm.fileExists(atPath: u.path), seen.insert(u.path).inserted else { return }
            files.append(u)
        }
        for ref in ComicDownloader.matches("<itemref\\b[^>]*>", in: opf) {
            guard let idref = ComicDownloader.attr("idref", in: ref), let href = manifest[idref] else { continue }
            let pageURL = URL(fileURLWithPath: (href.removingPercentEncoding ?? href), relativeTo: opfDir).standardizedFileURL
            let base = pageURL.deletingLastPathComponent()
            if imageExts.contains(pageURL.pathExtension.lowercased()) { add(href, base: opfDir); continue }
            guard let html = read(pageURL) else { continue }
            for tag in ComicDownloader.matches("<(?:img|image)\\b[^>]*>", in: html) {
                if let src = ComicDownloader.attr("src", in: tag) ?? ComicDownloader.attr("xlink:href", in: tag) ?? ComicDownloader.attr("href", in: tag) { add(src, base: base) }
            }
        }
        var out: [URL] = []
        for f in files {
            let dst = dir.appendingPathComponent(String(format: "%04d.", out.count + 1) + f.pathExtension.lowercased())
            if (try? fm.copyItem(at: f, to: dst)) != nil { out.append(dst) }
        }
        return out.count >= 1 ? out : nil
    }

    static func extractArchive(_ url: URL, into dir: URL) -> [URL]? {
        let raw = dir.appendingPathComponent("_raw", isDirectory: true)
        try? FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        // bsdtar (libarchive) czyta zip/rar/7z/tar; odrzuca ścieżki absolutne i „..”
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        p.arguments = ["-xf", url.path, "-C", raw.path, "--no-same-owner", "--no-same-permissions"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        let fm = FileManager.default
        var files: [(rel: String, url: URL)] = []
        if let en = fm.enumerator(at: raw, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let f as URL in en {
                guard (try? f.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      imageExts.contains(f.pathExtension.lowercased()) else { continue }
                let rel = String(f.path.dropFirst(raw.path.count + 1))
                if rel.hasPrefix("__MACOSX") || rel.contains("/__MACOSX/") { continue }
                files.append((rel, f))
            }
        }
        files.sort { $0.rel.localizedStandardCompare($1.rel) == .orderedAscending }
        if files.isEmpty, let en = fm.enumerator(at: raw, includingPropertiesForKeys: nil),   // np. .fb2.zip
           let fb = (en.allObjects as? [URL])?.first(where: { $0.pathExtension.lowercased() == "fb2" }),
           let data = try? Data(contentsOf: fb) {
            let r = extractFB2(data, into: dir); try? fm.removeItem(at: raw); return r
        }
        var out: [URL] = []
        for (i, f) in files.enumerated() {
            let dst = dir.appendingPathComponent(String(format: "%04d.", i + 1) + f.url.pathExtension.lowercased())
            if (try? fm.moveItem(at: f.url, to: dst)) != nil { out.append(dst) }
        }
        try? fm.removeItem(at: raw)
        return out.isEmpty ? nil : out
    }

    static func renderPDF(_ url: URL, into dir: URL) -> [URL]? {
        guard let doc = PDFDocument(url: url), !doc.isLocked, doc.pageCount > 0 else { return nil }
        var out: [URL] = []
        let cs = CGColorSpaceCreateDeviceRGB()
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            guard box.width > 1, box.height > 1 else { continue }
            let scale = min(4, max(1, 2000 / max(box.width, box.height)))   // dłuższy bok ok. 2000 px
            let w = Int(box.width * scale), h = Int(box.height * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            page.draw(with: .mediaBox, to: ctx)
            guard let img = ctx.makeImage() else { continue }
            let dst = dir.appendingPathComponent(String(format: "%04d.jpg", i + 1))
            ComicTranslator.saveJPEG(img, to: dst, quality: 0.93)
            out.append(dst)
        }
        return out.isEmpty ? nil : out
    }
}
