import ComicKit
import SwiftUI
import SceneKit
import CoreImage
import CoreImage.CIFilterBuiltins

struct GalleryItem: Identifiable {
    var id: String
    var title: String
    var subtitle: String
    var image: CGImage
    var adult = false
    var blurred = false
    var fav = false
    var progress = 0.0
    var page = 0
    var count = 0
}

enum GalleryTheme: String, CaseIterable, Identifiable {
    case coverflow = "Cover Flow", carousel = "Karuzela", deck = "Stos", fan = "Wachlarz", shelf = "Regał", grid = "Siatka (cała biblioteka)"
    var id: String { rawValue }
    var icon: String { switch self { case .coverflow: "rectangle.stack"; case .carousel: "circle.dotted"; case .deck: "square.stack.3d.up"; case .fan: "fanblades"; case .shelf: "books.vertical"; case .grid: "square.grid.3x3" } }
    var reflection: Double { switch self { case .deck, .fan, .grid: 0; default: 0.11 } }
    @ViewBuilder var background: some View {
        switch self {
        case .coverflow, .grid: Color.clear
        case .carousel: ZStack { LinearGradient(colors: [Color(red: 0.04, green: 0.09, blue: 0.20), Color(red: 0.08, green: 0.27, blue: 0.36)], startPoint: .top, endPoint: .bottom)
                                  RadialGradient(colors: [Color.cyan.opacity(0.22), .clear], center: .center, startRadius: 10, endRadius: 520) }
        case .deck: ZStack { LinearGradient(colors: [Color(red: 0.20, green: 0.12, blue: 0.07), Color(red: 0.42, green: 0.27, blue: 0.15)], startPoint: .topLeading, endPoint: .bottomTrailing)
                             RadialGradient(colors: [Color.orange.opacity(0.18), .clear], center: .center, startRadius: 10, endRadius: 480) }
        case .fan: ZStack { LinearGradient(colors: [Color(red: 0.16, green: 0.06, blue: 0.27), Color(red: 0.55, green: 0.17, blue: 0.42)], startPoint: .top, endPoint: .bottom)
                            RadialGradient(colors: [Color.pink.opacity(0.2), .clear], center: .bottom, startRadius: 10, endRadius: 560) }
        case .shelf: ZStack { LinearGradient(colors: [Color(red: 0.10, green: 0.10, blue: 0.12), Color(red: 0.26, green: 0.22, blue: 0.19)], startPoint: .top, endPoint: .bottom)
                              VStack { Spacer(); Rectangle().fill(LinearGradient(colors: [Color(red: 0.45, green: 0.30, blue: 0.18), Color(red: 0.25, green: 0.15, blue: 0.09)], startPoint: .top, endPoint: .bottom)).frame(height: 54).padding(.bottom, 150) } }
        }
    }
}

enum GallerySort: String, CaseIterable, Identifiable {
    case recent = "Ostatnio czytane", name = "Nazwa"
    var id: String { rawValue }
    var icon: String { switch self { case .recent: "clock"; case .name: "textformat.abc" } }
}

private let blurCI = CIContext()
/// Mocne rozmycie okładki + znaczek 18+ (okładka 18+ nie powinna być widoczna na pierwszy rzut oka).
func blurredCover(_ img: CGImage) -> CGImage {
    let ci = CIImage(cgImage: img).clampedToExtent()
    let f = CIFilter.gaussianBlur(); f.inputImage = ci; f.radius = Float(max(img.width, img.height)) / 42
    guard let out = f.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: img.width, height: img.height)), let b = blurCI.createCGImage(out, from: out.extent),
          let c = CGContext(data: nil, width: b.width, height: b.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
    c.draw(b, in: CGRect(x: 0, y: 0, width: b.width, height: b.height))
    c.setFillColor(CGColor(gray: 0, alpha: 0.12)); c.fill(CGRect(x: 0, y: 0, width: b.width, height: b.height))
    let d = CGFloat(min(b.width, b.height)) * 0.19, cx = CGFloat(b.width) - d * 0.95, cy = CGFloat(b.height) - d * 0.95   // mały znaczek w prawym górnym rogu
    c.setFillColor(NSColor(calibratedRed: 0.85, green: 0.1, blue: 0.15, alpha: 0.72).cgColor); c.fillEllipse(in: CGRect(x: cx - d / 2, y: cy - d / 2, width: d, height: d))
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    let p = NSMutableParagraphStyle(); p.alignment = .center
    ("18+" as NSString).draw(in: NSRect(x: cx - d / 2, y: cy - d * 0.27, width: d, height: d * 0.5), withAttributes: [.font: NSFont.systemFont(ofSize: d * 0.38, weight: .heavy), .foregroundColor: NSColor.white, .paragraphStyle: p])
    NSGraphicsContext.restoreGraphicsState()
    return c.makeImage() ?? b
}

