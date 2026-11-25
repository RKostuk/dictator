import AppKit
import SwiftUI

// MARK: - Dictation capsule (shown over other apps)

struct DictationHUDView: View {
    @EnvironmentObject var state: AppState

    /// Live words appear above the capsule while dictating, if enabled in settings.
    private var liveLine: String? {
        guard state.liveTextInHUD, state.phase != .idle else { return nil }
        let text = state.liveText.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            if let liveLine {
                let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
                LiveWordsText(text: liveLine, size: 16, weight: .medium, lineHeight: 22, dim: 0.45)
                    .multilineTextAlignment(.center)
                    // No "…": the text keeps its full height, pinned to the bottom, and older
                    // lines scroll up out of a three-line window as new words arrive.
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 484)
                    .frame(maxHeight: 66, alignment: .bottom)
                    .clipped()
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 520)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        ZStack {
                            shape.fill(.ultraThinMaterial)
                            shape.fill(Color(hex: 0x283040, opacity: 0.72))
                        })
                    .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                    .clipShape(shape)
                    .shadow(color: .black.opacity(0.5), radius: 25, y: 20)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
            capsule
        }
        // Animate only the bubble appearing and leaving: animating every text update
        // made the whole bubble crossfade and jump once a second.
        .animation(.easeOut(duration: 0.2), value: liveLine != nil)
        .padding(.bottom, 10)
        .frame(width: HUDController.size.width, height: HUDController.size.height, alignment: .bottom)
        .preferredColorScheme(.dark)
    }

    /// Loudness of the last few buffers, so the glow and bars follow the voice
    /// without flickering on every buffer.
    private var voiceLevel: Float {
        let recent = state.levels.suffix(8)
        guard !recent.isEmpty else { return 0 }
        return min(1, recent.reduce(0, +) / Float(recent.count) * 1.4)
    }

    private var capsule: some View {
        ZStack {
            if state.phase.isLive {
                // A soft coral glow that breathes with the voice, instead of a ring
                // stretching into an oval.
                Capsule()
                    .fill(Theme.coral)
                    .frame(width: 220, height: 30)
                    .blur(radius: 16)
                    .opacity(0.12 + 0.4 * Double(voiceLevel))
                    .scaleEffect(1 + 0.06 * CGFloat(voiceLevel))
                    .animation(.easeOut(duration: 0.35), value: voiceLevel)
                    .allowsHitTesting(false)
            }

            HStack(spacing: 8) {
                Button {
                    state.hudStopTapped()
                } label: {
                    ZStack {
                        Circle().fill(Theme.pearl)
                        if state.phase == .holding {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.coral)
                        } else if state.phase == .transcribing {
                            ProgressView().controlSize(.mini).tint(Theme.coral)
                        } else {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(Theme.coral)
                                .frame(width: 9, height: 9)
                        }
                    }
                    .frame(width: 28, height: 28)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Зупинити запис")

                LiveBarsView(level: voiceLevel, active: state.phase.isLive, color: Theme.coralLight, height: 22)
                    .frame(maxWidth: .infinity)
                    .clipped()

                Group {
                    switch state.phase {
                    case .transcribing:
                        Text("Розпізнаю…")
                            .font(.system(size: 11, weight: .semibold))
                    case .holding:
                        Image(systemName: "command")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                    default:
                        Text(Format.clock(state.elapsed))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                }
                .foregroundStyle(Theme.text)
                .fixedSize()
            }
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .frame(width: 236, height: 40)
            .background(Capsule().fill(Theme.hudGradient))
            .overlay(Capsule().strokeBorder(Color(hex: 0xA0B4DC, opacity: 0.22), lineWidth: 1))
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.4), radius: 12, y: 8)
        }
        .frame(height: 48)
    }
}

// MARK: - Quick history picker (right ⇧)

struct QuickPickerView: View {
    @EnvironmentObject var model: QuickPickerModel
    @EnvironmentObject var state: AppState
    @FocusState private var searchFocused: Bool

