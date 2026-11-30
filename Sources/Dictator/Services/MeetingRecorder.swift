import AVFoundation
import Foundation

/// Records a meeting as two 16 kHz mono tracks on disk: the microphone ("me") and
/// everything the Mac plays ("them"). Keeping them apart tells the speakers apart for
/// free, and writing to disk keeps an hour-long call out of memory.
///
/// Both tracks start together and each remembers when its first audio arrived: a
/// microphone waking from idle can lag the system tap by seconds, and without that
/// offset the two transcripts would be lined up against each other wrongly.
final class MeetingRecorder {
    struct Tracks {
        var directory: URL
        var microphone: URL
        var system: URL?
        var duration: TimeInterval
        /// Seconds the system track started after the microphone track (may be negative).
        var systemOffset: TimeInterval
        /// The call played through the Mac's speakers, so the microphone also picked it up
        /// (with headphones there is no echo to remove).
        var outputWasSpeakers = true
    }

    private let microphone = AudioRecorder()
    private var system: AnyObject?
    private var micWriter: TrackWriter?
    private var systemWriter: TrackWriter?
    private var directory: URL?
    private var startedAt = Date()
    private let control = DispatchQueue(label: "app.dictator.slovo.meeting-recorder", qos: .userInteractive)

    // Live controls and the live transcript feed, touched from the audio threads.
    private let gate = NSLock()
    private var isPaused = false
    private var isMicMuted = false
    private var liveMic: [Float] = []
    private var liveSystem: [Float] = []
    private var micWritten = 0
    private var systemWritten = 0
    private var liveMicStart = 0
    private var liveSystemStart = 0
    private var micLevelValue: Float = 0
    private var systemLevelValue: Float = 0
    // Wall-clock bookkeeping that keeps each track in step with real time.
    private var micStartAt: Date?
    private var systemStartAt: Date?
    private var pausedAccum: TimeInterval = 0
    private var pausedSince: Date?
    /// Audio went to the Mac's own speakers, so the microphone heard the call too.
    private(set) var outputWasSpeakers = false
    private static let rate = 16_000.0

    /// Both tracks stop taking audio; the meeting stays one recording.
    var paused: Bool {
        get { gate.withLock { isPaused } }
        set {
            gate.withLock {
                guard newValue != isPaused else { return }
                isPaused = newValue
                if newValue {
                    pausedSince = Date()
                } else if let since = pausedSince {
                    pausedAccum += Date().timeIntervalSince(since)
                    pausedSince = nil
                }
            }
        }
    }

    /// The microphone track records silence, so the two tracks stay in step.
    var micMuted: Bool {
        get { gate.withLock { isMicMuted } }
        set { gate.withLock { isMicMuted = newValue } }
    }

    /// Recent loudness of each side, 0…1, for the meters in the island.
    var levels: (mic: Float, system: Float) {
        gate.withLock { (micLevelValue, systemLevelValue) }
    }

    /// Where the meeting is now on the microphone track's clock, in seconds — the
    /// clock the transcript uses, so marks and notes land between the right lines.
    var position: TimeInterval {
        gate.withLock { Double(micWritten) / Self.rate }
    }

    /// Seconds the system track started after the microphone track, known once both
    /// delivered audio (0 before that).
    var liveSystemOffset: TimeInterval {
        guard let mic = micWriter?.firstSampleAt, let system = systemWriter?.firstSampleAt else { return 0 }
        return system.timeIntervalSince(mic)
    }

    /// Audio recorded since the last call, with each piece's start on its own track.
    func drainLive() -> (mic: [Float], micStart: TimeInterval, system: [Float], systemStart: TimeInterval) {
        gate.withLock {
            let result = (
                liveMic, Double(liveMicStart) / Self.rate, liveSystem, Double(liveSystemStart) / Self.rate
            )
            liveMicStart += liveMic.count
            liveSystemStart += liveSystem.count
            liveMic.removeAll(keepingCapacity: true)
            liveSystem.removeAll(keepingCapacity: true)
            return result
        }
    }

