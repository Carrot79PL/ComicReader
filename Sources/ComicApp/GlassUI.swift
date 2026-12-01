import SwiftUI
import AppKit

// Styl „szkła” jak w aplikacji Archiwum: rozmycie, poruszające się plamy barw, gradientowe przyciski.

struct BlurBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

enum Palette {
    static let blue   = [Color(red: 0.35, green: 0.55, blue: 1.00), Color(red: 0.55, green: 0.30, blue: 0.95)]
    static let green  = [Color(red: 0.20, green: 0.85, blue: 0.45), Color(red: 0.05, green: 0.60, blue: 0.35)]
    static let orange = [Color(red: 1.00, green: 0.62, blue: 0.20), Color(red: 0.95, green: 0.35, blue: 0.30)]
    static let pink   = [Color(red: 0.95, green: 0.35, blue: 0.70), Color(red: 0.55, green: 0.30, blue: 0.95)]
    static let gray   = [Color(white: 0.6), Color(white: 0.35)]
}

struct GlassBackground: View {
    var tint: Color = Palette.blue[0]
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        ZStack {
            BlurBackground()
            Color.black.opacity(0.10)
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduce)) { ctx in
                let t = reduce ? 0 : ctx.date.timeIntervalSinceReferenceDate
                GeometryReader { g in
                    ZStack {
                        blob(tint, 0.34, g, x: 0.15 + 0.12 * sin(t * 0.21), y: 0.05 + 0.10 * cos(t * 0.17), r: 620)
                        blob(Palette.blue[1], 0.30, g, x: 0.88 + 0.10 * cos(t * 0.19), y: 0.95 + 0.08 * sin(t * 0.23), r: 580)
                        blob(Palette.pink[0], 0.13, g, x: 0.55 + 0.25 * sin(t * 0.13 + 1), y: 0.45 + 0.2 * cos(t * 0.11), r: 420)
                    }
                }
            }
        }
        .ignoresSafeArea()
    }
    private func blob(_ c: Color, _ o: Double, _ g: GeometryProxy, x: Double, y: Double, r: CGFloat) -> some View {
        RadialGradient(colors: [c.opacity(o), .clear], center: .center, startRadius: 10, endRadius: r)
            .frame(width: r * 2, height: r * 2)
            .position(x: g.size.width * x, y: g.size.height * y)
    }
}

/// Przezroczyste okno ze szklanym tłem (jak w Archiwum).
struct WindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.isOpaque = false; w.backgroundColor = .clear
            w.titlebarAppearsTransparent = true
        }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct GlassButton: View {
    var icon: String; var label: String; var colors: [Color] = Palette.blue; var compact = false
    @State private var hover = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
            if !compact { Text(label).font(.system(size: 14, weight: .semibold)) }
        }
        .accessibilityLabel(label)
        .brightness(hover ? 0.08 : 0).scaleEffect(hover ? 1.03 : 1).animation(.snappy(duration: 0.15), value: hover)
        .onHover { hover = $0 }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 12 : 16).padding(.vertical, 9)
        .background(Capsule().fill(LinearGradient(colors: colors.map { $0.opacity(0.85) }, startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
        .shadow(color: colors[1].opacity(0.4), radius: 8, y: 3)
        .contentShape(Capsule())
    }
}

/// Mała kapsuła-przełącznik (ikona), podświetlana gradientem po włączeniu.
struct PillToggle: View {
    var icon: String; var help: String; @Binding var on: Bool; var colors: [Color] = Palette.blue
    @State private var hover = false
    var body: some View {
        Button { withAnimation(.snappy) { on.toggle() } } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? .white : .secondary)
                .frame(width: 32, height: 28)
                .background(Capsule().fill(on ? AnyShapeStyle(LinearGradient(colors: colors.map { $0.opacity(0.9) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                                              : AnyShapeStyle(Color.white.opacity(hover ? 0.16 : 0.08))))
                .overlay(Capsule().strokeBorder(.white.opacity(on ? 0.35 : 0.12), lineWidth: 1))
                .shadow(color: on ? colors[1].opacity(0.45) : .clear, radius: 6, y: 2)
                .symbolEffect(.bounce, value: on)
        }
        .buttonStyle(PressStyle()).help(help).onHover { hover = $0 }
    }
}

/// Okrągła plakietka z poświatą (stany puste).
struct GlyphBadge: View {
    var symbol: String
    var colors: [Color]
    var size: CGFloat = 78
    @State private var glow = false
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
                .shadow(color: colors[1].opacity(0.55), radius: glow ? 22 : 14, y: 6)
            Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1).frame(width: size, height: size)
            Image(systemName: symbol).font(.system(size: size * 0.41, weight: .semibold)).foregroundStyle(.white)
        }
        .onAppear { withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { glow = true } }
    }
}

/// Pasek postępu z gradientem.
struct GradientBar: View {
    var value: Double; var colors: [Color] = Palette.blue + Palette.green
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                let w = max(8, g.size.width * min(max(value, 0), 1))
                Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: w)
                    .overlay {   // przesuwający się połysk – pasek „żyje”, gdy trwa praca
                        TimelineView(.animation) { ctx in
                            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                            LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 36).offset(x: (w + 36) * t - 36 - w / 2 + 0)
                        }
                        .clipShape(Capsule())
                    }
                    .animation(.snappy, value: value)
            }
        }.frame(height: 6)
    }
}
