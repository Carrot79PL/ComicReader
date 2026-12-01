import CoreGraphics
import Foundation
import NaturalLanguage

/// Jedna linia tekstu z OCR. `rect` w pikselach, początek w LEWYM GÓRNYM rogu.
public struct TextLine {
    public var rect: CGRect
    public var text: String
    public var confidence: Float
}

public struct Bubble {
    public var rect: CGRect
    public var text: String
    public var lines: [TextLine]
    public var translated: String = ""
    /// Większy obszar (wpisany w balon), w którym wolno narysować tłumaczenie.
    public var region: CGRect?
}

/// Kody języków używane w całej bibliotece (en, ja, ko, zh, pl, de, fr, es).
public enum LangMap {
    public static func vision(_ c: String) -> String {
        ["en": "en-US", "ja": "ja-JP", "ko": "ko-KR", "zh": "zh-Hans",
         "de": "de-DE", "fr": "fr-FR", "es": "es-ES", "pl": "pl-PL"][c] ?? c
    }
    public static func name(_ c: String) -> String {
        if c == "auto" { return "dowolny (wykryj sam: angielski, japoński itd.)" }
        return ["en": "angielski", "ja": "japoński", "ko": "koreański", "zh": "chiński", "de": "niemiecki",
         "fr": "francuski", "es": "hiszpański", "pl": "polski"][c] ?? c
    }
    public static func google(_ c: String) -> String { c == "zh" ? "zh-CN" : c }
    /// Języki rozpoznawane w trybie „auto" (kilka języków na jednej stronie).
    /// Vision (.accurate) wywala się przy kilku językach naraz; model ja-JP czyta jednak także łacinę,
    /// więc tryb auto = ja-JP (japoński + angielski na jednej stronie).
    public static let autoVision = ["ja-JP"]
    /// Pełnoszerokie znaki ASCII (！？，) -> zwykłe, o ile tekst nie zawiera CJK.
    public static func halfwidthIfLatin(_ t: String) -> String {
        for u in t.unicodeScalars where (0x3040...0x30FF).contains(u.value) || (0x4E00...0x9FFF).contains(u.value) || (0xAC00...0xD7AF).contains(u.value) { return t }
        return String(String.UnicodeScalarView(t.unicodeScalars.map { u in
            if (0xFF01...0xFF5E).contains(u.value) { return Unicode.Scalar(u.value - 0xFEE0)! }
            if u.value == 0x3000 { return " " }
            return u }))
    }
    public static func visionList(_ c: String) -> [String] { c == "auto" ? autoVision : [vision(c)] }
    /// Wykrywa język pojedynczego dymka (kod: en, ja, ko, zh, de, fr, es); po skrypcie, a dla łaciny przez NLLanguageRecognizer.
    public static func detect(_ text: String) -> String {
        var kana = 0, han = 0, hangul = 0, latin = 0
        for u in text.unicodeScalars {
            switch u.value {
            case 0x3040...0x30FF, 0xFF66...0xFF9F: kana += 1
            case 0x4E00...0x9FFF, 0x3400...0x4DBF: han += 1
            case 0xAC00...0xD7AF, 0x1100...0x11FF: hangul += 1
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: latin += 1
            default: break
            }
        }
        if kana > 0 { return "ja" }
        if hangul > 0 && hangul >= han { return "ko" }
        if han > 0 && han >= latin { return "zh" }
        let r = NLLanguageRecognizer()
        r.languageConstraints = [.english, .german, .french, .spanish]
        r.processString(text)
        switch r.dominantLanguage {
        case .some(.german): return "de"
        case .some(.french): return "fr"
        case .some(.spanish): return "es"
        default: return "en"
        }
    }
}