    /// Takes one chunk for a track: drops it while paused, silences a muted mic,
    /// remembers it for the live transcript and measures its loudness.
    private func accept(_ samples: [Float], microphone: Bool) -> [Float]? {
        gate.lock()
        defer { gate.unlock() }
        guard !isPaused else {
            if microphone { micLevelValue = 0 } else { systemLevelValue = 0 }
            return nil
        }
        var out = microphone && isMicMuted ? [Float](repeating: 0, count: samples.count) : samples
        // The system tap only delivers while something plays: a quiet stretch of the call
        // would simply be missing and everything after it would slide earlier, out of step
        // with the microphone. Fill such gaps with silence measured on the wall clock
        // (time on pause is left out — a pause drops audio on purpose).
        let now = Date()
        let chunkSeconds = Double(out.count) / Self.rate
        let start: Date
        if microphone {
            if micStartAt == nil { micStartAt = now.addingTimeInterval(-chunkSeconds) }
            start = micStartAt!
        } else {
            if systemStartAt == nil { systemStartAt = now.addingTimeInterval(-chunkSeconds) }
            start = systemStartAt!
        }
        let expected = Int((now.timeIntervalSince(start) - pausedAccum) * Self.rate)
        let written = microphone ? micWritten : systemWritten
        let gap = expected - written - out.count
        if gap > Int(0.3 * Self.rate) {
            out = [Float](repeating: 0, count: gap) + out
        }
        var sum: Float = 0
        for v in out { sum += v * v }
        let level = min(1, (out.isEmpty ? 0 : (sum / Float(out.count)).squareRoot()) * 14)
        if microphone {
            liveMic.append(contentsOf: out)
            micWritten += out.count
            micLevelValue = micLevelValue * 0.6 + level * 0.4
        } else {
            liveSystem.append(contentsOf: out)
            systemWritten += out.count
            systemLevelValue = systemLevelValue * 0.6 + level * 0.4
        }
        return out
    }

    private func resetLive() {
        gate.withLock {
            isPaused = false
            isMicMuted = false
            liveMic.removeAll()
            liveSystem.removeAll()
            micWritten = 0
            systemWritten = 0
            liveMicStart = 0
            liveSystemStart = 0
            micLevelValue = 0
            systemLevelValue = 0
            micStartAt = nil
            systemStartAt = nil
            pausedAccum = 0
            pausedSince = nil
        }
    }

    /// Where meeting audio lives until it is transcribed.
    static let rootDirectory: URL = RecordingVault.base.appendingPathComponent("Meetings", isDirectory: true)

    /// A track file in a meeting folder: CAF from current builds, WAV from older ones.
    static func trackURL(in directory: URL, named name: String) -> URL? {
        for ext in ["caf", "wav"] {
            let url = directory.appendingPathComponent("\(name).\(ext)")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// Whether a saved meeting played through speakers (unknown for older ones: assume yes).
    static func savedSpeakers(in directory: URL) -> Bool {
        guard let text = try? String(contentsOf: directory.appendingPathComponent("speakers.txt"), encoding: .utf8)
        else { return true }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) != "0"
    }

    /// The system-track offset saved when a meeting stopped (0 if it never stopped cleanly).
    static func savedOffset(in directory: URL) -> TimeInterval {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("offset.txt")),
            let text = String(data: data, encoding: .utf8), let value = Double(text)
        else { return 0 }
        return value
    }

