import AppKit
import SwiftUI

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
                ShortcutView(shortcut: state.shortcut(.history))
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
        // Same graphite family as the recording indicators, instead of grey glass.
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(hex: 0x14161C, opacity: 0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(HUDStyle.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        // A shadow wider than the panel's margin was cut off at the panel edge and read
        // as a stray rectangular frame around the picker.
        .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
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
                    ShortcutView(shortcut: state.shortcut(.dictation))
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

            Button {
                state.toggleMeeting()
            } label: {
                let recording = state.meetingPhase == .recording
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(recording ? HUDStyle.meeting.opacity(0.9) : Color.white.opacity(0.14))
                        switch state.meetingPhase {
                        case .recording:
                            RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 9, height: 9)
                        case .processing:
                            ProgressView().controlSize(.mini)
                        case .idle:
                            Image(systemName: "person.2.fill").font(.system(size: 11)).foregroundStyle(Theme.text)
                        }
                    }
                    .frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(meetingTitle).font(.system(size: 14, weight: .semibold))
                        Text(meetingSubtitle)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(recording ? HUDStyle.meeting : Theme.secondary)
                    }
                    Spacer()
                    ShortcutView(shortcut: state.shortcut(.meeting))
                }
                .padding(.leading, 8)
                .padding(.trailing, 10)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(recording ? HUDStyle.meeting.opacity(0.14) : Color.white.opacity(0.08)))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(recording ? HUDStyle.meeting.opacity(0.3) : Color.white.opacity(0.1), lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state.meetingPhase == .processing)
            .padding(.top, 6)

            separator

            HStack {
                Text("Останні").sectionLabel()
                Spacer()
                HStack(spacing: 6) {
                    Text("Уся історія").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    ShortcutView(shortcut: state.shortcut(.history))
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
                ForEach(Array(state.history.filter { !$0.isFailed }.prefix(3).enumerated()), id: \.element.id) { index, item in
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
        // Fill the whole menu window: the system's grey material around it looked off.
        .background(Color(hex: 0x14161C).ignoresSafeArea())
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

    private var meetingSubtitle: String {
        switch state.meetingPhase {
        case .idle: return "Мікрофон і звук дзвінка"
        case .recording: return "● Іде запис · \(Format.clock(state.meetingElapsed))"
        case .processing: return "Розпізнаю розмову"
        }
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
