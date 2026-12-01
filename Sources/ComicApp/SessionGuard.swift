import SwiftUI
import ComicKit

/// Strażnik sesji (jak w Migawce): czyści RAM-dysk i pamięć po bezczynności albo blokadzie ekranu.
@MainActor @Observable
final class SessionGuard {
    var idleMinutes: Int { didSet { UserDefaults.standard.set(idleMinutes, forKey: "guard.idleMinutes") } }
    var wipeOnLock: Bool { didSet { UserDefaults.standard.set(wipeOnLock, forKey: "guard.wipeOnLock") } }
    var ramMB: Int = SecureWorkspace.sizeMB { didSet { SecureWorkspace.sizeMB = ramMB } }
    var secondsLeft: Int?                       // odliczanie, gdy zbliża się czyszczenie
    @ObservationIgnored var onWipe: (String) -> Void = { _ in }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["guard.idleMinutes": 10, "guard.wipeOnLock": true])
        idleMinutes = d.integer(forKey: "guard.idleMinutes")
        wipeOnLock = d.bool(forKey: "guard.wipeOnLock")
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        let names: [(NotificationCenter, Notification.Name)] = [
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidSleepNotification),
        ]
        for (c, n) in names {
            observers.append(c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.wipeOnLock else { return }
                    self.onWipe("Sesja wyczyszczona (blokada ekranu / uśpienie).")
                }
            })
        }
    }

    private func tick() {
        guard idleMinutes > 0 else { secondsLeft = nil; return }
        let anyInput = unsafeBitCast(UInt32.max, to: CGEventType.self)
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        let left = Double(idleMinutes * 60) - idle
        if left <= 0 {
            secondsLeft = nil
            if SecureWorkspace.shared.usage() != nil { onWipe("Sesja wyczyszczona po \(idleMinutes) min bezczynności.") }
        } else {
            secondsLeft = idle >= 30 ? Int(left) : nil
        }
    }
}
