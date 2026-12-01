import Foundation

/// Poprawa jakości skanów: Real-ESRGAN (anime 6B) w stałym procesie Pythona (PyTorch/MPS), powiększenie 2×.
/// Pliki wejściowe i wyjściowe leżą wyłącznie na RAM-dysku; na dysku są tylko wagi modelu i skrypt.
public actor Upscaler {
    public static let shared = Upscaler(script: "upscale.py", weights: "dl/anime6B.pth", suffix: "_hq")
    /// Kolorowanie czarno-białych stron (manga-colorization-v2) – ten sam mechanizm procesu Pythona.
    public static let colorizer = Upscaler(script: "colorize.py", weights: "dl/colorgen.pth", suffix: "_col")
    let scriptName: String, weightsName: String, suffix: String
    init(script: String, weights: String, suffix: String) { scriptName = script; weightsName = weights; self.suffix = suffix }
    static let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ComicTranslatorModels")
    var script: URL { Self.support.appendingPathComponent(scriptName) }
    var weights: URL { Self.support.appendingPathComponent(weightsName) }
    /// Własne środowisko poza Pulpitem (bez pytania systemu o dostęp do folderów): ~/Library/Application Support/ComicTranslatorModels/venv
    static var python: String {
        UserDefaults.standard.string(forKey: "enhance.python") ?? support.appendingPathComponent("venv/bin/python").path
    }
    public nonisolated var available: Bool {
        let fm = FileManager.default, s = Self.support
        return fm.isExecutableFile(atPath: Self.python) && fm.fileExists(atPath: s.appendingPathComponent(scriptName).path) && fm.fileExists(atPath: s.appendingPathComponent(weightsName).path)
    }

    private var proc: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()

    private func readLine() -> String? {
        guard let out = output else { return nil }
        while true {
            if let nl = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...nl)
                return line
            }
            let d = out.availableData
            if d.isEmpty { return nil }
            buffer.append(d)
        }
    }

    private func start() -> Bool {
        if let p = proc, p.isRunning { return true }
        guard available else { return false }
        let p = Process(), inp = Pipe(), outp = Pipe()
        p.executableURL = URL(fileURLWithPath: Self.python)
        p.arguments = ["-I", script.path, weights.path, "--serve"]
        p.standardInput = inp; p.standardOutput = outp; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        proc = p; input = inp.fileHandleForWriting; output = outp.fileHandleForReading; buffer = Data()
        guard readLine() == "READY" else { stop(); return false }
        return true
    }

    /// Zwraca plik z powiększoną stroną (2×) w `folder` albo nil przy niepowodzeniu.
    /// Uruchamia proces z wyprzedzeniem (ładowanie modelu trwa ok. minuty), żeby pierwsza strona nie czekała.
    public func prewarm() { _ = start() }

    public func enhance(_ src: URL, into folder: URL, extra: String? = nil) -> URL? {
        guard start(), let input else { return nil }
        let dst = folder.appendingPathComponent(src.deletingPathExtension().lastPathComponent + suffix + ".png")
        input.write(Data("\(src.path)\t\(dst.path)\(extra.map { "\t" + $0 } ?? "")\n".utf8))
        guard readLine() == "OK" else { stop(); return nil }
        return dst
    }

    public func stop() {
        try? input?.close()
        if let p = proc, p.isRunning { p.terminate() }
        proc = nil; input = nil; output = nil
    }
}
