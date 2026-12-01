import SwiftUI
import SceneKit
import ImageIO

/// Stan animacji wejścia: strony dopływają w trakcie pobierania/wczytywania, a animacja układa je w stos.
/// Miniatury są dekodowane w tle (bez blokowania interfejsu), a plik podglądu jest odczytywany od razu – zanim zniknie z RAM-dysku.
@MainActor @Observable
final class IntroModel {
    var active = false
    var closing = false
    var urls: [URL] = []                              // zamówione strony (kolejność)
    var tick = 0                                      // zmienia się, gdy dojdzie nowa miniatura
    var finished = false                              // wszystkie strony dostarczone
    @ObservationIgnored var slots: [CGImage?] = []
    @ObservationIgnored var done: [Bool] = []
    @ObservationIgnored var gen = 0
    @ObservationIgnored var lastActivity = Date()
    @ObservationIgnored var finishedAt: Date?
    @ObservationIgnored var onDone: (() -> Void)?

    static let maxLeaves = 60                       // więcej stron: rozkładane równomiernie (patrz sample)
    static func sample<T>(_ a: [T]) -> [T] {
        guard a.count > maxLeaves else { return a }
        return (0..<maxLeaves).map { a[$0 * a.count / maxLeaves] }
    }
    static var enabled: Bool { UserDefaults.standard.object(forKey: "app.introAnim") as? Bool ?? true }

    func begin() {
        gen += 1; urls = []; slots = []; done = []; tick = 0
        finished = false; finishedAt = nil; closing = false; active = true; lastActivity = Date()
    }
    func push(_ u: URL) {
        guard active, !closing, urls.count < Self.maxLeaves else { return }
        let idx = urls.count, g = gen
        urls.append(u); slots.append(nil); done.append(false); lastActivity = Date()
        guard let data = try? Data(contentsOf: u) else { done[idx] = true; return }      // plik odczytany od razu (potem może zniknąć)
        Task.detached(priority: .userInitiated) {
            let img = Intro3DView.Coordinator.thumbnail(data)
            await MainActor.run { [weak self] in
                guard let self, self.gen == g, idx < self.slots.count else { return }
                self.slots[idx] = img; self.done[idx] = true; self.tick += 1
            }
        }
    }
    /// Miniatury gotowe po kolei od początku (nil = strona, której nie da się wczytać – nie wlatuje).
    var readyPrefix: [CGImage?] {
        var out: [CGImage?] = []
        for i in slots.indices { if done[i] { out.append(slots[i]) } else { break } }
        return out
    }
    var allReady: Bool { !done.contains(false) }
    func finish() { finished = true; finishedAt = Date() }
    func cancel() { gen += 1; active = false; closing = false; urls = []; slots = []; done = []; finished = false }
    /// Koniec animacji: otwórz czytnik pod spodem i zgaś nakładkę.
    func close() {
        guard active, !closing else { return }
        closing = true
        onDone?()
        let g = gen
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard self.gen == g else { return }
            self.active = false; self.closing = false; self.urls = []; self.slots = []; self.done = []; self.finished = false
        }
    }
}

struct LoadIntroView: View {
    var intro: IntroModel
    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.55)).background(.ultraThinMaterial)
            Intro3DView(intro: intro)
        }
        .ignoresSafeArea()
        .opacity(intro.closing ? 0 : 1)
        .scaleEffect(intro.closing ? 1.06 : 1)
        .animation(.easeIn(duration: 0.5), value: intro.closing)
        .contentShape(Rectangle())
        .onTapGesture { intro.close() }
    }
}

/// Prawdziwe kartki 3D (SceneKit): każda strona wlatuje po łuku, wygina się w locie i ląduje na stosie; światło i cień.
struct Intro3DView: NSViewRepresentable {
    var intro: IntroModel

    @MainActor final class Coordinator: NSObject {
        var scene = SCNScene()
        var pending: [CGImage] = []
        var seen = 0
        var launched = 0, landed = 0
        var lastLaunch = Date.distantPast
        var timer: Timer?
        var closedAt: Date?
        weak var intro: IntroModel?
        var cam = SCNNode()

