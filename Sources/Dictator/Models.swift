import Foundation
import SwiftUI

enum RecordMode: String, CaseIterable, Codable {
    case tap
    case hold

    var title: String { self == .tap ? tr("Натиснути", "Tap") : tr("Утримувати", "Hold") }
    var symbol: String { self == .tap ? "smallcircle.filled.circle" : "hand.point.up.left" }
    /// `key` is the dictation shortcut as text: "Правий ⌘".
    func caption(key: String) -> String {
        switch self {
        case .tap: return tr("Натисніть кнопку або \(key), щоб почати, і ще раз — щоб зупинити.", "Press the button or \(key) to start, and again to stop.")
        case .hold: return tr("Утримуйте кнопку або \(key), поки говорите. Відпустіть — і текст готовий.", "Hold the button or \(key) while you speak. Let go and the text is ready.")
        }
    }
}

enum AfterAction: String, CaseIterable, Codable {
    case pasteAndCopy
    case copyOnly
    case pasteOnly
    case nothing

    var title: String {
        switch self {
        case .pasteAndCopy: return tr("Вставити й скопіювати", "Paste and copy")
        case .copyOnly: return tr("Скопіювати", "Copy")
        case .pasteOnly: return tr("Вставити", "Paste")
        case .nothing: return tr("Нічого", "Nothing")
        }
    }

    var pastes: Bool { self == .pasteAndCopy || self == .pasteOnly }

    var caption: String {
        switch self {
        case .pasteAndCopy: return tr("Текст з’явиться там, де стоїть курсор, і залишиться в буфері обміну.", "Text appears at the cursor and stays on the clipboard.")
        case .copyOnly: return tr("Текст потрапить у буфер обміну. Вставте його самі — ⌘V.", "Text goes to the clipboard. Paste it yourself with ⌘V.")
        case .pasteOnly: return tr("Текст з’явиться там, де стоїть курсор. Буфер обміну не зміниться.", "Text appears at the cursor. The clipboard stays as it was.")
        case .nothing: return tr("Текст лише збережеться в історії. Нічого не вставляється й не копіюється.", "Text is only saved to history. Nothing is pasted or copied.")
        }
    }
}

struct Transcript: Identifiable, Codable, Hashable {
    var id = UUID()
    var text: String
    var date: Date
    var duration: TimeInterval
    /// nil for dictation; optional so history saved by older builds still loads.
    var kind: TranscriptKind? = nil
    /// Who said what and when — meetings only.
    var segments: [SpeakerSegment]? = nil
    /// Audio kept until the transcript is safe: a file (dictation) or a folder (meeting),
    /// relative to Application Support/Dictator. nil once transcribed.
    var audioFile: String? = nil
    /// Transcription failed or was interrupted; the audio is kept for "Повторити".
    var failed: Bool? = nil
    /// Meetings: a short name and the key points, written on-device by Apple's model.
    var title: String? = nil
    var summary: [String]? = nil
    /// Meetings: moments marked ★ during the call and quick notes typed in the island,
    /// in seconds on the transcript's clock.
    var marks: [TimeInterval]? = nil
    var notes: [MeetingNote]? = nil
    /// Meetings: a few sentences on what it was about, what was decided, who does what.
    var tldr: String? = nil
    var decisions: [String]? = nil
    var tasks: [MeetingTask]? = nil
    /// A comment was added after the summary was written.
    var summaryStale: Bool? = nil

    var isMeeting: Bool { kind == .meeting }
    var isFailed: Bool { failed == true }

    /// One line for lists: a meeting starts with its first turn, without the speaker prefix.
    var preview: String {
        if isFailed { return isMeeting ? tr("Мітинг не розпізнано", "Meeting not transcribed") : tr("Запис не розпізнано", "Recording not transcribed") }
        guard isMeeting, let first = segments?.first else { return text }
        return "\(Format.speaker(first.speaker)): \(first.text)"
    }

    /// Who took part, in order of first appearance, "Я" first.
    var speakers: [String] {
        var names: [String] = []
        for segment in segments ?? [] where !names.contains(segment.speaker) { names.append(segment.speaker) }
        if let me = names.firstIndex(of: "Я") { names.insert(names.remove(at: me), at: 0) }
        return names
    }

    /// What lists show as the first line of a meeting.
    var heading: String {
        if let title, !title.isEmpty { return title }
        return preview
    }

    /// The whole meeting as Markdown: title, key points, conversation.
    var markdown: String {
        guard isMeeting else { return text }
        return markdownHeading + markdownSummaryBody + markdownConversationBody + "\n"
    }

