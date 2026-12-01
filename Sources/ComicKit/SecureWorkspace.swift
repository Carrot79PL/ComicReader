import Foundation

/// Przestrzeń robocza wyłącznie w RAM: pobrane strony i pliki tymczasowe leżą na RAM-dysku,
/// nigdy na SSD. Wyrzucenie dysku zwalnia pamięć; po awarii dysk jest usuwany przy kolejnym
/// uruchomieniu (a po restarcie Maca znika sam). Jeśli RAM-dysku nie da się utworzyć, nie ma
/// zapasowego zapisu na dysk – operacja jest przerywana.
public final class SecureWorkspace {
    public static let shared = SecureWorkspace()
    public static let volumeName = "ComicTranslatorRAM"

    private let lock = NSLock()
    private var device: String?
    private var mountPoint: URL?

    /// Folder główny RAM-dysku (tworzy go przy pierwszym użyciu).
    public func root() -> URL? {
        lock.lock(); defer { lock.unlock() }
        if let mountPoint { return mountPoint }
        return create()
    }

    /// To samo, ale poza głównym wątkiem (tworzenie trwa ok. pół sekundy).
    public func rootAsync() async -> URL? {
        await Task.detached(priority: .userInitiated) { SecureWorkspace.shared.root() }.value
    }

    public func destroy() {
        lock.lock(); defer { lock.unlock() }
        destroyLocked()
    }

    /// Nowy, pusty podfolder (np. na jeden komiks).
    public func makeFolder() -> URL? {
        guard let r = root() else { return nil }
        let d = r.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { return nil }
        return d
    }

    public func contains(_ url: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let mountPoint else { return false }
        return url.resolvingSymlinksInPath().path.hasPrefix(mountPoint.resolvingSymlinksInPath().path + "/")
    }

    /// Zajęte i całkowite miejsce na RAM-dysku (nil, gdy go nie ma).
    public func usage() -> (used: Int64, total: Int64)? {
        guard lock.try() else { return nil }
        let mp = mountPoint
        lock.unlock()
        guard let mp else { return nil }
        var info = statfs()
        guard statfs(mp.path, &info) == 0 else { return nil }
        let total = Int64(info.f_blocks) * Int64(info.f_bsize)
        let free = Int64(info.f_bavail) * Int64(info.f_bsize)
        return (max(total - free, 0), total)
    }

    /// Pojemność RAM-dysku w MB (domyślnie 512; zmiana działa przy następnym utworzeniu dysku).
    public static let sizeKey = "ramdisk.mb"
    public static let sizeChoices = [256, 512, 1024, 2048, 4096]
    public static var sizeMB: Int {
        get { let v = UserDefaults.standard.integer(forKey: sizeKey); return v > 0 ? v : 512 }
        set { UserDefaults.standard.set(newValue, forKey: sizeKey) }
    }
    public static var capacity: UInt64 {
        // nigdy więcej niż 50% pamięci Maca
        min(UInt64(sizeMB) << 20, ProcessInfo.processInfo.physicalMemory / 2)
    }

    /// Usuwa RAM-dysk pozostawiony po awarii oraz ślady stanu okien i ostatnich folderów.
    public static func cleanupLeftovers() {
        let fm = FileManager.default
        for v in fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey], options: []) ?? [] {
            if (try? v.resourceValues(forKeys: [.volumeNameKey]))?.volumeName == volumeName {
                _ = run("/usr/sbin/diskutil", ["eject", "force", v.path])
                try? fm.removeItem(at: v)
            }
        }
        if let id = Bundle.main.bundleIdentifier {
            if let lib = fm.urls(for: .libraryDirectory, in: .userDomainMask).first {
                try? fm.removeItem(at: lib.appendingPathComponent("Saved Application State/\(id).savedState"))
                try? fm.removeItem(at: lib.appendingPathComponent("Caches/\(id)"))
                try? fm.removeItem(at: lib.appendingPathComponent("HTTPStorages/\(id)"))
                try? fm.removeItem(at: lib.appendingPathComponent("WebKit/\(id)"))
            }
            try? fm.removeItem(at: fm.temporaryDirectory.appendingPathComponent("\(id).savedState"))
        }
        let d = UserDefaults.standard
        for k in d.dictionaryRepresentation().keys where k.hasPrefix("NSOSP") || k.hasPrefix("NSNav") { d.removeObject(forKey: k) }
    }

    // MARK: wewnętrzne
    private func create() -> URL? {
        let sectors = Self.capacity / 512
        guard let out = Self.run("/usr/sbin/diskutil", ["image", "attach", "--noMount", "ram://\(sectors)"])
                ?? Self.run("/usr/bin/hdiutil", ["attach", "-nomount", "ram://\(sectors)"]),
              let dev = out.split(whereSeparator: \.isWhitespace).first.map(String.init),
              dev.hasPrefix("/dev/disk") else { return nil }
        device = dev

        let fm = FileManager.default
        let mp = fm.temporaryDirectory.appendingPathComponent("\(Self.volumeName)-\(UUID().uuidString)", isDirectory: true)
        guard Self.run("/sbin/newfs_hfs", ["-v", Self.volumeName, dev]) != nil,
              (try? fm.createDirectory(at: mp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])) != nil else {
            mountPoint = mp; destroyLocked(); return nil
        }
        mountPoint = mp
        _ = Self.run("/usr/sbin/diskutil", ["mount", "-mountOptions", "nobrowse", "-mountPoint", mp.path, dev])
        // Zapis tylko jeśli folder naprawdę jest RAM-dyskiem, a nie zwykłym folderem na SSD
        guard Self.mountedDevice(at: mp) == dev else { destroyLocked(); return nil }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mp.path)
        fm.createFile(atPath: mp.appendingPathComponent(".metadata_never_index").path, contents: nil)
        return mp
    }

    private func destroyLocked() {
        if let device { _ = Self.run("/usr/sbin/diskutil", ["eject", "force", device]) }
        if let mountPoint { try? FileManager.default.removeItem(at: mountPoint) }
        device = nil; mountPoint = nil
    }

    private static func mountedDevice(at url: URL) -> String? {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return nil }
        return withUnsafePointer(to: &info.f_mntfromname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }

    @discardableResult
    static func run(_ exe: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        let pipe = Pipe()
        p.standardInput = FileHandle.nullDevice; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
