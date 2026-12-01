import SwiftUI

/// Okładka „lecąca” między galerią a czytnikiem: rozkłada się po otwarciu komiksu i składa przy powrocie do galerii.
@MainActor @Observable
final class CoverFlight {
    static let shared = CoverFlight()
    enum Kind { case opening, closing }
    var image: NSImage?
    var kind: Kind = .opening
    var go = false          // false = pozycja startowa, true = końcowa
    private var gen = 0

    func play(_ kind: Kind, image: NSImage?) {
        guard let image else { return }
        gen += 1; let g = gen
        self.kind = kind; self.image = image; go = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 30_000_000)
            guard gen == g else { return }
            go = true
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard gen == g else { return }
            self.image = nil; go = false
        }
    }
}

struct CoverFlightView: View {
    var f = CoverFlight.shared
    var body: some View {
        if let img = f.image {
            let opening = f.kind == .opening
            // opening: mała okładka rośnie i otwiera się jak książka; closing: strona zamyka się i zmniejsza do okładki
            let big = f.go == opening
            Image(nsImage: img).resizable().scaledToFit()
                .frame(maxHeight: 520)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                .rotation3DEffect(.degrees(big ? -105 : 0), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.5)
                .scaleEffect(big ? 1.5 : 0.7)
                .opacity(big ? 0 : 1)
                .animation(.easeInOut(duration: 0.85), value: f.go)
                .allowsHitTesting(false)
                .transition(.identity)
        }
    }
}

/// Okładki z historii unoszące się nad strefą upuszczania plików.
struct DropFloaters: View {
    @State private var on = false
    var body: some View {
        let imgs = Library.shared.recents.prefix(4).compactMap { r in menuCover(r.id, lib: Library.shared).map { NSImage(cgImage: coverFill($0), size: NSSize(width: 80, height: 116)) } }
        ZStack {
            ForEach(Array(imgs.enumerated()), id: \.offset) { i, img in
                let dir: CGFloat = i % 2 == 0 ? -1 : 1
                Image(nsImage: img).resizable().frame(width: 80, height: 116)
                    .clipShape(RoundedRectangle(cornerRadius: 4)).shadow(color: .black.opacity(0.4), radius: 8, y: 4)
                    .rotationEffect(.degrees(on ? Double(dir) * (8 + Double(i) * 5) : Double(dir) * -14))
                    .offset(x: dir * (on ? 70 + CGFloat(i) * 26 : 120 + CGFloat(i) * 34), y: on ? -50 + CGFloat(i) * 14 : -150 - CGFloat(i) * 20)
                    .opacity(on ? 0.9 : 0.4)
                    .animation(.easeInOut(duration: 1.4 + Double(i) * 0.2).repeatForever(autoreverses: true), value: on)
            }
        }
        .offset(y: -70)
        .onAppear { on = true }
    }
}
