import SwiftUI

// MARK: - Record button (variant C: glass mic → coral disc with live voice bars)

struct RecordButtonView: View {
    var phase: RecordingPhase
    var levels: [Float]
    var size: CGFloat = 140
    var onDown: () -> Void = {}
    var onUp: () -> Void = {}

    @State private var pressing = false

    private var live: Bool { phase.isLive }

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [live ? Theme.coral.opacity(0.45) : Color.white.opacity(0.08), .clear],
                        center: .center, startRadius: 0, endRadius: size * 0.85))
                .frame(width: size * 1.7, height: size * 1.7)

            if live {
                PulseRings(size: size)
            }

            ZStack {
                if live {
                    Circle().fill(Theme.coralGradient)
                } else {
                    Circle().fill(.ultraThinMaterial).opacity(0.6)
                    Circle().fill(Color.white.opacity(0.1))
                }
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(live ? 0.26 : 0.14), .clear],
                            startPoint: .top, endPoint: .bottom)
                    )
                    .frame(width: size * 0.8, height: size * 0.4)
                    .offset(y: -size * 0.27)
                Circle()
                    .strokeBorder(
                        live ? Color(hex: 0xFFCDC3, opacity: 0.5) : Color.white.opacity(0.26), lineWidth: 1)

                if phase == .transcribing {
                    ProgressView().controlSize(.large).tint(Theme.text)
                } else if live {
                    VoiceBars(levels: levels, color: .white, count: 5, width: 5, maxHeight: size * 0.4)
                } else {
                    Image(systemName: "mic")
                        .font(.system(size: size * 0.3, weight: .regular))
                        .foregroundStyle(Theme.text)
                }
            }
            .frame(width: size, height: size)
            .shadow(color: live ? Theme.coral.opacity(0.45) : .black.opacity(0.35), radius: 22, y: 14)
            .scaleEffect(phase == .holding ? 1.06 : (pressing ? 0.97 : 1))
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: phase)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: pressing)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pressing {
                            pressing = true
                            onDown()
                        }
                    }
                    .onEnded { _ in
                        pressing = false
                        onUp()
                    }
            )
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(live ? tr("Зупинити запис", "Stop recording") : tr("Почати запис", "Start recording"))
            .accessibilityAction {
                onDown()
                onUp()
            }
        }
        .frame(width: size * 1.7, height: size * 1.7)
    }
}

struct PulseRings: View {
    var size: CGFloat

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ring(fraction: (t.truncatingRemainder(dividingBy: 2)) / 2)
                ring(fraction: ((t + 1).truncatingRemainder(dividingBy: 2)) / 2)
            }
        }
        .allowsHitTesting(false)
    }

    private func ring(fraction: Double) -> some View {
        Circle()
            .stroke(Theme.coralLight.opacity(0.6 * (1 - fraction)), lineWidth: 2)
            .frame(width: size, height: size)
            .scaleEffect(1 + 0.65 * fraction)
    }
}

/// A few rounded bars that move with the voice.
struct VoiceBars: View {
    var levels: [Float]
    var color: Color
    var count: Int
    var width: CGFloat
    var maxHeight: CGFloat

    private let shape: [CGFloat] = [0.45, 0.75, 1, 0.7, 0.42]

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let level = CGFloat(levels.suffix(4).max() ?? 0)
            HStack(spacing: width * 1.2) {
                ForEach(0..<count, id: \.self) { i in
                    let wobble = 0.55 + 0.45 * sin(t * (5 + Double(i)) + Double(i) * 1.3)
                    let h = maxHeight * shape[i % shape.count] * (0.3 + 0.7 * max(level, 0.15)) * CGFloat(wobble)
                    Capsule()
                        .fill(color)
                        .frame(width: width, height: max(width, h))
                }
            }
            .frame(height: maxHeight)
        }
    }
}

// MARK: - Waveform (36 bars fed by real microphone levels)

struct WaveformView: View {
    var levels: [Float]
    var active: Bool
    var color: Color = Theme.coralLight
    /// Tallest bar; the compact HUD uses a smaller waveform than the main window.
    var height: CGFloat = 56
    var spacing: CGFloat = 4

    var body: some View {
        let scale = height / 56
        HStack(alignment: .center, spacing: spacing) {
            ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                let edge = sin(Double.pi * Double(index) / Double(max(levels.count - 1, 1)))
                let h: CGFloat = active ? CGFloat(6 + Double(level) * 44 * (0.45 + 0.55 * edge)) * scale : 4 * scale
                Capsule()
                    .fill(active ? color : Color.white.opacity(0.2))
                    .opacity(active ? 0.35 + 0.65 * edge : 1)
                    .frame(width: 3, height: max(2, h))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.12), value: levels)
        .accessibilityHidden(true)
    }
}

