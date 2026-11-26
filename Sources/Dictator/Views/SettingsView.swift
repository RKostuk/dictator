import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Налаштування").font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .padding(.leading, 12)
            .frame(height: 52)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    group("Запис") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Режим запису").font(.system(size: 14))
                                Spacer()
                                ModeSwitchView(mode: $state.mode).frame(width: 300)
                            }
                            Text(state.mode.caption(key: state.shortcut(.dictation).label))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondary)
                        }
                        .padding(14)
                        divider
                        ForEach(HotkeyAction.allCases) { action in
                            SettingsRow(symbol: action.symbol, title: action.title, divider: true) {
                                ShortcutRecorder(action: action)
                            }
                        }
                        Text("Натисніть на клавіші, щоб змінити: окремий модифікатор (⌘ ⌥ ⌃ ⇧ fn), його ж двічі або комбінацію з ⌘, ⌥ чи ⌃. Esc — скасувати.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        divider
                        SettingsRow(symbol: "waveform", title: "Автостоп у тиші", divider: !state.accessibilityGranted) {
                            CoralToggle(isOn: $state.autoStop, label: "Автостоп у тиші")
                        }
                        if !state.accessibilityGranted {
                            SettingsRow(symbol: "hand.raised", title: "Клавіші й вставлення в інших програмах") {
                                Button("Дозволити") { state.requestAccessibility() }
                                    .buttonStyle(GlassButtonStyle(compact: true))
                            }
                        }
                    }

                    group("Після диктування") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Що робити з текстом").font(.system(size: 14))
                            SegmentedView(
                                options: AfterAction.allCases.map { (value: $0, title: $0.title, symbol: String?.none) },
                                selection: $state.afterAction)
                            Text(state.afterAction.caption)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondary)
                        }
                        .padding(14)
                        divider
                        SettingsRow(symbol: "speaker.wave.2", title: "Звуковий сигнал", divider: true) {
                            CoralToggle(isOn: $state.soundEnabled, label: "Звуковий сигнал")
                        }
                        SettingsRow(symbol: "menubar.rectangle", title: "Показувати в рядку меню") {
                            CoralToggle(isOn: $state.showInMenuBar, label: "Показувати в рядку меню")
                        }
                    }

                    group("Мітинги") {
                        SettingsRow(symbol: "sparkles", title: "Підсумок і назва мітингу", divider: true) {
                            CoralToggle(isOn: $state.meetingSummaries, label: "Підсумок і назва мітингу")
                        }
                        Text("Підсумок пише модель Apple прямо на цьому Mac, без інтернету. Мітинг видно в острівці біля вирізу.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                    }

                    group("Агенти (MCP)") {
                        AgentAccessView()
                    }

                    group("Розпізнавання") {
                        SettingsRow(symbol: "mic", title: "Мікрофон", divider: true) {
                            Picker("Мікрофон", selection: $state.microphoneUID) {
                                Text("Автоматично · \(state.automaticMicrophoneName)").tag(AudioDevices.automatic)
                                ForEach(state.microphones) { device in
                                    Text(device.isBluetooth ? "\(device.name) · знижує якість звуку" : device.name)
                                        .tag(device.uid)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                            .onAppear { state.refreshMicrophones() }
                        }
                        SettingsRow(symbol: "globe", title: "Мова", divider: true) {
                            Picker("Мова", selection: $state.languageCode) {
                                ForEach(LanguageOption.all) { option in
                                    Text(option.title).tag(option.id)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                        }
                        SettingsRow(symbol: "text.alignleft", title: "Розділові знаки автоматично", divider: true) {
                            CoralToggle(isOn: $state.punctuation, label: "Розділові знаки")
                        }
                        SettingsRow(symbol: "lock", title: "Обробка на комп’ютері") {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.coralText)
                        }
                        ModelCardView()
                            .padding(.leading, 52)
                            .padding(.trailing, 14)
                            .padding(.bottom, 14)
                            .padding(.top, 2)
                        if state.modelStatus == .ready {
                            HStack {
                                Spacer()
                                Button("Видалити модель з диска") { state.deleteModel() }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.bottom, 12)
                        }
                    }
                }
                .frame(maxWidth: 660)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.leading, 14)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).sectionLabel().padding(.horizontal, 14)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .glass(14, fill: 0.03, shadow: false)
            .padding(.bottom, 14)
        }
    }
}

// MARK: - Agents (MCP)

/// Turns on read-only access for agents and hands out a one-line setup per client.
struct AgentAccessView: View {
    @EnvironmentObject var state: AppState
    @State private var client: AgentClient = .claudeCode
    @State private var copied = false

    enum AgentClient: String, CaseIterable, Hashable {
        case claudeCode, codex, json

        var title: String {
            switch self {
            case .claudeCode: return "Claude Code"
            case .codex: return "Codex"
            case .json: return "JSON"
            }
        }

        var symbol: String {
            switch self {
            case .claudeCode: return "terminal"
            case .codex: return "chevron.left.forwardslash.chevron.right"
            case .json: return "curlybraces"
            }
        }

        var hint: String {
            switch self {
            case .claudeCode: return "Вставте в Термінал — сервер «slovo» з’явиться в усіх проєктах Claude Code."
            case .codex: return "Вставте в Термінал — OpenAI Codex CLI додасть сервер «slovo»."
            case .json: return "Для Claude Desktop, Cursor та інших: додайте в їхній конфіг MCP-серверів."
            }
        }

        func config(path: String) -> String {
            let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            switch self {
            case .claudeCode: return "claude mcp add --scope user slovo -- \(quoted)"
            case .codex: return "codex mcp add slovo -- \(quoted)"
            case .json:
                let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                return "{\n  \"mcpServers\": {\n    \"slovo\": { \"command\": \"\(escaped)\" }\n  }\n}"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(symbol: "sparkles", title: "Доступ агентів до історії", divider: true) {
                CoralToggle(isOn: $state.mcpEnabled.animation(.easeOut(duration: 0.2)), label: "Доступ агентів до історії")
            }

            VStack(alignment: .leading, spacing: 12) {
                Text(
                    state.mcpEnabled
                        ? "Агент може читати ваші диктування й мітинги — лише читати, змінити нічого не може. Текст записів побачить модель агента."
                        : "Увімкніть, щоб агент (Claude Code, Codex…) сам переглядав ваші диктування й мітинги."
                )
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)

                if state.mcpEnabled {
                    SegmentedView(
                        options: AgentClient.allCases.map { (value: $0, title: $0.title, symbol: Optional($0.symbol)) },
                        selection: $client)

                    configBox

                    Text(client.hint)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
        }
        .onChange(of: client) { copied = false }
    }

    private var configBox: some View {
        let text = client.config(path: state.mcpServerPath)
        return HStack(alignment: .top, spacing: 10) {
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                Paster.copy(text)
                withAnimation(.easeOut(duration: 0.15)) { copied = true }
                Task {
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    withAnimation(.easeOut(duration: 0.2)) { copied = false }
                }
            } label: {
                Label(copied ? "Скопійовано" : "Скопіювати", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(copied ? Theme.coralText : Theme.text)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.white.opacity(copied ? 0.12 : 0.08)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.28)))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
    }
}
