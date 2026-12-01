import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public final class ComicTranslator {
    public let source: String, target: String
    public var translator: TextTranslator?
    public var fastOCR = false
    public var refineOCR = true
    /// Opcjonalna korekta tekstów po OCR (np. lokalnym modelem AI).
    public var ocrFixer: (([String]) async -> [String])?
    public var log: (String) -> Void

    public init(source: String = "en", target: String = "pl", log: @escaping (String) -> Void = { print($0) }) {
        self.source = source; self.target = target; self.log = log
    }

    public func translate(_ image: CGImage) async throws -> (CGImage, [Bubble]) {
        var bubbles = Grouping.group(try OCR.recognize(image, language: source, fast: fastOCR))
        if refineOCR && !fastOCR {
            let bal = OCR.balloons(image)
            bubbles = OCR.readBalloons(image, bubbles: bubbles, language: source, balloons: bal)
            bubbles = OCR.refine(image, bubbles: bubbles, language: source, skipInside: bal)
            // tekst tłumaczenia może wypełnić cały balon (prostokąt wpisany w elipsę), nie tylko ślad oryginału
            for i in bubbles.indices {
                let c = CGPoint(x: bubbles[i].rect.midX, y: bubbles[i].rect.midY)
                if let b = bal.filter({ $0.contains(c) }).min(by: { $0.width * $0.height < $1.width * $1.height }) {
                    let ins = b.insetBy(dx: b.width * 0.15, dy: b.height * 0.15)
                    if ins.width > 20, ins.height > 14 { bubbles[i].region = ins.union(bubbles[i].rect.insetBy(dx: -1, dy: -1)).intersection(b.insetBy(dx: b.width * 0.05, dy: b.height * 0.05)) }
                }
            }
        }
        if let fix = ocrFixer, !bubbles.isEmpty {
            let fixed = await fix(bubbles.map(\.text))
            if fixed.count == bubbles.count { for i in bubbles.indices { bubbles[i].text = fixed[i] } }
        }
        if source == "auto" { for i in bubbles.indices { bubbles[i].text = LangMap.halfwidthIfLatin(bubbles[i].text) } }
        for i in bubbles.indices { bubbles[i].text = OCRCorrection.correct(bubbles[i].text, language: source == "auto" ? LangMap.detect(bubbles[i].text) : source) }
        if translator == nil { translator = await TranslatorFactory.make(from: source, to: target, log: log) }
        let out = try await translator!.translate(bubbles.map(\.text))
        for i in bubbles.indices { bubbles[i].translated = out[i] }
        guard let img = Renderer.render(image, bubbles: bubbles) else { throw URLError(.cannotDecodeContentData) }
        return (img, bubbles)
    }

    public static func load(_ url: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }
    public static func saveJPEG(_ img: CGImage, to url: URL, quality: Double = 0.92) {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        CGImageDestinationFinalize(d)
    }
    public static func save(_ img: CGImage, to url: URL) {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
    }
}
