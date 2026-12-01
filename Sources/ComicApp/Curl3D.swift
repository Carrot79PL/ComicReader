import SwiftUI
import SceneKit

enum CurlStyle: String, CaseIterable, Identifiable {
    case random = "Losowa", book = "Kartka", roll = "Zwijanie", door = "Drzwi", fly = "Odlot"
    var id: String { rawValue }
}

/// Obracana kartka: prostokąt widoku (pkt, początek w lewym górnym rogu), zawias, kierunek i tekstury obu stron.
struct LeafSpec {
    var hingeX: CGFloat        // x zawiasu (grzbiet albo krawędź strony)
    var dir: CGFloat           // +1: kartka leży na prawo od zawiasu, −1: na lewo
    var y0: CGFloat, y1: CGFloat
    var length: CGFloat        // odległość zawias → wolna krawędź
    var front: CGImage         // awers (to, co widać przed obrotem)
    var back: CGImage          // rewers (to, co widać po przewróceniu)
    var skew: Double = 0       // −0,7…0,7: odklejanie od górnego/dolnego rogu (losowy „kąt” przewracania)
    var curl: Double = 1       // 0,7…1,15: jak mocno kartka się wygina
    var style: CurlStyle = .book
}

/// Prawdziwa kartka 3D (SceneKit): siatka giętej kartki liczona co klatkę, perspektywa, cieniowanie wg normalnych,
/// rzucany cień na stronę pod spodem. Widok jest przezroczysty – pod spodem leży statyczna strona/rozkładówka.
struct Curl3DView: NSViewRepresentable {
    let leaf: LeafSpec
    let view: CGSize
    let t: Double              // 0…1 – postęp obrotu (już wygładzony)
    let fade: Double           // 1 = w pełni widoczna

    final class Coordinator {
        let front = SCNNode(), back = SCNNode(), shadow = SCNNode(), root = SCNNode()
        var fm: SCNMaterial!, bm: SCNMaterial!, sm: SCNMaterial!
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView(frame: NSRect(origin: .zero, size: view))
        v.wantsLayer = true; v.layer?.isOpaque = false; v.layer?.backgroundColor = .clear
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.rendersContinuously = true
        v.allowsCameraControl = false
        let scene = SCNScene(); scene.background.contents = NSColor.clear; v.scene = scene
        let cam = SCNCamera(); cam.fieldOfView = 20; cam.zNear = 10; cam.zFar = 20000   // pionowy kąt widzenia
        let camNode = SCNNode(); camNode.camera = cam
        camNode.position = SCNVector3(0, 0, (view.height / 2) / CGFloat(tan(10.0 * Double.pi / 180)))
        scene.rootNode.addChildNode(camNode)
        let c = context.coordinator
        func mat(_ img: CGImage?) -> SCNMaterial {
            let m = SCNMaterial(); m.lightingModel = .constant; m.isDoubleSided = false
            m.blendMode = .alpha
            if let img { m.diffuse.contents = img; m.diffuse.wrapS = .clamp; m.diffuse.wrapT = .clamp
                m.diffuse.minificationFilter = .linear; m.diffuse.magnificationFilter = .linear; m.diffuse.mipFilter = .linear }
            else { m.diffuse.contents = NSColor.black }
            return m
        }
        c.fm = mat(leaf.front); c.bm = mat(leaf.back); c.sm = mat(nil)
        c.sm.readsFromDepthBuffer = false; c.sm.writesToDepthBuffer = false
        c.shadow.renderingOrder = 0; c.back.renderingOrder = 1; c.front.renderingOrder = 2
        for n in [c.shadow, c.back, c.front] { c.root.addChildNode(n) }
        scene.rootNode.addChildNode(c.root)
        Self.build(c, leaf, view, t, fade)
        return v
    }
    func updateNSView(_ v: SCNView, context: Context) { Self.build(context.coordinator, leaf, view, t, fade) }

