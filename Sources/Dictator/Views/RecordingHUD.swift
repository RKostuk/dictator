import AppKit
import SwiftUI

extension AppState {
    /// Loudness of the last few buffers, so glow and bars follow the voice without
    /// flickering on every buffer.
    var voiceLevel: Double {
        let recent = levels.suffix(8)
        guard !recent.isEmpty else { return 0 }
        return Double(min(1, recent.reduce(0, +) / Float(recent.count) * 1.4))
    }

    /// What the indicator says once the text went out.
    var doneLabel: String {
        switch afterAction {
        case .pasteAndCopy, .pasteOnly: return tr("Вставлено", "Pasted")
        case .copyOnly: return tr("Скопійовано", "Copied")
        case .nothing: return tr("Збережено", "Saved")
        }
    }
}

/// Seven bars at the notch that follow the voice.
struct IslandVoiceBars: View {
    var level: Double
    var active: Bool
    var color: Color
    var height: CGFloat = 14

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let lv = active ? level : 0
            HStack(spacing: 2.5) {
                ForEach(0..<7, id: \.self) { k in
                    let wobble = 0.55 + 0.45 * abs(sin(t * 7 + Double(k) * 1.7))
                    let falloff = 1 - abs(Double(k) - 3) / 8
                    let v = min(1, lv * 1.25 * wobble * falloff)
                    Capsule()
                        .fill(color)
                        .frame(width: 2.5, height: 3 + (height - 3) * v)
                }
            }
            .frame(height: height)
            .animation(.easeOut(duration: 0.12), value: lv)
        }
    }
}

// MARK: - Overlay routing

/// Shows dictation and meetings in the island at the notch.
@MainActor
final class RecordingOverlay {
    private let island = IslandController()
    private var dictationVisible = false
    private var meetingInIsland = false

    func showDictation() {
        dictationVisible = true
        route()
    }

    func hideDictation() {
        dictationVisible = false
        route()
    }

    func meetingChanged(showInIsland: Bool) {
        meetingInIsland = showInIsland
        route()
    }

    private func route() {
        island.update(dictation: dictationVisible, meeting: meetingInIsland)
    }
}

// MARK: - Island at the notch

/// Where the island sits: the notch's size on a MacBook with one, or a small pill at
/// the top centre of the screen without.
final class IslandModel: ObservableObject {
    @Published var dictation = false
    @Published var meeting = false
    @Published var notchWidth: CGFloat = 0
    @Published var notchHeight: CGFloat = 32

    var visible: Bool { dictation || meeting }
}

@MainActor
final class IslandController {
    nonisolated static let panelSize = NSSize(width: 560, height: 430)
    private let model = IslandModel()
    private var hideTask: Task<Void, Never>?
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    private var expandObserver: Any?

    private lazy var panel: FloatingPanel = {
        let panel = FloatingPanel(size: Self.panelSize, acceptsKey: true) {
            IslandView().environmentObject(AppState.shared).environmentObject(self.model)
        }
        // Above the menu bar, so the island can grow out of the notch. It takes the
        // keyboard only when its note field is clicked, never just for showing up.
        panel.level = .statusBar
        panel.becomesKeyOnlyIfNeeded = true
        expandObserver = AppState.shared.$islandExpanded.sink { [weak self] expanded in
            DispatchQueue.main.async { self?.expandedChanged(expanded) }
        }
        return panel
    }()

    func update(dictation: Bool, meeting: Bool) {
        let wasVisible = model.visible
        if !wasVisible && (dictation || meeting) {
            hideTask?.cancel()
            position()
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            // Let the collapsed island draw once, then grow.
            DispatchQueue.main.async { [model] in
                withAnimation(.spring(response: 0.5, dampingFraction: 0.78)) {
                    model.dictation = dictation
                    model.meeting = meeting
                }
            }
            return
        }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.78)) {
            model.dictation = dictation
            model.meeting = meeting
        }
        if !model.visible {
            if AppState.shared.islandExpanded { AppState.shared.islandExpanded = false }
            hideTask?.cancel()
            hideTask = Task { [panel, model] in
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard !Task.isCancelled, !model.visible else { return }
                panel.orderOut(nil)
            }
        } else {
            hideTask?.cancel()
        }
    }

    /// While open: a click anywhere else or Esc closes the panel, and closing hands the
    /// keyboard back to the app that had it.
    private func expandedChanged(_ expanded: Bool) {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        clickMonitor = nil
        keyMonitor = nil
        if expanded {
            // A meeting panel opens with the cursor in its note field: take the keyboard
            // (the panel never activates the app, so the call app stays in front).
            if model.meeting && !model.dictation && AppState.shared.meetingPhase == .recording {
                panel.makeKey()
            }
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
                MainActor.assumeIsolated { AppState.shared.islandExpanded = false }
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53 else { return event }
                MainActor.assumeIsolated { AppState.shared.islandExpanded = false }
                return nil
            }
        } else if panel.isKeyWindow {
            panel.orderOut(nil)
            if model.visible { panel.orderFrontRegardless() }
        }
    }

    private func position() {
        // The screen being worked on (where the mouse is): its notch if it has one,
        // otherwise a pill at the top centre.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.notchWidth = max(0, screen.frame.width - left.width - right.width)
            model.notchHeight = top
        } else {
            model.notchWidth = 0
            model.notchHeight = max(24, NSStatusBar.system.thickness + 2)
        }
        panel.setFrameOrigin(
            NSPoint(x: screen.frame.midX - Self.panelSize.width / 2, y: screen.frame.maxY - Self.panelSize.height))
    }
}