/// Miniatura do menu: okładka albo jej rozmyta wersja dla 18+.
@MainActor func menuCover(_ id: String, lib: Library) -> CGImage? {
    guard let cg = lib.cover(id) else { return nil }
    return cg
}

/// Okładka-zastępnik (gdy nie ma zapisanej miniatury): gradient z tytułem.
func placeholderCover(title: String, seed: Int) -> CGImage {
    let w = 400, h = 580
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let hue = CGFloat((seed &* 37) % 100) / 100
    let c1 = NSColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor, c2 = NSColor(hue: hue + 0.08, saturation: 0.7, brightness: 0.45, alpha: 1).cgColor
    let g = CGGradient(colorsSpace: nil, colors: [c1, c2] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: CGFloat(h)), end: CGPoint(x: CGFloat(w), y: 0), options: [])
    let ns = NSGraphicsContext(cgContext: c, flipped: false)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
    let p = NSMutableParagraphStyle(); p.alignment = .center
    (title as NSString).draw(in: NSRect(x: 30, y: 120, width: w - 60, height: h - 240),
                             withAttributes: [.font: NSFont.systemFont(ofSize: 40, weight: .heavy), .foregroundColor: NSColor.white, .paragraphStyle: p])
    NSGraphicsContext.restoreGraphicsState()
    return c.makeImage()!
}

/// Przycina do proporcji okładki 1 : 1,45 (wypełnienie).
func coverFill(_ img: CGImage, aspect: CGFloat = 1 / 1.45) -> CGImage {
    let w = CGFloat(img.width), h = CGFloat(img.height)
    var r = CGRect(x: 0, y: 0, width: w, height: h)
    if w / h > aspect { r.size.width = h * aspect; r.origin.x = (w - r.width) / 2 } else { r.size.height = w / aspect; r.origin.y = 0 }   // góra okładki zostaje
    return img.cropping(to: r) ?? img
}

final class GallerySCNView: SCNView {
    var onScroll: ((Int) -> Void)?
    var onMouse: ((CGFloat, CGFloat) -> Void)?          // położenie myszy −1…1 (x w prawo, y w górę); (0,0) po wyjściu
    private var acc: CGFloat = 0
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return }
        onMouse?(min(max((p.x / bounds.width) * 2 - 1, -1), 1), min(max((p.y / bounds.height) * 2 - 1, -1), 1))
    }
    override func mouseExited(with e: NSEvent) { onMouse?(0, 0) }
    override func scrollWheel(with e: NSEvent) {
        acc += abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? -e.scrollingDeltaX : e.scrollingDeltaY
        let step: CGFloat = e.hasPreciseScrollingDeltas ? 38 : 3
        while acc > step { acc -= step; onScroll?(1) }
        while acc < -step { acc += step; onScroll?(-1) }
    }
}

/// Galeria okładek w 3D (cover flow): wybrana okładka z przodu, pozostałe obrócone po bokach.
struct Gallery3DView: NSViewRepresentable {
    let items: [GalleryItem]
    @Binding var sel: Int
    var theme: GalleryTheme = .coverflow
    var onOpen: (Int) -> Void

