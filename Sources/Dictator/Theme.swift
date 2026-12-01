import AppKit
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

/// "Чорнило + корал": an ink ground, one family of quiet surfaces, coral for recording.
/// Every colour in the views comes from here, so the windows and the floating panels
/// read as one app.
enum Theme {
    static let ink = Color(hex: 0x12151C)
    static let text = Color(hex: 0xECEFF5)
    static let secondary = Color(hex: 0x9AA3B2)
    static let tertiary = Color(hex: 0xC3CAD6)

    /// Recording, "Я" and the main action.
    static let coral = Color(hex: 0xE8735E)
    static let coralText = Color(hex: 0xF29A8A)
    static let coralGradient = LinearGradient(
        colors: [Color(hex: 0xF08A76), Color(hex: 0xE0705C), Color(hex: 0xC9573F)],
        startPoint: .top, endPoint: .bottom)
    /// Meetings and everyone else in a call.
    static let meeting = Color(hex: 0x8DB4F2)
    /// ★ moments and pause.
    static let amber = Color(hex: 0xFFCF6B)
    /// Comments on a meeting.
    static let lilac = Color(hex: 0xC9D3FF)
    /// Done and success.
    static let ok = Color(hex: 0x7FD49B)

    /// Tints over the ink: cards, buttons, the selected row.
    static let surface1 = Color.white.opacity(0.04)
    static let surface2 = Color.white.opacity(0.07)
    static let surface3 = Color.white.opacity(0.11)
    static let line = Color.white.opacity(0.08)
    static let line2 = Color.white.opacity(0.12)
    /// Solid ground of the floating panels (menu, quick history, toast).
    static let float = Color(hex: 0x15181F)
    /// Sunken areas inside the island: live text, the call transcript.
    static let well = Color(hex: 0x0E1015)
    /// Text fields on dark panels.
    static let field = Color(hex: 0x191C23)

    static let pearlGradient = LinearGradient(
        colors: [.white, Color(hex: 0xDCE1EA)],
        startPoint: .top, endPoint: .bottom)
    static let pearlText = Color(hex: 0x111113)

    static let ambient = Color(hex: 0x34496B)
}

/// Corner radii: keys and tiles, rows and fields, cards and groups, large panels.
enum Radius {
    static let small: CGFloat = 6
    static let medium: CGFloat = 10
    static let large: CGFloat = 14
    static let xl: CGFloat = 20
}

/// The text scale. Text never uses a size outside it; icons are sized to their glyphs.
enum TextSize {
    static let caption: CGFloat = 11
    static let meta: CGFloat = 12
    static let control: CGFloat = 13
    static let body: CGFloat = 15
    static let reading: CGFloat = 17
    static let title: CGFloat = 22
    static let live: CGFloat = 30
    static let hero: CGFloat = 40
}

extension View {
    /// A flat card: a white tint over the ink and a hairline, no blur or shadow.
    func surface(_ radius: CGFloat, fill: Color = Theme.surface1, line: Color = Theme.line) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(line, lineWidth: 1))
    }

    func sectionLabel() -> some View {
        self.font(.system(size: TextSize.caption, weight: .semibold))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(Theme.secondary)
    }

    /// Puts the window's own buttons and this view's top bar in one 52 pt row.
    func windowChrome() -> some View {
        background(WindowChrome())
    }
}

/// Ink ground with one soft light that turns coral while recording.
struct AmbientBackground: View {
    var recording: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.ink
                Circle()
                    .fill(recording ? Theme.coral : Theme.ambient)
                    .frame(width: 620, height: 620)
                    .blur(radius: 130)
                    .opacity(0.22)
                    .position(x: geo.size.width * 0.62, y: geo.size.height * 0.78)
            }
            .animation(.easeInOut(duration: 0.8), value: recording)
        }
        .ignoresSafeArea()
    }
}

/// The windows draw their own top bar under a transparent title bar. An empty unified
/// toolbar makes that title bar 52 pt tall, which centres the traffic lights in the same
/// row as the bar instead of leaving them in a thin strip above it.
struct WindowChrome: NSViewRepresentable {
    static let barHeight: CGFloat = 52

    func makeNSView(context: Context) -> NSView { ChromeView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar == nil else { return }
            window.toolbar = NSToolbar(identifier: "slovo.\(window.identifier?.rawValue ?? "window")")
            window.toolbarStyle = .unified
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
        }
    }
}