/// Bars that sway on their own rhythm, like the design's waveform, scaled by how loud
/// the voice is. Calmer than shifting the level history across the bars every buffer.
struct LiveBarsView: View {
    var level: Float
    var active: Bool
    var color: Color
    var height: CGFloat
    var count = 18

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<count, id: \.self) { i in
                    let edge = sin(Double.pi * Double(i) / Double(count - 1))
                    let speed = 2.2 + Double(i % 5) * 0.45
                    let sway = 0.35 + 0.65 * abs(sin(t * speed + Double(i % 7) * 0.9))
                    let loud = 0.18 + 0.82 * Double(level)
                    let h = active ? 3 + (height - 3) * sway * loud * (0.4 + 0.6 * edge) : 3
                    Capsule()
                        .fill(active ? color : Color.white.opacity(0.2))
                        .opacity(active ? 0.4 + 0.6 * edge : 1)
                        .frame(width: 3, height: max(3, h))
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Key cap

struct KeyCapView: View {
    var label: String

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 24)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.13), Color.white.opacity(0.07)],
                            startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.4), radius: 1, y: 1)
    }
}

// MARK: - Segmented controls

struct SegmentedView<Value: Hashable>: View {
    var options: [(value: Value, title: String, symbol: String?)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                let on = option.value == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selection = option.value }
                } label: {
                    HStack(spacing: 7) {
                        if let symbol = option.symbol {
                            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                        }
                        // Never truncated: a long option takes the room it needs.
                        Text(option.title).font(.system(size: 13, weight: .semibold)).fixedSize()
                    }
                    .lineLimit(1)
                    .foregroundStyle(on ? Theme.text : Theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .padding(.horizontal, 10)
                    .background(
                        Capsule()
                            .fill(on ? Color.white.opacity(0.17) : .clear)
                            .shadow(color: .black.opacity(on ? 0.35 : 0), radius: 4, y: 2)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Color(hex: 0x788296, opacity: 0.24)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}

struct ModeSwitchView: View {
    @Binding var mode: RecordMode

    var body: some View {
        SegmentedView(
            options: RecordMode.allCases.map { (value: $0, title: $0.title, symbol: Optional($0.symbol)) },
            selection: $mode)
    }
}

// MARK: - Buttons

struct PearlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color(hex: 0x111113))
            .padding(.horizontal, 20)
            .frame(minHeight: 40)
            .background(Capsule().fill(Theme.pearlGradient))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 11, y: 8)
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct GlassButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 14, weight: .semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, compact ? 12 : 18)
            .frame(minHeight: compact ? 30 : 40)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.14 : 0.08)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }
}

struct IconCircleButton: View {
    var symbol: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Settings row

struct SettingsRow<Accessory: View>: View {
    var symbol: String
    var title: String
    var tint: Color = Color(hex: 0x252C3A)
    var divider = false
    @ViewBuilder var accessory: () -> Accessory
    /// The settings window reads a size larger than onboarding's.
    @Environment(\.settingsTextSize) private var titleSize

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            Text(title)
                .font(.system(size: titleSize))
                .foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            accessory()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) {
            if divider {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.leading, 52)
            }
        }
    }
}

struct CoralToggle: View {
    @Binding var isOn: Bool
    var label: String

    var body: some View {
        Toggle(label, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Theme.coral)
            .controlSize(.small)
    }
}

// MARK: - Model card (Parakeet Ultra)

struct ModelCardView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "cpu")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: 0x2E3646), Color(hex: 0x1A202C)],
                                    startPoint: .top, endPoint: .bottom)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Parakeet Ultra")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text(tr("остання версія", "latest"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.coralText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Theme.coral.opacity(0.14)))
                            .overlay(Capsule().strokeBorder(Theme.coral.opacity(0.25), lineWidth: 1))
                    }
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 8)
                trailing
            }

            if case .downloading(let fraction) = state.modelStatus {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(Theme.coral)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    private var subtitle: String {
        switch state.modelStatus {
        case .notDownloaded: return tr("Розпізнає мову на комп’ютері. Працює офлайн. ~630 МБ.", "Recognizes speech on this Mac. Works offline. ~630 MB.")
        case .downloading: return tr("Завантажуємо останню версію…", "Downloading the latest version…")
        case .preparing: return tr("Готуємо модель до роботи…", "Preparing the model…")
        case .ready: return tr("Встановлено · працює офлайн", "Installed · works offline")
        case .failed(let message): return tr("Не вдалося: \(message)", "Failed: \(message)")
        }
    }

    @ViewBuilder private var trailing: some View {
        switch state.modelStatus {
        case .notDownloaded:
            Button(tr("Завантажити", "Download")) { state.prepareModel() }
                .buttonStyle(PearlButtonStyle())
                .controlSize(.small)
        case .failed:
            Button(tr("Спробувати ще", "Try again")) { state.prepareModel() }
                .buttonStyle(GlassButtonStyle(compact: true))
        case .downloading(let fraction):
            Text("\(Int(fraction * 100))%")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.text)
        case .preparing:
            ProgressView().controlSize(.small)
        case .ready:
            Label(tr("Готово", "Ready"), systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text)
                .symbolRenderingMode(.multicolor)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
    }
}

