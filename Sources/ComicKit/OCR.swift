import Foundation
import Vision
import CoreGraphics
import CoreImage

public enum OCR {
    /// Wstępnie przetwarza obraz pod OCR: skala szarości + kontrast (+ skala i wyostrzenie).
    static func enhanced(_ img: CGImage, scale: CGFloat, contrast: Float, sharpen: Float) -> CGImage? {
        var c = CIImage(cgImage: img)
        if scale != 1, let f = CIFilter(name: "CILanczosScaleTransform") {
            f.setValue(c, forKey: kCIInputImageKey); f.setValue(scale, forKey: kCIInputScaleKey); f.setValue(1.0, forKey: kCIInputAspectRatioKey)
            c = f.outputImage ?? c
        }
        if let f = CIFilter(name: "CIColorControls") {
            f.setValue(c, forKey: kCIInputImageKey); f.setValue(0.0, forKey: kCIInputSaturationKey)
            f.setValue(contrast, forKey: kCIInputContrastKey); c = f.outputImage ?? c
        }
        if sharpen > 0, let f = CIFilter(name: "CIUnsharpMask") {
            f.setValue(c, forKey: kCIInputImageKey); f.setValue(1.5, forKey: kCIInputRadiusKey)
            f.setValue(sharpen, forKey: kCIInputIntensityKey); c = f.outputImage ?? c
        }
        return CIContext().createCGImage(c, from: c.extent)
    }

    /// Jedno przejście OCR; współrzędne zawsze względem obrazu wejściowego `ref` (rect początek w lewym górnym).
    static func pass(_ image: CGImage, language: String, minConfidence: Float, fast: Bool, refW: CGFloat, refH: CGFloat) throws -> [TextLine] {
        func run(_ level: VNRequestTextRecognitionLevel) throws -> VNRecognizeTextRequest {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = level
            req.usesLanguageCorrection = true
            req.minimumTextHeight = 0
            req.recognitionLanguages = LangMap.visionList(language)
            visionLock.lock(); defer { visionLock.unlock() }
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
            return req
        }
        // .accurate bywa niedostępne (błąd silnika ANE) -> powrót do .fast
        let req: VNRecognizeTextRequest
        if fast || ProcessInfo.processInfo.environment["COMIC_FAST"] != nil { req = try run(.fast) }
        else if let r = try? run(.accurate) { req = r } else { req = try run(.fast) }
        var out: [TextLine] = []
        for obs in req.results ?? [] {
            guard let cand = obs.topCandidates(1).first, cand.confidence >= minConfidence else { continue }
            let t = cand.string.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            let b = obs.boundingBox // znormalizowane, początek w lewym dolnym
            out.append(TextLine(rect: CGRect(x: b.minX * refW, y: (1 - b.maxY) * refH, width: b.width * refW, height: b.height * refH),
                                text: t, confidence: cand.confidence))
        }
        return out
    }

    /// Rozpoznaje linie tekstu (Apple Vision, lokalnie). Łączy kilka przejść (oryginał, wysoki kontrast,
    /// powiększenie+wyostrzenie), dzięki czemu łapie też tekst bez dymka, wprost na grafice.
    public static func recognize(_ image: CGImage, language: String, minConfidence: Float = 0.25, fast: Bool = false) throws -> [TextLine] {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        var all = try pass(image, language: language, minConfidence: minConfidence, fast: fast, refW: W, refH: H)
        if fast { return all }
        var variants: [CGImage] = []
        if let a = enhanced(image, scale: 1, contrast: 1.9, sharpen: 0) { variants.append(a) }
        if let b = enhanced(image, scale: 2, contrast: 1.6, sharpen: 1.0) { variants.append(b) }
        for v in variants {
            guard let extra = try? pass(v, language: language, minConfidence: minConfidence, fast: false, refW: W, refH: H) else { continue }
            all = merge(all, extra)
        }
        return all
    }

