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
                ToastView(toast: toast)
                    .padding(.top, 16)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: state.toast)
        .foregroundStyle(Theme.text)
        .windowChrome()
        // Strings are looked up as views are built, so a language change rebuilds them.
        .id(state.uiLanguage)
    }
}

struct MainView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            Group {
                switch state.section {
                case .record: RecordView()
                case .history: HistoryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding([.horizontal, .bottom], 10)
        // The bar sits in the title-bar row, beside the traffic lights.
        .ignoresSafeArea(.container, edges: .top)
    }
}

// MARK: - Top bar

/// Record and History in the middle of the title bar, settings at the right: the
/// window's own controls, without a sidebar taking a fifth of the width. The tabs sit
/// in the middle of the 52 pt row, the same distance from its top and bottom, level
/// with the traffic lights.
struct TopBar: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ZStack {
            SegmentedView(
                options: SidebarItem.allCases.map { ($0, $0.title, $0.symbol) },
                selection: $state.section)
                .frame(width: 250)
            HStack(spacing: 8) {
                Spacer()
                if !state.accessibilityGranted {
                    Button { state.requestAccessibility() } label: {
                        Label(tr("Дозволити вставку", "Allow pasting"), systemImage: "hand.raised")
                            .font(.system(size: TextSize.meta, weight: .semibold))
                            .foregroundStyle(Theme.amber)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(Theme.amber.opacity(0.1)))
                            .overlay(Capsule().strokeBorder(Theme.amber.opacity(0.22), lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(tr("Без цього дозволу текст лише копіюється", "Without it, text is only copied"))
                }
                Button { state.openSettings() } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(",", modifiers: .command)
                .help(tr("Налаштування (⌘,)", "Settings (⌘,)"))
                .accessibilityLabel(tr("Налаштування", "Settings"))
            }
        }
        // Room for the traffic lights on the left.
        .padding(.leading, 78)
        .padding(.trailing, 4)
        .frame(height: WindowChrome.barHeight)
    }
}

/// The settings window: the same backdrop as the main one.
struct SettingsWindowView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ZStack(alignment: .top) {
            AmbientBackground(recording: false)
            SettingsView()
                .environment(\.settingsTextSize, TextSize.body)
            if let toast = state.toast {
                ToastView(toast: toast).padding(.top, 16)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: state.toast)
        .foregroundStyle(Theme.text)
        .windowChrome()
        .id(state.uiLanguage)
    }
}

// MARK: - Record

struct RecordView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            StatsStrip(stats: state.stats)
                .opacity(state.phase == .idle && state.stats.wordsWeek > 0 ? 1 : 0)
                .animation(.easeOut(duration: 0.3), value: state.phase)

            Spacer(minLength: 12)

            stage
                .frame(maxWidth: 760)
                // Shrinks with a small window instead of pushing the button off the bottom.
                .frame(minHeight: 140, maxHeight: 290)
                .padding(.horizontal, 24)

            MetersReader { meters in
                WaveformView(levels: meters.levels, active: state.phase.isLive)
                    .frame(width: 280)
            }

            MetersReader { meters in
                RecordButtonView(
                    phase: state.phase,
                    levels: meters.levels,
                    onDown: { state.buttonDown() },
                    onUp: { state.buttonUp() })
            }
            .padding(.vertical, -40)

            hint
                .frame(minHeight: 28)
                .padding(.top, 4)

            Spacer(minLength: 8)

            HStack {
                // The mode cannot change mid-recording.
                ModeSwitchView(mode: $state.mode, compact: true)
                    .frame(width: 230)
                    .disabled(state.phase != .idle)
                    .opacity(state.phase == .idle ? 1 : 0.45)
                    .help(tr("Режим запису", "Recording mode"))
                Spacer()
                RecordMeetingButton()
            }
            .padding(.horizontal, 6)
            .frame(height: 44)
        }
    }

    @ViewBuilder private var stage: some View {
        if state.phase.isLive {
            VStack(spacing: 14) {
                MetersReader { RecordingClockPill(elapsed: $0.elapsed) }

                Group {
                    if state.liveText.isEmpty {
                        Text(state.micReady ? tr("Слухаю…", "Listening…") : tr("Вмикаю мікрофон…", "Turning on the mic…"))
                            .font(.system(size: TextSize.live, weight: .semibold))
                            .tracking(-0.4)
                            .foregroundStyle(Theme.secondary)
                    } else {
                        LiveWordsText(
                            text: state.liveText, size: TextSize.live, weight: .semibold,
                            lineHeight: 40, tracking: -0.4, dim: 0.4)
                    }
                }
                .multilineTextAlignment(.center)
                // Take the full height the text needs and pin it to the bottom: a long
                // dictation scrolls up and out of the box instead of being cut off at the
                // end, which froze the newest words out of view.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 100, maxHeight: 230, alignment: .bottom)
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
                Text(tr("Розпізнаю…", "Transcribing…")).font(.system(size: TextSize.body)).foregroundStyle(Theme.secondary)
            }
        } else if let last = state.lastTranscript {
            TranscriptCardView(transcript: last, onCopy: { state.copy(last) })
                .frame(maxWidth: 680)
        } else {
            VStack(spacing: 10) {
                Text(state.hintTitle)
                    .font(.system(size: TextSize.live, weight: .semibold))
                    .tracking(-0.5)
                Text(tr("Текст з’являтиметься тут, поки ви говорите.", "Text will appear here as you speak."))
                    .font(.system(size: TextSize.body))
                    .foregroundStyle(Theme.secondary)
            }
        }
    }

    @ViewBuilder private var hint: some View {
        if state.phase.isLive {
            Text(state.stopHint).font(.system(size: TextSize.control)).foregroundStyle(Theme.secondary)
        } else {
            HStack(spacing: 8) {
                Text(tr("Або", "Or"))
                ShortcutView(shortcut: state.shortcut(.dictation))
                Text(tr("у будь-якій програмі", "in any app"))
            }
            .font(.system(size: TextSize.control))
            .foregroundStyle(Theme.secondary)
        }
    }
}