// MARK: - Transcript card

struct TranscriptCardView: View {
    var transcript: Transcript
    var onCopy: () -> Void
    var onShare: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Theme.coral).frame(width: 7, height: 7)
                    .shadow(color: Theme.coral.opacity(0.6), radius: 4)
                Text(Format.shortStamp(transcript.date))
                Text("·")
                Text(Format.clock(transcript.duration)).monospacedDigit()
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.secondary)

            Text(transcript.text)
                .font(.system(size: 16))
                .lineSpacing(6)
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Text(Format.words(transcript.wordCount))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                IconCircleButton(symbol: "doc.on.doc", label: tr("Скопіювати", "Copy"), action: onCopy)
                if let onShare {
                    IconCircleButton(symbol: "square.and.arrow.up", label: tr("Поділитися", "Share"), action: onShare)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .glass(22)
    }
}

// MARK: - History row (shared by the quick picker and the menu bar menu)

struct HistoryRowView: View {
    var transcript: Transcript
    var selected: Bool
    var dense = false
    var hint: String? = nil
    var hintLabel: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            if transcript.isMeeting {
                Image(systemName: "person.2.fill")
                    .font(.system(size: dense ? 10 : 12, weight: .bold))
                    .foregroundStyle(Color(hex: 0x8DB4F2))
                    .frame(width: dense ? 20 : 26, height: dense ? 20 : 26)
                    .background(Circle().fill(Color(hex: 0x8DB4F2).opacity(0.14)))
                    .help(tr("Мітинг", "Meeting"))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(transcript.heading)
                    .font(.system(size: dense ? 13 : 15))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !dense {
                    Text("\(Format.shortStamp(transcript.date)) · \(Format.clock(transcript.duration))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 8)
            if dense {
                Text(Format.shortStamp(transcript.date))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.secondary)
            }
            if let hint {
                HStack(spacing: 6) {
                    if let hintLabel {
                        Text(hintLabel).font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    }
                    KeyCapView(label: hint)
                }
            }
        }
        .padding(.horizontal, dense ? 10 : 14)
        .frame(minHeight: dense ? 34 : 54)
        .background(
            RoundedRectangle(cornerRadius: dense ? 9 : 12, style: .continuous)
                .fill(selected ? Color.white.opacity(0.12) : .clear)
        )
        .contentShape(Rectangle())
    }
}

// MARK: - Toast

struct ToastView: View {
    var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.coralGradient))
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text)
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .frame(height: 34)
        .background(Capsule().fill(Color(hex: 0x202634, opacity: 0.92)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 15, y: 10)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

struct PageDotsView: View {
    var current: Int
    var total: Int

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<total, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Theme.text : Color.white.opacity(0.3))
                    .frame(width: i == current ? 20 : 6, height: 6)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: current)
        .accessibilityElement()
        .accessibilityLabel(tr("Крок \(current + 1) з \(total)", "Step \(current + 1) of \(total)"))
    }
}

// MARK: - Live words

/// Words recognised so far, as in the design: settled words solid, the word still
/// being heard dimmed, because the next pass may still change it.
struct LiveWordsText: View {
    var text: String
    var size: CGFloat
    var weight: Font.Weight
    var lineHeight: CGFloat
    var tracking: CGFloat = 0
    var dim: Double

    var body: some View {
        Text(attributed)
            .font(.system(size: size, weight: weight))
            .tracking(tracking)
            .lineSpacing(max(0, lineHeight - size * 1.2))
    }

    private var attributed: AttributedString {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let cut = words.lastIndex(where: { $0.isWhitespace }) else {
            var only = AttributedString(words)
            only.foregroundColor = Theme.text.opacity(dim)
            return only
        }
        var settled = AttributedString(String(words[...cut]))
        settled.foregroundColor = Theme.text
        var hearing = AttributedString(String(words[words.index(after: cut)...]))
        hearing.foregroundColor = Theme.text.opacity(dim)
        return settled + hearing
    }
}

/// The "● 0:12" pill above the live text, with the dot blinking like the design's.
struct RecordingClockPill: View {
    var elapsed: TimeInterval

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.coralLight).frame(width: 8, height: 8)
                .shadow(color: Theme.coral.opacity(0.8), radius: 4)
                .phaseAnimator([1.0, 0.25]) { dot, opacity in
                    dot.opacity(opacity)
                } animation: { _ in
                    .easeInOut(duration: 0.6)
                }
            Text(Format.clock(elapsed))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }
}

