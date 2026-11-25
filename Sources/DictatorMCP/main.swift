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

struct MeetingTask: Codable {
    var text: String
    var owner: String?
    var done: Bool?
}

struct MeetingNote: Codable {
    var time: Double
    var text: String
    var afterCall: Bool?
}

struct Recording: Codable {
    var id: String
    var text: String
    var date: Date
    var duration: Double
    var kind: String?
    var segments: [Segment]?
    var failed: Bool?
    // Meetings: written on-device by Apple's model, plus the user's ★ marks and comments.
    var title: String?
    var tldr: String?
    var decisions: [String]?
    var tasks: [MeetingTask]?
    var summary: [String]?
    var marks: [Double]?
    var notes: [MeetingNote]?

    var isMeeting: Bool { kind == "meeting" }

    /// Everything a search should look through.
    var searchable: String {
        ([text, title ?? "", tldr ?? ""] + (decisions ?? []) + (tasks ?? []).map(\.text) + (notes ?? []).map(\.text)
            + (summary ?? [])).joined(separator: "\n")
    }

    /// The turn spoken at a moment, else the last one before it.
    func turn(at time: Double) -> Segment? {
        guard let segments, !segments.isEmpty else { return nil }
        if let hit = segments.first(where: { $0.start <= time && time <= $0.end + 1 }) { return hit }
        return segments.last(where: { $0.start <= time }) ?? segments.first
    }
}

func clock(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    return String(format: "%d:%02d", total / 60, total % 60)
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
        if let title = r.title { item["title"] = title }
        if let tldr = r.tldr { item["summary"] = tldr }
        let open = (r.tasks ?? []).filter { $0.done != true }.count
        if open > 0 { item["open_tasks"] = open }
        if let marks = r.marks, !marks.isEmpty { item["marked_moments"] = marks.count }
        if let notes = r.notes, !notes.isEmpty { item["comments"] = notes.count }
    }
    return item
}

func taskJSON(_ t: MeetingTask) -> [String: Any] {
    var task: [String: Any] = ["text": t.text, "done": t.done == true]
    if let owner = t.owner { task["owner"] = owner }
    return task
}

func full(_ r: Recording) -> [String: Any] {
    var item = summary(r, previewLength: 0)
    item.removeValue(forKey: "preview")
    item["text"] = r.text
    if r.isMeeting {
        item["turns"] = (r.segments ?? []).map { ["speaker": $0.speaker, "text": $0.text] }
        if let decisions = r.decisions, !decisions.isEmpty { item["decisions"] = decisions }
        if let tasks = r.tasks, !tasks.isEmpty { item["tasks"] = tasks.map(taskJSON) }
        if r.tldr == nil, let points = r.summary, !points.isEmpty { item["key_points"] = points }
        if let marks = r.marks, !marks.isEmpty {
            item["marked_moments"] = marks.map { time -> [String: Any] in
                var mark: [String: Any] = ["time": clock(time)]
                if let turn = r.turn(at: time) { mark["speaker"] = turn.speaker; mark["said"] = turn.text }
                return mark
            }
        }
        if let notes = r.notes, !notes.isEmpty {
            item["comments"] = notes.map { note -> [String: Any] in
                var comment: [String: Any] = [
                    "time": clock(note.time), "text": note.text,
                    "added": note.afterCall == true ? "after the call" : "during the call",
                ]
                if let turn = r.turn(at: note.time) { comment["about"] = "\(turn.speaker): \(turn.text)" }
                return comment
            }
        }
    }
    return item
}

func filtered(_ args: [String: Any]) -> [Recording] {
    var items = loadHistory()
    if let type = args["type"] as? String, type != "all" {
        items = items.filter { type == "meeting" ? $0.isMeeting : !$0.isMeeting }
    }
    if let query = (args["query"] as? String)?.trimmingCharacters(in: .whitespaces), !query.isEmpty {
        items = items.filter { $0.searchable.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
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
            "List the user's recent Слово recordings (voice dictations and meeting transcripts), newest first, with a short preview. Meetings also carry their title, a one-paragraph summary and counts of open tasks, ★ marked moments and comments. Use get_recording for the full text.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "type": ["type": "string", "enum": ["all", "dictation", "meeting"], "description": "Filter by kind. Default all."],
                "query": [
                    "type": "string",
                    "description": "Only recordings whose text, meeting title, summary, decisions, tasks or comments contain this (case-insensitive).",
                ],
                "since": ["type": "string", "description": "ISO 8601 date-time; only recordings at or after it."],
                "limit": ["type": "integer", "description": "Maximum results, default 20, max 200."],
            ],
        ],
    ],
    [
        "name": "get_recording",
        "description":
            "Get one recording in full by id. Meetings include speaker turns (\"Я\" is the user; other participants are \"Співрозмовник N\" or their name when it was clear from the call), plus title, summary, decisions, tasks with owners, ★ moments the user marked as important (with what was said then) and the user's comments.",
        "inputSchema": [
            "type": "object",
            "properties": ["id": ["type": "string", "description": "Recording id from list_recordings."]],
            "required": ["id"],
        ],
    ],
    [
        "name": "latest_meeting",
        "description":
            "Get the most recent meeting in full: speaker turns, title, summary, decisions, tasks, ★ moments and comments.",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
    ],
    [
        "name": "list_tasks",
        "description":
            "Tasks agreed in the user's meetings (from the on-device meeting summaries), newest meeting first, with owner and the meeting they came from. Open tasks only unless include_done is true.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "include_done": ["type": "boolean", "description": "Also list tasks the user ticked off. Default false."],
                "since": ["type": "string", "description": "ISO 8601 date-time; only meetings at or after it."],
                "limit": ["type": "integer", "description": "Maximum tasks, default 50, max 200."],
            ],
        ],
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
    case "list_tasks":
        let includeDone = (args["include_done"] as? Bool) ?? false
        let limit = min(max((args["limit"] as? Int) ?? 50, 1), 200)
        var meetingArgs = args
        meetingArgs["type"] = "meeting"
        meetingArgs.removeValue(forKey: "query")
        var tasks: [[String: Any]] = []
        for r in filtered(meetingArgs) {
            for t in r.tasks ?? [] where includeDone || t.done != true {
                var task = taskJSON(t)
                task["meeting_id"] = r.id
                task["meeting"] = r.title ?? "Мітинг \(stamp.string(from: r.date))"
                task["date"] = stamp.string(from: r.date)
                tasks.append(task)
            }
        }
        return ["total": tasks.count, "tasks": Array(tasks.prefix(limit))]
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
            "serverInfo": ["name": "slovo", "version": "0.2.0"],
            "instructions":
                "Read-only access to the user's Слово voice dictations and meeting transcripts (mostly Ukrainian). In meetings, \"Я\" is the user. Meeting titles, summaries, decisions and tasks are written on-device by Apple's model and can be imperfect; ★ moments and comments come from the user.",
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
