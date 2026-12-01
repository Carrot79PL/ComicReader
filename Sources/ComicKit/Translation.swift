import Foundation
import Translation

public protocol TextTranslator {
    func translate(_ texts: [String]) async throws -> [String]
}

/// Tłumaczenie Apple (na urządzeniu, offline). Wymaga zainstalowanej pary językowej.
@available(macOS 26.0, *)
public final class AppleTranslator: TextTranslator {
    let session: TranslationSession
    public static func isInstalled(from: String, to: String) async -> Bool {
        let st = await LanguageAvailability().status(from: Locale.Language(identifier: from),
                                                     to: Locale.Language(identifier: to))
        return st == .installed
    }
    public init(from: String, to: String) {
        session = TranslationSession(installedSource: Locale.Language(identifier: from),
                                     target: Locale.Language(identifier: to))
    }
    public func translate(_ texts: [String]) async throws -> [String] {
        var out: [String] = []
        for t in texts { out.append(try await session.translate(t).targetText) }
        return out
    }
}

/// Darmowy endpoint Google (bez klucza) z cache i opóźnieniem.
public final class GoogleFreeTranslator: TextTranslator {
    let src: String, dst: String, delay: UInt64
    var cache: [String: String] = [:]
    public init(from: String, to: String, delay: Double = 0.05) {
        src = from == "auto" ? "auto" : LangMap.google(from); dst = LangMap.google(to); self.delay = UInt64(delay * 1e9)
    }
    func one(_ text: String) async throws -> String {
        var c = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        c.queryItems = [.init(name: "client", value: "gtx"), .init(name: "dt", value: "t"),
                        .init(name: "sl", value: src), .init(name: "tl", value: dst),
                        .init(name: "q", value: text)]
        var req = URLRequest(url: c.url!)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        let (data, _) = try await ComicDownloader.session.data(for: req)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [Any],
              let segs = root.first as? [[Any]] else { throw URLError(.cannotParseResponse) }
        return segs.compactMap { $0.first as? String }.joined()
    }
    let lock = NSLock()
    func cached(_ t: String) -> String? { lock.lock(); defer { lock.unlock() }; return cache[t] }
    func store(_ t: String, _ r: String) { lock.lock(); cache[t] = r; lock.unlock() }

    /// Tłumaczy równolegle (do 4 zapytań naraz) – kolejność wyniku zgodna z wejściem.
    public func translate(_ texts: [String]) async throws -> [String] {
        var out = texts
        await withTaskGroup(of: (Int, String).self) { group in
            var next = 0, active = 0
            func start(_ i: Int, _ g: inout TaskGroup<(Int, String)>) {
                let t = texts[i]
                g.addTask { [self] in
                    if let c = cached(t) { return (i, c) }
                    var res = t
                    for attempt in 0..<3 {
                        if let r = try? await one(t) { res = r; break }
                        try? await Task.sleep(nanoseconds: UInt64(1.5e9) * UInt64(attempt + 1))
                    }
                    store(t, res)
                    try? await Task.sleep(nanoseconds: delay)
                    return (i, res)
                }
            }
            while active < 4, next < texts.count { start(next, &group); next += 1; active += 1 }
            while let (i, r) = await group.next() {
                out[i] = r; active -= 1
                if next < texts.count { start(next, &group); next += 1; active += 1 }
            }
        }
        return out
    }
}

public enum TranslatorFactory {
    /// Apple, jeśli para jest zainstalowana; w przeciwnym razie Google.
    public static func make(from: String, to: String, log: (String) -> Void = { _ in }) async -> TextTranslator {
        if from != "auto", #available(macOS 26.0, *), await AppleTranslator.isInstalled(from: from, to: to) {
            log("Tłumaczenie: Apple (na urządzeniu)")
            return AppleTranslator(from: from, to: to)
        }
        log("Tłumaczenie: Google (darmowy endpoint) – para Apple niezainstalowana")
        return GoogleFreeTranslator(from: from, to: to)
    }
}