/// Starts or stops a meeting from the main window, with its shortcut beside it. While
/// one runs it shows the time; while the last one is still being transcribed a new one
/// can start, as from the menu.
struct RecordMeetingButton: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let recording = state.meetingPhase == .recording
        Button { state.toggleMeeting() } label: {
            HStack(spacing: 8) {
                Group {
                    if state.meetingPhase == .processing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: recording ? "stop.fill" : "person.2.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .foregroundStyle(Theme.meeting)
                .frame(width: 16)
                if recording {
                    MetersReader { meters in
                        Text(tr("Зупинити мітинг · \(Format.clock(meters.meetingElapsed))", "Stop meeting · \(Format.clock(meters.meetingElapsed))"))
                            .monospacedDigit()
                    }
                } else {
                    Text(tr("Записати мітинг", "Record meeting"))
                }
                ShortcutView(shortcut: state.shortcut(.meeting))
            }
            .font(.system(size: TextSize.control, weight: .semibold))
            .foregroundStyle(Theme.text)
            .padding(.leading, 12)
            .padding(.trailing, 5)
            .frame(height: 34)
            .background(Capsule().fill(Theme.meeting.opacity(recording ? 0.2 : 0.1)))
            .overlay(Capsule().strokeBorder(Theme.meeting.opacity(recording ? 0.45 : 0.25), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(state.meetingPhase == .processing
            ? tr("Попередній мітинг ще обробляється — можна почати новий", "The previous meeting is still processing — you can start another")
            : tr("Мікрофон і звук дзвінка", "Microphone and call audio"))
    }
}

/// Three quiet numbers above the record button: today, this week, time not spent typing.
struct StatsStrip: View {
    var stats: AppState.Stats

    var body: some View {
        HStack(spacing: 26) {
            cell(Format.count(stats.wordsToday), tr("слів сьогодні", "words today"))
            divider
            cell(Format.count(stats.wordsWeek), tr("за тиждень", "this week"))
            divider
            cell(saved, tr("не друкували", "not typed"), accent: true)
        }
        .padding(.top, 6)
        .help(tr("Рахуються диктування з понеділка цього тижня. Час — скільки б ви друкували ці слова (~40 слів за хвилину) мінус час, коли говорили.", "Counts dictations since Monday this week. Time is how long typing these words would take (~40 words a minute) minus the time spent speaking."))
    }

    private var saved: String {
        let minutes = Int((stats.savedWeek / 60).rounded())
        if minutes < 60 { return "~\(max(minutes, 0)) " + tr("хв", "min") }
        let hours = Double(minutes) / 60
        return hours < 10
            ? "~" + Format.decimal(hours) + " " + tr("год", "h")
            : "~\(Int(hours.rounded())) " + tr("год", "h")
    }

    private var divider: some View {
        Rectangle().fill(Theme.line2).frame(width: 1, height: 28)
    }

    private func cell(_ value: String, _ label: String, accent: Bool = false) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: TextSize.reading, weight: .semibold).monospacedDigit())
                .foregroundStyle(accent ? Theme.coralText : Theme.text)
            Text(label)
                .font(.system(size: TextSize.caption))
                .foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: - History

enum HistoryFilter: String, CaseIterable {
    case all, dictation, meetings

    var title: String {
        switch self {
        case .all: return tr("Усе", "All")
        case .dictation: return tr("Диктування", "Dictation")
        case .meetings: return tr("Мітинги", "Meetings")
        }
    }

    func matches(_ item: Transcript) -> Bool {
        switch self {
        case .all: return true
        case .dictation: return !item.isMeeting
        case .meetings: return item.isMeeting
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var state: AppState
    @State private var query = ""
    @State private var filter: HistoryFilter = .all
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool

    private var filtered: [Transcript] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return state.history.filter { item in
            filter.matches(item)
                && (q.isEmpty || item.text.lowercased().contains(q) || (item.title ?? "").lowercased().contains(q))
        }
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
        filtered.first { $0.id == state.selectedHistoryID } ?? filtered.first
    }

    var body: some View {
        if state.history.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "waveform").font(.system(size: 28)).foregroundStyle(Theme.secondary)
                Text(tr("Тут з’являтимуться ваші записи", "Your recordings will show up here")).font(.system(size: TextSize.reading, weight: .semibold))
                HStack(spacing: 6) {
                    Text(tr("Натисніть", "Press"))
                    ShortcutView(shortcut: state.shortcut(.dictation))
                    Text(tr("і говоріть у будь-якій програмі", "and speak in any app"))
                }
                .font(.system(size: TextSize.control))
                .foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                list
                    .frame(width: 280)
                Rectangle().fill(Theme.line).frame(width: 1)
                Group {
                    if let item = selected {
                        HistoryDetailView(item: item)
                            .id(item.id)
                    } else {
                        Text(tr("Нічого не знайдено", "Nothing found"))
                            .font(.system(size: TextSize.control))
                            .foregroundStyle(Theme.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
            .surface(Radius.large)
            .background {
                // ⌘F jumps to search from anywhere in the history.
                Button("") { searchFocused = true }
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0)
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                TextField(tr("Пошук", "Search"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: TextSize.control))
                    .focused($searchFocused)
                    .onSubmit { listFocused = true }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).fill(Theme.surface2))

            HStack(spacing: 6) {
                ForEach(HistoryFilter.allCases, id: \.self) { option in
                    Button { filter = option } label: {
                        Text(option.title).chip(active: filter == option)
                    }
                    .buttonStyle(.plain)
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(groups) { group in
                            Text(group.title)
                                .sectionLabel()
                                .padding(.horizontal, 10)
                                .padding(.top, 12)
                                .padding(.bottom, 4)
                            ForEach(group.items) { item in
                                HistoryListRow(item: item, selected: item.id == selected?.id)
                                    .id(item.id)
                                    .onTapGesture {
                                        state.selectedHistoryID = item.id
                                        listFocused = true
                                    }
                            }
                        }
                    }
                    .padding(.bottom, 10)
                }
                .scrollIndicators(.never)
                .scrollEdgeFade()
                .focusable()
                .focusEffectDisabled()
                .focused($listFocused)
                .onKeyPress(.upArrow) { move(-1, proxy) }
                .onKeyPress(.downArrow) { move(1, proxy) }
                .onKeyPress(.return) {
                    guard let item = selected, !item.isFailed else { return .ignored }
                    state.pasteFromHistory(item)
                    return .handled
                }
                .onCopyCommand {
                    guard let item = selected, !item.isFailed else { return [] }
                    state.showToast(tr("Скопійовано", "Copied"))
                    return [NSItemProvider(object: item.markdown as NSString)]
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .onAppear { listFocused = true }
    }

    private func move(_ step: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let items = filtered
        guard !items.isEmpty else { return .ignored }
        let current = items.firstIndex { $0.id == selected?.id } ?? 0
        let next = min(max(current + step, 0), items.count - 1)
        state.selectedHistoryID = items[next].id
        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(items[next].id, anchor: .center) }
        return .handled
    }
}

/// One line of the history list: the text (or meeting title) above, time and length below.
struct HistoryListRow: View {
    @EnvironmentObject var state: AppState
    var item: Transcript
    var selected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if item.isMeeting {
                marker("person.2.fill", Theme.meeting)
                    .help(tr("Мітинг", "Meeting"))
            } else if item.isFailed {
                marker("exclamationmark.triangle.fill", Theme.coral)
            }
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if item.isFailed {
                        Text(item.preview) + Text(" · ") + Text(tr("Повторити", "Retry")).foregroundColor(Theme.coralText).fontWeight(.semibold)
                    } else {
                        Text(item.heading)
                    }
                }
                .font(.system(size: TextSize.control, weight: .medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
                Text("\(Format.time(item.date)) · \(item.isMeeting ? Format.length(item.duration) : Format.clock(item.duration))")
                    .font(.system(size: TextSize.caption, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.secondary.opacity(0.8))
            }
            Spacer(minLength: 4)
            if hovering && !item.isFailed {
                Button { state.copy(item) } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Theme.surface2))
                }
                .buttonStyle(.plain)
                .help(tr("Скопіювати", "Copy"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                .fill(selected ? Theme.surface3 : (hovering ? Theme.surface1 : .clear)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private func marker(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(color)
            .frame(width: 16, height: 16)
            .background(Circle().fill(color.opacity(0.16)))
    }
}

/// The right side of the history: a dictation's text, or a meeting.
struct HistoryDetailView: View {
    @EnvironmentObject var state: AppState
    var item: Transcript

    var body: some View {
        Group {
            if item.isFailed {
                VStack(alignment: .leading, spacing: 0) {
                    meta
                    FailedRecordingView(
                        isMeeting: item.isMeeting, retrying: state.retrying.contains(item.id)
                    ) { state.retry(item) }
                    HStack {
                        Spacer()
                        Button(tr("Видалити", "Delete")) { state.deleteTranscript(item) }.chipButton()
                    }
                }
            } else if item.isMeeting {
                MeetingDetailView(item: item)
            } else {
                dictation
            }
        }
        .padding(.horizontal, 34)
        .padding(.top, 22)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var meta: some View {
        Text("\(Format.day(item.date)), \(Format.time(item.date)) · \(Format.clock(item.duration))\(item.isFailed ? "" : " · \(Format.words(item.wordCount))")")
            .font(.system(size: TextSize.meta).monospacedDigit())
            .foregroundStyle(Theme.secondary)
    }

    private var dictation: some View {
        VStack(alignment: .leading, spacing: 16) {
            meta
            ScrollView {
                Text(item.text)
                    .font(.system(size: TextSize.reading))
                    .lineSpacing(8)
                    .textSelection(.enabled)
                    .frame(maxWidth: 580, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .scrollEdgeFade()
            HStack(spacing: 8) {
                // Pasting needs the Accessibility permission; without it Copy is the action.
                if state.accessibilityGranted {
                    Button { state.pasteFromHistory(item) } label: {
                        HStack(spacing: 6) { Text(tr("Вставити", "Paste")); KeyHint("↩", onPearl: true) }
                    }
                    .chipButton(primary: true)
                    .help(tr("Вставити в програму, з якої ви прийшли", "Paste into the app you came from"))
                }
                Button { state.copy(item) } label: {
                    HStack(spacing: 6) { Text(tr("Скопіювати", "Copy")); KeyHint("⌘C") }
                }
                .chipButton(active: true)
                Spacer()
                Button { state.deleteTranscript(item) } label: {
                    Image(systemName: "trash").font(.system(size: 12))
                }
                .chipButton()
                .help(tr("Видалити", "Delete"))
                .accessibilityLabel(tr("Видалити", "Delete"))
            }
        }
    }
}

/// A meeting: its name, who took part, the summary and the conversation.
struct MeetingDetailView: View {
    @EnvironmentObject var state: AppState
    var item: Transcript

    enum Tab { case summary, conversation }
    @State private var tab: Tab? = nil
    /// The conversation line to scroll to when "Відкрити в розмові" is clicked.
    @State private var jumpTo: Int? = nil

    private var hasSummary: Bool { item.tldr != nil || !(item.summary ?? []).isEmpty }
    private var current: Tab { tab ?? (hasSummary ? .summary : .conversation) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MeetingBadge()
            Text(item.title ?? tr("Мітинг \(Format.time(item.date))", "Meeting \(Format.time(item.date))"))
                .font(.system(size: TextSize.title, weight: .semibold))
                .tracking(-0.3)
                .padding(.top, 10)
                .textSelection(.enabled)
            Text("\(Format.day(item.date)), \(Format.time(item.date)) · \(Format.length(item.duration)) · \(item.speakers.map(Format.speaker).joined(separator: ", "))")
                .font(.system(size: TextSize.meta).monospacedDigit())
                .foregroundStyle(Theme.secondary)
                .padding(.top, 6)

            HStack(spacing: 6) {
                // Tabs are a segmented control so they do not read as more action buttons.
                SegmentedView(
                    options: [
                        SegmentOption(value: Tab.summary, title: tr("Підсумок", "Summary")),
                        SegmentOption(
                            value: Tab.conversation, title: tr("Розмова", "Conversation"),
                            count: (item.marks?.count ?? 0) + (item.notes?.count ?? 0)),
                    ],
                    selection: Binding(get: { current }, set: { tab = $0 }),
                    compact: true)
                    .fixedSize()
                Spacer()
                Button {
                    if current == .summary {
                        Paster.copy(item.summaryMarkdown)
                        state.showToast(tr("Підсумок скопійовано як Markdown", "Summary copied as Markdown"))
                    } else {
                        Paster.copy(item.conversationMarkdown)
                        state.showToast(tr("Розмову скопійовано як Markdown", "Conversation copied as Markdown"))
                    }
                } label: {
                    HStack(spacing: 6) { Text("Markdown"); KeyHint("⌘C") }
                }
                .chipButton(active: true)
                Button { state.deleteTranscript(item) } label: {
                    Image(systemName: "trash").font(.system(size: 12))
                }
                .chipButton()
                .help(tr("Видалити", "Delete"))
                .accessibilityLabel(tr("Видалити", "Delete"))
            }
            .padding(.top, 18)
            .padding(.bottom, 16)

            switch current {
            case .summary:
                ScrollView {
                    MeetingSummaryView(item: item) { segment in
                        jumpTo = segment
                        tab = .conversation
                    }
                    .frame(maxWidth: 640, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
                }
                .scrollIndicators(.never)
                .scrollEdgeFade()
            case .conversation:
                MeetingConversationView(item: item, jumpTo: $jumpTo)
            }
        }
    }
}

extension Transcript {
    /// The line a moment belongs to: the turn spoken at that time, else the last one before it.
    func segmentIndex(at time: TimeInterval) -> Int? {
        guard let segments, !segments.isEmpty else { return nil }
        if let hit = segments.firstIndex(where: { $0.start <= time && time <= $0.end + 1 }) { return hit }
        return segments.lastIndex(where: { $0.start <= time }) ?? 0
    }
}

/// The summary tab: in short, decisions, tasks, then the ★ moments and comments.
struct MeetingSummaryView: View {
    @EnvironmentObject var state: AppState
    var item: Transcript
    var open: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.summarizing.contains(item.id) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(tr("Пишу підсумок…", "Writing summary…")).font(.system(size: TextSize.control)).foregroundStyle(Theme.secondary)
                }
                .padding(.bottom, 16)
            } else if item.summaryStale == true || (item.tldr == nil && item.summary != nil) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.lilac)
                    Text(item.summaryStale == true ? tr("Додано коментарі після підсумку", "Comments added after the summary") : tr("Можна отримати повніший підсумок", "A fuller summary is available"))
                        .font(.system(size: TextSize.control))
                    Spacer()
                    Button(tr("Оновити підсумок", "Update summary")) { state.summarize(item, userAsked: true) }.chipButton(active: true)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).fill(Theme.lilac.opacity(0.07)))
                .padding(.bottom, 16)
            }

            if let tldr = item.tldr {
                section(tr("Коротко", "In short"))
                Text(tldr)
                    .font(.system(size: TextSize.body))
                    .lineSpacing(5)
                    .textSelection(.enabled)
            } else if let points = item.summary, !points.isEmpty {
                section(tr("Підсумок", "Summary"))
                bullets(points)
            } else if !state.summarizing.contains(item.id) {
                emptySummary
            }

            if let decisions = item.decisions, !decisions.isEmpty {
                section(tr("Рішення", "Decisions"))
                bullets(decisions)
            }

            if let tasks = item.tasks, !tasks.isEmpty {
                section(tr("Задачі", "Tasks"))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(tasks.enumerated()), id: \.offset) { index, task in
                        Button { state.toggleTask(in: item, at: index) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: task.done ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundStyle(task.done ? Theme.ok : Theme.secondary)
                                Text(task.text)
                                    .font(.system(size: TextSize.body))
                                    .strikethrough(task.done, color: Theme.secondary)
                                    .foregroundStyle(task.done ? Theme.secondary : Theme.text)
                                    .multilineTextAlignment(.leading)
                                if let owner = task.owner {
                                    Text(Format.speaker(owner))
                                        .font(.system(size: TextSize.caption, weight: .medium))
                                        .foregroundStyle(Theme.meeting)
                                        .padding(.horizontal, 8)
                                        .frame(height: 18)
                                        .background(Capsule().fill(Theme.meeting.opacity(0.13)))
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            let marks = item.marks ?? []
            if !marks.isEmpty {
                section(tr("★ Важливі моменти · \(marks.count)", "★ Key moments · \(marks.count)"))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(marks.enumerated()), id: \.offset) { _, time in
                        card(
                            color: Theme.amber, header: "★ \(Format.clock(time))", body: nil,
                            quote: quote(at: time), segment: item.segmentIndex(at: time))
                    }
                }
            }

            let notes = item.notes ?? []
            if !notes.isEmpty {
                section(tr("✎ Коментарі · \(notes.count)", "✎ Comments · \(notes.count)"))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                        card(
                            color: Theme.lilac,
                            header: "✎ \(Format.clock(note.time)) · \(note.afterCall == true ? tr("додано після", "added after") : tr("під час дзвінка", "during the call"))",
                            body: note.text, quote: quote(at: note.time), segment: item.segmentIndex(at: note.time))
                    }
                }
            }

            if item.tldr != nil || item.summary != nil {
                HStack(spacing: 8) {
                    Text(tr("Створено на цьому Mac моделлю Apple", "Made on this Mac by Apple's model") + (marks.isEmpty && notes.isEmpty ? "" : tr(" · ★ і коментарі враховано", " · ★ and comments included")))
                    if !state.summarizing.contains(item.id) {
                        Button(tr("Оновити", "Update")) { state.summarize(item, userAsked: true) }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.secondary)
                            .underline()
                            .help(tr("Написати підсумок заново", "Write the summary again"))
                    }
                }
                .font(.system(size: TextSize.caption))
                .foregroundStyle(Theme.secondary.opacity(0.7))
                .padding(.top, 18)
            }
        }
    }

    @ViewBuilder private var emptySummary: some View {
        switch MeetingSummarizer.availability {
        case .available:
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Назва, коротко, рішення і задачі — за кілька секунд, прямо на цьому Mac.", "Title, summary, decisions and tasks in a few seconds, right on this Mac."))
                    .font(.system(size: TextSize.control))
                    .foregroundStyle(Theme.secondary)
                Button { state.summarize(item, userAsked: true) } label: {
                    Label(tr("Створити підсумок", "Create summary"), systemImage: "sparkles")
                }
                .chipButton(active: true)
            }
        case .unavailable(let reason):
            Text(reason).font(.system(size: TextSize.control)).foregroundStyle(Theme.secondary)
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).sectionLabel().padding(.top, 20).padding(.bottom, 8)
    }

    private func bullets(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, text in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(Theme.secondary.opacity(0.7)).frame(width: 5, height: 5)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                    Text(text).font(.system(size: TextSize.body)).foregroundStyle(Theme.tertiary).textSelection(.enabled)
                }
            }
        }
    }

    private func quote(at time: TimeInterval) -> String? {
        guard let index = item.segmentIndex(at: time), let segment = item.segments?[index] else { return nil }
        let text = segment.text.count > 140 ? String(segment.text.prefix(140)) + "…" : segment.text
        return "«\(text)» — \(Format.speaker(segment.speaker))"
    }

    private func card(color: Color, header: String, body: String?, quote: String?, segment: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(header).font(.system(size: TextSize.caption, weight: .semibold)).foregroundStyle(color)
            if let body { Text(body).font(.system(size: TextSize.control)).foregroundStyle(Theme.text).textSelection(.enabled) }
            if let quote { Text(quote).font(.system(size: TextSize.meta)).foregroundStyle(Theme.secondary) }
            if let segment {
                Button { open(segment) } label: {
                    Text(tr("Відкрити в розмові →", "Open in conversation →")).font(.system(size: TextSize.caption)).foregroundStyle(Theme.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).fill(color.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).strokeBorder(color.opacity(0.22), lineWidth: 1))
    }
}

