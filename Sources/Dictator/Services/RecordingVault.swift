import AVFoundation
import Foundation

/// Keeps a recording's audio on disk until its transcript is safely in history, so a
/// failed or interrupted transcription (an error, a missing model, the app quitting)
/// never loses what was said. Audio is written as CAF: unlike WAV, a CAF file that was
/// never closed — the app crashed mid-meeting — still reads back in full.
enum RecordingVault {
    static let base: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Dictator", isDirectory: true)

    /// Single dictations waiting for (or failed at) transcription.
    static let pendingDirectory = base.appendingPathComponent("Pending", isDirectory: true)

    static let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    /// Path relative to `base`, as stored in `Transcript.audioFile`.
    static func relativePath(_ url: URL) -> String {
        let root = base.standardizedFileURL.path + "/"
        let full = url.standardizedFileURL.path
        return full.hasPrefix(root) ? String(full.dropFirst(root.count)) : full
    }

    static func url(forRelative path: String) -> URL {
        path.hasPrefix("/") ? URL(fileURLWithPath: path) : base.appendingPathComponent(path)
    }

    /// Writes one dictation's samples and returns the file.
    static func save(_ samples: [Float], id: UUID) throws -> URL {
        try FileManager.default.createDirectory(at: pendingDirectory, withIntermediateDirectories: true)
        let url = pendingDirectory.appendingPathComponent("\(id.uuidString).caf")
        let file = try AVAudioFile(
            forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, samples.count))),
            let channel = buffer.floatChannelData?[0]
        else { return url }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        try file.write(from: buffer)
        return url
    }

    /// Reads a saved file back as 16 kHz mono samples.
    static func load(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else {
            return []
        }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    /// Length of an audio file in seconds (0 when unreadable).
    static func duration(of url: URL) -> TimeInterval {
        guard let file = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Audio left behind by a run that ended before its transcript was saved:
    /// dictations in Pending/, meetings in Meetings/<id>/. Anything history already
    /// points at is skipped.
    static func orphans(known: Set<String>) -> [Transcript] {
        let fm = FileManager.default
        var found: [Transcript] = []

        let pending = (try? fm.contentsOfDirectory(at: pendingDirectory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for url in pending where url.pathExtension == "caf" {
            let rel = relativePath(url)
            guard !known.contains(rel) else { continue }
            let seconds = duration(of: url)
            guard seconds >= 0.4 else {
                remove(url)
                continue
            }
            found.append(
                Transcript(
                    text: "", date: creationDate(url), duration: seconds, audioFile: rel, failed: true))
        }

        let meetings = (try? fm.contentsOfDirectory(at: MeetingRecorder.rootDirectory, includingPropertiesForKeys: nil)) ?? []
        for dir in meetings where dir.hasDirectoryPath {
            let rel = relativePath(dir)
            guard !known.contains(rel) else { continue }
            guard let mic = MeetingRecorder.trackURL(in: dir, named: "microphone") else {
                remove(dir)
                continue
            }
            // Older builds wrote WAV, whose length lives in a header written on close:
            // a meeting cut short by a crash or quit reads back as empty until repaired.
            for name in ["microphone", "system"] {
                if let url = MeetingRecorder.trackURL(in: dir, named: name), url.pathExtension == "wav" {
                    repairWAVHeader(url)
                }
            }
            let seconds = duration(of: mic)
            guard seconds >= 1 else {
                remove(dir)
                continue
            }
            found.append(
                Transcript(
                    text: "", date: creationDate(dir), duration: seconds, kind: .meeting, audioFile: rel, failed: true))
        }
        return found
    }

    /// Rewrites the RIFF and data chunk sizes of a WAV file that was never closed so
    /// they cover everything actually on disk.
    static func repairWAVHeader(_ url: URL) {
        guard var data = try? Data(contentsOf: url), data.count > 12,
            data.prefix(4) == Data("RIFF".utf8), data[8..<12] == Data("WAVE".utf8)
        else { return }
        func readUInt32(_ at: Int) -> UInt32 {
            data[at..<at + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        }
        func writeUInt32(_ value: UInt32, at: Int) {
            for i in 0..<4 { data[at + i] = UInt8((value >> (8 * UInt32(i))) & 0xFF) }
        }
        var offset = 12
        while offset + 8 <= data.count {
            let id = String(decoding: data[offset..<offset + 4], as: UTF8.self)
            if id == "data" {
                let actual = UInt32(data.count - offset - 8)
                guard readUInt32(offset + 4) != actual else { return }
                writeUInt32(actual, at: offset + 4)
                writeUInt32(UInt32(data.count - 8), at: 4)
                try? data.write(to: url, options: .atomic)
                DiagnosticLog.write("repaired WAV header \(url.lastPathComponent) bytes=\(actual)")
                return
            }
            let size = Int(readUInt32(offset + 4))
            offset += 8 + size + (size & 1)
        }
    }

    private static func creationDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
    }
}
