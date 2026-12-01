import AppKit
import Foundation

/// Poprawia typowe pomyłki OCR w angielskim tekście komiksów (Q→R, 6→G, 0→O…)
/// przez podmianę znaków myląco podobnych i sprawdzenie słownikiem systemowym.
public enum OCRCorrection {
    static let confusions: [Character: [Character]] = [
        "Q": ["D", "R", "O", "G"], "P": ["R"], "6": ["G"], "0": ["O"], "8": ["B"],
        "1": ["I", "L"], "5": ["S"], "4": ["A"], "|": ["I"], "l": ["I"], "F": ["I", "T"],
        "É": ["B"], "&": ["G"], "I": ["L"],
    ]
    /// Model Vision czasem zwraca cyrylicę zamiast podobnych liter łacińskich.
    static let cyr: [Character: Character] = {
        let from = Array("АВЕКМНОРСТУХИЦЛДЗЁГавекмнорстухиц")
        let to   = Array("ABEKMHOPCTYXUULDZETabekmhopctyxuu")
        return Dictionary(uniqueKeysWithValues: zip(from, to))
    }()
    static func latinize(_ t: String) -> String { String(t.map { cyr[$0] ?? $0 }) }

    static let checker = NSSpellChecker.shared

    static func isWord(_ w: String, _ lang: String) -> Bool {
        checker.checkSpelling(of: w.lowercased(), startingAt: 0, language: lang, wrap: false,
                              inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
    }

    /// Skróty bez apostrofu (OCR często go gubi): cant → can't itd.
    static let contractions: [String: String] = [
        "cant": "can't", "dont": "don't", "wont": "won't", "didnt": "didn't", "isnt": "isn't", "wasnt": "wasn't",
        "couldnt": "couldn't", "wouldnt": "wouldn't", "shouldnt": "shouldn't", "hasnt": "hasn't", "havent": "haven't",
        "arent": "aren't", "werent": "weren't", "doesnt": "doesn't", "im": "I'm", "ive": "I've", "youre": "you're",
        "theyre": "they're", "thats": "that's", "whats": "what's", "hes": "he's", "shes": "she's", "theres": "there's",
        "wheres": "where's", "whos": "who's", "youll": "you'll", "youve": "you've", "weve": "we've"
    ]
    static func restoreApostrophe(_ w: String) -> String? {
        guard let c = contractions[w.lowercased()] else { return nil }
        if w.first!.isUppercase, w.dropFirst().allSatisfy(\.isUppercase), w.count > 2 { return c.uppercased() }
        if c.hasPrefix("I'") { return c }
        return w.first!.isUppercase ? c.prefix(1).uppercased() + c.dropFirst() : c
    }

    static func fixWord(_ word: String, lang: String) -> String {
        if let r = restoreApostrophe(word) { return r }
        let chars = Array(word.replacingOccurrences(of: "\u{2019}", with: "'"))
        guard chars.count >= 2, !chars.contains(where: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "&" }),
              !isWord(word, lang) else { return word }
        // 1 podmiana, potem 2 podmiany
        var sites: [(Int, [Character])] = []
        for (i, c) in chars.enumerated() {
            let key = c.isLowercase && c == "l" ? "l" : Character(c.uppercased())
            if let alt = confusions[key] { sites.append((i, alt)) }
        }
        func variant(_ subs: [(Int, Character)]) -> String {
            var v = chars
            for (i, c) in subs {
                // w słowie pisanym małymi literami podstawiaj małą literę (beIieve → believe)
                let lowerCtx = chars.enumerated().contains { $0.offset != i && $0.element.isLowercase }
                v[i] = (chars[i].isLowercase || lowerCtx) ? Character(c.lowercased()) : c
            }
            return String(v)
        }
        for (i, alts) in sites { for a in alts { let v = variant([(i, a)]); if isWord(v, lang) { return v } } }
        if false, sites.count >= 2 {
            for x in 0..<sites.count { for y in (x + 1)..<sites.count {
                for a in sites[x].1 { for b in sites[y].1 {
                    let v = variant([(sites[x].0, a), (sites[y].0, b)])
                    if isWord(v, lang) { return v }
                } }
            } }
        }
        return word
    }

    public static func correct(_ text: String, language: String = "en") -> String {
        guard language == "en" else { return text }
        let clean = latinize(text).replacingOccurrences(of: "\u{FFFC}", with: "")
        var out = "", cur = ""
        func flush() { if !cur.isEmpty { out += fixWord(cur, lang: "en"); cur = "" } }
        for ch in clean {
            if ch.isLetter || ch.isNumber || ch == "|" || ch == "&" || ch == "'" || ch == "\u{2019}" { cur.append(ch) } else { flush(); out.append(ch) }
        }
        flush()
        return out
    }
}