/// The conversation in history: ★ lines carry an amber bar, comments sit under their
/// line, and hovering a line offers "＋" to comment on it after the call.
struct MeetingConversationView: View {
    @EnvironmentObject var state: AppState
    var item: Transcript
    @Binding var jumpTo: Int?
    @State private var hovered: Int?
    @State private var editing: Int?
    @State private var draft = ""
    @FocusState private var draftFocused: Bool

    var body: some View {
        let segments = item.segments ?? []
        let marksBySegment = Dictionary(grouping: item.marks ?? [], by: { item.segmentIndex(at: $0) ?? 0 })
        let notesBySegment = Dictionary(grouping: item.notes ?? [], by: { item.segmentIndex(at: $0.time) ?? 0 })
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                        let marks = marksBySegment[index] ?? []
                        let showName = index == 0 || segments[index - 1].speaker != segment.speaker
                        // One view per line (its comments included), so every row has one identity.
                        VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(showName ? Format.speaker(segment.speaker) : "")
                                .font(.system(size: TextSize.meta, weight: .semibold))
                                .foregroundStyle(segment.speaker == MeetingAssembler.me ? Theme.coralText : Theme.secondary)
                                .frame(width: 116, alignment: .leading)
                                .lineLimit(1)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(segment.text)
                                    .font(.system(size: TextSize.body))
                                    .lineSpacing(5)
                                    .foregroundStyle(Theme.text)
                                    .textSelection(.enabled)
                                if !marks.isEmpty {
                                    Text(marks.map { "★ \(Format.clock($0))" }.joined(separator: "  "))
                                        .font(.system(size: TextSize.caption, weight: .semibold))
                                        .foregroundStyle(Theme.amber)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                editing = index
                                draft = ""
                                draftFocused = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Theme.lilac)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(Theme.surface2))
                            }
                            .buttonStyle(.plain)
                            .opacity(hovered == index ? 1 : 0)
                            .help(tr("Додати коментар до цього рядка", "Comment on this line"))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                                .fill(marks.isEmpty ? (hovered == index ? Theme.surface1 : .clear) : Theme.amber.opacity(0.06)))
                        .overlay(alignment: .leading) {
                            if !marks.isEmpty { Rectangle().fill(Theme.amber).frame(width: 2).padding(.vertical, 4) }
                        }
                        .onHover { inside in hovered = inside ? index : (hovered == index ? nil : hovered) }

                        ForEach(Array((notesBySegment[index] ?? []).enumerated()), id: \.offset) { _, note in
                            commentCard(note)
                        }

                        if editing == index {
                            HStack(spacing: 8) {
                                Image(systemName: "square.and.pencil").font(.system(size: 11)).foregroundStyle(Theme.lilac)
                                TextField(tr("Коментар — Enter, щоб зберегти, Esc — скасувати", "Comment — Enter to save, Esc to cancel"), text: $draft)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: TextSize.control))
                                    .focused($draftFocused)
                                    .onSubmit {
                                        state.addComment(to: item, at: segment.end, text: draft)
                                        editing = nil
                                        draft = ""
                                    }
                                    .onExitCommand { editing = nil }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).fill(Theme.field))
                            .overlay(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).strokeBorder(Theme.lilac.opacity(0.5), lineWidth: 1))
                            .padding(.leading, 142)
                            .padding(.trailing, 10)
                        }
                        }
                        .id(index)
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
            .scrollEdgeFade()
            .onAppear { scroll(proxy) }
            .onChange(of: jumpTo) { _, _ in scroll(proxy) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let target = jumpTo else { return }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .center) }
            jumpTo = nil
        }
    }

    private func commentCard(_ note: MeetingNote) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("✎ \(Format.clock(note.time)) · \(note.afterCall == true ? tr("додано після", "added after") : tr("під час дзвінка", "during the call"))")
                    .font(.system(size: TextSize.caption, weight: .semibold))
                    .foregroundStyle(Theme.lilac.opacity(0.8))
                Text(note.text).font(.system(size: TextSize.control)).foregroundStyle(Theme.text).textSelection(.enabled)
            }
            Spacer()
            Button { state.removeComment(from: item, note) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.secondary)
            }
            .buttonStyle(.plain)
            .help(tr("Видалити коментар", "Delete comment"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            UnevenRoundedRectangle(bottomTrailingRadius: Radius.medium, topTrailingRadius: Radius.medium, style: .continuous)
                .fill(Theme.lilac.opacity(0.08)))
        .overlay(alignment: .leading) { Rectangle().fill(Theme.lilac).frame(width: 2) }
        .padding(.leading, 142)
        .padding(.trailing, 10)
        .padding(.bottom, 4)
    }
}

