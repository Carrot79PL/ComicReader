import Foundation
import ImageIO

/// Pobiera wszystkie strony komiksu spod podanego adresu (strona HTML lub bezpośredni obraz).
/// Uwaga: strony ładujące obrazy dopiero skryptem JS (bez adresów w HTML) wymagają przeglądarki.
public final class ComicDownloader {
    public struct Options {
        public var minHeight = 500, minWidth = 300, minBytes = 15_000
        public var concurrency = 4
        public var keepMainFolderOnly = true   // zostaw obrazy z najczęstszego katalogu (odrzuca reklamy/ikony)
        public init() {}
    }
    public enum DownloadError: LocalizedError {
        case badURL, noImages, http(Int)
        public var errorDescription: String? {
            switch self {
            case .badURL: return "Nieprawidłowy adres URL."
            case .noImages: return "Nie znaleziono stron komiksu pod tym adresem (nawet po wyrenderowaniu w przeglądarce – strona może wymagać logowania lub chronić obrazy)."
            case .http(let c): return "Serwer odpowiedział kodem \(c)."
            }
        }
    }

    let options: Options
    /// Tytuł strony (z <title>), jeśli udało się go odczytać – do nazwy archiwum.
    public private(set) var pageTitle: String?
    public init(options: Options = Options()) { self.options = options }

