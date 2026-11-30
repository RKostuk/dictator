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
    }
}

// MARK: - Top bar

/// Record and History in the middle of the title bar, settings at the right: the
/// window's own controls, without a sidebar taking a fifth of the width.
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
                    Button(tr("Дозволити вставку", "Allow pasting")) { state.requestAccessibility() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.coralText)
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
        // Room for the traffic lights on the left; the bar is the title bar.
        .padding(.leading, 78)
        .padding(.trailing, 4)
        // Tabs up beside the traffic lights, with air between them and the content below.
        .padding(.top, 3)
        .frame(height: 54, alignment: .top)
    }
}

/// The settings window: the same backdrop as the main one.
struct SettingsWindowView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ZStack(alignment: .top) {
            AmbientBackground(recording: false)
            SettingsView()
                .environment(\.settingsTextSize, 15)
            if let toast = state.toast {
                ToastView(text: toast).padding(.top, 16)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: state.toast)
        .foregroundStyle(Theme.text)
        .id(state.uiLanguage)
    }
}

// MARK: - Record

struct RecordView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    if !state.phase.isLive { state.mode = state.mode == .tap ? .hold : .tap }
                } label: {
                    Label(state.mode.title, systemImage: state.mode.symbol)
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(GlassButtonStyle(compact: true))
                .help(tr("Режим запису", "Recording mode"))
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 52)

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

            Spacer(minLength: 24)
        }
    }

    @ViewBuilder private var stage: some View {
        if state.phase.isLive {
            VStack(spacing: 14) {
                MetersReader { RecordingClockPill(elapsed: $0.elapsed) }

                Group {
                    if state.liveText.isEmpty {
                        Text(state.micReady ? tr("Слухаю…", "Listening…") : tr("Вмикаю мікрофон…", "Turning on the mic…"))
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
                Text(tr("Розпізнаю…", "Transcribing…")).font(.system(size: 15)).foregroundStyle(Theme.secondary)
            }
        } else if let last = state.lastTranscript {
            TranscriptCardView(transcript: last, onCopy: { state.copy(last) }, onShare: nil)
                .frame(maxWidth: 680)
        } else {
            VStack(spacing: 10) {
                Text(state.hintTitle)
                    .font(.system(size: 34, weight: .semibold))
                    .tracking(-0.5)
                Text(tr("Текст з’являтиметься тут, поки ви говорите.", "Text will appear here as you speak."))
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
                Text(tr("Або", "Or"))
                ShortcutView(shortcut: state.shortcut(.dictation))
                Text(tr("у будь-якій програмі", "in any app"))
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.secondary)
        }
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
        Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 28)
    }

    private func cell(_ value: String, _ label: String, accent: Bool = false) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                .foregroundStyle(accent ? Theme.coralText : Theme.text)
            Text(label)
                .font(.system(size: 11))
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
                Text(tr("Тут з’являтимуться ваші записи", "Your recordings will show up here")).font(.system(size: 17, weight: .semibold))
                HStack(spacing: 6) {
                    Text(tr("Натисніть", "Press"))
                    ShortcutView(shortcut: state.shortcut(.dictation))
                    Text(tr("і говоріть у будь-якій програмі", "and speak in any app"))
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                list
                    .frame(width: 280)
                Rectangle().fill(Color.white.opacity(0.07)).frame(width: 1)
                Group {
                    if let item = selected {
                        HistoryDetailView(item: item)
                            .id(item.id)
                    } else {
                        Text(tr("Нічого не знайдено", "Nothing found"))
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: 0x0F1116, opacity: 0.55)))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                    .font(.system(size: 13))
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
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.06)))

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
                    state.pasteFromMenu(item)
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

