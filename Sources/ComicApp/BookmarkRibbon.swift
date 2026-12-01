import SwiftUI

/// Wstęga z wcięciem na dole (jak zakładka w książce).
struct RibbonShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY - r.width * 0.55))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath()
        return p
    }
}

/// Zakładka-wstęga na górnej krawędzi czytnika: klik zakłada/zdejmuje zakładkę na bieżącej stronie.
/// Założona wstęga zsuwa się w dół (sprężyście) z połyskiem i przeszyciem; niezałożona pokazuje tylko wąski „języczek”.
struct BookmarkRibbon: View {
    @Environment(ReaderModel.self) var rm
    var lib = Library.shared
    @State private var hover = false
    var body: some View {
        let on = lib.isMarked(rm.comicKey, rm.currentPage)
        let h: CGFloat = on ? 96 : (hover ? 34 : 16)
        Button { withAnimation(.spring(response: 0.5, dampingFraction: 0.62)) { lib.toggleMark(rm.comicKey, rm.currentPage) } } label: {
            ZStack(alignment: .top) {
                RibbonShape()
                    .fill(LinearGradient(colors: on ? [Color(red: 0.86, green: 0.16, blue: 0.22), Color(red: 0.55, green: 0.06, blue: 0.13)]
                                                    : [Color.white.opacity(0.35), Color.white.opacity(0.18)], startPoint: .top, endPoint: .bottom))
                    .overlay(alignment: .leading) {      // połysk wzdłuż lewej krawędzi
                        Rectangle().fill(LinearGradient(colors: [.white.opacity(on ? 0.35 : 0.15), .clear], startPoint: .leading, endPoint: .trailing)).frame(width: 9)
                    }
                    .clipShape(RibbonShape())
                    .overlay {                           // przeszycie
                        RibbonShape().stroke(.white.opacity(on ? 0.45 : 0.15), style: StrokeStyle(lineWidth: 1, dash: [3, 3])).padding(4)
                    }
                    .overlay(RibbonShape().stroke(.black.opacity(0.25), lineWidth: 0.7))
                if on { Image(systemName: "bookmark.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.9)).padding(.top, 14).transition(.opacity) }
            }
            .frame(width: 36, height: h, alignment: .top)
            .shadow(color: .black.opacity(on ? 0.45 : 0.15), radius: on ? 7 : 2, x: 2, y: 4)
            .frame(width: 44, height: 100, alignment: .top)      // stały obszar klikalny
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.snappy(duration: 0.2)) { hover = h } }
        .help(on ? "Zdejmij zakładkę z tej strony (B)" : "Załóż zakładkę na tej stronie (B)")
        .padding(.trailing, 26)
        .animation(.spring(response: 0.5, dampingFraction: 0.62), value: on)
        .accessibilityLabel(on ? "Zdejmij zakładkę" : "Załóż zakładkę")
    }
}