    final class Coordinator: NSObject {
        var nodes: [SCNNode] = []
        var cards: [SCNNode] = []
        var camNode = SCNNode()
        var sheen = SCNNode()
        var mouse: (x: CGFloat, y: CGFloat) = (0, 0)
        var parent: Gallery3DView
        init(_ p: Gallery3DView) { parent = p }
        /// Paralaksa: kamera lekko podąża za myszą, wybrana okładka się pochyla, a odblask przesuwa po jej powierzchni.
        func applyMouse() {
            SCNTransaction.begin(); SCNTransaction.animationDuration = 0.25
            camNode.position = SCNVector3(mouse.x * 0.28, 0.1 + mouse.y * 0.14, 3.9)
            camNode.eulerAngles = SCNVector3(-mouse.y * 0.03, -mouse.x * 0.07, 0)
            for (i, n) in cards.enumerated() {
                let on = i == parent.sel
                n.eulerAngles = on ? SCNVector3(-mouse.y * 0.16, mouse.x * 0.22, 0) : SCNVector3Zero
            }
            SCNTransaction.commit()
        }
        @objc func click(_ g: NSClickGestureRecognizer) {
            guard let v = g.view as? SCNView else { return }
            let hits = v.hitTest(g.location(in: v), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            guard let n = hits.first?.node, let name = n.name ?? n.parent?.name, name.hasPrefix("card-"), let i = Int(name.dropFirst(5)) else { return }
            if i == parent.sel { parent.onOpen(i) } else { parent.sel = i }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> SCNView {
        let v = GallerySCNView(frame: .zero)
        v.wantsLayer = true; v.layer?.isOpaque = false; v.layer?.backgroundColor = .clear
        v.backgroundColor = .clear; v.antialiasingMode = .multisampling4X; v.rendersContinuously = false
        let scene = SCNScene(); scene.background.contents = NSColor.clear; v.scene = scene
        scene.lightingEnvironment.contents = ComicBook3D.environment; scene.lightingEnvironment.intensity = 1.15
        let cam = SCNCamera(); cam.fieldOfView = 32; cam.zNear = 0.1; cam.zFar = 100
        let cn = SCNNode(); cn.camera = cam; cn.position = SCNVector3(0, 0.1, 3.9)
        scene.rootNode.addChildNode(cn)
        let c = context.coordinator
        c.camNode = cn
        let shadowImg = softShadowImage()
        for (i, it) in items.enumerated() {
            let cover = coverFill(it.image)
            let side = SCNMaterial(); side.lightingModel = .constant; side.diffuse.contents = NSColor(white: 0.16, alpha: 1)
            let n = ComicBook3D.make(cover: cover, name: "card-\(i)", seed: stableHash(it.id), title: it.title)
            let entr = SCNNode(); entr.name = "card-\(i)"            // węzeł animacji wejścia (osobny od układu motywu)
            entr.addChildNode(n)
            // odbicie w „podłodze”: lustrzana kopia całego (wygiętego) zeszytu, dzieci tego samego węzła – pochyla się razem z nim
            if theme.reflection > 0 {
                let refl = n.clone(); refl.name = "card-\(i)"
                refl.scale = SCNVector3(1, -1, 1); refl.position = SCNVector3(0, -1.45 - 0.03, 0); refl.opacity = 0.13
                n.addChildNode(refl)
            }
            // miękki cień pod kartą
            let sh = SCNPlane(width: 1.25, height: 0.32); let sm = SCNMaterial(); sm.lightingModel = .constant
            sm.diffuse.contents = shadowImg; sm.transparencyMode = .aOne; sm.writesToDepthBuffer = false; sh.materials = [sm]
            let shn = SCNNode(geometry: sh); shn.eulerAngles = SCNVector3(-CGFloat.pi / 2, 0, 0); shn.position = SCNVector3(0, -0.745, 0.05); shn.opacity = 0.55
            entr.addChildNode(shn)
            let holder = SCNNode(); holder.name = "card-\(i)"
            holder.addChildNode(entr)
            scene.rootNode.addChildNode(holder)
            c.nodes.append(holder); c.cards.append(n)
            // wejście kaskadą: okładki wjeżdżają z głębi i z lekkim obrotem, jedna po drugiej
            entr.opacity = 0; entr.position = SCNVector3(0, -0.5, -1.6); entr.eulerAngles = SCNVector3(0.5, 0, 0); entr.scale = SCNVector3(0.8, 0.8, 0.8)
            let d = Double(min(abs(i - sel), 12)) * 0.07
            let move = SCNAction.group([.fadeIn(duration: 0.5), .move(to: SCNVector3Zero, duration: 0.7), .rotateTo(x: 0, y: 0, z: 0, duration: 0.7), .scale(to: 1, duration: 0.7)])
            move.timingMode = .easeOut
            entr.runAction(.sequence([.wait(duration: d), move]))
        }
        let click = NSClickGestureRecognizer(target: c, action: #selector(Coordinator.click(_:)))
        v.addGestureRecognizer(click)
        (v as GallerySCNView).onScroll = { [weak c] d in
            guard let c else { return }
            let n = c.parent.items.count
            c.parent.sel = min(max(c.parent.sel + d, 0), max(n - 1, 0))
        }
        (v as GallerySCNView).onMouse = { [weak c] x, y in c?.mouse = (x, y); c?.applyMouse() }
        layout(c, animated: false)
        return v
    }

    func updateNSView(_ v: SCNView, context: Context) {
        context.coordinator.parent = self
        layout(context.coordinator, animated: true)
    }

    func layout(_ c: Coordinator, animated: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.55 : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let N = max(c.nodes.count, 1)
        for (i, n) in c.nodes.enumerated() {
            var d = i - sel
            if theme == .carousel { d = ((d + N / 2 + N * 4) % N) - N / 2 }            // karuzela jest zapętlona
            let df = Float(d), a = Float(abs(d)), sgn: Float = d == 0 ? 0 : (d > 0 ? 1 : -1)
            var pos = SCNVector3Zero, rot = SCNVector3Zero, op: CGFloat = 1, sc: CGFloat = d == 0 ? 1.07 : 1
            switch theme {
            case .coverflow:
                pos = SCNVector3(CGFloat(d == 0 ? 0 : sgn * (0.95 + 0.42 * (a - 1))), 0, CGFloat(d == 0 ? 0.55 : -0.15 - 0.12 * (a - 1)))
                rot = SCNVector3(0, CGFloat(-sgn * 0.95), 0); op = a > 6 ? 0 : 1
            case .carousel:                                                              // pierścień: karty zwrócone na zewnątrz
                let th = df * Float(2 * Double.pi) / Float(max(N, 8)), R: Float = 1.8
                pos = SCNVector3(CGFloat(R * sin(th)), 0, CGFloat(R * (cos(th) - 1) + 0.55))
                rot = SCNVector3(0, CGFloat(th), 0); op = abs(th) > 1.9 ? 0 : 1
            case .deck:                                                                  // stos kart z lekkim rozsunięciem
                pos = SCNVector3(CGFloat(df * 0.20), CGFloat(-a * 0.012), CGFloat(d == 0 ? 0.55 : -0.05 - 0.10 * a))
                rot = SCNVector3(0, CGFloat(-df * 0.10), CGFloat(-df * 0.055)); op = a > 5 ? 0 : 1
            case .fan:                                                                   // wachlarz obracany wokół punktu pod kartami
                let phi = df * 0.24, R: Float = 1.9
                pos = SCNVector3(CGFloat(R * sin(phi)), CGFloat(R * (cos(phi) - 1)), CGFloat(0.55 - a * 0.02))
                rot = SCNVector3(0, 0, CGFloat(-phi)); op = a > 4 ? 0 : 1
            case .grid: break
            case .shelf:                                                                 // płaski rząd, wybrana wysunięta do przodu
                pos = SCNVector3(CGFloat(df * 1.18), 0, CGFloat(d == 0 ? 0.35 : -0.1))
                rot = SCNVector3Zero; op = a > 5 ? 0 : 1; sc = d == 0 ? 1.08 : 0.92
            }
            n.position = pos; n.eulerAngles = rot; n.opacity = op; n.scale = SCNVector3(sc, sc, sc)
        }
        SCNTransaction.commit()
        if c.cards.indices.contains(sel) { c.applyMouse() }
    }
}

/// Obrazy pomocnicze efektów 3D (generowane raz na kartę/scenę).
func softShadowImage() -> CGImage {
    let w = 256, h = 64
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0, alpha: 0.85), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1])!
    ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2); ctx.scaleBy(x: 1, y: CGFloat(h) / CGFloat(w))
    ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: CGFloat(w) / 2, options: [])
    return ctx.makeImage()!
}
/// Przekątny pas światła (połysk) – przezroczysty poza pasem.
func glossImage() -> CGImage {
    let s = 256
    let ctx = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0.55, alpha: 1), CGColor(gray: 0, alpha: 1)] as CFArray, locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 70, y: 40), end: CGPoint(x: 186, y: 216), options: [])
    return ctx.makeImage()!
}
/// Odbicie: ta sama okładka z gradientem przezroczystości (przy krawędzi dolnej pełna, ku górze zanika).
func fadedReflection(_ img: CGImage) -> CGImage {
    let w = img.width, h = img.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setBlendMode(.destinationIn)
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: CGFloat(h) * 0.4), options: [])
    return ctx.makeImage() ?? img
}