        func feed(_ imgs: [CGImage?]) {
            guard imgs.count > seen else { return }
            for i in seen..<imgs.count { if let im = imgs[i] { pending.append(im) } }
            seen = imgs.count
        }

        func tick() {
            guard let intro else { return }
            feed(intro.readyPrefix)
            let total = max(seen, 1)
            let gap = min(0.2, max(0.05, 3.0 / Double(total)))
            if let u = pending.first, Date().timeIntervalSince(lastLaunch) >= gap {
                pending.removeFirst(); launch(u); lastLaunch = Date()
            }
            // zabezpieczenia przed „zawieszeniem”: brak postępu przy pobieraniu lub zbyt długie domykanie
            if !intro.finished, Date().timeIntervalSince(intro.lastActivity) > 25 { timer?.invalidate(); intro.close(); return }
            if intro.finished, let f = intro.finishedAt, Date().timeIntervalSince(f) > 12 { timer?.invalidate(); intro.close(); return }
            let drained = intro.finished && intro.allReady && pending.isEmpty
            if drained, launched > 0, landed >= launched {
                if closedAt == nil { closedAt = Date() }
                if Date().timeIntervalSince(closedAt!) > 0.5 { timer?.invalidate(); intro.close() }
            } else if drained, launched == 0 { timer?.invalidate(); intro.close() }
        }

        nonisolated static func thumbnail(_ data: Data) -> CGImage? {
            guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary)
        }

