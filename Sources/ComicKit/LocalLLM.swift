import Foundation

/// Lokalny model (Ollama na 127.0.0.1) do korekty tłumaczeń z kontekstu. Nic nie wychodzi poza komputer.
public enum LocalLLM {
    public static let models: [(id: String, name: String)] = [
        ("gemma3:4b", "Gemma 3 4B (3,4 GB)"),
    ]
    public static var model: String {
        get { UserDefaults.standard.string(forKey: "llm.model") ?? models[0].id }
        set { UserDefaults.standard.set(newValue, forKey: "llm.model") }
    }
    static let base = URL(string: "http://127.0.0.1:11434")!
    nonisolated(unsafe) static var proc: Process?

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.timeoutIntervalForRequest = 300
        return URLSession(configuration: c)
    }()

    static var binary: String? {
        ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    public static var installed: Bool { binary != nil }

    static func ping() async -> Bool {
        var r = URLRequest(url: base.appendingPathComponent("api/tags")); r.timeoutInterval = 1.5
        return (try? await session.data(for: r)).map { ($0.1 as? HTTPURLResponse)?.statusCode == 200 } ?? false
    }

    /// Uruchamia serwer, jeśli nie działa (kończony razem z aplikacją).
    static func ensureServer() async throws {
        if await ping() { return }
        guard let bin = binary else { throw LLMError.notInstalled }
        let p = Process(); p.executableURL = URL(fileURLWithPath: bin); p.arguments = ["serve"]
        var env = ProcessInfo.processInfo.environment
        env["OLLAMA_HOST"] = "127.0.0.1:11434"; env["OLLAMA_KEEP_ALIVE"] = "2m"
        p.environment = env
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); proc = p
        for _ in 0..<20 { if await ping() { return }; try? await Task.sleep(nanoseconds: 500_000_000) }
        throw LLMError.noServer
    }

    public static func shutdown() { proc?.terminate(); proc = nil }

    public enum LLMError: LocalizedError {
        case notInstalled, noServer, badAnswer, message(String)
        public var errorDescription: String? {
            switch self {
            case .notInstalled: "Brak Ollamy (brew install ollama)."
            case .noServer: "Nie udało się uruchomić lokalnego serwera Ollama."
            case .badAnswer: "Model zwrócił odpowiedź w złym formacie."
            case .message(let m): m
            }
        }
    }

    /// Zasady dla komiksów dla dorosłych: nic nie łagodzić ani cenzurować (silniki Apple/Google odmawiają), słowniczek dla małego modelu.
    static let adultRules = """
    To komiks dla dorosłych: wulgaryzmy i słownictwo erotyczne tłumacz WIERNIE, równie dosadnie jak w oryginale. Niczego nie łagodź, nie cenzuruj, nie pomijaj, nie moralizuj i nie dopisuj uwag. \
    Odpowiedniki (angielski → polski): pussy → cipka; cunt → cipa; cock/dick → kutas, fiut; ass → tyłek, dupa; tits/boobs → cycki; bitch → suka; slut/whore → szmata, dziwka; \
    fuck → pieprzyć/ruchać, fuck! → kurwa!; fuck me → rżnij mnie; shit → gówno; cum → sperma, dochodzić; come → dochodzić; horny → napalony/napalona; wet → mokra; suck → possij, ssać; lick → liż; \
    motherfucker → skurwysyn; asshole → dupek; bastard → dran; damn → cholera.
    """

    static func ask(_ prompt: String, count: Int) async throws -> [String] {
        var req = URLRequest(url: base.appendingPathComponent("api/generate"))
        req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "prompt": prompt, "stream": false, "format": "json",
            "options": ["temperature": 0.2], "keep_alive": "2m"] as [String: Any])
        let (data, _) = try await session.data(for: req)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LLMError.badAnswer }
        if let e = root["error"] as? String { throw LLMError.message(e.contains("not found") ? "Brak modelu \(model): ollama pull \(model)" : e) }
        guard let resp = root["response"] as? String,
              let obj = try JSONSerialization.jsonObject(with: Data(resp.utf8)) as? [String: Any],
              let out = obj["bubbles"] as? [String], out.count == count else { throw LLMError.badAnswer }
        return out.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Zwraca poprawione tłumaczenia (tyle samo, w tej samej kolejności).
    public static func correct(source: [String], translated: [String], from: String, to: String) async throws -> [String] {
        guard !source.isEmpty, source.count == translated.count else { return translated }
        try await ensureServer()
        func list(_ a: [String]) -> String { a.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n") }
        let prompt = """
        Jesteś redaktorem polskich przekładów komiksów (język oryginału: \(from), docelowy: \(to)). Dostajesz kolejne dymki jednej strony: oryginał i surowe tłumaczenie maszynowe. \
        Popraw TYLKO to, co brzmi nienaturalnie, jest kalką, ma błąd gramatyczny lub zmienia sens. Zdań poprawnych nie zmieniaj. \
        Zachowaj sens oryginału i długość zbliżoną do dymka. Nie zgaduj płci mówiących, jeśli oryginał jej nie określa. Zadbaj o poprawne końcówki rodzaju i spójność z sąsiednimi dymkami.
        \(adultRules)
        Zwróć JSON {"bubbles":[...]} z dokładnie \(source.count) dymkami w tej samej kolejności.
        ORYGINAŁ:
        \(list(source))
        TŁUMACZENIE MASZYNOWE:
        \(list(translated))
        """
        let out = try await ask(prompt, count: source.count)
        return out.enumerated().map { $1.isEmpty ? translated[$0] : $1 }
    }

    /// Poprawia błędy OCR (pomylone litery, rozdzielone słowa) bez tłumaczenia i bez zmiany sensu.
    public static func fixOCR(_ texts: [String], language: String) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        try await ensureServer()
        let list = texts.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n")
        let prompt = """
        Poniżej dymki z komiksu (język: \(language)) odczytane automatycznie (OCR), mogą zawierać błędy: pomylone litery (np. rn↔m, l↔I, 0↔O), rozdzielone lub sklejone słowa, zbędne znaki. \
        Popraw WYŁĄCZNIE oczywiste błędy odczytu. Nie tłumacz, nie przeformułowuj, nie dodawaj słów, nie zmieniaj poprawnych fragmentów. Zachowaj wielkość liter i interpunkcję.
        Zwróć JSON {"bubbles":[...]} z dokładnie \(texts.count) dymkami w tej samej kolejności.
        \(list)
        """
        let out = try await ask(prompt, count: texts.count)
        // zabezpieczenie: odrzuć zmiany większe niż ~35% znaków
        return zip(texts, out).map { o, n in n.isEmpty || similarity(o, n) < 0.65 ? o : n }
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a.lowercased()), y = Array(b.lowercased())
        if x.isEmpty || y.isEmpty { return 0 }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + [Int](repeating: 0, count: y.count)
            for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
    }

    /// Pełne tłumaczenie dymków jednej strony (z kontekstem sąsiednich dymków).
    public static func translate(_ texts: [String], from: String, to: String) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        try await ensureServer()
        let list = texts.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n")
        let prompt = """
        Jesteś tłumaczem komiksów (z: \(from), na: \(to)). Poniżej kolejne dymki jednej strony. Przetłumacz każdy naturalnie, potocznie i krótko jak w dymku, \
        zachowaj sens i ton. Nie zgaduj płci mówiących, jeśli nie wynika z kontekstu. Dźwięki i wykrzyknienia oddaj odpowiednikami. Nie dodawaj nic od siebie.
        \(adultRules)
        Zwróć JSON {"bubbles":[...]} z dokładnie \(texts.count) dymkami w tej samej kolejności.
        \(list)
        """
        return try await ask(prompt, count: texts.count)
    }
}

/// Tylko jedno zapytanie do modelu naraz (RAM!).
public actor LLMGate {
    public static let shared = LLMGate()
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    public func enter() async { if busy { await withCheckedContinuation { waiters.append($0) } } else { busy = true } }
    public func leave() { if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() } }
}

/// Tłumacz „AI”: lokalny model; przy błędzie pojedynczej strony użyj zapasowego tłumacza.
public final class LocalLLMTranslator: TextTranslator {
    let from: String, to: String, fallback: TextTranslator
    public init(from: String, to: String, fallback: TextTranslator) { self.from = from; self.to = to; self.fallback = fallback }
    public func translate(_ texts: [String]) async throws -> [String] {
        let name = LangMap.name(from), target = LangMap.name(to)
        await LLMGate.shared.enter()
        defer { Task { await LLMGate.shared.leave() } }
        for _ in 0..<2 {
            if let r = try? await LocalLLM.translate(texts, from: name, to: target) { return r }
        }
        return try await fallback.translate(texts)
    }
}
