import Foundation

/// Tworzenie ZIP silnikiem 7zz z aplikacji Archiwum (z zapasem: /usr/bin/zip).
public enum ArchiveTools {
    public static func sevenZip() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for p in [home + "/Applications/Archiwum.app/Contents/Resources/7zz",
                  "/Applications/Archiwum.app/Contents/Resources/7zz",
                  "/opt/homebrew/bin/7zz", "/usr/local/bin/7zz"]
        where FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        return nil
    }

    public enum ArchiveError: LocalizedError {
        case failed(String)
        public var errorDescription: String? { if case .failed(let m) = self { return "Archiwizacja nie powiodła się: \(m)" }; return nil }
    }

    /// Pakuje pliki (z jednego katalogu) do ZIP; zwraca użyty silnik.
    @discardableResult
    public static func makeZip(files: [URL], to zip: URL, password: String? = nil) throws -> String {
        guard let first = files.first else { throw ArchiveError.failed("brak plików") }
        try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: zip)
        let p = Process(), err = Pipe()
        p.currentDirectoryURL = first.deletingLastPathComponent()
        p.standardError = err; p.standardOutput = Pipe()
        let names = files.map(\.lastPathComponent)
        var engine = "Archiwum (7zz)"
        if let z = sevenZip() {
            p.executableURL = z
            var args = ["a", "-tzip", "-mx=5", "-bso0", "-bsp0"]
            if let pw = password, !pw.isEmpty { args += ["-p" + pw, "-mem=AES256"]; engine += ", AES-256" }
            p.arguments = args + [zip.path] + names
        } else {
            if let pw = password, !pw.isEmpty { _ = pw; throw ArchiveError.failed("szyfrowanie wymaga silnika 7zz (Archiwum)") }
            engine = "zip"
            p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            p.arguments = ["-q", "-j", zip.path] + names
        }
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: zip.path) else {
            throw ArchiveError.failed(String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        return engine
    }

    public static func sanitize(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let t = s.components(separatedBy: bad).joined(separator: " ")
            .split(whereSeparator: { $0 == " " }).joined(separator: " ")
        return String(t.prefix(100)).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
    }
}
