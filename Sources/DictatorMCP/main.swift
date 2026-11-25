import Foundation

// A read-only MCP server (stdio, JSON-RPC 2.0) over Слово's history, so an agent can
// look through dictations and meetings on its own. It only reads
// ~/Library/Application Support/Dictator/history.json; it never records or changes anything.

// MARK: History

struct Segment: Codable {
    var speaker: String
    var start: Double
    var end: Double
    var text: String
}

struct Recording: Codable {
    var id: String
    var text: String
    var date: Date
    var duration: Double
    var kind: String?
    var segments: [Segment]?
    var failed: Bool?

    var isMeeting: Bool { kind == "meeting" }
}

let historyURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Dictator/history.json")

func loadHistory() -> [Recording] {
    guard let data = try? Data(contentsOf: historyURL) else { return [] }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    // Failed recordings have no text yet; agents only see finished transcripts.
    return ((try? decoder.decode([Recording].self, from: data)) ?? []).filter { $0.failed != true }
}

let stamp: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.timeZone = .current
    f.formatOptions = [.withInternetDateTime]
    return f
}()

func summary(_ r: Recording, previewLength: Int = 200) -> [String: Any] {
    var item: [String: Any] = [
        "id": r.id,
        "type": r.isMeeting ? "meeting" : "dictation",
        "date": stamp.string(from: r.date),
        "duration_seconds": Int(r.duration.rounded()),
        "preview": String(r.text.prefix(previewLength)),
    ]
    if r.isMeeting {
        var speakers: [String] = []
        for s in r.segments ?? [] where !speakers.contains(s.speaker) { speakers.append(s.speaker) }
        item["speakers"] = speakers
    }
    return item
}

func full(_ r: Recording) -> [String: Any] {
    var item = summary(r, previewLength: 0)
    item.removeValue(forKey: "preview")
    item["text"] = r.text
    if r.isMeeting {
        item["turns"] = (r.segments ?? []).map { ["speaker": $0.speaker, "text": $0.text] }
    }
    return item
}

func filtered(_ args: [String: Any]) -> [Recording] {
    var items = loadHistory()
    if let type = args["type"] as? String, type != "all" {
        items = items.filter { type == "meeting" ? $0.isMeeting : !$0.isMeeting }
    }
    if let query = (args["query"] as? String)?.trimmingCharacters(in: .whitespaces), !query.isEmpty {
        items = items.filter { $0.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
    if let since = args["since"] as? String, let date = stamp.date(from: since) ?? ISO8601DateFormatter().date(from: since) {
        items = items.filter { $0.date >= date }
    }
    return items
}

// MARK: Tools

let tools: [[String: Any]] = [
    [
        "name": "list_recordings",
        "description":
            "List the user's recent Слово recordings (voice dictations and meeting transcripts), newest first, with a short preview. Use get_recording for the full text.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "type": ["type": "string", "enum": ["all", "dictation", "meeting"], "description": "Filter by kind. Default all."],
                "query": ["type": "string", "description": "Only recordings whose text contains this (case-insensitive)."],
                "since": ["type": "string", "description": "ISO 8601 date-time; only recordings at or after it."],
                "limit": ["type": "integer", "description": "Maximum results, default 20, max 200."],
            ],
        ],
    ],
    [
        "name": "get_recording",
        "description":
            "Get one recording in full by id. Meetings include speaker turns (\"Я\" is the user; \"Співрозмовник N\" are other participants).",
        "inputSchema": [
            "type": "object",
            "properties": ["id": ["type": "string", "description": "Recording id from list_recordings."]],
            "required": ["id"],
        ],
    ],
    [
        "name": "latest_meeting",
        "description": "Get the most recent meeting transcript in full, with speaker turns.",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
    ],
]

enum ToolError: Error { case message(String) }

/// The switch in Слово → Налаштування → Агенти (MCP), read from the app's preferences.
var accessAllowed: Bool {
    // CFPreferences reads the app's domain directly, whether this binary runs inside
    // the app bundle (where it shares the bundle id) or from a build folder.
    CFPreferencesAppSynchronize("app.dictator.slovo" as CFString)
    return (CFPreferencesCopyAppValue("mcpEnabled" as CFString, "app.dictator.slovo" as CFString) as? Bool) ?? false
}

func call(_ name: String, _ args: [String: Any]) throws -> Any {
    guard accessAllowed else {
        throw ToolError.message(
            "Доступ агентів до історії Слова вимкнено. Увімкніть: Слово → Налаштування → Агенти (MCP). / Agent access is turned off in Слово's settings.")
    }
    switch name {
    case "list_recordings":
        let limit = min(max((args["limit"] as? Int) ?? 20, 1), 200)
        let items = filtered(args)
        return ["total": items.count, "recordings": items.prefix(limit).map { summary($0) }]
    case "get_recording":
        guard let id = args["id"] as? String else { throw ToolError.message("id is required") }
        guard let r = loadHistory().first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw ToolError.message("No recording with id \(id)")
        }
        return full(r)
    case "latest_meeting":
        guard let r = loadHistory().first(where: { $0.isMeeting }) else { throw ToolError.message("No meetings yet") }
        return full(r)
    default:
        throw ToolError.message("Unknown tool \(name)")
    }
}

// MARK: JSON-RPC over stdio

func send(_ object: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0A)
    FileHandle.standardOutput.write(data)
}

func reply(_ id: Any, result: Any) { send(["jsonrpc": "2.0", "id": id, "result": result]) }
func fail(_ id: Any, code: Int, _ message: String) {
    send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
}

func text(_ value: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .withoutEscapingSlashes]),
        let string = String(data: data, encoding: .utf8)
    else { return "\(value)" }
    return string
}

while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let data = line.data(using: .utf8),
        let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let method = message["method"] as? String
    else { continue }
    guard let id = message["id"] else { continue }  // notifications need no answer
    let params = message["params"] as? [String: Any] ?? [:]

    switch method {
    case "initialize":
        reply(id, result: [
            "protocolVersion": (params["protocolVersion"] as? String) ?? "2025-06-18",
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "slovo", "version": "0.1.0"],
            "instructions":
                "Read-only access to the user's Слово voice dictations and meeting transcripts (mostly Ukrainian). In meetings, \"Я\" is the user.",
        ])
    case "ping":
        reply(id, result: [String: Any]())
    case "tools/list":
        reply(id, result: ["tools": tools])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        do {
            let value = try call(name, args)
            reply(id, result: ["content": [["type": "text", "text": text(value)]]])
        } catch ToolError.message(let message) {
            reply(id, result: ["content": [["type": "text", "text": message]], "isError": true])
        } catch {
            reply(id, result: ["content": [["type": "text", "text": "\(error)"]], "isError": true])
        }
    default:
        fail(id, code: -32601, "Method not found: \(method)")
    }
}