/// Okrągły przycisk akcji w szklanej belce galerii.
struct GalleryIconButton: View {
    let icon: String, help: String
    var tint: Color = .primary
    var on = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).frame(width: 34, height: 34)
                .foregroundStyle(on ? tint : Color.primary.opacity(0.85))
                .background(Circle().fill(on ? tint.opacity(0.22) : Color.white.opacity(hover ? 0.16 : 0.07)))
                .overlay(Circle().strokeBorder(.white.opacity(hover ? 0.35 : 0.14), lineWidth: 1))
                .scaleEffect(hover ? 1.08 : 1)
        }
        .buttonStyle(.plain).help(help)
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hover = h } }
    }
}

/// Siatka całej biblioteki: okładki ładowane leniwie (tylko widoczne), przewijanie, zaznaczenie i dwuklik otwierają.
struct GalleryGrid: View {
    let items: [GalleryItem]
    @Binding var sel: Int
    var selecting = false
    @Binding var picked: Set<String>
    var onOpen: (Int) -> Void
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: 14)], spacing: 16) {
                    ForEach(items.indices, id: \.self) { i in
                        GalleryGridCard(item: items[i], selected: selecting ? picked.contains(items[i].id) : i == sel, selecting: selecting, picked: picked.contains(items[i].id)).id(i)
                            .onTapGesture(count: 2) { if selecting { toggle(i) } else { sel = i; onOpen(i) } }
                            .onTapGesture { if selecting { toggle(i) } else { sel = i } }
                    }
                }.padding(.horizontal, 22).padding(.vertical, 14)
            }
            .onChange(of: sel) { _, n in if !selecting { withAnimation(.snappy) { proxy.scrollTo(n, anchor: .center) } } }
        }
    }
    func toggle(_ i: Int) {
        let id = items[i].id
        if id == hiddenFolderID { return }
        withAnimation(.snappy(duration: 0.15)) { if picked.contains(id) { picked.remove(id) } else { picked.insert(id) } }
    }
}

