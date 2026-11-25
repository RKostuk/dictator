import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ZStack(alignment: .top) {
            AmbientBackground(recording: state.phase.isLive)
            if state.onboarded {
                MainView()
            } else {
                OnboardingView()
            }
            if let toast = state.toast {
                ToastView(text: toast)
                    .padding(.top, 16)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: state.toast)
        .foregroundStyle(Theme.text)
    }
}

struct MainView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 10) {
            SidebarView()
                .frame(width: 232)
            Group {
                switch state.section {
                case .record: RecordView()
                case .history: HistoryView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Room for the window's own traffic lights.
            Color.clear.frame(height: 34)
            ForEach(SidebarItem.allCases, id: \.self) { item in
                let active = state.section == item
                Button {
                    state.section = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(active ? Theme.coralText : Theme.secondary)
                            .frame(width: 20)
                        Text(item.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(active ? Theme.text : Theme.tertiary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(active ? Color.white.opacity(0.1) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                Text("Гарячі клавіші").sectionLabel()
                HStack {
                    Text("Диктування").font(.system(size: 13)).foregroundStyle(Theme.tertiary)
                    Spacer()
                    KeyCapView(label: "Правий ⌘")
                }
                HStack {
                    Text("Історія").font(.system(size: 13)).foregroundStyle(Theme.tertiary)
                    Spacer()
                    KeyCapView(label: "Правий ⇧")
                }
                HStack {
                    Text("Мітинг").font(.system(size: 13)).foregroundStyle(Theme.tertiary)
                    Spacer()
                    KeyCapView(label: "Правий ⌘ /")
                }
                if !state.accessibilityGranted {
                    Button("Увімкнути в інших програмах") { state.requestAccessibility() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.coralText)
                        .padding(.top, 2)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.04)))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity)
        .glass(22)
    }
}

// MARK: - Record

struct RecordView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Новий запис").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button {
                    if !state.phase.isLive { state.mode = state.mode == .tap ? .hold : .tap }
                } label: {
                    Label(state.mode.title, systemImage: state.mode.symbol)
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(GlassButtonStyle(compact: true))
                .help("Режим запису")
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 52)

            Spacer(minLength: 12)

            stage
                .frame(maxWidth: 760)
                .frame(height: 290)
                .padding(.horizontal, 24)

            WaveformView(levels: state.levels, active: state.phase.isLive)
                .frame(width: 280)

            RecordButtonView(
                phase: state.phase,
                levels: state.levels,
                onDown: { state.buttonDown() },
                onUp: { state.buttonUp() })
                .padding(.vertical, -40)

            hint
                .frame(minHeight: 28)
                .padding(.top, 4)

            Spacer(minLength: 24)
        }
    }

    @ViewBuilder private var stage: some View {
        if state.phase.isLive {
            VStack(spacing: 14) {
                RecordingClockPill(elapsed: state.elapsed)

                Group {
                    if state.liveText.isEmpty {
                        Text("Слухаю…")
                            .font(.system(size: 30, weight: .semibold))
                            .tracking(-0.4)
                            .foregroundStyle(Theme.secondary)
                    } else {
                        LiveWordsText(
                            text: state.liveText, size: 30, weight: .semibold,
                            lineHeight: 40, tracking: -0.4, dim: 0.4)
                    }
                }
                .multilineTextAlignment(.center)
                // Take the full height the text needs and pin it to the bottom: a long
                // dictation scrolls up and out of the box instead of being cut off at the
                // end, which froze the newest words out of view.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .frame(height: 230, alignment: .bottom)
                .clipped()
                // A thin fade so a line leaving the top is not sliced in half.
                .mask(
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12)],
                        startPoint: .top, endPoint: .bottom))
            }
        } else if state.phase == .transcribing {
            VStack(spacing: 12) {
                ProgressView().controlSize(.regular)
                Text("Розпізнаю…").font(.system(size: 15)).foregroundStyle(Theme.secondary)
            }
        } else if let last = state.lastTranscript {
            TranscriptCardView(transcript: last, onCopy: { state.copy(last) }, onShare: nil)
                .frame(maxWidth: 680)
        } else {
            VStack(spacing: 10) {
                Text(state.hintTitle)
                    .font(.system(size: 34, weight: .semibold))
                    .tracking(-0.5)
                Text("Текст з’являтиметься тут, поки ви говорите.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.secondary)
            }
        }
    }

    @ViewBuilder private var hint: some View {
        if state.phase.isLive {
            Text(state.stopHint).font(.system(size: 13)).foregroundStyle(Theme.secondary)
        } else {
            HStack(spacing: 8) {
                Text("Або")
                KeyCapView(label: "Правий ⌘")
                Text("у будь-якій програмі")
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: - History

struct HistoryView: View {
    @EnvironmentObject var state: AppState
    @State private var query = ""

    private var filtered: [Transcript] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? state.history : state.history.filter { $0.text.lowercased().contains(q) }
    }

    private struct DayGroup: Identifiable {
        var title: String
        var items: [Transcript]
        var id: String { title }
    }

    private var groups: [DayGroup] {
        var result: [DayGroup] = []
        for item in filtered {
            let title = Format.day(item.date)
            if let last = result.indices.last, result[last].title == title {
                result[last].items.append(item)
            } else {
                result.append(DayGroup(title: title, items: [item]))
            }
        }
        return result
    }

    private var selected: Transcript? {
        state.history.first { $0.id == state.selectedHistoryID } ?? filtered.first
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Text("Історія").font(.system(size: 15, weight: .semibold))
                Spacer()
                HStack(spacing: 8) {
                    Text("Швидкий вибір з будь-якої програми")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                    KeyCapView(label: "Правий ⇧")
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
                    TextField("Пошук у записах", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                }
                .padding(.horizontal, 12)
                .frame(width: 260, height: 32)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 52)

            if state.history.isEmpty {
                ContentUnavailableView(
                    "Поки що порожньо",
                    systemImage: "waveform",
                    description: Text("Усе, що ви надиктуєте, з’явиться тут."))
                .foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(groups) { group in
                                Text(group.title)
                                    .sectionLabel()
                                    .padding(.horizontal, 12)
                                    .padding(.top, 10)
                                    .padding(.bottom, 4)
                                ForEach(group.items) { item in
                                    compactRow(item)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(width: 330)
                    .glass(18, fill: 0.06, shadow: false)

                    if let item = selected {
                        detail(item)
                    }
                }
            }
        }
    }

    private func compactRow(_ item: Transcript) -> some View {
        let isSelected = item.id == selected?.id
        return Button {
            state.selectedHistoryID = item.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if item.isMeeting { MeetingBadge() }
                    Text("\(Format.time(item.date)) · \(Format.clock(item.duration))")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.secondary)
                }
                Text(item.preview)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.1) : .clear))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? Color.white.opacity(0.12) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detail(_ item: Transcript) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        if item.isMeeting { MeetingBadge() }
                        Text("\(Format.day(item.date)), \(Format.time(item.date))")
                            .font(.system(size: 22, weight: .bold))
                    }
                    if item.isMeeting {
                        HStack(spacing: 6) {
                            ForEach(item.speakers, id: \.self) { SpeakerTag(speaker: $0, size: 11) }
                        }
                    } else {
                        Text("\(Format.clock(item.duration)) · \(Format.words(item.wordCount))")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(Theme.secondary)
                    }
                }
                Spacer()
                IconCircleButton(symbol: "doc.on.doc", label: "Скопіювати") { state.copy(item) }
                ShareLink(item: item.text) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Поділитися")
                IconCircleButton(symbol: "trash", label: "Видалити") { state.deleteTranscript(item) }
            }
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            ScrollView {
                if item.isMeeting, let segments = item.segments {
                    MeetingTranscriptView(segments: segments)
                        .frame(maxWidth: 760)
                        .padding(.bottom, 12)
                } else {
                    Text(item.text)
                        .font(.system(size: 22))
                        .lineSpacing(10)
                        .textSelection(.enabled)
                        .frame(maxWidth: 680, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The same glass as the list beside it, so the text does not float in empty space.
        .glass(18, fill: 0.04, shadow: false)
    }
}