    /// Starts both tracks off the main thread. `onMicReady` fires (main queue) once the
    /// microphone delivers audio; `completion` gets a note when system audio could not
    /// be captured (the meeting still records the microphone), or the error that stopped it.
    func start(
        microphoneDevice: AudioDeviceID?, onMicReady: @escaping () -> Void,
        completion: @escaping (Result<String?, Error>) -> Void
    ) {
        control.async { [self] in
            do {
                let note = try startTracks(microphoneDevice: microphoneDevice, onMicReady: onMicReady)
                DispatchQueue.main.async { completion(.success(note)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func startTracks(microphoneDevice: AudioDeviceID?, onMicReady: @escaping () -> Void) throws -> String? {
        let dir = Self.rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        directory = dir
        startedAt = Date()
        resetLive()
        outputWasSpeakers = AudioDevices.defaultOutputIsSpeakers()
        try? (outputWasSpeakers ? "1" : "0").write(
            to: dir.appendingPathComponent("speakers.txt"), atomically: true, encoding: .utf8)

        let mic = try TrackWriter(url: dir.appendingPathComponent("microphone.caf"))
        micWriter = mic
        microphone.label = "meeting mic"
        microphone.onSamples = { [weak self] samples in
            guard let self, let kept = self.accept(samples, microphone: true) else { return }
            mic.append(kept)
        }
        microphone.onFirstBuffer = { DispatchQueue.main.async(execute: onMicReady) }

        // Start the system tap on another thread while the microphone wakes up.
        let group = DispatchGroup()
        var systemNote: String?
        if #available(macOS 14.2, *) {
            group.enter()
            DispatchQueue.global(qos: .userInteractive).async { [self] in
                defer { group.leave() }
                do {
                    let writer = try TrackWriter(url: dir.appendingPathComponent("system.caf"))
                    let capture = SystemAudioCapture()
                    capture.onSamples = { [weak self] samples in
                        guard let self, let kept = self.accept(samples, microphone: false) else { return }
                        writer.append(kept)
                    }
                    try capture.start()
                    systemWriter = writer
                    system = capture
                } catch {
                    DiagnosticLog.write("meeting system audio failed: \(error.localizedDescription)")
                    systemNote = tr("Звук системи недоступний — записую тільки мікрофон.", "System audio unavailable — recording the mic only.")
                }
            }
        } else {
            systemNote = tr("Звук системи пишеться лише на macOS 14.2 і новіших — записую тільки мікрофон.", "System audio needs macOS 14.2 or later — recording the mic only.")
        }

        var micError: Error?
        do {
            try microphone.start(device: microphoneDevice)
        } catch {
            micError = error
        }
        group.wait()

        if let micError {
            stopTracks()
            if let directory { RecordingVault.remove(directory) }
            directory = nil
            throw micError
        }
        return systemNote
    }

    /// Stops recording and closes both files off the calling thread: tearing down the
    /// audio devices can block for seconds. `completion` runs on the main queue. A start
    /// asked for afterwards runs after this stop (same serial queue).
    func stop(completion: @escaping (Tracks?) -> Void) {
        control.async { [self] in
            let tracks = stopTracks()
            DispatchQueue.main.async { completion(tracks) }
        }
    }

    @discardableResult
    private func stopTracks() -> Tracks? {
        _ = microphone.stop()
        microphone.onSamples = nil
        microphone.onFirstBuffer = nil
        if #available(macOS 14.2, *), let capture = system as? SystemAudioCapture {
            capture.stop()
            capture.onSamples = nil
        }
        system = nil
        micWriter?.close()
        systemWriter?.close()
        defer {
            micWriter = nil
            systemWriter = nil
            directory = nil
        }
        guard let directory, let micWriter else { return nil }

        var offset: TimeInterval = 0
        if let micStart = micWriter.firstSampleAt, let systemStart = systemWriter?.firstSampleAt {
            offset = systemStart.timeIntervalSince(micStart)
        }
        try? String(offset).data(using: .utf8)?.write(to: directory.appendingPathComponent("offset.txt"))
        DiagnosticLog.write(
            "meeting tracks mic=\(micWriter.firstSampleAt.map { Int($0.timeIntervalSince(startedAt) * 1000) } ?? -1)ms "
                + "system=\(systemWriter?.firstSampleAt.map { Int($0.timeIntervalSince(startedAt) * 1000) } ?? -1)ms")
        return Tracks(
            directory: directory, microphone: micWriter.url,
            system: systemWriter?.firstSampleAt == nil ? nil : systemWriter?.url,
            duration: Date().timeIntervalSince(startedAt), systemOffset: offset,
            outputWasSpeakers: outputWasSpeakers)
    }
}

/// Appends 16 kHz mono Float32 chunks to a CAF file on its own serial queue.
private final class TrackWriter {
    let url: URL
    /// When the first audio reached this track (wall clock), for lining tracks up.
    private(set) var firstSampleAt: Date?
    private let file: AVAudioFile
    private let format = RecordingVault.format
    private let queue = DispatchQueue(label: "app.dictator.slovo.track-writer")
    private var closed = false

    init(url: URL) throws {
        self.url = url
        file = try AVAudioFile(
            forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func append(_ samples: [Float]) {
        let arrived = Date()
        queue.async { [self] in
            guard !closed, !samples.isEmpty,
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
                let channel = buffer.floatChannelData?[0]
            else { return }
            if firstSampleAt == nil {
                // The chunk ends now; its first sample was captured this long ago.
                firstSampleAt = arrived.addingTimeInterval(-Double(samples.count) / format.sampleRate)
            }
            samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            try? file.write(from: buffer)
        }
    }

    /// Flushes pending writes.
    func close() {
        queue.sync { closed = true }
    }
}