    /// The summary only: title, in short, decisions and tasks.
    var summaryMarkdown: String {
        guard isMeeting else { return text }
        return (markdownHeading + markdownSummaryBody).trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// The conversation only, with ★ moments and comments in place.
    var conversationMarkdown: String {
        guard isMeeting else { return text }
        return markdownHeading + markdownConversationBody + "\n"
    }

    private var markdownHeading: String {
        "# \(title ?? tr("Мітинг \(Format.day(date)), \(Format.time(date))", "Meeting \(Format.day(date)), \(Format.time(date))"))\n\n"
    }

    private var markdownSummaryBody: String {
        var out = ""
        if let tldr, !tldr.isEmpty { out += "\(tldr)\n\n" }
        if let decisions, !decisions.isEmpty {
            out += tr("## Рішення\n\n", "## Decisions\n\n") + decisions.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if let tasks, !tasks.isEmpty {
            out += tr("## Задачі\n\n", "## Tasks\n\n")
                + tasks.map { "- [\($0.done ? "x" : " ")] \($0.text)\($0.owner.map { " — \(Format.speaker($0))" } ?? "")" }
                    .joined(separator: "\n") + "\n\n"
        }
        if tldr == nil, let summary, !summary.isEmpty {
            out += tr("## Підсумок\n\n", "## Summary\n\n") + summary.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        return out
    }

    private var markdownConversationBody: String {
        tr("## Розмова\n\n", "## Conversation\n\n")
            + conversation.map { entry -> String in
                switch entry {
                case .segment(let s): return "**\(Format.speaker(s.speaker)):** \(s.text)"
                case .mark(let t): return tr("★ *\(Format.clock(t)) — важливий момент*", "★ *\(Format.clock(t)) — key moment*")
                case .note(let n): return "✎ *\(Format.clock(n.time)) — \(n.text)*"
                }
            }.joined(separator: "\n\n")
    }

    var wordCount: Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

/// A line typed during a meeting, at its moment in the conversation.
struct MeetingNote: Codable, Hashable {
    var time: TimeInterval
    var text: String
    /// Added in history after the call, rather than from the island during it.
    var afterCall: Bool? = nil
}

/// Something someone agreed to do, from the meeting summary.
struct MeetingTask: Codable, Hashable {
    var text: String
    /// "Я", a participant's name, or nil when the conversation does not say.
    var owner: String? = nil
    var done: Bool = false
}

/// One step of a meeting read in order: someone speaking, a ★ mark or a note.
enum ConversationEntry: Hashable {
    case segment(SpeakerSegment)
    case mark(TimeInterval)
    case note(MeetingNote)

    var time: TimeInterval {
        switch self {
        case .segment(let s): return s.start
        case .mark(let t): return t
        case .note(let n): return n.time
        }
    }
}

extension Transcript {
    /// Turns, marks and notes merged by time.
    var conversation: [ConversationEntry] {
        Self.merge(segments: segments ?? [], marks: marks ?? [], notes: notes ?? [])
    }

    static func merge(segments: [SpeakerSegment], marks: [TimeInterval], notes: [MeetingNote]) -> [ConversationEntry] {
        var entries = segments.map(ConversationEntry.segment)
        entries += marks.map(ConversationEntry.mark)
        entries += notes.map(ConversationEntry.note)
        // Stable: a mark at the same second as a turn goes after it.
        return entries.enumerated().sorted {
            $0.element.time == $1.element.time ? $0.offset < $1.offset : $0.element.time < $1.element.time
        }.map(\.element)
    }
}

enum TranscriptKind: String, Codable, Hashable {
    case dictation
    case meeting
}

/// One uninterrupted turn of one speaker in a meeting.
struct SpeakerSegment: Codable, Hashable {
    var speaker: String
    /// Seconds from the start of the meeting.
    var start: TimeInterval
    var end: TimeInterval
    var text: String
}

enum MeetingPhase: Equatable {
    case idle
    case recording
    case processing
}

enum ModelStatus: Equatable {
    case notDownloaded
    case downloading(Double)
    case preparing
    case ready
    case failed(String)
}

enum RecordingPhase: Equatable {
    case idle
    case recording
    case holding
    case transcribing

    var isLive: Bool { self == .recording || self == .holding }
}

enum RecordingSource {
    case window
    case hotkey
    case menu
}

enum SidebarItem: Hashable, CaseIterable {
    case record
    case history

    var title: String {
        switch self {
        case .record: return tr("Запис", "Record")
        case .history: return tr("Історія", "History")
        }
    }

    var symbol: String {
        switch self {
        case .record: return "mic"
        case .history: return "clock"
        }
    }
}

struct LanguageOption: Identifiable, Hashable {
    let id: String
    let title: String

    static var all: [LanguageOption] { [
        LanguageOption(id: "auto", title: tr("Автоматично", "Automatic")),
        LanguageOption(id: "uk", title: "Українська"),
        LanguageOption(id: "en", title: "English"),
        LanguageOption(id: "pl", title: "Polski"),
        LanguageOption(id: "de", title: "Deutsch"),
        LanguageOption(id: "fr", title: "Français"),
        LanguageOption(id: "es", title: "Español"),
        LanguageOption(id: "it", title: "Italiano"),
        LanguageOption(id: "pt", title: "Português"),
        LanguageOption(id: "cs", title: "Čeština"),
        LanguageOption(id: "ru", title: "Русский"),
    ] }
}

enum Format {
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func words(_ n: Int) -> String {
        if Lang.current == .en { return n == 1 ? "1 word" : "\(n) words" }
        let mod10 = n % 10
        let mod100 = n % 100
        let form: String
        if mod10 == 1 && mod100 != 11 {
            form = "слово"
        } else if (2...4).contains(mod10) && !(12...14).contains(mod100) {
            form = "слова"
        } else {
            form = "слів"
        }
        return "\(n) \(form)"
    }

    /// "37 хв" for meetings past a minute, "0:42" below.
    static func length(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return clock(seconds) }
        let minutes = Int((seconds / 60).rounded())
        let h = tr("год", "h"), m = tr("хв", "min")
        return minutes >= 60 ? "\(minutes / 60) \(h) \(minutes % 60) \(m)" : "\(minutes) \(m)"
    }

    /// A decimal with the language's separator: "8,3" or "8.3".
    static func decimal(_ value: Double, digits: Int = 1) -> String {
        let text = String(format: "%.\(digits)f", value)
        return Lang.current == .en ? text : text.replacingOccurrences(of: ".", with: ",")
    }

    /// 8 300 → "8,3 тис." / "8.3k"; under 10 000 shown in full with a thin space.
    static func count(_ n: Int) -> String {
        if n >= 10_000 {
            let thousands = Double(n) / 1000
            let number = decimal(thousands, digits: thousands >= 100 ? 0 : 1)
            return Lang.current == .en ? "\(number)k" : "\(number) тис."
        }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = Lang.current == .en ? "," : "\u{202F}"
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Lang.current.locale
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func day(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return tr("Сьогодні", "Today") }
        if cal.isDateInYesterday(date) { return tr("Вчора", "Yesterday") }
        let f = DateFormatter()
        f.locale = Lang.current.locale
        f.dateFormat = Lang.current == .en ? "MMMM d" : "d MMMM"
        return f.string(from: date)
    }

    static func shortStamp(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return time(date) }
        if cal.isDateInYesterday(date) { return tr("Вчора", "Yesterday") }
        let f = DateFormatter()
        f.locale = Lang.current.locale
        f.dateFormat = Lang.current == .en ? "MMM d" : "d MMM"
        return f.string(from: date)
    }

    /// A speaker as the interface shows it. Transcripts store "Я" and "Співрозмовник N"
    /// (the MCP server and summaries rely on them); in English they read "Me", "Speaker N".
    static func speaker(_ name: String) -> String {
        guard Lang.current == .en else { return name }
        if name == "Я" { return "Me" }
        if name == "Співрозмовник" { return "Speaker" }
        if name.hasPrefix("Співрозмовник ") { return "Speaker " + name.dropFirst("Співрозмовник ".count) }
        return name
    }
}

// MARK: - Recording look

/// How the voice is drawn inside the indicator.
enum VoiceStyle: String, CaseIterable {
    case bars, wave, dot, ring

    var title: String {
        switch self {
        case .bars: return tr("Смужки", "Bars")
        case .wave: return tr("Хвиля", "Wave")
        case .dot: return tr("Крапка", "Dot")
        case .ring: return tr("Кільце", "Ring")
        }
    }
}

/// The glow that reddens with the voice.
enum GlowStyle: String, CaseIterable {
    case soft, strong, off

    var title: String {
        switch self {
        case .soft: return tr("М’яке", "Soft")
        case .strong: return tr("Яскраве", "Strong")
        case .off: return tr("Вимк.", "Off")
        }
    }

    /// Opacity of the glow for a 0…1 voice level.
    func opacity(_ level: Double) -> Double {
        switch self {
        case .soft: return 0.1 + 0.4 * level
        case .strong: return 0.25 + 0.6 * level
        case .off: return 0
        }
    }
}

/// The accent used while recording.
enum RecordTint: String, CaseIterable {
    case coral, red, amber, white

    var title: String {
        switch self {
        case .coral: return tr("Корал", "Coral")
        case .red: return tr("Червоний", "Red")
        case .amber: return tr("Бурштин", "Amber")
        case .white: return tr("Білий", "White")
        }
    }

    var color: Color {
        switch self {
        case .coral: return Color(hex: 0xF0806A)
        case .red: return Color(hex: 0xFF453A)
        case .amber: return Color(hex: 0xFFB340)
        case .white: return Color(hex: 0xF2F2F2)
        }
    }
}