struct GalleryGridCard: View {
    let item: GalleryItem
    let selected: Bool
    var selecting = false
    var picked = false
    @State private var img: NSImage?
    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let img { Image(nsImage: img).resizable().scaledToFill() } else { Rectangle().fill(.white.opacity(0.08)) }
                }
                .frame(width: 128, height: 186).clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
                if item.fav { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption).padding(5).background(.ultraThinMaterial, in: Circle()).padding(4) }
            }
            .overlay(alignment: .topLeading) {
                if selecting {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.title3)
                        .foregroundStyle(picked ? Color.accentColor : Color.white.opacity(0.85)).shadow(radius: 2).padding(6)
                        .background(Color.clear).transition(.scale)
                }
            }
            .opacity(selecting && !picked ? 0.7 : 1)
            Text(item.title).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center).frame(height: 30, alignment: .top)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? AnyShapeStyle(LinearGradient(colors: Palette.blue.map { $0.opacity(0.5) }, startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(Color.clear)))
        .scaleEffect(selected ? 1.03 : 1).animation(.snappy(duration: 0.2), value: selected)
        .task(id: item.id + (item.blurred ? "b" : "")) {
            let base = Library.shared.cover(item.id) ?? placeholderCover(title: item.title, seed: stableHash(item.id))
            let cg = item.blurred ? blurredCover(base) : coverFill(base)
            img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
    }
}

/// Ekran startowy: biblioteka ostatnio czytanych komiksów (okładki 3D, cover flow) z wyszukiwaniem, sortowaniem, ulubionymi i postępem.
struct CoverGallery: View {
    @Environment(AppModel.self) var model
    @Environment(ReaderModel.self) var reader
    var lib = Library.shared
    @State private var sel = Int(ProcessInfo.processInfo.environment["COMIC_GALLERY_SEL"] ?? "") ?? 0     // test: zrzut z wybranym dalszym zeszytem
    @State private var items: [GalleryItem] = []
    @State private var entries: [RecentComic] = []
    @State private var confirmDelete = false
    @State private var confirmClear = false
    @State private var revealed: Set<String> = []
    @State private var query = ""
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @State private var confirmBulkDelete = false
    @State private var archiveStatus: String?
    @FocusState private var searching: Bool
    static let sceneLimit = 40                                   // tyle okładek jednocześnie w scenie 3D (pamięć); siatka pokazuje wszystkie
    static let emptyImage: CGImage = { let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; return c.makeImage()! }()
    @AppStorage("gallery.sort") private var sort: GallerySort = .recent
    @AppStorage("gallery.theme") private var theme: GalleryTheme = .coverflow
    @AppStorage("library.autoAdult") private var autoAdult = false