    // MARK: geometria
    static func build(_ c: Coordinator, _ leaf: LeafSpec, _ view: CGSize, _ t: Double, _ fade: Double) {
        let nx = 56, ny = 9
        let L = Double(leaf.length), dir = Double(leaf.dir)
        let tt = min(max(t, 0), 1)
        let alpha = Double.pi * tt
        let curve = 0.78 * leaf.curl * sin(Double.pi * tt)                          // jak mocno wolna krawędź zostaje w tyle
        let style = leaf.style
        let kr = (4.5 + 2 * leaf.curl) / Double(leaf.length)                          // krzywizna zwijania (promień ok. L/5)
        func phiAt(_ s: Double, _ f: Double) -> Double {
            switch style {
            case .book, .random: return max(alpha * (1 - curve * f * pow(s / L, 1.3)), 0)
            case .door: return max(alpha * (1 - 0.10 * leaf.curl * sin(Double.pi * tt) * f * pow(s / L, 1.3)), 0)   // prawie sztywne skrzydło
            case .roll:                                                          // front zwijania biegnie od wolnej krawędzi do zawiasu
                let sf = L * (1 - tt)
                return s <= sf ? 0 : min((s - sf) * kr * f, 40)
            case .fly: return 0
            }
        }
        let ds = L / Double(nx)
        let W = Double(view.width), H = Double(view.height)
        let lx = -0.35, ly = 0.45, lz = 0.82
        let ll: Double = (lx * lx + ly * ly + lz * lz).squareRoot()
        let lightV = SIMD3<Double>(lx / ll, ly / ll, lz / ll)
        func shade(_ n: SIMD3<Double>) -> Float {
            let dot: Double = n.x * lightV.x + n.y * lightV.y + n.z * lightV.z
            let d: Double = max(dot, 0) / 0.82
            let v: Double = 0.82 + 0.18 * d
            return Float(min(v, 1.04))
        }
        var pos: [SCNVector3] = [], nrm: [SCNVector3] = [], nrmB: [SCNVector3] = []
        var uvF: [CGPoint] = [], uvB: [CGPoint] = []
        var colF: [Float] = [], colB: [Float] = []
        var spos: [SCNVector3] = [], scol: [Float] = []
        for i in 0...nx {
            for j in 0..<ny {
                let v = Double(j) / Double(ny - 1)                      // 0 = góra, 1 = dół
                // losowy „kąt” przewracania: kartka odkleja się szybciej przy jednym rogu (skos)
                let f = 1 + leaf.skew * (1 - 2 * v)
                // całka po ścieżce kartki w wierszu j (kąt φ maleje wzdłuż kartki)
                var x = 0.0, z = 0.0
                if i > 0 { for k in 1...i {
                    let sm = (Double(k) - 0.5) * ds
                    let pm = phiAt(sm, f)
                    x += dir * cos(pm) * ds; z += sin(pm) * ds
                } }
                let s = Double(i) * ds
                let ph = phiAt(s, f)
                let X: Double = Double(leaf.hingeX) - W / 2 + x
                let Z: Double = z
                let Y: Double = H / 2 - (Double(leaf.y0) + (Double(leaf.y1) - Double(leaf.y0)) * v)
                let n = SIMD3<Double>(-dir * sin(ph), 0, cos(ph))
                let uf = dir > 0 ? Double(i) / Double(nx) : 1 - Double(i) / Double(nx)
                pos.append(SCNVector3(X, Y, Z))
                nrm.append(SCNVector3(n.x, n.y, n.z)); nrmB.append(SCNVector3(-n.x, -n.y, -n.z))
                uvF.append(CGPoint(x: uf, y: v)); uvB.append(CGPoint(x: 1 - uf, y: v))
                let sf = shade(n), sb = shade(-n)
                colF += [sf, sf, sf, 1]; colB += [sb, sb, sb, 1]
                let h: Double = max(Z, 0)
                let rise: Double = min(h / (0.07 * L), 1)
                let fall: Double = exp(-h / (0.38 * L))
                let a: Double = 0.32 * rise * fall
                spos.append(SCNVector3(X + h * 0.55, Y - h * 0.16, 0.2 as Double)); scol += [0, 0, 0, Float(a)]
            }
        }
        var idxF: [Int32] = [], idxB: [Int32] = []
        for i in 0..<nx {
            for j in 0..<(ny - 1) {
                let tl = Int32(i * ny + j), bl = tl + 1, tr = tl + Int32(ny), br = tr + 1
                let q: [Int32] = dir > 0 ? [tl, bl, br, tl, br, tr] : [tl, br, bl, tl, tr, br]
                idxF += q
                idxB += [q[0], q[2], q[1], q[3], q[5], q[4]]
            }
        }
        func geo(_ p: [SCNVector3], _ n: [SCNVector3]?, _ uv: [CGPoint]?, _ col: [Float], _ idx: [Int32]) -> SCNGeometry {
            var src = [SCNGeometrySource(vertices: p)]
            if let n { src.append(SCNGeometrySource(normals: n)) }
            if let uv { src.append(SCNGeometrySource(textureCoordinates: uv)) }
            src.append(SCNGeometrySource(data: col.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .color, vectorCount: p.count,
                                         usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16))
            return SCNGeometry(sources: src, elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        }
        let gf = geo(pos, nrm, uvF, colF, idxF); gf.materials = [c.fm]
        let gb = geo(pos, nrmB, uvB, colB, idxB); gb.materials = [c.bm]
        // Cień rzucany na stronę pod spodem: trzy warstwy o rosnącym rozmyciu i przesunięciu (półcień), ciemniejszy tuż przy zawiasie,
        // jaśniejszy na brzegach kartki, zanikający z wysokością – mocniejszy, ale miękki i realistyczny
        let layers: [(spread: Double, alpha: Double)] = [(0.55, 0.34), (1.0, 0.26), (1.6, 0.17)]
        var sp: [SCNVector3] = [], sc: [Float] = [], si: [Int32] = []
        for (li, layer) in layers.enumerated() {
            for (k, p) in pos.enumerated() {
                let j = k % ny, v = Double(j) / Double(ny - 1)
                let h: Double = max(Double(p.z), 0)
                let rise: Double = min(h / (0.05 * L), 1)
                let fall: Double = exp(-h / (0.55 * L))
                let edge: Double = 0.5 + 0.5 * sin(Double.pi * v)               // brzegi górny/dolny słabsze
                let a: Double = layer.alpha * rise * fall * edge
                let vy: Double = (v - 0.5) * 2                                     // rozszerzenie półcienia na boki
                sp.append(SCNVector3(Double(p.x) + h * 0.55 * layer.spread, Double(p.y) - h * 0.16 * layer.spread + vy * h * 0.07 * layer.spread, 0.2 + 0.01 * Double(li)))
                sc += [0, 0, 0, Float(a)]
            }
            si += idxF.map { $0 + Int32(li * pos.count) }
        }
        let gs = geo(sp, nil, nil, sc, si); gs.materials = [c.sm]
        c.front.geometry = gf; c.back.geometry = gb; c.shadow.geometry = gs
        // przekształcenia całej kartki (odlot) i zanikanie na końcu
        func smooth(_ x: Double) -> Double { let u = min(max(x, 0), 1); return u * u * (3 - 2 * u) }
        var op = fade
        if style == .fly {
            let e = smooth(tt)
            let cx = Double(leaf.hingeX) - W / 2 + dir * L / 2, cy = H / 2 - (Double(leaf.y0) + Double(leaf.y1)) / 2
            c.root.pivot = SCNMatrix4MakeTranslation(CGFloat(cx), CGFloat(cy), 0)
            c.root.position = SCNVector3(cx - dir * W * 0.45 * e, cy + H * 0.18 * e * leaf.skew.sign, 260 * sin(Double.pi * tt) + 380 * e)
            c.root.eulerAngles = SCNVector3(0.5 * e * leaf.skew.sign, -dir * 0.9 * e, dir * 0.35 * e)
            op *= 1 - smooth((tt - 0.55) / 0.45)
        } else {
            c.root.pivot = SCNMatrix4Identity; c.root.position = SCNVector3Zero; c.root.eulerAngles = SCNVector3Zero
            if style == .roll { op *= 1 - smooth((tt - 0.9) / 0.1) }
        }
        c.root.opacity = CGFloat(op)
    }
}

private extension Double { var sign: Double { self < 0 ? -1 : 1 } }