        func launch(_ img: CGImage) {
            let idx = launched; launched += 1
            let aspect = min(max(CGFloat(img.width) / CGFloat(img.height), 0.55), 1.5)
            var h: CGFloat = 1.45, w = h * aspect
            if w > 1.45 { w = 1.45; h = w / aspect }
            let box = SCNBox(width: w, height: h, length: 0.006, chamferRadius: 0)
            box.widthSegmentCount = 30; box.heightSegmentCount = 1; box.lengthSegmentCount = 1
            func mat(_ c: Any) -> SCNMaterial { let m = SCNMaterial(); m.lightingModel = .lambert; m.diffuse.contents = c; m.isDoubleSided = false; return m }
            let front = mat(img); front.diffuse.mipFilter = .linear
            let paper = NSColor(calibratedRed: 0.95, green: 0.94, blue: 0.9, alpha: 1)
            box.materials = [front, mat(paper), mat(paper), mat(paper), mat(paper), mat(paper)]
            box.setValue(NSNumber(value: Float(w)), forKey: "pw"); box.setValue(NSNumber(value: Float(0)), forKey: "bend")
            box.shaderModifiers = [.geometry: """
            #pragma arguments
            float bend;
            float pw;
            #pragma body
            float u = _geometry.position.x / pw + 0.5;
            _geometry.position.z += bend * (0.75 * sin(u * 3.14159265) + 0.5 * (u - 0.5));
            """]
            let node = SCNNode(geometry: box)
            let side: CGFloat = Bool.random() ? 1 : -1
            let p0 = SCNVector3(side * 2.9, CGFloat.random(in: -1.3 ... -0.2), CGFloat.random(in: 0.2 ... 0.9))
            let p1 = SCNVector3(side * 0.7, CGFloat.random(in: 0.7 ... 1.3), CGFloat.random(in: 0.9 ... 1.4))
            let p2 = SCNVector3(CGFloat.random(in: -0.03 ... 0.03), CGFloat.random(in: -0.02 ... 0.02), 0.0075 * CGFloat(idx))
            let r0 = SCNVector3(CGFloat.random(in: -0.8 ... 0.8), side * CGFloat.random(in: 1.0 ... 1.4), CGFloat.random(in: -0.9 ... 0.9))
            let r2 = SCNVector3(0, 0, CGFloat.random(in: -0.035 ... 0.035))
            let bendMax = Float.random(in: 0.25 ... 0.45)
            node.position = p0; node.eulerAngles = r0; node.opacity = 0
            scene.rootNode.addChildNode(node)
            let dur = 1.0
            let fly = SCNAction.customAction(duration: dur) { n, el in
                let t = Double(el) / dur
                let e = CGFloat(1 - pow(1 - t, 3))                                  // ease-out: łagodne lądowanie
                let a = 1 - e
                n.position = SCNVector3(a * a * p0.x + 2 * a * e * p1.x + e * e * p2.x,
                                        a * a * p0.y + 2 * a * e * p1.y + e * e * p2.y,
                                        a * a * p0.z + 2 * a * e * p1.z + e * e * p2.z)
                n.eulerAngles = SCNVector3(r0.x + (r2.x - r0.x) * e, r0.y + (r2.y - r0.y) * e, r0.z + (r2.z - r0.z) * e)
                n.opacity = CGFloat(min(t / 0.12, 1))
                n.geometry?.setValue(NSNumber(value: Float(sin(Double.pi * t) * Double(bendMax) * (1 - 0.3 * t))), forKey: "bend")
            }
            node.runAction(fly) { [weak self] in
                DispatchQueue.main.async { self?.landed += 1 }
            }
        }
    }
    func makeCoordinator() -> Coordinator { let c = Coordinator(); c.intro = intro; return c }

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero)
        let c = context.coordinator
        v.wantsLayer = true; v.layer?.isOpaque = false; v.layer?.backgroundColor = .clear
        v.backgroundColor = .clear; v.antialiasingMode = .multisampling4X
        v.scene = c.scene; v.rendersContinuously = true
        c.scene.background.contents = NSColor.clear
        let cam = SCNCamera(); cam.fieldOfView = 30; cam.zNear = 0.05; cam.zFar = 50
        c.cam.camera = cam; c.cam.position = SCNVector3(0, 0, 3.5)
        c.scene.rootNode.addChildNode(c.cam)
        let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 620
        c.scene.rootNode.addChildNode(amb)
        let sun = SCNNode(); sun.light = SCNLight(); sun.light!.type = .directional; sun.light!.intensity = 520
        sun.light!.castsShadow = true; sun.light!.shadowRadius = 7; sun.light!.shadowSampleCount = 8
        sun.light!.shadowColor = NSColor(white: 0, alpha: 0.4)
        sun.eulerAngles = SCNVector3(-0.7, 0.45, 0)
        c.scene.rootNode.addChildNode(sun)
        // niewidzialna „ziemia” łapiąca tylko cień kartek
        let floor = SCNPlane(width: 8, height: 6); let fm = SCNMaterial(); fm.lightingModel = .shadowOnly; floor.materials = [fm]
        let fn = SCNNode(geometry: floor); fn.position = SCNVector3(0, 0, -0.03); c.scene.rootNode.addChildNode(fn)
        c.timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak c] _ in MainActor.assumeIsolated { c?.tick() } }
        RunLoop.main.add(c.timer!, forMode: .common)
        c.feed(intro.readyPrefix)
        return v
    }
    func updateNSView(_ v: SCNView, context: Context) { _ = intro.tick; context.coordinator.feed(intro.readyPrefix) }
    static func dismantleNSView(_ v: SCNView, coordinator: Coordinator) { coordinator.timer?.invalidate() }
}

/// Przełączniki otwierania komiksu (osobny widok – lżejszy dla kompilatora niż kolejne przyciski w pasku narzędzi).
struct OpenToggles: View {
    @AppStorage("app.autoReader") private var autoReader = true
    @AppStorage("app.introAnim") private var introAnim = true
    var body: some View {
        Toggle(isOn: $autoReader) { Label("Od razu czytaj", systemImage: "book.pages") }
            .help("Po wczytaniu lub pobraniu komiksu od razu otwórz czytnik")
        Toggle(isOn: $introAnim) { Label("Animacja wejścia", systemImage: "square.stack.3d.down.right") }
            .help("Strony wlatują po kolei jako kartki 3D po otwarciu komiksu")
    }
}
