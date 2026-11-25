import AVFoundation
import AppKit
import FluidAudio
import SwiftUI

/// The single source of truth: settings, recording, model status and history.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    // MARK: UI state
    @Published var section: SidebarItem = .record
    @Published var phase: RecordingPhase = .idle
    @Published var liveText = ""
    @Published var lastTranscript: Transcript?
    @Published var levels: [Float] = Array(repeating: 0, count: 36)
    @Published var elapsed: TimeInterval = 0
    @Published var toast: String?
    @Published var selectedHistoryID: UUID?

    // MARK: Meeting
    @Published var meetingPhase: MeetingPhase = .idle
    @Published var meetingElapsed: TimeInterval = 0

    // MARK: Model & permissions
    @Published var modelStatus: ModelStatus = .notDownloaded
    @Published var microphoneGranted = Permissions.microphoneGranted
    @Published var accessibilityGranted = Permissions.accessibilityGranted

    // MARK: History
    @Published var history: [Transcript] = []

    // MARK: Settings (persisted)
    @Published var onboarded: Bool { didSet { defaults.set(onboarded, forKey: Keys.onboarded) } }
    @Published var mode: RecordMode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode) } }
    @Published var afterAction: AfterAction { didSet { defaults.set(afterAction.rawValue, forKey: Keys.action) } }
    @Published var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: Keys.menuBar) } }
    @Published var autoStop: Bool { didSet { defaults.set(autoStop, forKey: Keys.autoStop) } }
    @Published var liveTextInHUD: Bool { didSet { defaults.set(liveTextInHUD, forKey: Keys.liveText) } }
    @Published var soundEnabled: Bool { didSet { defaults.set(soundEnabled, forKey: Keys.sound) } }
    @Published var punctuation: Bool { didSet { defaults.set(punctuation, forKey: Keys.punctuation) } }
    @Published var languageCode: String { didSet { defaults.set(languageCode, forKey: Keys.language) } }
    /// `AudioDevices.automatic` or a device UID.
    @Published var microphoneUID: String { didSet { defaults.set(microphoneUID, forKey: Keys.microphone) } }
    @Published var microphones: [AudioInputDevice] = []
    /// Lets the bundled `dictator-mcp` server answer agents. It reads this same key
    /// from the app's preferences, so turning it off cuts agents off at once.
    @Published var mcpEnabled: Bool { didSet { defaults.set(mcpEnabled, forKey: Keys.mcp) } }

    private enum Keys {
        static let onboarded = "onboarded"
        static let mode = "recordMode"
        static let action = "afterAction"
        static let menuBar = "showInMenuBar"
        static let autoStop = "autoStop"
        static let liveText = "liveTextInHUD"
        static let sound = "sound"
        static let punctuation = "punctuation"
        static let language = "language"
        static let microphone = "microphone"
        static let mcp = "mcpEnabled"
    }

    private let defaults = UserDefaults.standard
    private let recorder = AudioRecorder()
    private let transcriber = Transcriber()
    private let hotkeys = HotkeyMonitor()
    private lazy var hud = HUDController()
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
    private let meetingStatus = MeetingStatusItem()
    private var meetingTimer: Timer?
    private var meetingStartedAt = Date()

    /// Path of the MCP server inside this very app bundle, for agent configs.
    var mcpServerPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/dictator-mcp").path
    }

    /// Shown next to the meeting controls.
    static let meetingShortcut = "Правий ⌘ /"

    private init() {
        defaults.register(defaults: [
            Keys.mode: RecordMode.tap.rawValue,
            Keys.action: AfterAction.pasteAndCopy.rawValue,
            Keys.menuBar: true,
            // Off by default: stopping on a pause surprised people mid-thought.
            Keys.autoStop: false,
            Keys.liveText: true,
            Keys.sound: false,
            Keys.punctuation: true,
            Keys.language: "auto",
            Keys.microphone: AudioDevices.automatic,
        ])
        onboarded = defaults.bool(forKey: Keys.onboarded)
        mode = RecordMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .tap
        afterAction = AfterAction(rawValue: defaults.string(forKey: Keys.action) ?? "") ?? .pasteAndCopy
        showInMenuBar = defaults.bool(forKey: Keys.menuBar)
        autoStop = defaults.bool(forKey: Keys.autoStop)
        liveTextInHUD = defaults.bool(forKey: Keys.liveText)
        soundEnabled = defaults.bool(forKey: Keys.sound)
        punctuation = defaults.bool(forKey: Keys.punctuation)
        languageCode = defaults.string(forKey: Keys.language) ?? "auto"
        microphoneUID = defaults.string(forKey: Keys.microphone) ?? AudioDevices.automatic
        mcpEnabled = defaults.bool(forKey: Keys.mcp)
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
        hotkeys.onHistoryTap = { [weak self] in
            MainActor.assumeIsolated { self?.picker.toggle() }
        }
        hotkeys.onMeetingShortcut = { [weak self] in
            MainActor.assumeIsolated { self?.toggleMeeting() }
        }
        hotkeys.start()
        hotkeys.startShortcutTap()
        meetingStatus.onClick = { [weak self] in
            MainActor.assumeIsolated { self?.toggleMeeting() }
        }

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
        return AudioDevices.inputs().first { $0.id == defaultID }?.name ?? "Системний"
    }

    func refreshPermissions() {
        microphoneGranted = Permissions.microphoneGranted
        accessibilityGranted = Permissions.accessibilityGranted
        if accessibilityGranted { hotkeys.startShortcutTap() }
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
            showToast("Спершу завантажте модель Parakeet")
            section = .settings
            openMainWindow()
            return
        }

        guard Permissions.microphoneGranted else {
            requestMicrophone()
            showToast("Дозвольте доступ до мікрофона")
            return
        }

        do {
            try recorder.start(device: AudioDevices.resolve(microphoneUID)?.id)
        } catch {
            showToast(error.localizedDescription)
            return
        }

        self.source = source
        phase = holding ? .holding : .recording
        liveText = ""
        lastTranscript = nil
        elapsed = 0
        startedAt = Date()
        heardVoice = false
        lastVoiceAt = Date()
        levels = Array(repeating: 0, count: levels.count)
        playSound(start: true)

        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }

        if source != .window {
            hud.show()
        }
        startLivePreview()
    }

    /// Stops recording. With `commit` the audio is transcribed and delivered; otherwise discarded.
    func stopRecording(commit: Bool) {
        guard phase.isLive else { return }
        clockTimer?.invalidate()
        clockTimer = nil
        liveTask?.cancel()
        liveTask = nil

        let samples = recorder.stop()
        let duration = Date().timeIntervalSince(startedAt)
        let deliveredFrom = source
        playSound(start: false)

        guard commit else {
            phase = .idle
            hud.hide()
            return
        }

        phase = .transcribing
        Task {
            defer {
                if self.phase == .transcribing { self.phase = .idle }
                self.hud.hide()
            }
            if modelStatus != .ready {
                // Wait for a model that is still downloading or loading.
                while modelStatus != .ready {
                    if case .failed = modelStatus { showToast("Модель не завантажилась"); return }
                    if case .notDownloaded = modelStatus { return }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            do {
                var text = try await transcriber.transcribe(samples, languageCode: languageCode)
                if !punctuation { text = Self.stripPunctuation(text) }
                guard !text.isEmpty else {
                    showToast("Нічого не почув")
                    return
                }
                let item = Transcript(text: text, date: Date(), duration: duration)
                history.insert(item, at: 0)
                HistoryStore.save(history)
                selectedHistoryID = item.id
                lastTranscript = item
                liveText = ""
                deliver(item, from: deliveredFrom)
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    private func deliver(_ item: Transcript, from source: RecordingSource) {
        DiagnosticLog.write("dictation finished source=\(source) afterAction=\(afterAction.rawValue)")
        if afterAction == .nothing {
            showToast("Збережено в історії")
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
                showToast("Скопійовано · ⌘V, щоб вставити")
            }
        case .hotkey, .menu:
            if !Paster.deliver(item.text, action: afterAction) {
                // Without Accessibility macOS silently drops the ⌘V we send.
                refreshPermissions()
                showToast("Немає дозволу на вставлення · текст скопійовано")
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
        elapsed = Date().timeIntervalSince(startedAt)
        if autoStop, mode == .tap, phase == .recording, heardVoice,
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
        case .processing: NSSound.beep()
        }
    }

    func startMeeting() {
        guard meetingPhase == .idle else { return }
        switch modelStatus {
        case .notDownloaded, .failed:
            showToast("Спершу завантажте модель Parakeet")
            section = .settings
            openMainWindow()
            return
        default: break
        }
        guard Permissions.microphoneGranted else {
            requestMicrophone()
            showToast("Дозвольте доступ до мікрофона")
            return
        }
        let note: String?
        do {
            note = try meetingRecorder.start(microphoneDevice: AudioDevices.resolve(microphoneUID)?.id)
        } catch {
            showToast(error.localizedDescription)
            NSSound.beep()
            return
        }
        if let note { showToast(note) }
        DiagnosticLog.write("meeting started\(note.map { " note=\($0)" } ?? "")")

        meetingPhase = .recording
        meetingStartedAt = Date()
        meetingElapsed = 0
        meetingStatus.showRecording(elapsed: 0)
        playSound(start: true)
        meetingTimer?.invalidate()
        meetingTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.meetingPhase == .recording else { return }
                self.meetingElapsed = Date().timeIntervalSince(self.meetingStartedAt)
                self.meetingStatus.showRecording(elapsed: self.meetingElapsed)
            }
        }
    }

    func stopMeeting() {
        guard meetingPhase == .recording else { return }
        meetingTimer?.invalidate()
        meetingTimer = nil
        playSound(start: false)
        guard let tracks = meetingRecorder.stop() else {
            meetingPhase = .idle
            meetingStatus.hide()
            return
        }
        meetingPhase = .processing
        meetingStatus.showProcessing()
        let started = meetingStartedAt
        let language = languageCode

        Task {
            defer {
                self.meetingPhase = .idle
                self.meetingStatus.hide()
            }
            while modelStatus != .ready {
                if case .failed = modelStatus { showToast("Модель не завантажилась"); return }
                if case .notDownloaded = modelStatus { return }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            let mine = (try? await transcriber.words(in: tracks.microphone, languageCode: language)) ?? []
            var theirs: [WordTiming] = []
            var speakers: [TimedSpeakerSegment] = []
            if let system = tracks.system {
                theirs = (try? await transcriber.words(in: system, languageCode: language)) ?? []
                if !theirs.isEmpty {
                    do {
                        speakers = try await speakerSplitter.segments(in: system)
                    } catch {
                        DiagnosticLog.write("meeting diarization failed: \(error.localizedDescription)")
                    }
                }
            }
            DiagnosticLog.write("meeting done words me=\(mine.count) them=\(theirs.count) turns=\(speakers.count)")

            let segments = MeetingAssembler.segments(me: mine, them: theirs, speakers: speakers)
            guard !segments.isEmpty else {
                showToast("У мітингу нічого не почув")
                try? FileManager.default.removeItem(at: tracks.directory)
                return
            }
            let item = Transcript(
                text: MeetingAssembler.text(segments), date: started, duration: tracks.duration,
                kind: .meeting, segments: segments)
            history.insert(item, at: 0)
            HistoryStore.save(history)
            selectedHistoryID = item.id
            showToast("Мітинг збережено в історії")
            // The audio is only a means to the transcript; drop it once that is saved.
            try? FileManager.default.removeItem(at: tracks.directory)
        }
    }

    // MARK: History

    func deleteTranscript(_ item: Transcript) {
        history.removeAll { $0.id == item.id }
        HistoryStore.save(history)
        if selectedHistoryID == item.id { selectedHistoryID = history.first?.id }
    }

    func copy(_ item: Transcript) {
        Paster.copy(item.text)
        showToast("Скопійовано")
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

    // MARK: Helpers

    func showToast(_ text: String) {
        toast = text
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
        mode == .tap ? "Натисніть і говоріть" : "Утримуйте і говоріть"
    }

    var stopHint: String {
        mode == .tap ? "Натисніть ще раз, щоб зупинити" : "Відпустіть, щоб завершити"
    }
}
