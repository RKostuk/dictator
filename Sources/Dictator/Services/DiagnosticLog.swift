import AppKit
import Foundation

/// Plain-text diagnostics in ~/Library/Application Support/Dictator/diagnostics.log,
/// readable without `log show` privileges. Used to trace why a paste did not land.
enum DiagnosticLog {
    static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dictator", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("diagnostics.log")
    }()

    private static let queue = DispatchQueue(label: "app.dictator.slovo.diagnostics")
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func write(_ message: String) {
        let line = "\(stamp.string(from: Date())) \(message)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    /// Which app has the keyboard right now, and whether it is us.
    static var frontmost: String {
        let app = NSWorkspace.shared.frontmostApplication
        let id = app?.bundleIdentifier ?? app?.localizedName ?? "nil"
        return app == NSRunningApplication.current ? "\(id) (self)" : id
    }
}