/// One line of the history list: time and length above, the text (or meeting title) below.
struct HistoryListRow: View {
    @EnvironmentObject var state: AppState
    var item: Transcript
    var selected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if item.isMeeting { MeetingBadge() }
                    Text("\(Format.time(item.date)) · \(item.isMeeting ? Format.length(item.duration) : Format.clock(item.duration))")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(item.isFailed ? Theme.coralText : Theme.secondary.opacity(0.8))
                }
                Text(item.isFailed ? tr("\(item.preview) · Повторити", "\(item.preview) · Retry") : item.heading)
                    .font(.system(size: 13))
                    .foregroundStyle(item.isFailed ? Theme.coralText : Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if hovering && !item.isFailed {
                Button { state.copy(item) } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(tr("Скопіювати", "Copy"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? Color.white.opacity(0.09) : (hovering ? Color.white.opacity(0.04) : .clear)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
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
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Theme.secondary)
    }

    private var dictation: some View {
        VStack(alignment: .leading, spacing: 16) {
            meta
            ScrollView {
                Text(item.text)
                    .font(.system(size: 17))
                    .lineSpacing(9)
                    .textSelection(.enabled)
                    .frame(maxWidth: 580, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .scrollEdgeFade()
            HStack(spacing: 8) {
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
                .font(.system(size: 24, weight: .semibold))
                .tracking(-0.3)
                .padding(.top, 10)
                .textSelection(.enabled)
            Text("\(Format.day(item.date)), \(Format.time(item.date)) · \(Format.length(item.duration)) · \(item.speakers.map(Format.speaker).joined(separator: ", "))")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Theme.secondary)
                .padding(.top, 6)

            HStack(spacing: 6) {
                Button { tab = .summary } label: { Text(tr("Підсумок", "Summary")) }.chipButton(active: current == .summary)
                Button { tab = .conversation } label: {
                    HStack(spacing: 5) {
                        Text(tr("Розмова", "Conversation"))
                        let extras = (item.marks?.count ?? 0) + (item.notes?.count ?? 0)
                        if extras > 0 { Text("\(extras)").foregroundStyle(Color(hex: 0xFFCF6B)) }
                    }
                }
                .chipButton(active: current == .conversation)
                Spacer()
                if !item.isFailed {
                    let busy = state.summarizing.contains(item.id)
                    Button {
                        tab = .summary
                        state.summarize(item, userAsked: true)
                    } label: {
                        HStack(spacing: 6) {
                            if busy {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .semibold))
                            }
                            Text(hasSummary ? tr("Перегенерувати", "Regenerate") : tr("Підсумувати", "Summarize"))
                        }
                    }
                    .chipButton(active: true)
                    .disabled(busy)
                    .help(tr("Написати підсумок заново", "Write the summary again"))
                }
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
    private let amber = Color(hex: 0xFFCF6B)
    private let lilac = Color(hex: 0xC9D3FF)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.summarizing.contains(item.id) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(tr("Пишу підсумок…", "Writing summary…")).font(.system(size: 14)).foregroundStyle(Theme.secondary)
                }
                .padding(.bottom, 16)
            } else if item.summaryStale == true || (item.tldr == nil && item.summary != nil) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(lilac)
                    Text(item.summaryStale == true ? tr("Додано коментарі після підсумку", "Comments added after the summary") : tr("Можна отримати повніший підсумок", "A fuller summary is available"))
                        .font(.system(size: 13))
                    Spacer()
                    Button(tr("Оновити підсумок", "Update summary")) { state.summarize(item, userAsked: true) }.chipButton(active: true)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(lilac.opacity(0.07)))
                .padding(.bottom, 16)
            }

            if let tldr = item.tldr {
                section(tr("Коротко", "In short"))
                Text(tldr)
                    .font(.system(size: 15))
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
                                    .foregroundStyle(task.done ? HUDStyle.done : Theme.secondary)
                                Text(task.text)
                                    .font(.system(size: 14))
                                    .strikethrough(task.done, color: Theme.secondary)
                                    .foregroundStyle(task.done ? Theme.secondary : Theme.text)
                                    .multilineTextAlignment(.leading)
                                if let owner = task.owner {
                                    Text(Format.speaker(owner))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(HUDStyle.meeting)
                                        .padding(.horizontal, 8)
                                        .frame(height: 18)
                                        .background(Capsule().fill(HUDStyle.meeting.opacity(0.13)))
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
                            color: amber, header: "★ \(Format.clock(time))", body: nil,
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
                            color: lilac,
                            header: "✎ \(Format.clock(note.time)) · \(note.afterCall == true ? tr("додано після", "added after") : tr("під час дзвінка", "during the call"))",
                            body: note.text, quote: quote(at: note.time), segment: item.segmentIndex(at: note.time))
                    }
                }
            }

            if item.tldr != nil || item.summary != nil {
                HStack(spacing: 8) {
                    Text(tr("Створено на цьому Mac моделлю Apple", "Made on this Mac by Apple's model") + (marks.isEmpty && notes.isEmpty ? "" : tr(" · ★ і коментарі враховано", " · ★ and comments included")))
                    if !state.summarizing.contains(item.id) {
                        Button(tr("Оновити", "Update")) { state.summarize(item) }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.secondary)
                            .underline()
                            .help(tr("Написати підсумок заново", "Write the summary again"))
                    }
                }
                .font(.system(size: 11))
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
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.secondary)
                Button { state.summarize(item) } label: {
                    Label(tr("Створити підсумок", "Create summary"), systemImage: "sparkles")
                }
                .chipButton(active: true)
            }
        case .unavailable(let reason):
            Text(reason).font(.system(size: 14)).foregroundStyle(Theme.secondary)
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
                    Text(text).font(.system(size: 14)).foregroundStyle(Theme.tertiary).textSelection(.enabled)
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
            Text(header).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            if let body { Text(body).font(.system(size: 13.5)).foregroundStyle(Theme.text).textSelection(.enabled) }
            if let quote { Text(quote).font(.system(size: 12.5)).foregroundStyle(Theme.secondary) }
            if let segment {
                Button { open(segment) } label: {
                    Text(tr("Відкрити в розмові →", "Open in conversation →")).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(color.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(color.opacity(0.22), lineWidth: 1))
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
    private let amber = Color(hex: 0xFFCF6B)
    private let lilac = Color(hex: 0xC9D3FF)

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
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(segment.speaker == MeetingAssembler.me ? Theme.coralText : Theme.secondary)
                                .frame(width: 116, alignment: .leading)
                                .lineLimit(1)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(segment.text)
                                    .font(.system(size: 15))
                                    .lineSpacing(5)
                                    .foregroundStyle(Theme.text)
                                    .textSelection(.enabled)
                                if !marks.isEmpty {
                                    Text(marks.map { "★ \(Format.clock($0))" }.joined(separator: "  "))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(amber)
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
                                    .foregroundStyle(lilac)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                            .opacity(hovered == index ? 1 : 0)
                            .help(tr("Додати коментар до цього рядка", "Comment on this line"))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(marks.isEmpty ? (hovered == index ? Color.white.opacity(0.04) : .clear) : amber.opacity(0.06)))
                        .overlay(alignment: .leading) {
                            if !marks.isEmpty { Rectangle().fill(amber).frame(width: 2).padding(.vertical, 4) }
                        }
                        .onHover { inside in hovered = inside ? index : (hovered == index ? nil : hovered) }

                        ForEach(Array((notesBySegment[index] ?? []).enumerated()), id: \.offset) { _, note in
                            commentCard(note)
                        }

                        if editing == index {
                            HStack(spacing: 8) {
                                Image(systemName: "square.and.pencil").font(.system(size: 11)).foregroundStyle(lilac)
                                TextField(tr("Коментар — Enter, щоб зберегти, Esc — скасувати", "Comment — Enter to save, Esc to cancel"), text: $draft)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 13))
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
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(hex: 0x16181E)))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(lilac.opacity(0.5), lineWidth: 1))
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
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(lilac.opacity(0.8))
                Text(note.text).font(.system(size: 13)).foregroundStyle(Color(hex: 0xE2E6FF)).textSelection(.enabled)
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
            UnevenRoundedRectangle(bottomTrailingRadius: 9, topTrailingRadius: 9, style: .continuous)
                .fill(lilac.opacity(0.08)))
        .overlay(alignment: .leading) { Rectangle().fill(lilac).frame(width: 2) }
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
                            .font(.system(size: compact ? 11 : 12, weight: .semibold))
                            .foregroundStyle(segment.speaker == MeetingAssembler.me ? Theme.coralText : Theme.secondary)
                            .frame(width: compact ? 104 : 116, alignment: .leading)
                            .lineLimit(1)
                        Text(segment.text)
                            .font(.system(size: compact ? 12.5 : 15))
                            .lineSpacing(compact ? 2 : 5)
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .mark(let time):
                    Label(tr("\(Format.clock(time)) — важливий момент", "\(Format.clock(time)) — key moment"), systemImage: "star.fill")
                        .font(.system(size: compact ? 11.5 : 13, weight: .medium))
                        .foregroundStyle(Color(hex: 0xFFCF6B))
                case .note(let note):
                    Label("\(Format.clock(note.time)) — \(note.text)", systemImage: "square.and.pencil")
                        .font(.system(size: compact ? 11.5 : 13))
                        .foregroundStyle(Color(hex: 0xC9D3FF))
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
    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.08)))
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

    /// The quiet pill used for filters, tabs and actions.
    func chip(active: Bool = false) -> some View {
        self.font(.system(size: 12, weight: .medium))
            .foregroundStyle(active ? Theme.text : Theme.secondary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(active ? 0.13 : 0.05)))
            .contentShape(Capsule())
    }

    func chipButton(active: Bool = false) -> some View {
        self.buttonStyle(ChipButtonStyle(active: active))
    }
}

struct ChipButtonStyle: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .chip(active: active)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
