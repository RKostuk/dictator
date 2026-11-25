import Foundation

/// Keeps transcripts in ~/Library/Application Support/Dictator/history.json.
enum HistoryStore {
    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Dictator", isDirectory: true)
            .appendingPathComponent("history.json")
    }

    static func load() -> [Transcript] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Transcript].self, from: data)) ?? []
    }

    static func save(_ items: [Transcript]) {
        let url = fileURL
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        DispatchQueue.global(qos: .utility).async {
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try encoder.encode(items)
                try data.write(to: url, options: .atomic)
            } catch {
                NSLog("Dictator: could not save history: \(error)")
            }
        }
    }
}
