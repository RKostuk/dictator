import AppKit
import SwiftUI
import FluidAudio
import Foundation

/// Tells the other speakers on the system-audio track apart (FluidAudio's offline
/// pyannote-style diarizer; its models download on first use).
actor SpeakerSplitter {
    private var manager: OfflineDiarizerManager?

    func segments(in url: URL) async throws -> [TimedSpeakerSegment] {
        if manager == nil {
            let created = OfflineDiarizerManager(config: .default)
            try await created.prepareModels()
            manager = created
        }
        guard let manager else { return [] }
        return try await manager.process(url).segments
    }
}

/// Lines up both tracks of a meeting into speaker turns.
enum MeetingAssembler {
    static let me = "Я"

    static func segments(
        me mine: [WordTiming], them theirs: [WordTiming], speakers: [TimedSpeakerSegment]
    ) -> [SpeakerSegment] {
        let names = speakerNames(for: theirs, in: speakers)
        var words: [(speaker: String, word: WordTiming)] = theirs.map { (label(for: $0, in: speakers, names: names), $0) }
        words += withoutEcho(mine, heardIn: theirs).map { (Self.me, $0) }
        words.sort { $0.word.startTime < $1.word.startTime }

        var result: [SpeakerSegment] = []
        for (speaker, word) in words {
            if var last = result.last, last.speaker == speaker, word.startTime - last.end < 6 {
                last.text += " " + word.word
                last.end = max(last.end, word.endTime)
                result[result.count - 1] = last
            } else {
                result.append(SpeakerSegment(speaker: speaker, start: word.startTime, end: word.endTime, text: word.word))
            }
        }
        return result
    }

    /// The plain-text form kept in history, searched and copied: "Я: …".
    static func text(_ segments: [SpeakerSegment]) -> String {
        segments.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n\n")
    }

    /// Without headphones the microphone also hears the call, and the model turns that
    /// echo into stray fragments ("O", "i", "mnie") between the other side's words.
    /// A word on the mic track spoken while the system track is speaking is that echo.
    /// Real cross-talk over the other side is lost too — a fair price for a clean read.
    private static func withoutEcho(_ mine: [WordTiming], heardIn theirs: [WordTiming]) -> [WordTiming] {
        guard !theirs.isEmpty else { return mine }
        let spans = theirs.map { ($0.startTime - 0.3, $0.endTime + 0.3) }.sorted { $0.0 < $1.0 }
        var index = 0
        return mine.sorted { $0.startTime < $1.startTime }.filter { word in
            let mid = (word.startTime + word.endTime) / 2
            while index < spans.count && spans[index].1 < mid { index += 1 }
            var probe = index
            while probe < spans.count && spans[probe].0 <= mid {
                if spans[probe].1 >= mid { return false }
                probe += 1
            }
            return true
        }
    }

    private static func normalized(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }

    /// "Співрозмовник 1, 2 …" in order of first appearance; just "Співрозмовник" when one.
    private static func speakerNames(for words: [WordTiming], in speakers: [TimedSpeakerSegment]) -> [String: String] {
        var order: [String] = []
        for word in words {
            if let id = speaker(at: word, in: speakers), !order.contains(id) { order.append(id) }
        }
        var names: [String: String] = [:]
        for (index, id) in order.enumerated() {
            names[id] = order.count == 1 ? "Співрозмовник" : "Співрозмовник \(index + 1)"
        }
        return names
    }

    private static func label(for word: WordTiming, in speakers: [TimedSpeakerSegment], names: [String: String]) -> String {
        guard let id = speaker(at: word, in: speakers), let name = names[id] else { return "Співрозмовник" }
        return name
    }

    /// The diarized speaker whose turn holds the word's midpoint, else the nearest turn.
    private static func speaker(at word: WordTiming, in speakers: [TimedSpeakerSegment]) -> String? {
        let mid = Float((word.startTime + word.endTime) / 2)
        if let hit = speakers.first(where: { $0.startTimeSeconds <= mid && mid <= $0.endTimeSeconds }) {
            return hit.speakerId
        }
        return speakers.min {
            distance(mid, $0) < distance(mid, $1)
        }?.speakerId
    }

    private static func distance(_ time: Float, _ segment: TimedSpeakerSegment) -> Float {
        time < segment.startTimeSeconds ? segment.startTimeSeconds - time : time - segment.endTimeSeconds
    }
}

/// Shows "● 12:34" in the menu bar while a meeting records — nothing else on screen.
@MainActor
final class MeetingStatusItem: NSObject {
    var onClick: (() -> Void)?
    private var item: NSStatusItem?

    func showRecording(elapsed: TimeInterval) {
        let button = ensureItem()
        let title = NSMutableAttributedString(
            string: "● ", attributes: [.foregroundColor: NSColor(Theme.coralLight), .font: NSFont.systemFont(ofSize: 11)])
        title.append(
            NSAttributedString(
                string: Format.clock(elapsed),
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)]))
        button.attributedTitle = title
        button.toolTip = "Іде запис мітингу. Натисніть або правий ⌘ + /, щоб зупинити."
    }

    func showProcessing() {
        let button = ensureItem()
        button.attributedTitle = NSAttributedString(
            string: "Мітинг · обробка…", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)])
        button.toolTip = "Розпізнаю мітинг — він з’явиться в історії."
    }

    func hide() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    private func ensureItem() -> NSStatusBarButton {
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item?.button?.target = self
            item?.button?.action = #selector(clicked)
        }
        return item!.button!
    }

    @objc private func clicked() {
        onClick?()
    }
}