    func rebuild() {
        let q = query.trimmingCharacters(in: .whitespaces)
        func order(_ src: [RecentComic]) -> [RecentComic] {
            var list = src
            if !q.isEmpty { list = list.filter { $0.title.localizedCaseInsensitiveContains(q) } }
            if sort == .name { list.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
            return list.filter { $0.fav == true } + list.filter { $0.fav != true }          // ulubione zawsze na początku
        }
        // pozycje 18+ nie są rozmywane – leżą w osobnym „folderze” (kafelek „Ukryte pozycje”), który odsłania je na żądanie
        let adultAll = lib.recents.filter { $0.adult == true }
        let folder = RecentComic(id: hiddenFolderID, title: "Ukryte pozycje", page: 0, count: adultAll.count, path: nil, url: nil, adult: nil, fav: nil, date: Date())
        entries = order(lib.recents.filter { $0.adult != true }) + (adultAll.isEmpty ? [] : [folder]) + (lib.hiddenShown ? order(adultAll) : [])
        let rel = RelativeDateTimeFormatter(); rel.locale = Locale(identifier: "pl_PL"); rel.unitsStyle = .short
        items = entries.enumerated().map { idx, r in
            let adult = r.adult == true, hide = false
            if r.id == hiddenFolderID {
                let n = adultAll.count
                return GalleryItem(id: r.id, title: r.title, subtitle: lib.hiddenShown ? "\(n) widocznych · kliknij, aby ukryć" : "\(n) \(n == 1 ? "pozycja" : "pozycji") · kliknij, aby pokazać",
                                   image: hiddenFolderCover(count: n, shown: lib.hiddenShown), adult: false, blurred: false, fav: false, progress: 0, page: 0, count: n)
            }
            let base = idx < Self.sceneLimit ? (lib.cover(r.id) ?? placeholderCover(title: r.title, seed: stableHash(r.id))) : Self.emptyImage
            let src = Vault.shared.contains(r.id) ? "w archiwum" : (r.path != nil ? "plik" : (r.url != nil ? "z sieci" : ""))
            let sub = [rel.localizedString(for: r.date, relativeTo: Date()), src, adult ? "18+" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return GalleryItem(id: r.id, title: r.title, subtitle: sub, image: hide ? blurredCover(base) : base, adult: adult, blurred: hide,
                               fav: r.fav == true, progress: Double(r.page + 1) / Double(max(r.count, 1)), page: r.page, count: r.count)
        }
        sel = min(sel, max(items.count - 1, 0))
    }

    var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Biblioteka").font(.title2.bold())
                Text(archiveStatus ?? (items.isEmpty ? "Brak wyników" : "\(sel + 1) z \(items.count)")).font(.caption).foregroundStyle(.secondary).contentTransition(.numericText())
            }
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Szukaj w bibliotece", text: $query).textFieldStyle(.plain).focused($searching).frame(width: 170)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(.white.opacity(0.08))).overlay(Capsule().strokeBorder(.white.opacity(searching ? 0.4 : 0.14), lineWidth: 1))
            Button { Task { await importToLibrary(model: model, status: $archiveStatus); rebuild() } } label: {
                Label("Dodaj", systemImage: "plus.circle.fill").labelStyle(.titleAndIcon)
            }.buttonStyle(.borderedProminent).controlSize(.regular).disabled(archiveStatus != nil).help("Dodaj wiele książek lub komiksów naraz – każdy trafi do biblioteki osobno")
            Button { withAnimation(.snappy) { selecting.toggle(); if !selecting { picked = [] } } } label: {
                Label(selecting ? "Gotowe" : "Zaznacz", systemImage: selecting ? "checkmark.circle.fill" : "checkmark.circle").labelStyle(.titleAndIcon)
            }.buttonStyle(.bordered).controlSize(.regular).help("Zaznacz kilka komiksów naraz (grupowe 18+, ulubione, usuwanie)")
            Menu {
                Picker("Motyw galerii", selection: $theme.animation(.snappy)) { ForEach(GalleryTheme.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }.pickerStyle(.inline)
            } label: { Image(systemName: "paintpalette").font(.system(size: 17)) }
                .menuStyle(.borderlessButton).fixedSize().help("Motyw wyglądu galerii")
            Menu {
                Picker("Sortuj", selection: $sort) { ForEach(GallerySort.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }.pickerStyle(.inline)
            } label: { Image(systemName: "arrow.up.arrow.down.circle").font(.system(size: 18)) }
                .menuStyle(.borderlessButton).fixedSize().help("Sortowanie (ulubione zawsze na początku)")
        }
        .padding(.horizontal, 22).padding(.top, 14)
    }

    @ViewBuilder var info: some View {
        if items.indices.contains(sel) {
            let it = items[sel]
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    if it.fav { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.callout) }
                    Text(it.title).font(.title3.weight(.semibold)).lineLimit(1)
                }
                Text(it.subtitle).font(.callout).foregroundStyle(.secondary)
                actionBar(it)
            }
            .padding(.bottom, 18).id(it.id).transition(.opacity)
        }
    }

    @ViewBuilder func actionBar(_ it: GalleryItem) -> some View {
        if it.id == hiddenFolderID {
            Button { toggleHidden() } label: {
                Label(lib.hiddenShown ? "Ukryj pozycje" : "Pokaż ukryte pozycje (\(it.count))", systemImage: lib.hiddenShown ? "eye.slash.fill" : "eye.fill").padding(.horizontal, 6)
            }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.return, modifiers: [])
        } else { itemActionBar(it) }
    }
    func toggleHidden() {
        withAnimation(.snappy) { lib.hiddenShown.toggle() }
        rebuild()
        if let i = items.firstIndex(where: { $0.id == hiddenFolderID }) { sel = i }
    }
    func itemActionBar(_ it: GalleryItem) -> some View {
        HStack(spacing: 10) {
            Button { openItem(sel) } label: {
                Label(it.page > 0 ? "Czytaj dalej" : "Otwórz", systemImage: "book.fill").padding(.horizontal, 6)
            }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.return, modifiers: [])
            HStack(spacing: 8) {
                GalleryIconButton(icon: it.fav ? "star.fill" : "star", help: it.fav ? "Usuń z ulubionych" : "Dodaj do ulubionych", tint: .yellow, on: it.fav) { lib.toggleFav(it.id); rebuild() }
                GalleryIconButton(icon: "18.circle", help: it.adult ? "Zdejmij oznaczenie 18+ (wróci do biblioteki)" : "Oznacz jako 18+ – trafi do ukrytych pozycji", tint: .red, on: it.adult) {
                    let moving = !it.adult
                    lib.setAdult(it.id, moving); rebuild()
                    if moving && !lib.hiddenShown { archiveStatus = "Przeniesiono do ukrytych pozycji"; Task { try? await Task.sleep(nanoseconds: 2_200_000_000); archiveStatus = nil } }
                }
                GalleryIconButton(icon: "pencil", help: "Zmień nazwę") { renameItem(sel) }
                GalleryIconButton(icon: "trash", help: "Usuń z biblioteki (Delete)", tint: .red) { confirmDelete = true }
                Menu {
                    Toggle("Nowe komiksy oznaczaj jako 18+", isOn: $autoAdult)
                    Divider()
                    Text("Archiwum: \(Vault.shared.count) komiksów · \(ByteCountFormatter.string(fromByteCount: Vault.shared.fileSize, countStyle: .file))")
                    Button("Zarchiwizuj wszystkie z historii") { Task { await archiveAllToVault(model: model, status: $archiveStatus); rebuild() } }.disabled(archiveStatus != nil)
                    Button("Pokaż archiwum w Finderze") { NSWorkspace.shared.activateFileViewerSelecting([Vault.shared.url]) }
                    Button("Zmniejsz plik archiwum") { Task.detached { Vault.shared.compact() } }
                    Divider()
                    Button("Wyczyść całą historię i okładki…", role: .destructive) { confirmClear = true }
                } label: { Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).frame(width: 34, height: 34).background(Circle().fill(.white.opacity(0.07))).overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Więcej")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(.ultraThinMaterial)).overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            header
            ZStack {
                if (theme == .grid || selecting), !items.isEmpty { GalleryGrid(items: items, sel: $sel, selecting: selecting, picked: $picked) { i in openItem(i) } }
                else if !items.isEmpty { let scene = Array(items.prefix(Self.sceneLimit)); Gallery3DView(items: scene, sel: $sel, theme: theme) { i in openItem(i) }.id(theme.rawValue + scene.map { $0.id + ($0.blurred ? "b" : "") + ($0.fav ? "f" : "") }.joined()) }
                else { ContentUnavailableView("Brak wyników", systemImage: "magnifyingglass", description: Text("Zmień frazę wyszukiwania.")) }
                if theme != .grid, !selecting { HStack {
                    Button { sel = max(sel - 1, 0) } label: { Image(systemName: "chevron.left.circle.fill").font(.system(size: 30)) }
                        .keyboardShortcut(.leftArrow, modifiers: []).buttonStyle(.plain).foregroundStyle(.secondary).disabled(sel == 0 || searching)
                    Spacer()
                    Button { sel = min(sel + 1, min(items.count, Self.sceneLimit) - 1) } label: { Image(systemName: "chevron.right.circle.fill").font(.system(size: 30)) }
                        .keyboardShortcut(.rightArrow, modifiers: []).buttonStyle(.plain).foregroundStyle(.secondary).disabled(sel >= min(items.count, Self.sceneLimit) - 1 || searching)
                }.padding(.horizontal, 18) }
            }
            if selecting { bulkBar } else { info }
        }
        .animation(.easeInOut(duration: 0.2), value: sel)
        .background { theme.background.ignoresSafeArea().animation(.easeInOut(duration: 0.4), value: theme) }
        .confirmationDialog("Usunąć „\(items.indices.contains(sel) ? items[sel].title : "")” z historii?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Usuń z historii i okładkę", role: .destructive) { deleteItem(sel) }
            Button("Anuluj", role: .cancel) {}
        } message: { Text("Zakładki i kopia w zaszyfrowanym archiwum też zostaną usunięte. Twój oryginalny plik nie jest ruszany.") }
        .confirmationDialog("Usunąć \(picked.count) zaznaczonych z historii?", isPresented: $confirmBulkDelete, titleVisibility: .visible) {
            Button("Usuń zaznaczone", role: .destructive) { withAnimation(.snappy) { lib.remove(ids: picked); picked = []; rebuild() } }
            Button("Anuluj", role: .cancel) {}
        } message: { Text("Zakładki, okładki i kopie w zaszyfrowanym archiwum też zostaną usunięte. Oryginalne pliki nie są ruszane.") }
        .confirmationDialog("Wyczyścić całą historię?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Wyczyść wszystko i usuń archiwum", role: .destructive) { lib.clearAll(includingVault: true); rebuild() }
            Button("Anuluj", role: .cancel) {}
        } message: { Text("Usunie historię, okładki ORAZ wszystkie komiksy zapisane w zaszyfrowanym archiwum. Tego nie da się cofnąć.") }
        .onAppear { rebuild() }
        .onChange(of: lib.recents.count) { _, _ in rebuild() }
        .onChange(of: model.vaultTick) { _, _ in rebuild() }
        .onDisappear { lib.hiddenShown = false }                                   // po wyjściu z galerii pozycje 18+ znów są ukryte
        .onChange(of: query) { _, _ in sel = 0; rebuild() }
        .onChange(of: sort) { _, _ in sel = 0; rebuild() }
        .onChange(of: theme) { _, t in if t != .grid { sel = min(sel, Self.sceneLimit - 1) } }
    }
    /// Pasek akcji grupowych dla zaznaczonych komiksów.
    var bulkBar: some View {
        let n = picked.count
        return HStack(spacing: 10) {
            Text(n == 0 ? "Kliknij okładki, aby je zaznaczyć" : "Zaznaczono: \(n)").font(.callout.weight(.semibold)).monospacedDigit().frame(minWidth: 190, alignment: .leading)
            HStack(spacing: 8) {
                GalleryIconButton(icon: "checkmark.circle", help: "Zaznacz wszystkie widoczne") { picked = Set(items.map(\.id)) }
                GalleryIconButton(icon: "circle.dashed", help: "Odznacz wszystkie") { picked = [] }
                Divider().frame(height: 20)
                GalleryIconButton(icon: "18.circle", help: "Oznacz zaznaczone jako 18+", tint: .red, on: n > 0 && picked.allSatisfy { lib.isAdult($0) }) { lib.setAdult(ids: picked, true); revealed.subtract(picked); rebuild() }
                GalleryIconButton(icon: "18.circle.fill", help: "Zdejmij oznaczenie 18+ z zaznaczonych") { lib.setAdult(ids: picked, false); rebuild() }
                GalleryIconButton(icon: "star.fill", help: "Dodaj zaznaczone do ulubionych", tint: .yellow) { lib.setFav(ids: picked, true); rebuild() }
                GalleryIconButton(icon: "star.slash", help: "Usuń zaznaczone z ulubionych") { lib.setFav(ids: picked, false); rebuild() }
                GalleryIconButton(icon: "trash", help: "Usuń zaznaczone z biblioteki", tint: .red) { if n > 0 { confirmBulkDelete = true } }
            }
            .disabled(false)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(.ultraThinMaterial)).overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
        }
        .opacity(1).padding(.bottom, 18)
    }
    func toggleReveal(_ id: String) { if revealed.contains(id) { revealed.remove(id) } else { revealed.insert(id) }; rebuild() }
    func deleteItem(_ i: Int) {
        guard items.indices.contains(i) else { return }
        let id = items[i].id
        withAnimation(.snappy) { lib.remove(id); rebuild() }
    }
    func renameItem(_ i: Int) {
        guard items.indices.contains(i) else { return }
        let a = NSAlert(); a.messageText = "Zmień nazwę komiksu"; a.informativeText = "Nazwa w historii i galerii."
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24)); f.stringValue = items[i].title
        a.accessoryView = f; a.addButton(withTitle: "Zapisz"); a.addButton(withTitle: "Anuluj")
        if a.runModal() == .alertFirstButtonReturn { lib.rename(items[i].id, to: f.stringValue); rebuild() }
    }
    func openItem(_ i: Int) {
        guard entries.indices.contains(i) else { return }
        if entries[i].id == hiddenFolderID { toggleHidden(); return }
        openRecent(entries[i], model: model, reader: reader)
    }
}