    /// Dołącza do `base` linie z `extra`; przy nakładaniu zostaje pewniejsza (lub dłuższa) wersja.
    static func merge(_ base: [TextLine], _ extra: [TextLine]) -> [TextLine] {
        var out = base
        for e in extra {
            var matched = false
            for (i, b) in out.enumerated() {
                let inter = b.rect.intersection(e.rect)
                if inter.isNull { continue }
                let ia = inter.width * inter.height
                let minArea = min(b.rect.width * b.rect.height, e.rect.width * e.rect.height)
                guard minArea > 0, ia / minArea > 0.5 else { continue }
                matched = true
                let eBetter = e.confidence > b.confidence + 0.05 || (e.text.count > Int(Double(b.text.count) * 1.3) && e.confidence >= b.confidence - 0.15)
                if eBetter { out[i] = e }
                break
            }
            if !matched { out.append(e) }
        }
        return out
    }

    /// Rozgrzewka modelu .accurate (pierwsze uruchomienie kompiluje model i trwa kilkadziesiąt sekund).
    /// Vision nie lubi równoległych żądań z różnymi językami (błąd e5rt) – wszystko przez jeden zamek.
    static let visionLock = NSLock()
    public static func warmUp(language: String = "en") {
        let c = CGContext(data: nil, width: 200, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 80))
        guard let img = c.makeImage() else { return }
        let req = VNRecognizeTextRequest(); req.recognitionLevel = .accurate; req.recognitionLanguages = LangMap.visionList(language)
        visionLock.lock(); defer { visionLock.unlock() }
        try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
    }

    /// Odczyt dymek po dymku: wycina każdy dymek z zapasem, powiększa i czyta osobno (kilka wariantów kontrastu).
    /// Zastępuje tekst, gdy nowy odczyt jest pewniejszy (średnia pewność) lub wyraźnie pełniejszy.
    public static func refine(_ image: CGImage, bubbles: [Bubble], language: String, skipInside: [CGRect] = []) -> [Bubble] {
        var out = bubbles
        let W = CGFloat(image.width), H = CGFloat(image.height)
        for (i, b) in bubbles.enumerated() {
            if skipInside.contains(where: { $0.contains(CGPoint(x: b.rect.midX, y: b.rect.midY)) }) { continue }   // balony już przeczytane w całości
            let m = max(8, b.rect.height / CGFloat(max(b.lines.count, 1)) * 0.5)
            let r = b.rect.insetBy(dx: -m, dy: -m).intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
            guard r.width > 8, r.height > 8, let crop = image.cropping(to: r) else { continue }
            let scale = min(max(260 / r.height, 1.5), 4)
            var best: (text: String, conf: Float)?
            for (sc, ct, sh) in [(scale, Float(1.0), Float(0)), (scale, Float(1.9), Float(0.8)), (scale * 1.4, Float(1.6), Float(1.0))] {
                guard let img = (ct == 1 && sh == 0) ? enhanced(crop, scale: sc, contrast: 1.0, sharpen: 0) : enhanced(crop, scale: sc, contrast: ct, sharpen: sh),
                      let lines = try? pass(img, language: language, minConfidence: 0.2, fast: false, refW: r.width, refH: r.height),
                      !lines.isEmpty else { continue }
                let sorted = lines.sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
                let text = sorted.map(\.text).joined(separator: " ")
                let conf = sorted.map(\.confidence).reduce(0, +) / Float(sorted.count)
                if best == nil || conf > best!.conf { best = (text, conf) }
            }
            guard let best else { continue }
            let oldConf = b.lines.isEmpty ? 0 : b.lines.map(\.confidence).reduce(0, +) / Float(b.lines.count)
            let fuller = best.text.count > Int(Double(b.text.count) * 1.25) && best.conf >= oldConf - 0.1
            if (best.conf > oldConf + 0.03 && best.text.count * 2 >= b.text.count) || fuller {
                out[i].text = best.text
            }
        }
        return out
    }

    /// Wykrywa balony: jednolite (jasne, szare, kolorowe lub ciemne) spójne obszary z kontrastowym tekstem w środku.
    /// Współrzędne strony, początek w lewym górnym rogu.
    public static func balloons(_ image: CGImage) -> [CGRect] {
        let W0 = image.width, H0 = image.height
        let k = max(1, Int((Double(W0) / 500).rounded(.up)))
        let w = W0 / k, h = H0 / k
        guard w > 20, h > 20,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let bin: (UInt8) -> UInt8 = { $0 >> 5 }          // 8 poziomów jasności
        var seen = [Bool](repeating: false, count: w * h)
        var out: [CGRect] = []
        var stack: [Int] = []
        for start in 0..<(w * h) where !seen[start] {
            let b0 = bin(px[start])
            var minX = w, maxX = 0, minY = h, maxY = 0, area = 0, touches = false, sum = 0
            stack.append(start); seen[start] = true
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                area += 1; sum += Int(px[i])
                if x < minX { minX = x }; if x > maxX { maxX = x }; if y < minY { minY = y }; if y > maxY { maxY = y }
                if x == 0 || y == 0 || x == w - 1 || y == h - 1 { touches = true }
                if x > 0, !seen[i - 1], bin(px[i - 1]) == b0 { seen[i - 1] = true; stack.append(i - 1) }
                if x < w - 1, !seen[i + 1], bin(px[i + 1]) == b0 { seen[i + 1] = true; stack.append(i + 1) }
                if y > 0, !seen[i - w], bin(px[i - w]) == b0 { seen[i - w] = true; stack.append(i - w) }
                if y < h - 1, !seen[i + w], bin(px[i + w]) == b0 { seen[i + w] = true; stack.append(i + w) }
            }
            let bw = maxX - minX + 1, bh = maxY - minY + 1
            let frac = Double(area) / Double(w * h)
            guard !touches, frac > 0.004, frac < 0.07, bw > 14, bh > 10,
                  Double(area) / Double(bw * bh) > 0.4 else { continue }
            let mean = sum / area
            var contrast = 0
            for y in minY...maxY { for x in minX...maxX where abs(Int(px[y * w + x]) - mean) > 70 { contrast += 1 } }
            let cr = Double(contrast) / Double(bw * bh)
            guard cr > 0.008, cr < 0.4 else { continue }
            out.append(CGRect(x: minX * k, y: minY * k, width: bw * k, height: bh * k).insetBy(dx: -3, dy: -3))
        }
        return out
    }

    /// Odczyt całych balonów: uzupełnia pominięte dymki i naprawia dymki odczytane tylko w części.
    public static func readBalloons(_ image: CGImage, bubbles: [Bubble], language: String, balloons list: [CGRect]? = nil) -> [Bubble] {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        var out = bubbles
        for balloon in list ?? balloons(image) {
            let r = balloon.intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
            guard let crop = image.cropping(to: r) else { continue }
            let scale = min(max(300 / r.height, 1.5), 4)
            var best: [TextLine]?; var bestScore: Float = 0
            for (sc, ct, sh) in [(scale, Float(1.0), Float(0)), (scale, Float(1.9), Float(0.8)), (scale * 1.4, Float(1.6), Float(1.0))] {
                guard let img = enhanced(crop, scale: sc, contrast: ct, sharpen: sh),
                      let lines = try? pass(img, language: language, minConfidence: 0.2, fast: false, refW: r.width, refH: r.height),
                      !lines.isEmpty else { continue }
                // wynik = liczba znaków × średnia pewność
                let sc2 = Float(lines.map(\.text.count).reduce(0, +)) * (lines.map(\.confidence).reduce(0, +) / Float(lines.count))
                if sc2 > bestScore { best = lines; bestScore = sc2 }
            }
            guard let lines = best else { continue }
            let sorted = lines.map { TextLine(rect: $0.rect.offsetBy(dx: r.minX, dy: r.minY), text: $0.text, confidence: $0.confidence) }
                .sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
            let text = sorted.map(\.text).joined(separator: " ")
            let inside = out.indices.filter { r.contains(CGPoint(x: out[$0].rect.midX, y: out[$0].rect.midY)) }
            let oldChars = inside.map { out[$0].text.count }.reduce(0, +)
            guard text.count > oldChars + 2 else { continue }        // balon nie dał nic więcej
            let rect = sorted.dropFirst().reduce(sorted[0].rect) { $0.union($1.rect) }
            let nb = Bubble(rect: rect, text: text, lines: sorted)
            if let first = inside.first {
                out[first] = nb
                for i in inside.dropFirst().reversed() { out.remove(at: i) }
            } else { out.append(nb) }
        }
        return out.sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
    }
}