struct IslandView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var model: IslandModel
    /// The glow follows the voice: the island alone re-renders with each level tick.
    @ObservedObject private var meters = AppState.shared.meters

    private let side: CGFloat = 86

    enum Mode { case hidden, dictation, meeting }

    private var mode: Mode {
        if model.dictation && (state.phase != .idle || state.hudDone) { return .dictation }
        if model.meeting { return .meeting }
        return .hidden
    }

    private var expanded: Bool {
        guard state.islandExpanded else { return false }
        switch mode {
        case .dictation: return state.phase.isLive
        case .meeting: return state.meetingPhase == .recording
        case .hidden: return false
        }
    }

    private var accent: Color { mode == .meeting ? Theme.meeting : Theme.coral }

    private var paused: Bool {
        mode == .meeting ? state.meetingPaused : (mode == .dictation && state.dictationPaused)
    }

    private var width: CGFloat {
        if expanded { return max(470, model.notchWidth + side * 2) }
        return mode == .hidden ? max(model.notchWidth, 60) : model.notchWidth + side * 2
    }

    private var height: CGFloat {
        if expanded { return model.notchHeight + (mode == .meeting ? 330 : 300) }
        return model.notchHeight
    }

    private var glow: Double {
        guard mode == .dictation, state.phase.isLive, state.micReady, !paused else { return 0 }
        return 0.1 + 0.4 * state.voiceLevel
    }

    var body: some View {
        let radius: CGFloat = expanded ? 26 : 12
        // Without a notch there is nothing to grow out of: the top corners round too and
        // the pill hangs just under the top edge.
        let topRadius: CGFloat = model.notchWidth == 0 ? radius : 0
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: topRadius, bottomLeadingRadius: radius, bottomTrailingRadius: radius,
            topTrailingRadius: topRadius, style: .continuous)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                shape.fill(Color.black)
                    .shadow(color: accent.opacity(glow), radius: 10 + 20 * state.voiceLevel, y: 4)
                VStack(spacing: 0) {
                    topBar
                    if expanded {
                        Group {
                            if mode == .meeting { MeetingIslandPanel() } else { DictationIslandPanel() }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                        .padding(.bottom, 14)
                        .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.15)))
                    }
                }
            }
            .frame(width: width, height: height)
            .clipShape(shape)
            .contentShape(shape)
            .opacity(mode == .hidden && model.notchWidth == 0 ? 0 : 1)
            .padding(.top, model.notchWidth == 0 ? 4 : 0)
            Spacer(minLength: 0)
        }
        .frame(width: IslandController.panelSize.width, height: IslandController.panelSize.height, alignment: .top)
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: mode)
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: expanded)
        .preferredColorScheme(.dark)
    }

    /// The strip at the notch: what is going on to the left, time and stop to the right.
    /// A click on it (not on stop) opens or closes the panel.
    private var topBar: some View {
        HStack(spacing: 0) {
            leading.frame(width: side, alignment: .center)
            Spacer(minLength: model.notchWidth)
            trailing.frame(width: side, alignment: .center)
        }
        .frame(height: model.notchHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            guard mode != .hidden else { return }
            state.islandExpanded.toggle()
        }
        .opacity(mode == .hidden ? 0 : 1)
        .help(expanded ? tr("Згорнути", "Collapse") : tr("Відкрити панель", "Open panel"))
    }

    @ViewBuilder private var leading: some View {
        switch mode {
        case .hidden:
            EmptyView()
        case .meeting:
            HStack(spacing: 5) {
                if state.meetingPhase == .processing {
                    ProgressView().controlSize(.mini)
                } else if state.meetingPaused {
                    Image(systemName: "pause.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.amber)
                } else {
                    Circle().fill(Theme.meeting).frame(width: 7, height: 7)
                }
                Text(state.meetingPaused ? tr("Пауза", "Paused") : tr("Мітинг", "Meeting"))
                    .font(.system(size: TextSize.caption, weight: .semibold))
                    .foregroundStyle(state.meetingPaused ? Theme.amber : Theme.meeting)
                if state.meetingMicMuted {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.amber)
                        .help(tr("Ваш мікрофон вимкнено", "Your microphone is muted"))
                }
            }
        case .dictation:
            if state.hudDone {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.ok)
            } else if state.phase == .transcribing || !state.micReady {
                ProgressView().controlSize(.mini).tint(state.phase == .transcribing ? .white : accent)
            } else if state.dictationPaused {
                HStack(spacing: 5) {
                    Image(systemName: "pause.fill").font(.system(size: 9, weight: .bold))
                    Text(tr("Пауза", "Paused")).font(.system(size: TextSize.caption, weight: .semibold))
                }
                .foregroundStyle(Theme.amber)
            } else {
                HStack(spacing: 6) {
                    Circle().fill(accent).frame(width: 7, height: 7)
                    IslandVoiceBars(level: state.voiceLevel, active: state.phase.isLive, color: accent)
                }
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        Group {
            switch mode {
            case .hidden:
                EmptyView()
            case .meeting:
                HStack(spacing: 6) {
                    MetersReader { meters in
                        Text(state.meetingPhase == .processing ? tr("обробка", "processing") : Format.clock(meters.meetingElapsed))
                            .font(.system(size: TextSize.meta, weight: .semibold).monospacedDigit())
                            .foregroundStyle(state.meetingPaused ? Theme.amber : .white)
                    }
                    if state.meetingPhase == .recording {
                        IslandStopButton(color: Theme.meeting, help: tr("Зупинити мітинг", "Stop meeting")) { state.toggleMeeting() }
                    }
                }
            case .dictation:
                if state.hudDone {
                    Text(state.doneLabel).font(.system(size: TextSize.caption, weight: .medium)).foregroundStyle(Theme.tertiary)
                } else if state.phase == .transcribing {
                    Text(tr("Розпізнаю", "Transcribing")).font(.system(size: TextSize.caption, weight: .medium)).foregroundStyle(Theme.tertiary)
                } else if !state.micReady {
                    Text(tr("мікрофон…", "mic…")).font(.system(size: TextSize.caption, weight: .medium)).foregroundStyle(Theme.secondary)
                } else {
                    HStack(spacing: 6) {
                        MetersReader { meters in
                            Text(Format.clock(meters.elapsed))
                                .font(.system(size: TextSize.meta, weight: .semibold).monospacedDigit())
                                .foregroundStyle(state.dictationPaused ? Theme.amber : .white)
                        }
                        IslandStopButton(color: accent, help: tr("Зупинити запис", "Stop recording")) { state.hudStopTapped() }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - Island panels

/// A square-ish action in the open island: icon over a short label.
struct IslandActionButton: View {
    var symbol: String
    var title: String
    var tint: Color = Theme.tertiary
    var fill: Color = Theme.surface2
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                Text(title).font(.system(size: TextSize.caption, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                    .fill(fill)
                    .brightness(hovering ? 0.06 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A thin loudness bar for one side of the call.
struct IslandMeter: View {
    var label: String
    var level: Double
    var color: Color

    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: TextSize.caption)).foregroundStyle(Theme.secondary)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surface3)
                Capsule().fill(color).frame(width: 46 * min(1, max(0.04, level)))
            }
            .frame(width: 46, height: 4)
            .animation(.easeOut(duration: 0.12), value: level)
        }
    }
}

struct MeetingIslandPanel: View {
    @EnvironmentObject var state: AppState
    @State private var note = ""
    @State private var marked = false
    @FocusState private var noteFocused: Bool

    private var entries: [ConversationEntry] {
        Transcript.merge(segments: state.meetingLive, marks: state.meetingMarks, notes: state.meetingNotes)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                MetersReader { meters in
                    IslandMeter(label: tr("Я", "Me"), level: state.meetingMicMuted ? 0 : meters.meetingLevels.mic, color: Theme.coral)
                    IslandMeter(label: tr("Співрозмовники", "Others"), level: meters.meetingLevels.system, color: Theme.meeting)
                }
                Spacer()
                Text(state.meetingPaused ? tr("на паузі", "paused") : tr("наживо · ~12 с затримки", "live · ~12 s delay"))
                    .font(.system(size: TextSize.caption))
                    .foregroundStyle(state.meetingPaused ? Theme.amber : Theme.secondary)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if entries.isEmpty {
                            Text(tr("Текст розмови з’явиться тут за кілька секунд.", "The conversation will appear here in a few seconds."))
                                .font(.system(size: TextSize.meta))
                                .foregroundStyle(Theme.secondary)
                        } else {
                            ConversationView(entries: entries, compact: true)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .scrollIndicators(.never)
                .background(RoundedRectangle(cornerRadius: Radius.large, style: .continuous).fill(Theme.well))
                .onChange(of: entries.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("end", anchor: .bottom) }
                }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            }

            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                TextField(tr("Пишіть нотатку — Enter, щоб додати", "Type a note — Enter to add"), text: $note)
                    .textFieldStyle(.plain)
                    .font(.system(size: TextSize.meta))
                    .focused($noteFocused)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { noteFocused = true }
                    }
                    .onSubmit {
                        state.addMeetingNote(note)
                        note = ""
                    }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).fill(Theme.field))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                    .strokeBorder(Theme.meeting.opacity(noteFocused ? 0.7 : 0), lineWidth: 1))

            HStack(spacing: 6) {
                IslandActionButton(
                    symbol: state.meetingMicMuted ? "mic.slash.fill" : "mic.fill",
                    title: state.meetingMicMuted ? tr("Мікрофон вимк.", "Mic off") : tr("Мій мікрофон", "My mic"),
                    tint: state.meetingMicMuted ? Theme.amber : Theme.tertiary,
                    fill: state.meetingMicMuted ? Theme.amber.opacity(0.16) : Theme.surface2
                ) { state.toggleMeetingMute() }
                IslandActionButton(
                    symbol: state.meetingPaused ? "play.fill" : "pause.fill",
                    title: state.meetingPaused ? tr("Продовжити", "Resume") : tr("Пауза", "Pause"),
                    tint: state.meetingPaused ? Theme.amber : Theme.tertiary,
                    fill: state.meetingPaused ? Theme.amber.opacity(0.16) : Theme.surface2
                ) { state.toggleMeetingPause() }
                IslandActionButton(
                    symbol: marked ? "star.fill" : "star", title: tr("Позначити", "Mark"),
                    tint: marked ? Theme.amber : Theme.tertiary
                ) {
                    state.markMeetingMoment()
                    marked = true
                    Task {
                        try? await Task.sleep(nanoseconds: 900_000_000)
                        marked = false
                    }
                }
                IslandActionButton(
                    symbol: "stop.fill", title: tr("Зупинити", "Stop"), tint: Theme.meeting,
                    fill: Theme.meeting.opacity(0.16)
                ) { state.toggleMeeting() }
            }
        }
    }
}

