import AVFoundation
import Foundation

/// Records a meeting as two 16 kHz mono tracks on disk: the microphone ("me") and
/// everything the Mac plays ("them"). Keeping them apart tells the speakers apart for
/// free, and writing to disk keeps an hour-long call out of memory.
final class MeetingRecorder {
    struct Tracks {
        var directory: URL
        var microphone: URL
        var system: URL?
        var duration: TimeInterval
    }

    private let microphone = AudioRecorder()
    private var system: AnyObject?
    private var micWriter: TrackWriter?
    private var systemWriter: TrackWriter?
    private var directory: URL?
    private var startedAt = Date()

    /// Where meeting audio lives until it is transcribed.
    static let rootDirectory: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dictator/Meetings", isDirectory: true)
    }()

    /// Starts both tracks. Returns a note when system audio could not be captured
    /// (the meeting still records the microphone).
    @discardableResult
    func start(microphoneDevice: AudioDeviceID?) throws -> String? {
        let dir = Self.rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        directory = dir

        let mic = try TrackWriter(url: dir.appendingPathComponent("microphone.wav"))
        micWriter = mic
        microphone.onSamples = { mic.append($0) }
        try microphone.start(device: microphoneDevice)
        startedAt = Date()

        guard #available(macOS 14.2, *) else {
            return "Звук системи пишеться лише на macOS 14.2 і новіших — записую тільки мікрофон."
        }
        do {
            let writer = try TrackWriter(url: dir.appendingPathComponent("system.wav"))
            let capture = SystemAudioCapture()
            capture.onSamples = { writer.append($0) }
            try capture.start()
            systemWriter = writer
            system = capture
            return nil
        } catch {
            DiagnosticLog.write("meeting system audio failed: \(error.localizedDescription)")
            systemWriter = nil
            return "Звук системи недоступний — записую тільки мікрофон."
        }
    }

    /// Stops recording and closes both files.
    func stop() -> Tracks? {
        _ = microphone.stop()
        microphone.onSamples = nil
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
        return Tracks(
            directory: directory, microphone: micWriter.url, system: systemWriter?.url,
            duration: Date().timeIntervalSince(startedAt))
    }
}

/// Appends 16 kHz mono Float32 chunks to a WAV file on its own serial queue.
private final class TrackWriter {
    let url: URL
    private let file: AVAudioFile
    private let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let queue = DispatchQueue(label: "app.dictator.slovo.track-writer")
    private var closed = false

    init(url: URL) throws {
        self.url = url
        file = try AVAudioFile(
            forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func append(_ samples: [Float]) {
        queue.async { [self] in
            guard !closed, !samples.isEmpty,
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
                let channel = buffer.floatChannelData?[0]
            else { return }
            samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            try? file.write(from: buffer)
        }
    }

    /// Flushes pending writes. AVAudioFile finalises the WAV header when released.
    func close() {
        queue.sync { closed = true }
    }
}
