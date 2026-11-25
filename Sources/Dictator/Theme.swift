import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// "Чорнило + корал": ink-blue ground, cool glass, one warm coral accent for "recording".
enum Theme {
    static let ink = Color(hex: 0x151922)
    static let text = Color(hex: 0xEEF1F7)
    static let secondary = Color(hex: 0x9AA3B2)
    static let tertiary = Color(hex: 0xC3CAD6)
    static let pearl = Color(hex: 0xF4F6FA)

    static let coral = Color(hex: 0xE07360)
    static let coralLight = Color(hex: 0xF08A76)
    static let coralText = Color(hex: 0xF29A8A)

    static let blobA = Color(hex: 0x3B5378)
    static let blobB = Color(hex: 0x2B4468)

    static let coralGradient = LinearGradient(
        colors: [Color(hex: 0xF08A76), Color(hex: 0xE0705C), Color(hex: 0xC9573F)],
        startPoint: .top, endPoint: .bottom)

    static let pearlGradient = LinearGradient(
        colors: [.white, Color(hex: 0xDCE1EA)],
        startPoint: .top, endPoint: .bottom)

    static let hudGradient = LinearGradient(
        colors: [Color(hex: 0x2E3648, opacity: 0.94), Color(hex: 0x1C222E, opacity: 0.94)],
        startPoint: .top, endPoint: .bottom)
}

struct GlassBackground: ViewModifier {
    var radius: CGFloat
    var fill: Double
    var shadow: Bool

    func body(content: Content) -> some View {
        content.background(
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .opacity(0.55)
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.white.opacity(fill))
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.2), Color.white.opacity(0.07)],
                            startPoint: .top, endPoint: .bottom),
                        lineWidth: 1)
            }
            .shadow(color: .black.opacity(shadow ? 0.4 : 0), radius: 24, y: 14)
        )
    }
}

extension View {
    func glass(_ radius: CGFloat, fill: Double = 0.075, shadow: Bool = true) -> some View {
        modifier(GlassBackground(radius: radius, fill: fill, shadow: shadow))
    }

    func sectionLabel() -> some View {
        self.font(.system(size: 11, weight: .semibold))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(Theme.secondary)
    }
}

/// Ink ground with two soft lights; the lights turn coral while recording.
struct AmbientBackground: View {
    var recording: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.ink
                Circle()
                    .fill(recording ? Theme.coral : Theme.blobA)
                    .frame(width: 560, height: 560)
                    .blur(radius: 130)
                    .opacity(0.3)
                    .position(x: geo.size.width * 0.55, y: geo.size.height * 0.72)
                Circle()
                    .fill(recording ? Theme.coralLight : Theme.blobB)
                    .frame(width: 460, height: 460)
                    .blur(radius: 130)
                    .opacity(0.3)
                    .position(x: geo.size.width * 0.9, y: geo.size.height * 0.12)
            }
            .animation(.easeInOut(duration: 0.8), value: recording)
        }
        .ignoresSafeArea()
    }
}