struct DictationIslandPanel: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if state.liveText.isEmpty {
                            Text(state.dictationPaused ? tr("На паузі", "Paused") : tr("Слухаю…", "Listening…"))
                                .font(.system(size: TextSize.body))
                                .foregroundStyle(Theme.secondary)
                        } else {
                            LiveWordsText(text: state.liveText, size: TextSize.body, weight: .regular, lineHeight: 21, dim: 0.45)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(12)
                }
                .scrollIndicators(.never)
                .background(RoundedRectangle(cornerRadius: Radius.large, style: .continuous).fill(Theme.well))
                .onChange(of: state.liveText) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }

            HStack(spacing: 6) {
                IslandActionButton(symbol: "xmark", title: tr("Скасувати", "Cancel")) { state.cancelDictation() }
                IslandActionButton(
                    symbol: state.dictationPaused ? "play.fill" : "pause.fill",
                    title: state.dictationPaused ? tr("Продовжити", "Resume") : tr("Пауза", "Pause"),
                    tint: state.dictationPaused ? Theme.amber : Theme.tertiary,
                    fill: state.dictationPaused ? Theme.amber.opacity(0.16) : Theme.surface2
                ) { state.toggleDictationPause() }
                IslandActionButton(
                    symbol: "return", title: tr("Готово", "Done"), tint: Theme.coral,
                    fill: Theme.coral.opacity(0.16)
                ) {
                    state.islandExpanded = false
                    state.hudStopTapped()
                }
            }

            let recent = Array(state.history.filter { !$0.isFailed }.prefix(3))
            if !recent.isEmpty {
                Text(tr("Останні · клік — вставити", "Recent · click to paste"))
                    .sectionLabel()
                ForEach(recent) { item in
                    Button {
                        state.islandExpanded = false
                        state.pasteFromMenu(item)
                    } label: {
                        HStack {
                            Text(item.heading).font(.system(size: TextSize.meta)).lineLimit(1).foregroundStyle(Theme.text)
                            Spacer()
                            Text(Format.time(item.date)).font(.system(size: TextSize.caption).monospacedDigit())
                                .foregroundStyle(Theme.secondary)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Theme.surface1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// The only way to stop from the island: a small explicit stop button, so a stray
/// click near the notch (where the menu bar is) never ends a recording.
struct IslandStopButton: View {
    var color: Color
    var help: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Color.white.opacity(hovering ? 0.22 : 0.12))
                RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(color).frame(width: 6, height: 6)
            }
            .frame(width: 18, height: 18)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