    var body: some View {
        let results = model.results
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "clock")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.secondary)
                TextField("Пошук в історії", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 19))
                    .focused($searchFocused)
                    .onChange(of: model.query) { model.selection = 0 }
                KeyCapView(label: "Правий ⇧")
            }
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .frame(height: 52)

            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 8).padding(.bottom, 6)

            if results.isEmpty {
                Text(state.history.isEmpty ? "Історія поки порожня" : "Нічого не знайдено")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                        let selected = index == model.selection
                        HistoryRowView(
                            transcript: item,
                            selected: selected,
                            hint: selected ? "↩" : nil,
                            hintLabel: selected ? (model.copiedID == item.id ? "Скопійовано" : "Вставити") : nil)
                            .onHover { inside in if inside { model.selection = index } }
                            .onTapGesture { model.choose(at: index) }
                    }
                }
            }

            HStack(spacing: 14) {
                hint("↑ ↓", "вибрати")
                hint("↩", "вставити")
                hint("⌘C", "скопіювати")
                Spacer()
                hint("esc", "закрити")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            }
            .padding(.top, 6)
        }
        .padding(6)
        .frame(width: 640)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(hex: 0x28303F, opacity: 0.78))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.13), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.55), radius: 40, y: 30)
        .frame(width: 700, height: 580, alignment: .top)
        .padding(.top, 10)
        .preferredColorScheme(.dark)
        .foregroundStyle(Theme.text)
        .onAppear { searchFocused = true }
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            KeyCapView(label: key)
            Text(text)
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.secondary)
    }
}

// MARK: - Menu bar menu

struct MenuBarMenuView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow
    @State private var hovered: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Слово").font(.system(size: 13, weight: .bold))
                Spacer()
                HStack(spacing: 6) {
                    if state.phase.isLive {
                        Circle().fill(Theme.coralLight).frame(width: 7, height: 7)
                            .shadow(color: Theme.coral, radius: 4)
                    }
                    Text(status).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Button {
                state.toggleRecording(source: .menu)
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(state.phase.isLive ? AnyShapeStyle(Theme.coralGradient) : AnyShapeStyle(Color.white.opacity(0.14)))
                        if state.phase.isLive {
                            RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 9, height: 9)
                        } else {
                            Image(systemName: "mic.fill").font(.system(size: 12)).foregroundStyle(Theme.text)
                        }
                    }
                    .frame(width: 28, height: 28)
                    Text(state.phase.isLive ? "Зупинити диктування" : "Почати диктування")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    KeyCapView(label: "Правий ⌘")
                }
                .padding(.leading, 8)
                .padding(.trailing, 10)
                .frame(height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(state.phase.isLive ? Theme.coral.opacity(0.16) : Color.white.opacity(0.08)))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(state.phase.isLive ? Theme.coral.opacity(0.3) : Color.white.opacity(0.1), lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            menuItem(meetingTitle, key: AppState.meetingShortcut) {
                state.toggleMeeting()
            }
            .disabled(state.meetingPhase == .processing)
            .padding(.top, 4)

            separator

            HStack {
                Text("Останні").sectionLabel()
                Spacer()
                HStack(spacing: 6) {
                    Text("Уся історія").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    KeyCapView(label: "Правий ⇧")
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            if state.history.isEmpty {
                Text("Тут з’являться ваші записи")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                ForEach(Array(state.history.prefix(3).enumerated()), id: \.element.id) { index, item in
                    Button {
                        state.pasteFromMenu(item)
                    } label: {
                        HistoryRowView(transcript: item, selected: hovered == item.id, dense: true, hint: "⌘\(index + 1)")
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    .onHover { inside in hovered = inside ? item.id : (hovered == item.id ? nil : hovered) }
                }
            }

            separator

            menuItem("Відкрити Слово") {
                state.section = .record
                openMain()
            }
            menuItem("Налаштування…", key: "⌘,") {
                state.section = .settings
                openMain()
            }
            menuItem("Вийти зі Слова", key: "⌘Q") {
                NSApp.terminate(nil)
            }
        }
        .padding(6)
        .frame(width: 340)
        .foregroundStyle(Theme.text)
    }

    private var status: String {
        switch state.phase {
        case .recording, .holding: return "Запис · \(Format.clock(state.elapsed))"
        case .transcribing: return "Розпізнаю…"
        case .idle:
            switch state.modelStatus {
            case .ready: return "Parakeet · готово"
            case .downloading(let f): return "Завантаження \(Int(f * 100))%"
            case .preparing: return "Готую модель…"
            case .notDownloaded: return "Модель не завантажена"
            case .failed: return "Помилка моделі"
            }
        }
    }

    private var separator: some View {
        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 8)
    }

    private var meetingTitle: String {
        switch state.meetingPhase {
        case .idle: return "Записати мітинг"
        case .recording: return "Зупинити мітинг · \(Format.clock(state.meetingElapsed))"
        case .processing: return "Мітинг обробляється…"
        }
    }

    private func menuItem(_ title: String, key: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 13))
                Spacer()
                if let key { KeyCapView(label: key) }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func openMain() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
