import SwiftUI

/// Operacja na plikach pokazywana jako animowana karta: otwieranie, pobieranie, zapisywanie.
struct Operation: Identifiable {
    enum Kind { case opening, downloading, saving }
    let id = UUID()
    var kind: Kind
    var title: String
    var detail = ""
    var done = false
    var failed = false
}

/// Strony „płyną” od źródła do celu; cel pulsuje, gdy strona do niego dociera.
struct PagesFlow: View {
    let kind: Operation.Kind
    let done: Bool
    var symbols: (String, String) {
        switch kind {
        case .opening: return ("folder.fill", "book.pages.fill")
        case .downloading: return ("icloud.and.arrow.down.fill", "memorychip.fill")
        case .saving: return ("doc.on.doc.fill", "archivebox.fill")
        }
    }
    var colors: [Color] {
        switch kind { case .opening: return Palette.blue; case .downloading: return Palette.green; case .saving: return Palette.orange }
    }
    var body: some View {
        let (a, b) = symbols
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let cycle = 1.5
            ZStack {
                Image(systemName: a).font(.system(size: 20)).foregroundStyle(colors[0]).offset(x: -52)
                // cel: lekkie „puknięcie”, gdy kolejna strona dociera
                let hit = pow(max(0, sin((t / cycle).truncatingRemainder(dividingBy: 1) * .pi * 2 - 1.2)), 3)
                Image(systemName: b).font(.system(size: 22)).foregroundStyle(colors[1])
                    .scaleEffect(done ? 1.15 : 1 + 0.16 * hit).offset(x: 52)
                if !done {
                    ForEach(0..<3, id: \.self) { i in
                        let p = ((t / cycle) + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                        RoundedRectangle(cornerRadius: 2.5).fill(.white)
                            .overlay(VStack(spacing: 2) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(.gray.opacity(0.55)).frame(height: 1.2) } }.padding(3))
                            .frame(width: 13, height: 17)
                            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                            .rotationEffect(.degrees(sin(p * .pi * 2) * 14))
                            .scaleEffect(0.7 + 0.5 * sin(p * .pi))
                            .offset(x: -34 + 68 * p, y: -9 * sin(p * .pi))
                            .opacity(min(p * 6, 1) * min((1 - p) * 6, 1))
                    }
                }
            }
        }
        .frame(width: 136, height: 44)
    }
}

struct OperationCard: View {
    let op: Operation
    let progress: Double?
    @State private var pop = false
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                if op.done {
                    Image(systemName: op.failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 34)).foregroundStyle(op.failed ? .red : .green)
                        .scaleEffect(pop ? 1 : 0.2).opacity(pop ? 1 : 0)
                        .shadow(color: (op.failed ? Color.red : Color.green).opacity(0.6), radius: pop ? 12 : 0)
                        .onAppear { withAnimation(.spring(response: 0.4, dampingFraction: 0.5)) { pop = true } }
                } else { PagesFlow(kind: op.kind, done: false) }
            }.frame(width: op.done ? 44 : 136, height: 44)
            VStack(alignment: .leading, spacing: 5) {
                Text(op.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if op.done { Text(op.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                else if let p = progress, p > 0 { GradientBar(value: p).frame(width: 150) }
                else { IndeterminateBar().frame(width: 150) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassCapsule()
        .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: op.done)
    }
}

/// Pasek bez znanego postępu: ślizgający się segment.
struct IndeterminateBar: View {
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule().fill(LinearGradient(colors: Palette.blue + Palette.green, startPoint: .leading, endPoint: .trailing))
                        .frame(width: g.size.width * 0.35).offset(x: (g.size.width * 1.35) * t - g.size.width * 0.35)
                }.clipShape(Capsule())
            }.frame(height: 6)
        }
    }
}

/// Procenty: przetłumaczone i pokolorowane strony bieżącego komiksu.
struct CompletionCard: View {
    @Environment(AppModel.self) var model
    var body: some View {
        let n = max(model.pages.count, 1)
        let tr = model.pages.filter { $0.status == .done }.count
        let col = model.pages.filter { $0.colored }.count
        VStack(alignment: .leading, spacing: 8) {
            row("Przetłumaczone", tr, n, Palette.blue)
            if model.colorize || col > 0 { row("Pokolorowane", col, n, Palette.pink) }
        }
        .padding(10).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .animation(.snappy, value: tr).animation(.snappy, value: col)
    }
    func row(_ label: String, _ v: Int, _ n: Int, _ colors: [Color]) -> some View {
        let pct = Int((Double(v) / Double(n) * 100).rounded())
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text("\(v)/\(n) · \(pct)%").font(.caption.monospacedDigit().weight(.semibold)).contentTransition(.numericText())
            }
            GradientBar(value: Double(v) / Double(n), colors: colors)
        }
    }
}
