import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, keys, meetings, agents, recognition

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("Загальне", "General")
        case .keys: return tr("Клавіші", "Keys")
        case .meetings: return tr("Мітинги", "Meetings")
        case .agents: return tr("Агенти", "Agents")
        case .recognition: return tr("Розпізнавання", "Recognition")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .keys: return "keyboard"
        case .meetings: return "person.2"
        case .agents: return "point.3.connected.trianglepath.dotted"
        case .recognition: return "waveform"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var tab: SettingsTab = .general

    var body: some View {
        VStack(spacing: 0) {
            // The window's title, in the title-bar row beside the traffic lights.
            Text(tr("Налаштування", "Settings"))
                .font(.system(size: TextSize.control, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: WindowChrome.barHeight)

            tabBar

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    switch tab {
                    case .general: general
                    case .keys: keys
                    case .meetings: meetings
                    case .agents: group(tr("Агенти (MCP)", "Agents (MCP)")) { AgentAccessView() }
                    case .recognition: recognition
                    }
                }
                .frame(maxWidth: 660)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
            .scrollEdgeFade()
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(SettingsTab.allCases) { option in
                let on = option == tab
                Button { tab = option } label: {
                    VStack(spacing: 3) {
                        Image(systemName: option.symbol)
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(on ? Theme.coralText : Theme.secondary)
                            .frame(height: 20)
                        Text(option.title)
                            .font(.system(size: TextSize.caption, weight: .medium))
                            .foregroundStyle(on ? Theme.text : Theme.secondary)
                            .fixedSize()
                    }
                    .frame(minWidth: 84)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                            .fill(on ? Theme.surface2 : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    // MARK: Tabs

    @ViewBuilder private var general: some View {
        group(tr("Запис", "Recording")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(tr("Режим запису", "Recording mode")).font(.system(size: TextSize.body))
                    Spacer()
                    ModeSwitchView(mode: $state.mode, compact: true).frame(width: 260)
                }
                caption(state.mode.caption(key: state.shortcut(.dictation).label))
            }
            .padding(14)
            divider
            SettingsRow(symbol: "waveform", title: tr("Автостоп у тиші", "Stop on silence")) {
                CoralToggle(isOn: $state.autoStop, label: tr("Автостоп у тиші", "Stop on silence"))
            }
        }

        group(tr("Після диктування", "After dictation")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("Що робити з текстом", "What to do with the text")).font(.system(size: TextSize.body))
                SegmentedView(
                    options: AfterAction.allCases.map { (value: $0, title: $0.title, symbol: String?.none) },
                    selection: $state.afterAction,
                    compact: true)
                caption(state.afterAction.caption)
            }
            .padding(14)
            divider
            SettingsRow(symbol: "speaker.wave.2", title: tr("Звуковий сигнал", "Sound"), divider: true) {
                CoralToggle(isOn: $state.soundEnabled, label: tr("Звуковий сигнал", "Sound"))
            }
            SettingsRow(symbol: "menubar.rectangle", title: tr("Показувати в рядку меню", "Show in menu bar")) {
                CoralToggle(isOn: $state.showInMenuBar, label: tr("Показувати в рядку меню", "Show in menu bar"))
            }
        }

        group(tr("Мова", "Language")) {
            SettingsRow(symbol: "textformat", title: tr("Мова інтерфейсу", "App language"), divider: true) {
                Picker(tr("Мова інтерфейсу", "App language"), selection: $state.uiLanguage) {
                    ForEach(UILanguage.allCases) { option in
                        Text(option == .system ? "\(option.title) · \(UILanguage.system.resolved == .en ? "English" : "Українська")" : option.title)
                            .tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            SettingsRow(
                symbol: "globe", title: tr("Мова мовлення", "Speech language"),
                subtitle: tr("Підсумки мітингів — мовою самої розмови", "Meeting summaries use the conversation's language")
            ) {
                Picker(tr("Мова мовлення", "Speech language"), selection: $state.languageCode) {
                    ForEach(LanguageOption.all) { option in
                        Text(option.title).tag(option.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
        }
    }

    @ViewBuilder private var keys: some View {
        group(tr("Гарячі клавіші", "Shortcuts")) {
            ForEach(Array(HotkeyAction.allCases.enumerated()), id: \.element) { index, action in
                SettingsRow(symbol: action.symbol, title: action.title, divider: index < HotkeyAction.allCases.count - 1) {
                    ShortcutRecorder(action: action)
                }
            }
        }
        caption(tr(
            "Натисніть на клавіші, щоб змінити: окремий модифікатор (⌘ ⌥ ⌃ ⇧ fn), його ж двічі або комбінацію з ⌘, ⌥ чи ⌃. Esc — скасувати.",
            "Click the keys to change them: a single modifier (⌘ ⌥ ⌃ ⇧ fn), the same one twice, or a combo with ⌘, ⌥ or ⌃. Esc cancels."))
            .padding(.horizontal, 14)
            .padding(.bottom, 16)

        group(tr("Дозвіл", "Permission")) {
            SettingsRow(
                symbol: "hand.raised", title: AppState.pastePermissionTitle,
                subtitle: AppState.pastePermissionSubtitle
            ) {
                if state.accessibilityGranted {
                    Label(tr("Дозволено", "Allowed"), systemImage: "checkmark")
                        .font(.system(size: TextSize.meta, weight: .semibold))
                        .foregroundStyle(Theme.ok)
                } else {
                    Button(tr("Дозволити", "Allow")) { state.requestAccessibility() }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
        }
    }

    @ViewBuilder private var meetings: some View {
        group(tr("Мітинги", "Meetings")) {
            SettingsRow(symbol: "sparkles", title: tr("Підсумок і назва мітингу", "Meeting summary and title")) {
                CoralToggle(isOn: $state.meetingSummaries, label: tr("Підсумок і назва мітингу", "Meeting summary and title"))
            }
            caption(tr(
                "Підсумок пише модель Apple прямо на цьому Mac, без інтернету. Мітинг, що йде, видно в острівці біля вирізу.",
                "Apple's model writes the summary right on this Mac, offline. A meeting in progress shows in the island by the notch."))
                .padding(.leading, 52)
                .padding(.trailing, 14)
                .padding(.bottom, 12)
        }
    }

    @ViewBuilder private var recognition: some View {
        group(tr("Розпізнавання", "Recognition")) {
            SettingsRow(symbol: "mic", title: tr("Мікрофон", "Microphone"), divider: true) {
                Picker(tr("Мікрофон", "Microphone"), selection: $state.microphoneUID) {
                    Text("\(tr("Автоматично", "Automatic")) · \(state.automaticMicrophoneName)").tag(AudioDevices.automatic)
                    ForEach(state.microphones) { device in
                        Text(device.isBluetooth ? "\(device.name) · \(tr("знижує якість звуку", "lowers audio quality"))" : device.name)
                            .tag(device.uid)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .onAppear { state.refreshMicrophones() }
            }
            SettingsRow(symbol: "text.alignleft", title: tr("Розділові знаки автоматично", "Automatic punctuation")) {
                CoralToggle(isOn: $state.punctuation, label: tr("Розділові знаки", "Punctuation"))
            }
        }

        group(tr("Модель", "Model")) {
            ModelCardView()
                .padding(12)
            if state.modelStatus == .ready {
                HStack {
                    Spacer()
                    Button(tr("Видалити модель з диска", "Remove the model from disk")) { state.deleteModel() }
                        .buttonStyle(.plain)
                        .font(.system(size: TextSize.meta))
                        .foregroundStyle(Theme.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
    }

    // MARK: Pieces

    private var divider: some View {
        Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: TextSize.control))
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).sectionLabel().padding(.horizontal, 14)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .surface(Radius.large)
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
    @State private var expanded = false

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
            case .claudeCode: return tr("Вставте в Термінал — сервер «slovo» з’явиться в усіх проєктах Claude Code.", "Paste into Terminal — the “slovo” server shows up in all your Claude Code projects.")
            case .codex: return tr("Вставте в Термінал — OpenAI Codex CLI додасть сервер «slovo».", "Paste into Terminal — OpenAI Codex CLI adds the “slovo” server.")
            case .json: return tr("Для Claude Desktop, Cursor та інших: додайте в їхній конфіг MCP-серверів.", "For Claude Desktop, Cursor and others: add it to their MCP server config.")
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
            SettingsRow(symbol: "point.3.connected.trianglepath.dotted", title: tr("Доступ агентів до історії", "Agent access to history"), divider: true) {
                CoralToggle(
                    isOn: $state.mcpEnabled.animation(.easeOut(duration: 0.2)),
                    label: tr("Доступ агентів до історії", "Agent access to history"))
            }

            Text(
                state.mcpEnabled
                    ? tr("Агент може читати ваші диктування й мітинги — лише читати, змінити нічого не може. Текст записів побачить модель агента.",
                         "Agents can read your dictations and meetings — read only, they can't change anything. The agent's model will see the text.")
                    : tr("Увімкніть, щоб агент (Claude Code, Codex…) сам переглядав ваші диктування й мітинги.",
                         "Turn on to let an agent (Claude Code, Codex…) look through your dictations and meetings.")
            )
            .font(.system(size: TextSize.control))
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if state.mcpEnabled {
                // Setup is needed once per agent, so it stays folded away until asked for.
                Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text(tr("Як підключити агента", "How to connect an agent"))
                            .font(.system(size: TextSize.control, weight: .medium))
                            .foregroundStyle(Theme.tertiary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if expanded {
                    VStack(alignment: .leading, spacing: 12) {
                        SegmentedView(
                            options: AgentClient.allCases.map { (value: $0, title: $0.title, symbol: Optional($0.symbol)) },
                            selection: $client,
                            compact: true)
                        configBox
                        Text(client.hint)
                            .font(.system(size: TextSize.control))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .transition(.opacity)
                }
            }
        }
        .onChange(of: client) { copied = false }
    }

    private var configBox: some View {
        let text = client.config(path: state.mcpServerPath)
        return HStack(alignment: .top, spacing: 10) {
            Text(text)
                .font(.system(size: TextSize.meta, design: .monospaced))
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
                Label(copied ? tr("Скопійовано", "Copied") : tr("Скопіювати", "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: TextSize.meta, weight: .semibold))
                    .foregroundStyle(copied ? Theme.ok : Theme.text)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule().fill(copied ? Theme.surface3 : Theme.surface2))
                    .overlay(Capsule().strokeBorder(Theme.line2, lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                .fill(Theme.well))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                .strokeBorder(Theme.line, lineWidth: 1))
    }
}
