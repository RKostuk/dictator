import Foundation

enum RecordMode: String, CaseIterable, Codable {
    case tap
    case hold

    var title: String { self == .tap ? "Натиснути" : "Утримувати" }
    var symbol: String { self == .tap ? "smallcircle.filled.circle" : "hand.point.up.left" }
    var caption: String {
        switch self {
        case .tap: return "Натисніть кнопку або правий ⌘, щоб почати, і ще раз — щоб зупинити."
        case .hold: return "Утримуйте кнопку або правий ⌘, поки говорите. Відпустіть — і текст готовий."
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
        case .pasteAndCopy: return "Вставити й скопіювати"
        case .copyOnly: return "Скопіювати"
        case .pasteOnly: return "Вставити"
        case .nothing: return "Нічого"
        }
    }

    var pastes: Bool { self == .pasteAndCopy || self == .pasteOnly }

    var caption: String {
        switch self {
        case .pasteAndCopy: return "Текст з’явиться там, де стоїть курсор, і залишиться в буфері обміну."
        case .copyOnly: return "Текст потрапить у буфер обміну. Вставте його самі — ⌘V."
        case .pasteOnly: return "Текст з’явиться там, де стоїть курсор. Буфер обміну не зміниться."
        case .nothing: return "Текст лише збережеться в історії. Нічого не вставляється й не копіюється."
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

    var isMeeting: Bool { kind == .meeting }

    /// One line for lists: a meeting starts with its first turn, without the speaker prefix.
    var preview: String {
        guard isMeeting, let first = segments?.first else { return text }
        return "\(first.speaker): \(first.text)"
    }

    /// Who took part, in order of first appearance, "Я" first.
    var speakers: [String] {
        var names: [String] = []
        for segment in segments ?? [] where !names.contains(segment.speaker) { names.append(segment.speaker) }
        if let me = names.firstIndex(of: "Я") { names.insert(names.remove(at: me), at: 0) }
        return names
    }

    var wordCount: Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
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
    case settings

    var title: String {
        switch self {
        case .record: return "Запис"
        case .history: return "Історія"
        case .settings: return "Налаштування"
        }
    }

    var symbol: String {
        switch self {
        case .record: return "mic"
        case .history: return "clock"
        case .settings: return "slider.horizontal.3"
        }
    }
}

struct LanguageOption: Identifiable, Hashable {
    let id: String
    let title: String

    static let all: [LanguageOption] = [
        LanguageOption(id: "auto", title: "Автоматично"),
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
    ]
}

enum Format {
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func words(_ n: Int) -> String {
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

    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func day(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Сьогодні" }
        if cal.isDateInYesterday(date) { return "Вчора" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.dateFormat = "d MMMM"
        return f.string(from: date)
    }

    static func shortStamp(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return time(date) }
        if cal.isDateInYesterday(date) { return "Вчора" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.dateFormat = "d MMM"
        return f.string(from: date)
    }
}
