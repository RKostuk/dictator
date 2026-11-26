import FluidAudio
import Foundation

/// Runs moondream/parakeet-ultra on-device through FluidAudio's Core ML build
/// (`FluidInference/parakeet-ultra-coreml`, ~630 MB, Neural Engine).
actor Transcriber {
    private var manager: AsrManager?

    static let version: AsrModelVersion = .ultra

    static var modelDirectory: URL {
        AsrModels.defaultCacheDirectory(for: version)
    }

    /// True when the model files are already on disk (no download needed).
    static func isDownloaded() -> Bool {
        AsrModels.modelsExist(at: modelDirectory, version: version)
    }

    var isReady: Bool { manager != nil }

    /// Downloads (if needed) and loads the model.
    /// `progress` receives 0…1 and whether the step is the final Core ML compile.
    func prepare(progress: @escaping @Sendable (Double, Bool) -> Void) async throws {
        if manager != nil { return }
        let models = try await AsrModels.downloadAndLoad(
            version: Self.version,
            progressHandler: { update in
                var compiling = false
                if case .compiling(_) = update.phase { compiling = true }
                progress(update.fractionCompleted, compiling)
            })
        let asr = AsrManager(config: .default)
        try await asr.loadModels(models)
        manager = asr
    }

    /// Transcribes 16 kHz mono samples. `languageCode` nil or "auto" lets the model decide.
    func transcribe(_ samples: [Float], languageCode: String?) async throws -> String {
        guard let manager else { throw TranscriberError.notReady }
        // Less than a third of a second is almost certainly an accidental tap.
        guard samples.count >= 5_000 else { return "" }

        let layers = await manager.decoderLayerCount
        var state = TdtDecoderState.make(decoderLayers: layers)
        let result = try await manager.transcribe(samples, decoderState: &state, language: Self.language(languageCode))
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Transcribes a recorded track from disk (long files are processed in chunks) and
    /// returns its words with their times, for lining up who said what in a meeting.
    func words(in url: URL, languageCode: String?) async throws -> [WordTiming] {
        guard let manager else { throw TranscriberError.notReady }
        let layers = await manager.decoderLayerCount
        var state = TdtDecoderState.make(decoderLayers: layers)
        let result = try await manager.transcribe(url, decoderState: &state, language: Self.language(languageCode))
        if let timings = result.tokenTimings, !timings.isEmpty {
            return buildWordTimings(from: timings)
        }
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? [] : [WordTiming(word: text, startTime: 0, endTime: result.duration)]
    }

    /// Words with times for samples already in memory (a live meeting chunk);
    /// `offset` moves them to where the chunk sits on its track.
    func words(samples: [Float], offset: TimeInterval, languageCode: String?) async throws -> [WordTiming] {
        guard let manager else { throw TranscriberError.notReady }
        guard samples.count >= 8_000 else { return [] }
        let layers = await manager.decoderLayerCount
        var state = TdtDecoderState.make(decoderLayers: layers)
        let result = try await manager.transcribe(samples, decoderState: &state, language: Self.language(languageCode))
        guard let timings = result.tokenTimings, !timings.isEmpty else { return [] }
        return buildWordTimings(from: timings).map {
            WordTiming(word: $0.word, startTime: $0.startTime + offset, endTime: $0.endTime + offset)
        }
    }

    private static func language(_ code: String?) -> Language? {
        guard let code, code != "auto" else { return nil }
        return Language(rawValue: code)
    }

    func deleteModel() throws {
        manager = nil
        let dir = Self.modelDirectory
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    enum TranscriberError: LocalizedError {
        case notReady
        var errorDescription: String? { tr("Модель Parakeet ще не завантажена.", "The Parakeet model isn't downloaded yet.") }
    }
}