    /// Sesja bez pamięci podręcznej i ciasteczek na dysku (obrazy nie mogą trafić do cache'u).
    public static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }()

    static let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    func request(_ url: URL, referer: URL?) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        r.setValue("image/avif,image/webp,image/*,text/html,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if let referer { r.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
        return r
    }

    // MARK: wyciąganie adresów
    static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#38;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "\\/", with: "/")
    }

    static func matches(_ pattern: String, in text: String, group: Int = 0) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            $0.range(at: group).location == NSNotFound ? nil : ns.substring(with: $0.range(at: group))
        }
    }

    static func attr(_ name: String, in tag: String) -> String? {
        matches("\\b\(name)\\s*=\\s*[\"']([^\"']+)[\"']", in: tag, group: 1).first
    }

    /// Z listy srcset wybiera kandydata o największym deskryptorze (w lub x), a nie ostatniego z brzegu.
    static func largestFromSrcset(_ ss: String) -> String? {
        var best: (Double, String)?
        for part in ss.split(separator: ",") {
            let f = part.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", omittingEmptySubsequences: true)
            guard let u = f.first.map(String.init) else { continue }
            let w = f.count > 1 ? Double(f[1].dropLast()) ?? 1 : 1
            if best == nil || w >= best!.0 { best = (w, u) }
        }
        return best?.1
    }

    public static func extractImageURLs(html: String, base: URL) -> [URL] {
        var raw: [String] = []
        for tag in matches("<img\\b[^>]*>", in: html) {
            var picked: String?
            for a in ["data-src", "data-lazy-src", "data-original", "data-url", "data-echo", "data-full", "data-orig-file",
                      "data-large-file", "data-cfsrc", "data-wpfc-original-src", "data-lazy", "data-img", "data-image", "data-full-url"] {
                if let v = attr(a, in: tag), !v.hasPrefix("data:"), v.contains(".") || v.contains("/") { picked = v; break }
            }
            if picked == nil, let ss = attr("data-srcset", in: tag) ?? attr("data-lazy-srcset", in: tag) ?? attr("srcset", in: tag) {
                picked = largestFromSrcset(ss)
            }
            if picked == nil { picked = attr("src", in: tag) }
            if let p = picked { raw.append(p) }
        }
        for tag in matches("<source\\b[^>]*>", in: html) {   // <picture><source srcset=…>
            if let ss = attr("data-srcset", in: tag) ?? attr("srcset", in: tag), let u = largestFromSrcset(ss) { raw.append(u) }
        }
        raw += matches("background(?:-image)?\\s*:\\s*url\\(\\s*[\"']?([^\"')\\s]+\\.(?:jpe?g|png|webp)[^\"')\\s]*)", in: html, group: 1)
        raw += matches("<a\\b[^>]*\\bhref\\s*=\\s*[\"']([^\"']+\\.(?:jpe?g|png|webp))(?:\\?[^\"']*)?[\"']", in: html, group: 1)
        if raw.count < 3 {   // adresy ukryte w skryptach/JSON
            raw += matches("https?:\\\\?/\\\\?/[^\"'\\s<>\\\\]+?\\.(?:jpe?g|png|webp)(?:\\?[^\"'\\s<>\\\\]*)?", in: html)
        }
        var seen = Set<String>(), out: [URL] = []
        for r in raw {
            let s = decodeEntities(r.trimmingCharacters(in: .whitespacesAndNewlines))
            if s.isEmpty || s.hasPrefix("data:") || s.lowercased().contains(".svg") || s.lowercased().contains(".gif") { continue }
            guard let u = URL(string: s, relativeTo: base)?.absoluteURL, ["http", "https"].contains(u.scheme ?? "") else { continue }
            if seen.insert(u.absoluteString).inserted { out.append(u) }
        }
        return out
    }

    // MARK: miniatury -> pełne obrazy
    /// Zgaduje adres pełnego obrazu z adresu miniatury (1t.jpg → 1.jpg, foo-150x150.jpg → foo.jpg, foo_thumb.jpg → foo.jpg).
    static func fullSizes(of u: URL) -> [URL] {
        let name = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension
        guard !ext.isEmpty else { return [] }
        var new = name
        if let r = name.range(of: "^(\\d+)t$", options: .regularExpression) { new = String(name[r].dropLast()) }
        else if let r = name.range(of: "-\\d{2,4}x\\d{2,4}$", options: .regularExpression) { new = String(name[..<r.lowerBound]) }
        else if let r = name.range(of: "[_-]?(thumb|thumbnail|small|tn)$", options: [.regularExpression, .caseInsensitive]) { new = String(name[..<r.lowerBound]) }
        else if name.lowercased().hasPrefix("thumb_") { new = String(name.dropFirst(6)) }
        guard new != name, !new.isEmpty else { return [] }
        var exts = [ext.lowercased()]
        for e in ["webp", "jpg", "png"] where !exts.contains(e) { exts.append(e) }   // pełny obraz bywa w innym formacie
        return exts.map { u.deletingLastPathComponent().appendingPathComponent(new).appendingPathExtension($0) }
    }

    static func isDecoration(_ u: URL) -> Bool {
        let n = u.deletingPathExtension().lastPathComponent.lowercased()
        return n == "cover" || n == "thumb" || n.hasPrefix("logo") || n.hasPrefix("avatar") || n.hasPrefix("banner")
    }

    // MARK: pobieranie
    static func dims(_ data: Data) -> (Int, Int)? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    static func ext(for data: Data, url: URL) -> String {
        if data.starts(with: [0x89, 0x50]) { return "png" }
        if data.starts(with: [0xFF, 0xD8]) { return "jpg" }
        if data.count > 12, String(decoding: data[8..<12], as: UTF8.self) == "WEBP" { return "webp" }
        let e = url.pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "webp"].contains(e) ? e : "jpg"
    }

    func cookieHeader(for url: URL, _ cookies: [HTTPCookie]) -> String? {
        guard !cookies.isEmpty, let host = url.host else { return nil }
        let m = cookies.filter { host.hasSuffix($0.domain.hasPrefix(".") ? String($0.domain.dropFirst()) : $0.domain) }
        return m.isEmpty ? nil : HTTPCookie.requestHeaderFields(with: m)["Cookie"]
    }

    /// Pobiera kandydatów równolegle (kolejność zachowana) i filtruje po rozmiarze/katalogu.
    /// Podgląd na żywo: wywoływane (po kolei) dla każdej pobranej strony, zanim skończy się pobieranie.
    /// Pliki podglądu trafiają do podfolderu `_preview` na RAM-dysku.
    public var onPreview: ((Int, URL) -> Void)?
    var previewDir: URL?
    var lastCandidates = 0

    func collect(_ cands: [URL], pageURL: URL, cookies: [HTTPCookie],
                 progress: @escaping (Double, String) -> Void) async -> [(Int, Data, URL)] {
        let cands = cands.filter { !Self.isDecoration($0) }
        var results = [Int: (Data, URL)]()
        var done = 0
        await withTaskGroup(of: (Int, Data?, URL).self) { group in
            var next = 0
            func launch() {
                guard next < cands.count else { return }
                let i = next; next += 1
                group.addTask { [self] in
                    let tries = Self.fullSizes(of: cands[i]) + [cands[i]]
                    for u in tries {
                        for attempt in 0..<3 {
                            var req = request(u, referer: pageURL)
                            if let c = cookieHeader(for: u, cookies) { req.setValue(c, forHTTPHeaderField: "Cookie") }
                            if let (d, r) = try? await ComicDownloader.session.data(for: req) {
                                let code = (r as? HTTPURLResponse)?.statusCode ?? 200
                                if (200..<300).contains(code), Self.dims(d) != nil { return (i, d, u) }
                                if code == 404 || code == 403 || code == 410 { break }   // nie ma pełnego obrazu -> następny wariant
                            }
                            try? await Task.sleep(nanoseconds: UInt64(0.8e9) * UInt64(attempt + 1))
                        }
                    }
                    return (i, nil, cands[i])
                }
            }
            for _ in 0..<options.concurrency { launch() }
            for await (i, d, used) in group {
                done += 1
                if let d {
                    results[i] = (d, used)
                    if let cb = onPreview, let dir = previewDir, d.count >= options.minBytes, let (w, h) = Self.dims(d),
                       h >= options.minHeight, w >= options.minWidth {
                        let f = dir.appendingPathComponent(String(format: "p%04d.", i) + Self.ext(for: d, url: used))
                        if (try? d.write(to: f)) != nil { cb(i, f) }
                    }
                }
                progress(0.1 + Double(done) / Double(cands.count) * 0.8, "Pobrano \(done)/\(cands.count) obrazów…")
                launch()
            }
        }
        var pages: [(Int, Data, URL)] = []
        for i in results.keys.sorted() {
            let (d, u) = results[i]!
            guard d.count >= options.minBytes, let (w, h) = Self.dims(d),
                  h >= options.minHeight, w >= options.minWidth else { continue }
            pages.append((i, d, u))
        }
        if options.keepMainFolderOnly, pages.count > 3 {
            let key: ((Int, Data, URL)) -> String = { $0.2.deletingLastPathComponent().path }   // bez hosta: serwery i/i2/i3 to ten sam katalog
            let groups = Dictionary(grouping: pages, by: key)
            if let best = groups.max(by: { $0.value.count < $1.value.count }), best.value.count >= 3, Double(best.value.count) >= 0.6 * Double(pages.count) {   // gdy strony leżą w wielu katalogach, nie odrzucaj żadnych
                pages = pages.filter { key($0) == best.key }
            }
        }
        return pages
    }

    /// Gdy strony mają numery (1,2,3…), uzupełnia luki i dociąga kolejne numery aż do 404.
    /// Próbuje wszystkich hostów widzianych wśród stron (galerie rozkładają strony na i/i2/i3…).
    func extendSequence(_ pages: [(Int, Data, URL)], pageURL: URL, progress: @escaping (Double, String) -> Void) async -> [(Int, Data, URL)] {
        guard pages.count >= 3 else { return pages }
        var have: [Int: (Data, URL)] = [:]
        for p in pages {
            guard let n = Int(p.2.deletingPathExtension().lastPathComponent) else { return pages }
            have[n] = (p.1, p.2)
        }
        let lo = have.keys.min()!, hi = have.keys.max()!
        guard Double(have.count) / Double(hi - lo + 1) >= 0.4, let last = pages.last else { return pages }
        let dir = last.2.deletingLastPathComponent()
        var hosts: [String] = []
        for p in pages { if let h = p.2.host, !hosts.contains(h) { hosts.append(h) } }
        // serwisy rozkładają obrazy na hosty i / i2 / i3…: dodaj siostrzane
        for h in hosts {
            if let r = h.range(of: "^(i|img|cdn|static|s)\\d*\\.", options: .regularExpression) {
                let rest = h[r.upperBound...], stem = h[r].trimmingCharacters(in: CharacterSet.decimalDigits.union(CharacterSet(charactersIn: ".")))
                for suffix in ["", "2", "3", "4"] { let c = "\(stem)\(suffix).\(rest)"; if !hosts.contains(c) { hosts.append(c) } }
            }
        }
        var exts = [last.2.pathExtension.lowercased()]
        for e in ["jpg", "webp", "png"] where !exts.contains(e) { exts.append(e) }

        func fetchNum(_ n: Int) async -> (Data, URL)? {
            for e in exts { for h in hosts {
                guard var c = URLComponents(url: dir, resolvingAgainstBaseURL: false) else { continue }
                c.host = h
                guard let base = c.url else { continue }
                let u = base.appendingPathComponent("\(n)").appendingPathExtension(e)
                guard let (d, r) = try? await ComicDownloader.session.data(for: request(u, referer: pageURL)),
                      (r as? HTTPURLResponse)?.statusCode == 200, let (w, hh) = Self.dims(d),
                      hh >= options.minHeight, w >= options.minWidth else { continue }
                if let i = exts.firstIndex(of: e), i > 0 { exts.remove(at: i); exts.insert(e, at: 0) }   // zapamiętaj działające rozszerzenie
                return (d, u)
            } }
            return nil
        }
        for n in lo...hi where have[n] == nil {
            if let g = await fetchNum(n) { have[n] = g; progress(0.92, "Uzupełniam brakujące strony… (\(have.count))") }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        var n = hi + 1, misses = 0
        while n < hi + 600, misses < 2 {
            if let g = await fetchNum(n) { have[n] = g; misses = 0; progress(0.94, "Dociągam kolejne strony… (\(have.count))") } else { misses += 1 }
            n += 1
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return have.keys.sorted().enumerated().map { (i, n) in (i, have[n]!.0, have[n]!.1) }
    }

    /// forceWeb: pomiń statyczny HTML i od razu renderuj stronę w WKWebView (strony z JS).
    public func fetch(_ pageURL: URL, into dir: URL, forceWeb: Bool = false,
                      progress: @escaping (Double, String) -> Void) async throws -> [URL] {
        guard ["http", "https"].contains(pageURL.scheme ?? "") else { throw DownloadError.badURL }
        progress(0, "Pobieram stronę…")
        let (data, resp) = try await ComicDownloader.session.data(for: request(pageURL, referer: nil))
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw DownloadError.http(h.statusCode) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if onPreview != nil {
            let pd = dir.appendingPathComponent("_preview", isDirectory: true)
            try? FileManager.default.createDirectory(at: pd, withIntermediateDirectories: true)
            previewDir = pd
        }

        if (resp.mimeType ?? "").hasPrefix("image/") || Self.dims(data) != nil {
            let f = dir.appendingPathComponent("001." + Self.ext(for: data, url: pageURL))
            try data.write(to: f); progress(1, "Pobrano 1 obraz."); return [f]
        }
        var pages: [(Int, Data, URL)] = []
        if let h = String(data: data, encoding: .utf8), let t = Self.matches("<title[^>]*>(.*?)</title>", in: h, group: 1).first {
            var title = Self.decodeEntities(t).trimmingCharacters(in: .whitespacesAndNewlines)
            for sep in [" - ", " | ", " – ", " — "] { if let r = title.range(of: sep, options: .backwards) { title = String(title[..<r.lowerBound]) } }
            let clean = ArchiveTools.sanitize(title); if !clean.isEmpty { pageTitle = clean }
        }
        if !forceWeb {
            let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            let cands = Self.extractImageURLs(html: html, base: resp.url ?? pageURL)
            if !cands.isEmpty {
                lastCandidates = cands.count
                pages = await collect(cands, pageURL: pageURL, cookies: [], progress: progress)
                pages = await extendSequence(pages, pageURL: pageURL, progress: progress)
            }
        }
        let imgTags = Self.matches("<img\\b", in: String(data: data, encoding: .utf8) ?? "").count
        lastCandidates = max(lastCandidates, imgTags)
        if pages.count < 3 || (imgTags >= 6 && pages.count * 2 < imgTags) {   // statycznie nic (lub prawie nic) -> renderuj w przeglądarce (strony z JS, leniwe ładowanie)
            let r = try await WebRenderer().render(pageURL) { progress(0.05, $0) }
            if !r.urls.isEmpty {
                let web = await collect(r.urls, pageURL: pageURL, cookies: r.cookies, progress: progress)
                lastCandidates = max(lastCandidates, r.urls.count)
                if web.count > pages.count { pages = web }
            }
        }
        if pages.isEmpty { throw DownloadError.noImages }
        if pages.count * 2 < lastCandidates { progress(0.97, "Uwaga: znaleziono \(pages.count) stron z \(lastCandidates) obrazów na stronie – reszta mogła nie przejść filtrów lub się nie wczytać.") }

        var files: [URL] = []
        for (n, p) in pages.enumerated() {
            let f = dir.appendingPathComponent(String(format: "%03d.", n + 1) + Self.ext(for: p.1, url: p.2))
            try p.1.write(to: f); files.append(f)
        }
        if let pd = previewDir { try? FileManager.default.removeItem(at: pd); previewDir = nil }
        progress(1, "Pobrano \(files.count) stron.")
        return files
    }
}
