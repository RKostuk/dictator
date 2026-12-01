import AVFoundation
import AppKit
import FluidAudio
import SwiftUI

/// Values that change many times a second. Only the views that show them watch this.
@MainActor
final class LiveMeters: ObservableObject {
    @Published var levels: [Float] = Array(repeating: 0, count: 36)
    @Published var elapsed: TimeInterval = 0
    @Published var meetingElapsed: TimeInterval = 0
    @Published var meetingLevels: (mic: Double, system: Double) = (0, 0)
}

/// The single source of truth: settings, recording, model status and history.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    // MARK: UI state
    @Published var section: SidebarItem = .record
    @Published var phase: RecordingPhase = .idle
    @Published var liveText = ""
    @Published var lastTranscript: Transcript?
    /// Meters and clocks live in `meters`: they tick many times a second, and publishing
    /// them here re-rendered every view that watches AppState — history, settings, the menu.
    let meters = LiveMeters()
    var levels: [Float] {
        get { meters.levels }
        set { meters.levels = newValue }
    }
    var elapsed: TimeInterval {
        get { meters.elapsed }
        set { if Int(newValue) != Int(meters.elapsed) || newValue == 0 { meters.elapsed = newValue } }
    }
    /// The microphone is actually delivering audio. Waking a device can take seconds;
    /// until then the UI says it is connecting, so nobody talks into the void.
    @Published var micReady = false
    @Published var toast: Toast?
    @Published var selectedHistoryID: UUID?

    // MARK: Meeting
    @Published var meetingPhase: MeetingPhase = .idle
    var meetingElapsed: TimeInterval {
        get { meters.meetingElapsed }
        set { meters.meetingElapsed = newValue }
    }
    @Published var meetingPaused = false
    @Published var meetingMicMuted = false
    /// What has been said so far, transcribed in the background every few seconds.
    @Published var meetingLive: [SpeakerSegment] = []
    @Published var meetingMarks: [TimeInterval] = []
    @Published var meetingNotes: [MeetingNote] = []
    /// Loudness of each side for the island's meters.
    var meetingLevels: (mic: Double, system: Double) {
        get { meters.meetingLevels }
        set { meters.meetingLevels = newValue }
    }
    /// The island opened into its panel.
    @Published var islandExpanded = false
    @Published var dictationPaused = false

    // MARK: Model & permissions
    @Published var modelStatus: ModelStatus = .notDownloaded
    @Published var microphoneGranted = Permissions.microphoneGranted
    @Published var accessibilityGranted = Permissions.accessibilityGranted

    // MARK: History
    @Published var history: [Transcript] = []
    /// Failed recordings being transcribed again right now.
    @Published var retrying: Set<UUID> = []
    /// Meetings whose title and key points are being written right now.
    @Published var summarizing: Set<UUID> = []

    // MARK: Settings (persisted)
    @Published var onboarded: Bool { didSet { defaults.set(onboarded, forKey: Keys.onboarded) } }
    @Published var mode: RecordMode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode) } }
    @Published var afterAction: AfterAction { didSet { defaults.set(afterAction.rawValue, forKey: Keys.action) } }
    @Published var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: Keys.menuBar) } }
    @Published var autoStop: Bool { didSet { defaults.set(autoStop, forKey: Keys.autoStop) } }
    @Published var soundEnabled: Bool { didSet { defaults.set(soundEnabled, forKey: Keys.sound) } }
    @Published var punctuation: Bool { didSet { defaults.set(punctuation, forKey: Keys.punctuation) } }
    @Published var languageCode: String { didSet { defaults.set(languageCode, forKey: Keys.language) } }
    /// The interface language; "system" follows the Mac. Strings read `Lang.current`, so
    /// it is updated first and the views are rebuilt with the new language.
    @Published var uiLanguage: UILanguage {
        didSet {
            Lang.current = uiLanguage.resolved
            defaults.set(uiLanguage.rawValue, forKey: UILanguage.defaultsKey)
        }
    }
    /// `AudioDevices.automatic` or a device UID.
    @Published var microphoneUID: String { didSet { defaults.set(microphoneUID, forKey: Keys.microphone) } }
    @Published var microphones: [AudioInputDevice] = []
    /// Lets the bundled `dictator-mcp` server answer agents. It reads this same key
    /// from the app's preferences, so turning it off cuts agents off at once.
    @Published var mcpEnabled: Bool { didSet { defaults.set(mcpEnabled, forKey: Keys.mcp) } }

    @Published var meetingSummaries: Bool { didSet { defaults.set(meetingSummaries, forKey: Keys.summaries) } }
    /// The system-wide keys, one per action; changed in settings.
    @Published private(set) var shortcuts: [HotkeyAction: Shortcut] {
        didSet {
            hotkeys.shortcuts = shortcuts
            let stored = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })
            if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Keys.shortcuts) }
        }
    }
    /// The text just went out: the indicator shows a check for a moment before leaving.
    @Published var hudDone = false

    private enum Keys {
        static let onboarded = "onboarded"
        static let mode = "recordMode"
        static let action = "afterAction"
        static let menuBar = "showInMenuBar"
        static let autoStop = "autoStop"
        static let sound = "sound"
        static let punctuation = "punctuation"
        static let language = "language"
        static let microphone = "microphone"
        static let mcp = "mcpEnabled"
        static let summaries = "meetingSummaries"
        static let shortcuts = "shortcuts"
    }

    private let defaults = UserDefaults.standard
    private let recorder = AudioRecorder()
    private let transcriber = Transcriber()
    private let hotkeys = HotkeyMonitor()
    private lazy var overlay = RecordingOverlay()
    private lazy var picker = QuickPickerController()

    private var source: RecordingSource = .window
    private var startedAt = Date()
    private var clockTimer: Timer?
    private var liveTask: Task<Void, Never>?
    private var holdStartTask: Task<Void, Never>?
    private var heardVoice = false
    private var lastVoiceAt = Date()
    private var toastTask: Task<Void, Never>?
    private var started = false

    private let meetingRecorder = MeetingRecorder()
    private let speakerSplitter = SpeakerSplitter()
    private let summarizer = MeetingSummarizer()
    private var meetingTimer: Timer?
    private var meetingStartedAt = Date()
    private var meetingPausedTotal: TimeInterval = 0
    private var meetingPausedAt: Date?
    private var meetingLiveTask: Task<Void, Never>?
    private var dictationPausedTotal: TimeInterval = 0
    private var dictationPausedAt: Date?

    /// Path of the MCP server inside this very app bundle, for agent configs.
    var mcpServerPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/dictator-mcp").path
    }

    private init() {
        defaults.register(defaults: [
            Keys.mode: RecordMode.tap.rawValue,
            Keys.action: AfterAction.pasteAndCopy.rawValue,
            Keys.menuBar: true,
            // Off by default: stopping on a pause surprised people mid-thought.
            Keys.autoStop: false,
            Keys.sound: false,
            Keys.punctuation: true,
            Keys.language: "auto",
            Keys.microphone: AudioDevices.automatic,
            Keys.summaries: true,
        ])
        onboarded = defaults.bool(forKey: Keys.onboarded)
        mode = RecordMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .tap
        afterAction = AfterAction(rawValue: defaults.string(forKey: Keys.action) ?? "") ?? .pasteAndCopy
        showInMenuBar = defaults.bool(forKey: Keys.menuBar)
        autoStop = defaults.bool(forKey: Keys.autoStop)
        soundEnabled = defaults.bool(forKey: Keys.sound)
        punctuation = defaults.bool(forKey: Keys.punctuation)
        languageCode = defaults.string(forKey: Keys.language) ?? "auto"
        uiLanguage = UILanguage.stored
        microphoneUID = defaults.string(forKey: Keys.microphone) ?? AudioDevices.automatic
        mcpEnabled = defaults.bool(forKey: Keys.mcp)
        meetingSummaries = defaults.bool(forKey: Keys.summaries)
        var keys = Dictionary(uniqueKeysWithValues: HotkeyAction.allCases.map { ($0, $0.defaultShortcut) })
        if let data = defaults.data(forKey: Keys.shortcuts),
            let stored = try? JSONDecoder().decode([String: Shortcut].self, from: data)
        {
            for (name, shortcut) in stored {
                if let action = HotkeyAction(rawValue: name) { keys[action] = shortcut }
            }
        }
        shortcuts = keys
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        history = HistoryStore.load()
        // Meetings saved by earlier builds carried "[0:12]" stamps in their text.
        var migrated = false
        for index in history.indices where history[index].isMeeting {
            if let segments = history[index].segments {
                let text = MeetingAssembler.text(segments)
                if text != history[index].text {
                    history[index].text = text
                    migrated = true
                }
            }
        }
        // Audio a previous run never finished transcribing (it quit or crashed).
        let orphans = RecordingVault.orphans(known: Set(history.compactMap(\.audioFile)))
        if !orphans.isEmpty {
            DiagnosticLog.write("recovered \(orphans.count) unfinished recording(s)")
            history = (history + orphans).sorted { $0.date > $1.date }
            migrated = true
        }
        if migrated { HistoryStore.save(history) }
        selectedHistoryID = history.first?.id

        recorder.onLevel = { [weak self] level in
            Task { @MainActor in self?.handleLevel(level) }
        }
        hotkeys.onDictationDown = { [weak self] in
            MainActor.assumeIsolated { self?.hotkeyDown() }
        }
        hotkeys.onDictationUp = { [weak self] solo, held in
            MainActor.assumeIsolated { self?.hotkeyUp(solo: solo, heldFor: held) }
        }
        hotkeys.onDictationCombo = { [weak self] in
            MainActor.assumeIsolated { self?.hotkeyCombo() }
        }
        hotkeys.onAction = { [weak self] action in
            MainActor.assumeIsolated { self?.perform(action) }
        }
        hotkeys.shortcuts = shortcuts
        hotkeys.start()
        hotkeys.startShortcutTap()
        DiagnosticLog.write("hotkeys started axTrusted=\(Permissions.accessibilityGranted)")

        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }

        if Transcriber.isDownloaded() {
            prepareModel()
        }
    }

    func refreshMicrophones() {
        microphones = AudioDevices.inputs()
    }

    /// What "Automatic" resolves to right now, for the settings caption.
    var automaticMicrophoneName: String {
        if let device = AudioDevices.resolve(AudioDevices.automatic) { return device.name }
        let defaultID = AudioDevices.defaultInputID()
        return AudioDevices.inputs().first { $0.id == defaultID }?.name ?? tr("Системний", "System default")
    }

    func refreshPermissions() {
        microphoneGranted = Permissions.microphoneGranted
        let wasGranted = accessibilityGranted
        accessibilityGranted = Permissions.accessibilityGranted
        guard accessibilityGranted else { return }
        // Global key monitors added before the permission existed never receive anything:
        // add them again now that it does.
        if !wasGranted {
            DiagnosticLog.write("accessibility granted: restarting hotkeys")
            hotkeys.start()
        }
        hotkeys.startShortcutTap()
    }

    // MARK: Model

    func prepareModel() {
        switch modelStatus {
        case .downloading, .preparing, .ready: return
        default: break
        }
        modelStatus = Transcriber.isDownloaded() ? .preparing : .downloading(0)
        Task {
            do {
                try await transcriber.prepare { fraction, compiling in
                    Task { @MainActor in
                        let state = AppState.shared
                        if compiling {
                            state.modelStatus = .preparing
                        } else if case .downloading = state.modelStatus {
                            state.modelStatus = .downloading(fraction)
                        }
                    }
                }
                modelStatus = .ready
            } catch {
                modelStatus = .failed(error.localizedDescription)
            }
        }
    }

    func cancelModelDownload() {
        // FluidAudio downloads are not cancellable mid-file; resetting lets the person retry.
        modelStatus = .notDownloaded
    }

    func deleteModel() {
        Task {
            try? await transcriber.deleteModel()
            modelStatus = .notDownloaded
        }
    }

    // MARK: Permissions

    func requestMicrophone() {
        Task {
            if Permissions.microphoneUndecided {
                _ = await Permissions.requestMicrophone()
            } else if !Permissions.microphoneGranted {
                Permissions.openMicrophoneSettings()
            }
            refreshPermissions()
        }
    }

    /// The Accessibility permission goes by one name everywhere it is asked for.
    static var pastePermissionTitle: String { tr("Вставка в інших програмах", "Pasting in other apps") }
    static var pastePermissionSubtitle: String { tr("Гарячі клавіші й автоматична вставка", "Shortcuts and automatic pasting") }

    func requestAccessibility() {
        Permissions.requestAccessibility()
        if !Permissions.accessibilityGranted {
            Permissions.openAccessibilitySettings()
        }
    }

    // MARK: Recording control

    /// The on-screen record button: a press (`down`) and a release (`up`).
    func buttonDown() {
        if mode == .hold, phase == .idle {
            startRecording(source: .window, holding: true)
        }
    }

    func buttonUp() {
        switch mode {
        case .hold:
            if phase == .holding { stopRecording(commit: true) }
        case .tap:
            toggleRecording(source: .window)
        }
    }

    func toggleRecording(source: RecordingSource) {
        if phase.isLive {
            stopRecording(commit: true)
        } else if phase == .idle {
            startRecording(source: source, holding: false)
        }
    }

    private func hotkeyDown() {
        guard mode == .hold, phase == .idle else { return }
        // A short delay so ⌘-shortcuts typed with the right ⌘ never start a recording.
        holdStartTask?.cancel()
        holdStartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, let self, self.phase == .idle else { return }
            self.startRecording(source: .hotkey, holding: true)
        }
    }

    private func hotkeyUp(solo: Bool, heldFor: TimeInterval) {
        holdStartTask?.cancel()
        switch mode {
        case .hold:
            if phase == .holding && source == .hotkey {
                stopRecording(commit: solo)
            }
        case .tap:
            guard solo, heldFor < 0.6 else { return }
            if phase.isLive {
                stopRecording(commit: true)
            } else if phase == .idle {
                startRecording(source: .hotkey, holding: false)
            }
        }
    }

    private func hotkeyCombo() {
        holdStartTask?.cancel()
        // The right ⌘ turned out to be part of a shortcut: drop a hold-recording it started.
        if mode == .hold && phase == .holding && source == .hotkey {
            stopRecording(commit: false)
        }
    }

    func startRecording(source: RecordingSource, holding: Bool) {
        guard phase == .idle else { return }

        switch modelStatus {
        case .ready, .preparing, .downloading:
            break
        case .notDownloaded, .failed:
            showToast(tr("Спершу завантажте модель Parakeet", "Download the Parakeet model first"), kind: .error)
            openSettings()
            return
        }

        guard Permissions.microphoneGranted else {
            requestMicrophone()
            showToast(tr("Дозвольте доступ до мікрофона", "Allow microphone access"), kind: .error)
            return
        }

        // Show the recording at once and wake the microphone in the background; the
        // UI switches from "connecting" to "listening" when the first audio arrives.
        micReady = false
        recorder.onFirstBuffer = { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.phase.isLive, !self.micReady else { return }
                    self.micReady = true
                    self.playSound(start: true)
                }
            }
        }
        recorder.startAsync(device: AudioDevices.resolve(microphoneUID)?.id) { [weak self] error in
            MainActor.assumeIsolated {
                guard let self, let error else { return }
                guard self.phase.isLive else { return }
                self.stopRecording(commit: false)
                self.showToast(error.localizedDescription, kind: .error)
            }
        }

        self.source = source
        hudDone = false
        dictationPaused = false
        dictationPausedTotal = 0
        dictationPausedAt = nil
        phase = holding ? .holding : .recording
        liveText = ""
        lastTranscript = nil
        elapsed = 0
        startedAt = Date()
        heardVoice = false
        lastVoiceAt = Date()
        levels = Array(repeating: 0, count: levels.count)

        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }

        if source != .window {
            overlay.showDictation()
        }
        startLivePreview()
    }

    /// Stops recording. With `commit` the audio is transcribed and delivered; otherwise discarded.
    func stopRecording(commit: Bool) {
        guard phase.isLive else { return }
        islandExpanded = false
        dictationPaused = false
        recorder.paused = false
        clockTimer?.invalidate()
        clockTimer = nil
        liveTask?.cancel()
        liveTask = nil

        let samples = recorder.stop()
        let wasReady = micReady
        micReady = false
        let duration = Date().timeIntervalSince(startedAt)
        let deliveredFrom = source
        if wasReady { playSound(start: false) }

        guard commit, samples.count >= 5_000 else {
            if commit { showToast(wasReady ? tr("Нічого не почув", "Didn't hear anything") : tr("Мікрофон не встиг увімкнутися", "The mic didn't turn on in time"), kind: .error) }
            phase = .idle
            overlay.hideDictation()
            return
        }

        // The audio goes to disk before anything can fail, and leaves only once the
        // transcript is in history.
        let id = UUID()
        let audio = try? RecordingVault.save(samples, id: id)

        phase = .transcribing
        Task {
            defer {
                if self.phase == .transcribing { self.phase = .idle }
                if self.hudDone {
                    // Leave the check mark up for a moment, unless a new recording began.
                    Task {
                        try? await Task.sleep(nanoseconds: 1_100_000_000)
                        guard self.hudDone else { return }
                        self.hudDone = false
                        if self.phase == .idle { self.overlay.hideDictation() }
                    }
                } else {
                    self.overlay.hideDictation()
                }
            }
            do {
                let text = try await transcribeDictation(samples)
                guard !text.isEmpty else {
                    audio.map(RecordingVault.remove)
                    showToast(tr("Нічого не почув", "Didn't hear anything"), kind: .error)
                    return
                }
                let item = Transcript(id: id, text: text, date: Date(), duration: duration)
                history.insert(item, at: 0)
                HistoryStore.save(history)
                audio.map(RecordingVault.remove)
                selectedHistoryID = item.id
                lastTranscript = item
                liveText = ""
                deliver(item, from: deliveredFrom)
                hudDone = deliveredFrom != .window
            } catch {
                DiagnosticLog.write("dictation transcription failed: \(error.localizedDescription)")
                guard let audio else {
                    showToast(error.localizedDescription, kind: .error)
                    return
                }
                let item = Transcript(
                    id: id, text: "", date: Date(), duration: duration,
                    audioFile: RecordingVault.relativePath(audio), failed: true)
                history.insert(item, at: 0)
                HistoryStore.save(history)
                selectedHistoryID = item.id
                showToast(tr("Не вдалося розпізнати — запис збережено в історії", "Couldn't transcribe — the recording is saved in history"), kind: .error)
            }
        }
    }

    /// Waits for the model if it is still loading, then transcribes.
    private func transcribeDictation(_ samples: [Float]) async throws -> String {
        try await waitForModel()
        var text = try await transcriber.transcribe(samples, languageCode: languageCode)
        if !punctuation { text = Self.stripPunctuation(text) }
        return text
    }

    private func waitForModel() async throws {
        while modelStatus != .ready {
            switch modelStatus {
            case .failed(let message): throw AppError.model(message)
            case .notDownloaded: throw AppError.model(tr("Модель Parakeet не завантажена.", "The Parakeet model is not downloaded."))
            default: try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    enum AppError: LocalizedError {
        case model(String)
        case missingAudio
        var errorDescription: String? {
            switch self {
            case .model(let message): return message
            case .missingAudio: return tr("Аудіо цього запису не знайдено.", "This recording's audio was not found.")
            }
        }
    }

    private func deliver(_ item: Transcript, from source: RecordingSource) {
        DiagnosticLog.write("dictation finished source=\(source) afterAction=\(afterAction.rawValue)")
        if afterAction == .nothing {
            showToast(tr("Збережено в історії", "Saved to history"))
            return
        }
        // Right ⌘ pressed while Слово itself is in front: ⌘V would land in our own window,
        // which has no text field, so the text silently went nowhere. Treat it like the
        // in-window button.
        let ourAppInFront = NSWorkspace.shared.frontmostApplication == NSRunningApplication.current
        switch ourAppInFront ? .window : source {
        case .window:
            // Our own window has the focus: there is nowhere else to paste, so just copy.
            if afterAction != .pasteOnly {
                Paster.copy(item.text)
                showToast(tr("Скопійовано · ⌘V, щоб вставити", "Copied · ⌘V to paste"))
            }
        case .hotkey, .menu:
            if !Paster.deliver(item.text, action: afterAction) {
                // Without Accessibility macOS silently drops the ⌘V we send.
                refreshPermissions()
                showToast(tr("Немає дозволу на вставлення · текст скопійовано", "No permission to paste · text copied"), kind: .error)
                Permissions.requestAccessibility()
            }
        }
    }

    func hudStopTapped() {
        stopRecording(commit: true)
    }

    // MARK: Live preview & levels

    private func startLivePreview() {
        liveTask?.cancel()
        liveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard let self, !Task.isCancelled, self.phase.isLive, self.modelStatus == .ready else { continue }
                let snapshot = self.recorder.snapshot()
                guard snapshot.count > 8_000 else { continue }
                if let text = try? await self.transcriber.transcribe(snapshot, languageCode: self.languageCode),
                    self.phase.isLive
                {
                    self.liveText = text
                }
            }
        }
    }

    private func tick() {
        let pausedNow = dictationPausedAt.map { Date().timeIntervalSince($0) } ?? 0
        elapsed = Date().timeIntervalSince(startedAt) - dictationPausedTotal - pausedNow
        if autoStop, mode == .tap, phase == .recording, heardVoice, !dictationPaused,
            Date().timeIntervalSince(lastVoiceAt) > 2.5
        {
            stopRecording(commit: true)
        }
    }

    private func handleLevel(_ level: Float) {
        guard phase.isLive else { return }
        var next = levels
        next.removeFirst()
        next.append(level)
        levels = next
        if level > 0.18 {
            heardVoice = true
            lastVoiceAt = Date()
        }
    }

    // MARK: Meeting

    /// Right ⌘ + /: starts a meeting, or stops one and turns it into a transcript.
    func toggleMeeting() {
        switch meetingPhase {
        case .idle: startMeeting()
        case .recording: stopMeeting()
        // The previous meeting is still being transcribed: that runs on its own, a new one can start.
        case .processing: startMeeting()
        }
    }

    func startMeeting() {
        guard meetingPhase != .recording else { return }
        switch modelStatus {
        case .notDownloaded, .failed:
            showToast(tr("Спершу завантажте модель Parakeet", "Download the Parakeet model first"), kind: .error)
            openSettings()
            return
        default: break
        }
        guard Permissions.microphoneGranted else {
            requestMicrophone()
            showToast(tr("Дозвольте доступ до мікрофона", "Allow microphone access"), kind: .error)
            return
        }

        // The timer shows at once; the sound plays when the microphone really listens.
        meetingPhase = .recording
        meetingStartedAt = Date()
        meetingElapsed = 0
        refreshMeetingIndicator()
        meetingTimer?.invalidate()
        meetingTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.meetingPhase == .recording else { return }
                let pausedNow = self.meetingPausedAt.map { Date().timeIntervalSince($0) } ?? 0
                self.meetingElapsed = Date().timeIntervalSince(self.meetingStartedAt) - self.meetingPausedTotal - pausedNow
                self.refreshMeetingIndicator()
            }
        }

        meetingRecorder.start(
            microphoneDevice: AudioDevices.resolve(microphoneUID)?.id,
            onMicReady: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.meetingPhase == .recording else { return }
                    self.playSound(start: true)
                }
            },
            completion: { [weak self] result in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch result {
                    case .success(let note):
                        self.startMeetingExtras()
                        if let note { self.showToast(note, kind: .error) }
                        DiagnosticLog.write("meeting started\(note.map { " note=\($0)" } ?? "")")
                    case .failure(let error):
                        self.meetingTimer?.invalidate()
                        self.meetingTimer = nil
                        self.meetingPhase = .idle
                        self.settleMeetingPhase()
                        self.showToast(error.localizedDescription, kind: .error)
                        NSSound.beep()
                    }
                }
            })
    }

    /// A running meeting shows in the island at the notch.
    func refreshMeetingIndicator() {
        overlay.meetingChanged(showInIsland: meetingPhase != .idle)
    }

    /// Whether the island should be showing the meeting right now.
    var meetingInIsland: Bool { meetingPhase != .idle }

    func stopMeeting() {
        guard meetingPhase == .recording else { return }
        meetingTimer?.invalidate()
        meetingTimer = nil
        meetingLevelTimer?.invalidate()
        meetingLevelTimer = nil
        meetingLiveTask?.cancel()
        meetingLiveTask = nil
        islandExpanded = false
        let marks = meetingMarks
        let notes = meetingNotes
        let length = meetingElapsed
        let started = meetingStartedAt
        playSound(start: false)
        // The island is free for the next meeting at once; this one is transcribed in turn.
        resetMeetingExtras()
        pendingMeetings += 1
        // Leave `.recording` first: settling keeps a running recording as it is.
        meetingPhase = .processing
        settleMeetingPhase()
        // Tearing down the audio devices can block for seconds: never on the main thread.
        meetingRecorder.stop { [weak self] tracks in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard var tracks else {
                    self.pendingMeetings -= 1
                    self.settleMeetingPhase()
                    return
                }
                tracks.duration = length
                DiagnosticLog.write("meeting queued pending=\(self.pendingMeetings)")
                self.enqueueMeetingWork {
                    await self.processMeeting(tracks, date: started, replacing: nil, marks: marks, notes: notes)
                    self.pendingMeetings -= 1
                    self.settleMeetingPhase()
                }
            }
        }
    }

    /// Meetings stopped but not yet in history.
    private var pendingMeetings = 0
    /// Transcribing meetings one at a time: each needs the whole model, and two at once
    /// only made every one of them slower.
    private var meetingWork: Task<Void, Never>?
    /// Summaries one at a time: Apple's on-device model refuses concurrent requests.
    private var summaryWork: Task<Void, Never>?

    private func enqueueMeetingWork(_ work: @escaping @MainActor () async -> Void) {
        let previous = meetingWork
        meetingWork = Task { @MainActor in
            await previous?.value
            let began = Date()
            await work()
            DiagnosticLog.write("meeting processed in \(Int(Date().timeIntervalSince(began)))s")
        }
    }

    /// Recording wins; otherwise the island shows "processing" while anything is queued.
    private func settleMeetingPhase() {
        guard meetingPhase != .recording else { return }
        let next: MeetingPhase = pendingMeetings > 0 ? .processing : .idle
        if meetingPhase != next { meetingPhase = next }
        refreshMeetingIndicator()
    }

    // MARK: Meeting controls (island panel)

    private var meetingLevelTimer: Timer?

    /// Clears what belonged to the meeting that just ended.
    private func resetMeetingExtras() {
        meetingPaused = false
        meetingMicMuted = false
        meetingPausedTotal = 0
        meetingPausedAt = nil
        meetingLive = []
        meetingMarks = []
        meetingNotes = []
        meetingLevels = (0, 0)
    }

    /// Called once a meeting really started: meters and the live transcript.
    private func startMeetingExtras() {
        resetMeetingExtras()
        meetingLevelTimer?.invalidate()
        meetingLevelTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.islandExpanded else { return }
                let levels = self.meetingRecorder.levels
                self.meetingLevels = (Double(levels.mic), Double(levels.system))
            }
        }
        meetingLiveTask?.cancel()
        meetingLiveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard let self, !Task.isCancelled, self.meetingPhase == .recording else { continue }
                await self.transcribeLiveChunk()
            }
        }
    }

    /// Reads the last few seconds of both tracks and appends them to the live transcript.
    /// A preview only: the full pass after "Стоп" also tells speakers apart.
    private func transcribeLiveChunk() async {
        guard modelStatus == .ready else { return }
        let chunk = meetingRecorder.drainLive()
        let language = languageCode
        let mine = (try? await transcriber.words(samples: chunk.mic, offset: chunk.micStart, languageCode: language)) ?? []
        let theirs = (try? await transcriber.words(samples: chunk.system, offset: chunk.systemStart, languageCode: language)) ?? []
        let offset = meetingRecorder.liveSystemOffset
        let segments = MeetingAssembler.segments(
            me: mine, them: theirs, speakers: [], systemOffset: offset,
            removeEcho: meetingRecorder.outputWasSpeakers)
        // The meeting may have stopped (and another begun) while this chunk was transcribed.
        guard !segments.isEmpty, meetingPhase == .recording, !Task.isCancelled else { return }
        var live = meetingLive
        for segment in segments {
            if var last = live.last, last.speaker == segment.speaker, segment.start - last.end < 6 {
                last.text += " " + segment.text
                last.end = segment.end
                live[live.count - 1] = last
            } else {
                live.append(segment)
            }
        }
        meetingLive = live
    }

    func toggleMeetingPause() {
        guard meetingPhase == .recording else { return }
        meetingPaused.toggle()
        meetingRecorder.paused = meetingPaused
        if meetingPaused {
            meetingPausedAt = Date()
        } else if let at = meetingPausedAt {
            meetingPausedTotal += Date().timeIntervalSince(at)
            meetingPausedAt = nil
        }
        refreshMeetingIndicator()
    }

    func toggleMeetingMute() {
        guard meetingPhase == .recording else { return }
        meetingMicMuted.toggle()
        meetingRecorder.micMuted = meetingMicMuted
        refreshMeetingIndicator()
    }

    /// ★ — this moment matters; the summary must cover it.
    func markMeetingMoment() {
        guard meetingPhase == .recording else { return }
        meetingMarks.append(meetingRecorder.position)
    }

    func addMeetingNote(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard meetingPhase == .recording, !trimmed.isEmpty else { return }
        meetingNotes.append(MeetingNote(time: meetingRecorder.position, text: trimmed))
    }

    // MARK: Dictation controls (island panel)

    func toggleDictationPause() {
        guard phase.isLive else { return }
        dictationPaused.toggle()
        recorder.paused = dictationPaused
        if dictationPaused {
            dictationPausedAt = Date()
        } else if let at = dictationPausedAt {
            dictationPausedTotal += Date().timeIntervalSince(at)
            dictationPausedAt = nil
        }
    }

    /// Throws the recording away: nothing is transcribed, pasted or saved.
    func cancelDictation() {
        islandExpanded = false
        stopRecording(commit: false)
    }

    /// Transcribes a recorded meeting into history. On failure the audio stays on disk
    /// and the meeting is listed as failed, ready for "Повторити".
    private func processMeeting(
        _ tracks: MeetingRecorder.Tracks, date: Date, replacing existing: UUID?,
        marks: [TimeInterval] = [], notes: [MeetingNote] = []
    ) async {
        let language = languageCode
        let folder = RecordingVault.relativePath(tracks.directory)
        do {
            try await waitForModel()
            // A track shorter than the model's minimum (a tap that never got sound) is just empty.
            func long(_ url: URL) -> Bool { RecordingVault.duration(of: url) >= 0.5 }
            let mine = long(tracks.microphone)
                ? try await transcriber.words(in: tracks.microphone, languageCode: language) : []
            var theirs: [WordTiming] = []
            var speakers: [TimedSpeakerSegment] = []
            if let system = tracks.system, long(system) {
                theirs = try await transcriber.words(in: system, languageCode: language)
                if !theirs.isEmpty {
                    do {
                        speakers = try await speakerSplitter.segments(in: system)
                    } catch {
                        // Without turns everyone on the call is one "Співрозмовник" — still a transcript.
                        DiagnosticLog.write("meeting diarization failed: \(error.localizedDescription)")
                    }
                }
            }
            DiagnosticLog.write(
                "meeting done words me=\(mine.count) them=\(theirs.count) turns=\(speakers.count) offset=\(tracks.systemOffset) speakers=\(tracks.outputWasSpeakers)")

            let segments = MeetingAssembler.segments(
                me: mine, them: theirs, speakers: speakers, systemOffset: tracks.systemOffset,
                removeEcho: tracks.outputWasSpeakers)
            guard !segments.isEmpty else {
                if let existing { history.removeAll { $0.id == existing } ; HistoryStore.save(history) }
                showToast(tr("У мітингу нічого не почув", "Didn't hear anything in the meeting"), kind: .error)
                RecordingVault.remove(tracks.directory)
                return
            }
            let item = Transcript(
                id: existing ?? UUID(), text: MeetingAssembler.text(segments), date: date, duration: tracks.duration,
                kind: .meeting, segments: segments)
            var saved = item
            saved.marks = marks.isEmpty ? nil : marks
            saved.notes = notes.isEmpty ? nil : notes
            upsert(saved)
            showToast(tr("Мітинг збережено в історії", "Meeting saved to history"))
            if meetingSummaries { summarize(saved) }
            // The audio is only a means to the transcript; drop it once that is saved.
            RecordingVault.remove(tracks.directory)
        } catch {
            DiagnosticLog.write("meeting transcription failed: \(error.localizedDescription)")
            let item = Transcript(
                id: existing ?? UUID(), text: "", date: date, duration: tracks.duration, kind: .meeting,
                audioFile: folder, failed: true, marks: marks.isEmpty ? nil : marks, notes: notes.isEmpty ? nil : notes)
            upsert(item)
            showToast(tr("Мітинг не розпізнано — аудіо збережено, спробуйте ще в історії", "Meeting not transcribed — audio saved, retry from history"), kind: .error)
        }
    }

    /// Names a meeting and writes its key points on-device. Quietly does nothing when
    /// Apple's model is unavailable — the transcript is the meeting either way.
    func summarize(_ item: Transcript, userAsked: Bool = false) {
        guard item.isMeeting, !item.isFailed, let segments = item.segments, !segments.isEmpty,
            !summarizing.contains(item.id)
        else { return }
        guard case .available = MeetingSummarizer.availability else {
            if userAsked, case .unavailable(let reason) = MeetingSummarizer.availability { showToast(reason, kind: .error) }
            return
        }
        summarizing.insert(item.id)
        let previous = summaryWork
        summaryWork = Task {
            await previous?.value
            defer { summarizing.remove(item.id) }
            let began = Date()
            defer { DiagnosticLog.write("meeting summary took \(Int(Date().timeIntervalSince(began)))s") }
            do {
                let latest = history.first { $0.id == item.id } ?? item
                guard let result = try await summarizer.summarize(latest.conversation, speakers: latest.speakers),
                    let index = history.firstIndex(where: { $0.id == item.id })
                else { return }
                var updated = history[index]
                if !result.title.isEmpty { updated.title = result.title }
                updated.tldr = result.tldr.isEmpty ? nil : result.tldr
                updated.decisions = result.decisions
                // Keep ticks on tasks that survived a re-summary.
                let done = Set((updated.tasks ?? []).filter(\.done).map(\.text))
                updated.tasks = result.tasks.map { task in
                    var task = task
                    if let owner = task.owner { task.owner = result.names[owner] ?? owner }
                    task.done = done.contains(task.text)
                    return task
                }
                updated.summary = nil
                updated.summaryStale = nil
                // Where the conversation makes it plain who "Співрозмовник 2" is, use the name.
                if !result.names.isEmpty, var segments = updated.segments {
                    for i in segments.indices {
                        if let name = result.names[segments[i].speaker] { segments[i].speaker = name }
                    }
                    updated.segments = segments
                    updated.text = MeetingAssembler.text(segments)
                    DiagnosticLog.write("meeting speakers named: \(result.names.count)")
                }
                history[index] = updated
                HistoryStore.save(history)
            } catch {
                DiagnosticLog.write(
                    "meeting summary failed: \(String(describing: error).replacingOccurrences(of: "\n", with: " ").prefix(600))")
                showToast(tr("Не вдалося підсумувати мітинг", "Couldn't summarize the meeting"), kind: .error)
            }
        }
    }

    /// A comment added in history after the call, at a moment of the conversation.
    func addComment(to item: Transcript, at time: TimeInterval, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = history.firstIndex(where: { $0.id == item.id }) else { return }
        var notes = history[index].notes ?? []
        notes.append(MeetingNote(time: time, text: trimmed, afterCall: true))
        history[index].notes = notes
        if history[index].tldr != nil || history[index].summary != nil { history[index].summaryStale = true }
        HistoryStore.save(history)
    }

    func removeComment(from item: Transcript, _ note: MeetingNote) {
        guard let index = history.firstIndex(where: { $0.id == item.id }) else { return }
        history[index].notes?.removeAll { $0 == note }
        HistoryStore.save(history)
    }

    func toggleTask(in item: Transcript, at taskIndex: Int) {
        guard let index = history.firstIndex(where: { $0.id == item.id }),
            var tasks = history[index].tasks, tasks.indices.contains(taskIndex)
        else { return }
        tasks[taskIndex].done.toggle()
        history[index].tasks = tasks
        HistoryStore.save(history)
    }

    // MARK: Stats

    struct Stats {
        var wordsToday = 0
        var wordsWeek = 0
        /// Typing the same words at ~40 wpm, minus the time spent speaking them.
        var savedWeek: TimeInterval = 0
    }

    /// Dictation only: meetings were never going to be typed.
    var stats: Stats {
        // The week runs Monday to Sunday, whatever the system's region says, and starts
        // again from zero on Monday at midnight.
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: Date())?.start
            ?? calendar.startOfDay(for: Date())
        var stats = Stats()
        for item in history where !item.isMeeting && !item.isFailed && item.date >= weekStart {
            let words = item.wordCount
            stats.wordsWeek += words
            if calendar.isDateInToday(item.date) { stats.wordsToday += words }
            stats.savedWeek += max(0, Double(words) / 40 * 60 - item.duration)
        }
        return stats
    }

    /// Replaces the history entry with the same id, or adds it on top.
    private func upsert(_ item: Transcript) {
        if let index = history.firstIndex(where: { $0.id == item.id }) {
            history[index] = item
        } else {
            history.insert(item, at: 0)
        }
        HistoryStore.save(history)
        selectedHistoryID = item.id
    }

    /// Runs a failed or interrupted recording through the model again.
    func retry(_ item: Transcript) {
        guard item.isFailed, let path = item.audioFile, !retrying.contains(item.id) else { return }
        let url = RecordingVault.url(forRelative: path)
        retrying.insert(item.id)
        if item.isMeeting {
            guard let mic = MeetingRecorder.trackURL(in: url, named: "microphone") else {
                retrying.remove(item.id)
                showToast(AppError.missingAudio.localizedDescription, kind: .error)
                return
            }
            let tracks = MeetingRecorder.Tracks(
                directory: url, microphone: mic, system: MeetingRecorder.trackURL(in: url, named: "system"),
                duration: item.duration, systemOffset: MeetingRecorder.savedOffset(in: url),
                outputWasSpeakers: MeetingRecorder.savedSpeakers(in: url))
            enqueueMeetingWork {
                await self.processMeeting(
                    tracks, date: item.date, replacing: item.id, marks: item.marks ?? [], notes: item.notes ?? [])
                self.retrying.remove(item.id)
            }
            return
        }
        Task {
            defer { retrying.remove(item.id) }
            do {
                let samples = try RecordingVault.load(url)
                let text = try await transcribeDictation(samples)
                guard !text.isEmpty else {
                    showToast(tr("Нічого не почув", "Didn't hear anything"), kind: .error)
                    return
                }
                var fixed = item
                fixed.text = text
                fixed.failed = nil
                fixed.audioFile = nil
                upsert(fixed)
                RecordingVault.remove(url)
                showToast(tr("Розпізнано", "Transcribed"))
            } catch {
                showToast(error.localizedDescription, kind: .error)
            }
        }
    }

    // MARK: History

    func deleteTranscript(_ item: Transcript) {
        if let path = item.audioFile { RecordingVault.remove(RecordingVault.url(forRelative: path)) }
        history.removeAll { $0.id == item.id }
        HistoryStore.save(history)
        if selectedHistoryID == item.id { selectedHistoryID = history.first?.id }
    }

    func copy(_ item: Transcript) {
        Paster.copy(item.text)
        showToast(tr("Скопійовано", "Copied"))
    }

    /// Copies a past transcript and pastes it into the app that was in front.
    func pasteFromMenu(_ item: Transcript) {
        DiagnosticLog.write("menu paste requested frontmost=\(DiagnosticLog.frontmost)")
        NSApp.keyWindow?.orderOut(nil)
        NSApp.deactivate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            Paster.deliver(item.text, action: .pasteAndCopy)
        }
    }

    /// Return or «Вставити» in the history. Without the paste permission the window
    /// stays open and the text goes to the clipboard, with a toast saying so.
    func pasteFromHistory(_ item: Transcript) {
        guard accessibilityGranted else {
            Paster.copy(item.text)
            showToast(tr("Скопійовано · ⌘V, щоб вставити", "Copied · ⌘V to paste"))
            return
        }
        pasteFromMenu(item)
    }

    // MARK: Shortcuts

    func shortcut(_ action: HotkeyAction) -> Shortcut {
        shortcuts[action] ?? action.defaultShortcut
    }

    /// Gives `action` a new key. Returns why not when it clashes with another one.
    @discardableResult
    func setShortcut(_ shortcut: Shortcut, for action: HotkeyAction) -> String? {
        if let problem = shortcuts.conflict(shortcut, for: action) { return problem }
        shortcuts[action] = shortcut
        DiagnosticLog.write("shortcut \(action.rawValue) = \(shortcut.label)")
        return nil
    }

    func resetShortcut(_ action: HotkeyAction) {
        if setShortcut(action.defaultShortcut, for: action) != nil {
            // The default is taken by something else now: put every key back.
            shortcuts = Dictionary(uniqueKeysWithValues: HotkeyAction.allCases.map { ($0, $0.defaultShortcut) })
        }
    }

    /// Settings is listening for a new key: the shortcuts must not fire meanwhile.
    func suspendShortcuts(_ suspended: Bool) {
        hotkeys.suspended = suspended
    }

    private func perform(_ action: HotkeyAction) {
        switch action {
        case .dictation: break
        case .history: picker.toggle()
        case .pasteLast: pasteLatest()
        case .meeting: toggleMeeting()
        }
    }

    /// Pastes the latest dictation again where the cursor is.
    func pasteLatest() {
        if picker.isVisible { picker.hide() }
        guard let item = history.first(where: { !$0.isMeeting && !$0.isFailed && !$0.text.isEmpty }) else {
            showToast(tr("Ще немає що вставити", "Nothing to paste yet"), kind: .error)
            return
        }
        DiagnosticLog.write("paste latest frontmost=\(DiagnosticLog.frontmost)")
        if NSWorkspace.shared.frontmostApplication == NSRunningApplication.current {
            Paster.copy(item.text)
            showToast(tr("Скопійовано · ⌘V, щоб вставити", "Copied · ⌘V to paste"))
            return
        }
        let action: AfterAction = afterAction.pastes ? afterAction : .pasteAndCopy
        if !Paster.deliver(item.text, action: action) {
            refreshPermissions()
            showToast(tr("Немає дозволу на вставлення · текст скопійовано", "No permission to paste · text copied"), kind: .error)
            Permissions.requestAccessibility()
        }
    }

    // MARK: Helpers

    func showToast(_ text: String, kind: Toast.Kind = .success) {
        toast = Toast(text: text, kind: kind)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// SwiftUI's `openWindow`, captured by the always-present menu-bar label, so the
    /// window can be reopened after it was closed (there is no Dock icon to click).
    var windowOpener: (() -> Void)?
    var settingsOpener: (() -> Void)?

    /// Whether Settings was opened over Слово's own window. When it was not (from the
    /// menu bar), closing Settings hands focus back to the app the person came from
    /// instead of bringing the main window forward.
    private var settingsOpenedFromMain = false
    private var settingsCloseObserver: Any?

    func openSettings() {
        settingsOpenedFromMain = NSApp.isActive && NSApp.keyWindow?.identifier?.rawValue == "main"
        if settingsCloseObserver == nil {
            settingsCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: nil, queue: .main
            ) { note in
                guard let window = note.object as? NSWindow,
                      window.identifier?.rawValue.hasPrefix("settings") == true else { return }
                MainActor.assumeIsolated {
                    guard !AppState.shared.settingsOpenedFromMain else { return }
                    DispatchQueue.main.async { NSApp.hide(nil) }
                }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("settings") == true }) {
            window.makeKeyAndOrderFront(nil)
        } else if let settingsOpener {
            settingsOpener()
        } else {
            openMainWindow()
        }
    }

    func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "Слово" }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            windowOpener?()
        }
    }

    private func playSound(start: Bool) {
        guard soundEnabled else { return }
        NSSound(named: start ? "Tink" : "Pop")?.play()
    }

    static func stripPunctuation(_ text: String) -> String {
        let marks = CharacterSet(charactersIn: ".,!?;:…")
        return text.unicodeScalars.filter { !marks.contains($0) }.map(String.init).joined()
    }

    var hintTitle: String {
        mode == .tap ? tr("Натисніть і говоріть", "Press and speak") : tr("Утримуйте і говоріть", "Hold and speak")
    }

    var stopHint: String {
        mode == .tap ? tr("Натисніть ще раз, щоб зупинити", "Press again to stop") : tr("Відпустіть, щоб завершити", "Let go to finish")
    }
}