// MARK: - Meetings

enum SpeakerStyle {
    private static let others: [Color] = [
        Color(hex: 0x8DB4F2), Color(hex: 0x74CDB6), Color(hex: 0xBFA5F5), Color(hex: 0xEBC676), Color(hex: 0xF29BC4),
    ]

    /// "Я" is always coral; everyone else gets a steady colour from their number.
    static func color(_ speaker: String) -> Color {
        if speaker == "Я" { return Theme.coralText }
        let number = Int(speaker.split(separator: " ").last ?? "") ?? 1
        return others[(max(number, 1) - 1) % others.count]
    }

    static func symbol(_ speaker: String) -> String {
        speaker == "Я" ? "person.fill" : "person.wave.2.fill"
    }
}

/// A small coloured name chip: "● Я", "● Співрозмовник 2".
struct SpeakerTag: View {
    var speaker: String
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: SpeakerStyle.symbol(speaker)).font(.system(size: size - 2, weight: .semibold))
            Text(Format.speaker(speaker)).font(.system(size: size, weight: .semibold))
        }
        .foregroundStyle(SpeakerStyle.color(speaker))
        .padding(.horizontal, 8)
        .frame(height: size + 10)
        .background(Capsule().fill(SpeakerStyle.color(speaker).opacity(0.14)))
    }
}

/// "Мітинг" badge for lists and headers.
struct MeetingBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "person.2.fill").font(.system(size: 9, weight: .bold))
            Text(tr("Мітинг", "Meeting")).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(Color(hex: 0x8DB4F2))
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(Capsule().fill(Color(hex: 0x8DB4F2).opacity(0.14)))
        .overlay(Capsule().strokeBorder(Color(hex: 0x8DB4F2).opacity(0.25), lineWidth: 1))
    }
}

/// A meeting read like a conversation: my turns on the right in coral, the others on
/// the left, each under its speaker's name. No timestamps.
struct MeetingTranscriptView: View {
    var segments: [SpeakerSegment]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                let mine = segment.speaker == "Я"
                let showName = index == 0 || segments[index - 1].speaker != segment.speaker
                VStack(alignment: mine ? .trailing : .leading, spacing: 6) {
                    if showName { SpeakerTag(speaker: segment.speaker) }
                    Text(segment.text)
                        .font(.system(size: 16))
                        .lineSpacing(5)
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(mine ? Theme.coral.opacity(0.14) : Color.white.opacity(0.06)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    mine ? Theme.coral.opacity(0.28) : Color.white.opacity(0.1), lineWidth: 1))
                        .overlay(alignment: mine ? .trailing : .leading) {
                            Capsule().fill(SpeakerStyle.color(segment.speaker))
                                .frame(width: 3)
                                .padding(.vertical, 10)
                                .offset(x: mine ? 1.5 : -1.5)
                        }
                }
                .frame(maxWidth: 600, alignment: mine ? .trailing : .leading)
                .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
            }
        }
    }
}

/// Shown instead of the text of a recording whose transcription failed: the audio is
/// safe on disk and one click runs it through the model again.
struct FailedRecordingView: View {
    var isMeeting: Bool
    var retrying: Bool
    var onRetry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform.badge.exclamationmark")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Theme.coralLight)
            Text(isMeeting ? tr("Мітинг не розпізнано", "Meeting not transcribed") : tr("Запис не розпізнано", "Recording not transcribed"))
                .font(.system(size: 17, weight: .semibold))
            Text(tr("Аудіо збережено — нічого не загубилось. Спробуйте розпізнати ще раз.", "The audio is saved, nothing is lost. Try transcribing it again."))
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button(action: onRetry) {
                HStack(spacing: 8) {
                    if retrying {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(retrying ? tr("Розпізнаю…", "Transcribing…") : tr("Повторити", "Retry"))
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 18)
                .frame(height: 34)
                .background(Capsule().fill(Theme.coral.opacity(0.18)))
                .overlay(Capsule().strokeBorder(Theme.coral.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(retrying)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Live meters

/// Re-renders only its content when a meter or clock ticks, so the views around it
/// (history, settings, the menu) are left alone.
struct MetersReader<Content: View>: View {
    @ObservedObject private var meters = AppState.shared.meters
    @ViewBuilder var content: (LiveMeters) -> Content

    var body: some View { content(meters) }
}

// MARK: - Settings text size

private struct SettingsTextSizeKey: EnvironmentKey {
    static let defaultValue: CGFloat = 14
}

extension EnvironmentValues {
    var settingsTextSize: CGFloat {
        get { self[SettingsTextSizeKey.self] }
        set { self[SettingsTextSizeKey.self] = newValue }
    }
}