/// The conversation read like a script: the speaker in a narrow left column, what they
/// said beside it, with ★ marks and typed notes at their moments. A speaker's name shows
/// only when the speaker changes.
struct ConversationView: View {
    var entries: [ConversationEntry]
    var compact = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: compact ? 8 : 14) {
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                switch entry {
                case .segment(let segment):
                    let showName = !isSameSpeaker(index)
                    HStack(alignment: .firstTextBaseline, spacing: compact ? 10 : 16) {
                        Text(showName ? Format.speaker(segment.speaker) : "")
                            .font(.system(size: compact ? TextSize.caption : TextSize.meta, weight: .semibold))
                            .foregroundStyle(segment.speaker == MeetingAssembler.me ? Theme.coralText : Theme.secondary)
                            .frame(width: compact ? 104 : 116, alignment: .leading)
                            .lineLimit(1)
                        Text(segment.text)
                            .font(.system(size: compact ? TextSize.meta : TextSize.body))
                            .lineSpacing(compact ? 2 : 5)
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .mark(let time):
                    Label(tr("\(Format.clock(time)) — важливий момент", "\(Format.clock(time)) — key moment"), systemImage: "star.fill")
                        .font(.system(size: compact ? TextSize.caption : TextSize.control, weight: .medium))
                        .foregroundStyle(Theme.amber)
                case .note(let note):
                    Label("\(Format.clock(note.time)) — \(note.text)", systemImage: "square.and.pencil")
                        .font(.system(size: compact ? TextSize.caption : TextSize.control))
                        .foregroundStyle(Theme.lilac)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func isSameSpeaker(_ index: Int) -> Bool {
        guard index > 0, case .segment(let previous) = entries[index - 1],
            case .segment(let current) = entries[index]
        else { return false }
        return previous.speaker == current.speaker
    }
}

/// A tiny key hint inside a chip: "↩", "⌘C".
struct KeyHint: View {
    var label: String
    /// Drawn on the pearl main-action chip, which is light.
    var onPearl = false

    init(_ label: String, onPearl: Bool = false) {
        self.label = label
        self.onPearl = onPearl
    }

    var body: some View {
        Text(label)
            .font(.system(size: TextSize.caption, weight: .semibold))
            .foregroundStyle(onPearl ? Theme.pearlText.opacity(0.7) : Theme.secondary)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                    .fill(onPearl ? Color.black.opacity(0.08) : Theme.surface2))
    }
}

extension View {
    /// Scrolling text fades out at the top and bottom edges instead of being cut by a
    /// hard line, the same in every list and pane.
    func scrollEdgeFade(_ edge: CGFloat = 14) -> some View {
        // The first and last lines start outside the fade, not half-hidden under it.
        self.contentMargins(.vertical, edge, for: .scrollContent)
            .mask(
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: edge)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: edge)
            })
    }

    /// The pill used for filters and actions. `primary` is the pearl main action.
    func chip(active: Bool = false, primary: Bool = false) -> some View {
        self.font(.system(size: TextSize.meta, weight: primary ? .semibold : .medium))
            .foregroundStyle(primary ? Theme.pearlText : (active ? Theme.text : Theme.secondary))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background {
                if primary {
                    Capsule().fill(Theme.pearlGradient)
                } else {
                    Capsule().fill(active ? Theme.surface3 : Theme.surface1)
                }
            }
            .contentShape(Capsule())
    }

    func chipButton(active: Bool = false, primary: Bool = false) -> some View {
        self.buttonStyle(ChipButtonStyle(active: active, primary: primary))
    }
}

struct ChipButtonStyle: ButtonStyle {
    var active = false
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .chip(active: active, primary: primary)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