/// Otwiera komiks z historii: plik lokalny albo ponowne pobranie z adresu.
@MainActor func openRecent(_ r: RecentComic, model: AppModel, reader: ReaderModel) {
    if let cg = menuCover(r.id, lib: Library.shared) { CoverFlight.shared.play(.opening, image: NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))) }
    if Vault.shared.contains(r.id) {                      // najpierw z zaszyfrowanego archiwum (niezależnie od źródła)
        model.clear(); reader.reset()
        model.status = "Otwieram z archiwum…"
        Task {
            let ext = Vault.shared.ext(r.id) ?? "zip"
            let file: URL? = await Task.detached(priority: .userInitiated) {
                guard let dir = SecureWorkspace.shared.makeFolder() else { return nil }
                let f = dir.appendingPathComponent("komiks." + ext)
                if Vault.shared.extract(id: r.id, to: f) { return f }
                try? FileManager.default.removeItem(at: dir); return nil
            }.value
            guard let file else {
                model.status = "Nie udało się odczytać archiwum – próbuję oryginału."
                openRecentOriginal(r, model: model, reader: reader); return
            }
            ReaderModel.keyOverride = r.id
            model.extractedDirs.append(file.deletingLastPathComponent())
            model.add(urls: [file])
            model.sourceTitle = r.title; model.sourcePath = r.path; model.sourceURL = r.url
        }
        return
    }
    openRecentOriginal(r, model: model, reader: reader)
}

/// Oryginał: plik lokalny albo ponowne pobranie z adresu (komiks trafi wtedy do archiwum).
@MainActor func openRecentOriginal(_ r: RecentComic, model: AppModel, reader: ReaderModel) {
    if let p = r.path, FileManager.default.fileExists(atPath: p) {
        model.clear(); reader.reset(); model.add(urls: [URL(fileURLWithPath: p)])
    } else if let u = r.url {
        reader.reset()
        Task { await model.download(urlString: u, translateAfter: false, saveOriginalZip: false) }
    } else { model.status = "„\(r.title)” – źródło niedostępne (przeniesione lub usunięte)." }
}
