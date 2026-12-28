import AppKit
import SwiftUI

enum CRT {
    static let bg = Color(red: 0.024, green: 0.036, blue: 0.028)
    static let panel = Color(red: 0.043, green: 0.068, blue: 0.050)
    static let panelRaised = Color(red: 0.062, green: 0.098, blue: 0.072)
    static let phosphor = Color(red: 0.0, green: 1.0, blue: 0.42)
    static let phosphorDim = Color(red: 0.0, green: 1.0, blue: 0.42).opacity(0.62)
    static let phosphorMuted = Color(red: 0.0, green: 1.0, blue: 0.42).opacity(0.34)
    static let border = Color(red: 0.0, green: 1.0, blue: 0.42).opacity(0.24)
    static let borderBright = Color(red: 0.0, green: 1.0, blue: 0.42).opacity(0.58)
    static let amber = Color(red: 1.0, green: 0.74, blue: 0.08)
    static let red = Color(red: 1.0, green: 0.22, blue: 0.29)
    static let cyan = Color(red: 0.18, green: 0.92, blue: 0.85)
    static let text = Color(red: 0.84, green: 0.99, blue: 0.88)
    static let textDim = Color(red: 0.50, green: 0.72, blue: 0.56)

    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

struct ScanlineOverlay: View {
    private static let tile: NSImage = {
        let img = NSImage(size: NSSize(width: 1, height: 3))
        img.lockFocus()
        NSColor.black.withAlphaComponent(0.16).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1, height: 1)).fill()
        img.unlockFocus()
        return img
    }()

    var body: some View {
        Image(nsImage: Self.tile)
            .resizable(resizingMode: .tile)
            .allowsHitTesting(false)
    }
}

struct CRTPanel<Content: View>: View {
    let accent: Color
    @ViewBuilder let content: () -> Content

    init(accent: Color = CRT.border, @ViewBuilder content: @escaping () -> Content) {
        self.accent = accent
        self.content = content
    }

    var body: some View {
        content()
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(CRT.panel)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(accent, lineWidth: 1)
                    )
            )
    }
}

struct ASCIIBar: View {
    let fraction: Double
    let color: Color
    let segments: Int

    init(fraction: Double, color: Color, segments: Int = 20) {
        self.fraction = fraction
        self.color = color
        self.segments = segments
    }

    var body: some View {
        let clamped = min(1.0, max(0.0, fraction))
        let filled = Int(round(clamped * Double(segments)))
        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { i in
                Rectangle()
                    .fill(i < filled ? color : CRT.phosphor.opacity(0.10))
                    .frame(height: 8)
            }
        }
    }
}

struct HackerButtonStyle: ButtonStyle {
    var tint: Color = CRT.phosphor
    var filled: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(CRT.mono(11.5, weight: .bold))
            .foregroundStyle(filled ? CRT.bg : tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(filled ? tint.opacity(configuration.isPressed ? 0.75 : 0.95) : tint.opacity(configuration.isPressed ? 0.22 : 0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(tint.opacity(filled ? 1.0 : 0.55), lineWidth: 1)
                    )
            )
    }
}
