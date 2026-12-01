import CoreGraphics

public enum Grouping {
    /// Łączy blisko leżące linie w dymki (union-find). vGap – maks. odstęp pionowy
    /// jako wielokrotność wysokości linii, hTol – tolerancja pozioma.
    public static func group(_ lines: [TextLine], vGap: CGFloat = 0.9, hTol: CGFloat = 0.6) -> [Bubble] {
        let n = lines.count
        var parent = Array(0..<n)
        func find(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        for i in 0..<n {
            let a = lines[i].rect
            for j in (i + 1)..<max(n, i + 1) {
                let b = lines[j].rect
                let h = min(a.height, b.height)
                let gap = max(b.minY - a.maxY, a.minY - b.maxY)
                let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                let ratio = a.height / max(b.height, 1)
                if gap <= vGap * h, overlap > -hTol * h, ratio > 0.5, ratio < 2 {
                    parent[find(i)] = find(j)
                }
            }
        }
        var groups: [Int: [TextLine]] = [:]
        for (i, l) in lines.enumerated() { groups[find(i), default: []].append(l) }
        var bubbles: [Bubble] = []
        for var g in groups.values {
            g.sort { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
            let text = g.map(\.text).joined(separator: " ")
            let rect = g.dropFirst().reduce(g[0].rect) { $0.union($1.rect) }
            bubbles.append(Bubble(rect: rect, text: text, lines: g))
        }
        return bubbles.sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
    }
}
