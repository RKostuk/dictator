import Foundation
import NaturalLanguage

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Writes a meeting's summary with Apple's on-device language model (macOS 26+, Apple
/// Intelligence on): a title, a few sentences, decisions, tasks with owners, and the real
/// names of the other speakers when the conversation makes them plain. Nothing leaves
/// the Mac. When the model is unavailable the meeting keeps its transcript only.
actor MeetingSummarizer {
    struct Result {
        var title: String
        var tldr: String
        var decisions: [String]
        var tasks: [MeetingTask]
        /// "Співрозмовник 1" → "Оля", only for labels the model could tie to a name.
        var names: [String: String]
    }

    enum Availability {
        case available
        case unavailable(String)
    }

    static var availability: Availability {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(.appleIntelligenceNotEnabled):
                return .unavailable(tr("Увімкніть Apple Intelligence у Параметрах системи, щоб отримувати підсумки.", "Turn on Apple Intelligence in System Settings to get summaries."))
            case .unavailable(.modelNotReady):
                return .unavailable(tr("Модель Apple ще завантажується. Спробуйте трохи згодом.", "Apple's model is still downloading. Try again a bit later."))
            case .unavailable:
                return .unavailable(tr("Підсумки потребують Mac з Apple Intelligence.", "Summaries need a Mac with Apple Intelligence."))
            }
        }
        #endif
        return .unavailable(tr("Підсумки доступні на macOS 26 і новіших.", "Summaries need macOS 26 or later."))
    }

    /// The model's context is 8 192 tokens (about 20 000 characters of Ukrainian), so a
    /// long meeting is read in parts: each part becomes notes, the notes become the summary.
    private static let chunkCharacters = 6_000
    private static let maxChunks = 12

    func summarize(_ conversation: [ConversationEntry], speakers: [String]) async throws -> Result? {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            guard case .available = Self.availability else { return nil }
            let lines = conversation.map { entry -> String in
                switch entry {
                case .segment(let s): return "\(s.speaker): \(s.text)"
                case .mark: return "★ ВАЖЛИВО: користувач позначив цей момент"
                case .note(let n): return "Коментар користувача: \(n.text)"
                }
            }
            let chunks = Self.chunks(of: lines)
            guard !chunks.isEmpty else { return nil }
            // Write the summary in the language the call was held in, not the interface's.
            let language = Self.replyLanguage(for: conversation)
            let notesInstructions = Self.notesInstructions(language)
            let summaryInstructions = Self.summaryInstructions(language)

            var material: String
            if chunks.count == 1 {
                material = "Розмова:\n" + chunks[0]
            } else {
                var notes: [String] = []
                for chunk in chunks.prefix(Self.maxChunks) {
                    let session = LanguageModelSession(instructions: notesInstructions)
                    let reply = try await session.respond(to: "Фрагмент розмови:\n\(chunk)")
                    notes.append(reply.content.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                material = "Нотатки з розмови по частинах:\n" + notes.joined(separator: "\n")
            }

            let others = speakers.filter { $0 != MeetingAssembler.me }
            let schema = try Self.schema(others: others)
            let segments = conversation.compactMap { entry -> SpeakerSegment? in
                if case .segment(let s) = entry { return s }
                return nil
            }
            do {
                let session = LanguageModelSession(instructions: summaryInstructions)
                let reply = try await session.respond(to: material, schema: schema)
                guard var result = Self.result(from: reply.content, others: Set(others), userSpoke: speakers.contains(MeetingAssembler.me))
                else { return nil }
                result.names = await Self.mergeNames(result.names, addressed: Self.addressedNames(in: segments))
                return result
            } catch {
                // Calls carry swearing and heated talk; the default content guardrails can
                // refuse that. Summarising what was said is a transformation of the user's
                // own recording, which the permissive setting exists for.
                // The relaxed guardrails only apply to plain-text answers, not to structured
                // ones — so the retry asks for the same summary as text and reads it back.
                DiagnosticLog.write("summary retry after: \(String(describing: error).replacingOccurrences(of: "\n", with: " ").prefix(400))")
                let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
                let session = LanguageModelSession(model: model, instructions: summaryInstructions)
                let reply = try await session.respond(to: material + "\n\n" + Self.textFormat)
                guard var result = Self.parseText(reply.content, userSpoke: speakers.contains(MeetingAssembler.me))
                else { return nil }
                result.names = await Self.mergeNames(result.names, addressed: Self.addressedNames(in: segments))
                return result
            }
        }
        #endif
        return nil
    }

    /// "українською", "англійською"…: the language most of the conversation is in.
    static func replyLanguage(for conversation: [ConversationEntry]) -> String {
        let text = conversation.compactMap { entry -> String? in
            if case .segment(let s) = entry { return s.text }
            return nil
        }.joined(separator: " ")
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(4_000)))
        let names: [NLLanguage: String] = [
            .ukrainian: "українською", .english: "англійською", .russian: "російською", .polish: "польською",
            .german: "німецькою", .french: "французькою", .spanish: "іспанською", .italian: "італійською",
            .portuguese: "португальською", .czech: "чеською",
        ]
        guard let dominant = recognizer.dominantLanguage, let name = names[dominant] else {
            return "тією ж мовою, що й розмова"
        }
        return name
    }

    private static func notesInstructions(_ language: String) -> String { """
        Ти занотовуєш фрагменти робочих розмов. Відповідай \(language) — мовою розмови. \
        Дай 3–6 коротких пунктів: про що говорили, рішення, хто що робить і до коли. \
        Рядки з ★ і коментарі користувача обов’язково занотуй. \
        Якщо в фрагменті видно справжнє ім’я когось із «Співрозмовник N» (людина назвалась \
        або до неї звернулись на ім’я і вона відповіла) — напиши окремим пунктом: «Співрозмовник N — ім’я». \
        Кожен пункт з нового рядка, починай з «- ».
        """ }

    private static func summaryInstructions(_ language: String) -> String { """
        Ти підсумовуєш робочі розмови. Відповідай \(language) — мовою розмови, коротко і без вигадок. \
        «Я» — це користувач застосунку. Моменти з ★ і коментарі користувача обов’язково відобрази. \
        Задачі — лише конкретні дії, про які в розмові справді домовились, і не повторюй у них рішення. \
        Виконавець задачі — «Я» лише тоді, коли користувач сам за неї взявся; ім’я — коли його назвали; \
        інакше залиш виконавця порожнім. Якщо задач немає — залиш список порожнім. \
        Ім’я учасника вказуй лише тоді, коли воно прямо звучить у розмові; якщо не впевнений — не вказуй.
        """ }

    #if canImport(FoundationModels)
    @available(macOS 26, *)
    private static func schema(others: [String]) throws -> GenerationSchema {
        let task = DynamicGenerationSchema(
            name: "Task",
            properties: [
                .init(name: "text", description: "Що зробити, коротко", schema: .init(type: String.self)),
                .init(
                    name: "owner",
                    description: "Хто робить: «Я», ім’я учасника або порожньо, якщо невідомо",
                    schema: .init(type: String.self)),
            ])
        var properties: [DynamicGenerationSchema.Property] = [
            .init(name: "title", description: "Назва розмови до 6 слів, по суті", schema: .init(type: String.self)),
            .init(
                name: "tldr", description: "2–3 речення: про що розмова і чим закінчилась",
                schema: .init(type: String.self)),
            .init(
                name: "decisions", description: "Рішення, про які домовились (може бути порожньо)",
                schema: .init(arrayOf: .init(type: String.self), maximumElements: 5)),
            .init(
                name: "tasks", description: "Задачі, про які домовились (може бути порожньо)",
                schema: .init(arrayOf: .init(referenceTo: "Task"), maximumElements: 6)),
        ]
        var dependencies = [task]
        if !others.isEmpty {
            dependencies.append(DynamicGenerationSchema(name: "Label", anyOf: others))
            dependencies.append(
                DynamicGenerationSchema(
                    name: "Person",
                    properties: [
                        .init(name: "label", schema: .init(referenceTo: "Label")),
                        .init(
                            name: "name", description: "Справжнє ім’я, яке прямо звучить у розмові",
                            schema: .init(type: String.self)),
                    ]))
            properties.append(
                .init(
                    name: "people",
                    description: "Лише ті учасники, чиє ім’я точно зрозуміло з розмови; інакше порожньо",
                    schema: .init(arrayOf: .init(referenceTo: "Person"), maximumElements: others.count)))
        }
        let root = DynamicGenerationSchema(name: "MeetingSummary", properties: properties)
        return try GenerationSchema(root: root, dependencies: dependencies)
    }

    @available(macOS 26, *)
    private static func result(from content: GeneratedContent, others: Set<String>, userSpoke: Bool) -> Result? {
        /// The model sometimes fills an empty list with a placeholder instead.
        let placeholders: Set<String> = ["порожньо", "немає", "нема", "відсутні", "невідомо", "none", "n/a", "-", "—"]
        func clean(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"«»*[]()")))
            if placeholders.contains(t.lowercased().trimmingCharacters(in: .punctuationCharacters)) { return "" }
            return t.prefix(1).uppercased() + t.dropFirst()
        }
        let title = clean((try? content.value(String.self, forProperty: "title")) ?? "")
        let tldr = clean((try? content.value(String.self, forProperty: "tldr")) ?? "")
        let decisions = ((try? content.value([String].self, forProperty: "decisions")) ?? [])
            .map(clean).filter { !$0.isEmpty }
        let tasks = ((try? content.value([GeneratedContent].self, forProperty: "tasks")) ?? []).compactMap {
            item -> MeetingTask? in
            let text = clean((try? item.value(String.self, forProperty: "text")) ?? "")
            guard !text.isEmpty else { return nil }
            var owner = clean((try? item.value(String.self, forProperty: "owner")) ?? "")
            // "Я" for a meeting the user never spoke in is the model guessing.
            if owner == MeetingAssembler.me && !userSpoke { owner = "" }
            return MeetingTask(text: text, owner: owner.isEmpty ? nil : owner)
        }
        // Tasks that only repeat a decision add nothing.
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let decided = Set(decisions.map(key))
        let tasksKept = tasks.filter { !decided.contains(key($0.text)) }
        var names: [String: String] = [:]
        for person in (try? content.value([GeneratedContent].self, forProperty: "people")) ?? [] {
            guard let label = try? person.value(String.self, forProperty: "label"), others.contains(label),
                let raw = try? person.value(String.self, forProperty: "name")
            else { continue }
            let name = clean(raw)
            // A name, not a sentence or a placeholder.
            let words = name.split(separator: " ")
            guard !name.isEmpty, words.count <= 3, name != MeetingAssembler.me,
                !name.lowercased().hasPrefix("співрозмовник"), !name.lowercased().contains("невідом")
            else { continue }
            names[label] = name
        }
        // Two labels can't be the same person.
        let duplicated = Set(Dictionary(grouping: names.values, by: { $0 }).filter { $0.value.count > 1 }.keys)
        names = names.filter { !duplicated.contains($0.value) }
        guard !title.isEmpty || !tldr.isEmpty else { return nil }
        return Result(title: title, tldr: tldr, decisions: decisions, tasks: tasksKept, names: names)
    }
    #endif

    // MARK: Names from direct address

    /// Words that open a turn with a comma but are not names.
    private static let notNames: Set<String> = [
        "слухай", "слухайте", "слушай", "слушайте", "дивись", "дивіться", "смотри", "смотрите", "ну", "так", "да",
        "добре", "окей", "ок", "ладно", "короче", "коротше", "значить", "вот", "ось", "ага", "угу", "ні", "нет",
        "привіт", "привет", "алло", "але", "чекай", "подожди", "погоди", "блін", "блин", "боже", "друзі", "друзья",
        "хлопці", "ребята", "народ", "колеги", "мам", "мама", "тату", "папа", "пап", "а", "і", "и", "то", "це", "это",
        "зараз", "сейчас", "добрий", "доброго", "здравствуйте", "дякую", "спасибо", "будь", "давай", "давайте",
    ]

    /// "Саша, підкажи…" said by one speaker and answered next by another: that other
    /// speaker is probably Саша. Returns (word as said, label of the one who answered).
    static func addressedNames(in segments: [SpeakerSegment]) -> [(word: String, label: String)] {
        var found: [(String, String)] = []
        for (i, segment) in segments.enumerated() {
            // The person addressed answers in the next turn by someone else.
            guard let next = segments[(i + 1)...].first(where: { $0.speaker != segment.speaker }),
                next.speaker != MeetingAssembler.me, next.start - segment.end < 15
            else { continue }
            let sentences = segment.text.components(separatedBy: CharacterSet(charactersIn: ".!?…"))
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            // The turn's first sentence and its last one — where people put a name they call out.
            for sentence in Set([sentences.first, sentences.last].compactMap { $0 }) {
                guard let comma = sentence.firstIndex(of: ",") else { continue }
                let word = String(sentence[..<comma]).trimmingCharacters(in: .whitespaces)
                guard let first = word.first, first.isUppercase, !word.contains(" "),
                    (2...14).contains(word.count), word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }),
                    !notNames.contains(word.lowercased())
                else { continue }
                found.append((word, next.speaker))
            }
        }
        return found
    }

    /// Keeps names the model found, adds names from direct address that the model
    /// confirms are names, and drops any label or name that comes out ambiguous.
    static func mergeNames(_ names: [String: String], addressed: [(word: String, label: String)]) async -> [String: String] {
        guard !addressed.isEmpty else { return names }
        let confirmed = await confirmNames(Array(Set(addressed.map(\.word))))
        var votes: [String: [String: Int]] = [:]
        for (word, label) in addressed {
            guard let name = confirmed[word] else { continue }
            votes[label, default: [:]][name, default: 0] += 1
        }
        var merged = names
        for (label, counts) in votes {
            let ranked = counts.sorted { $0.value > $1.value }
            guard let best = ranked.first, ranked.count == 1 || best.value > ranked[1].value else { continue }
            if let existing = merged[label], existing != best.key {
                merged.removeValue(forKey: label)  // model and address disagree: don't guess
            } else {
                merged[label] = best.key
            }
        }
        let duplicated = Set(Dictionary(grouping: merged.values, by: { $0 }).filter { $0.value.count > 1 }.keys)
        return merged.filter { !duplicated.contains($0.value) }
    }

    /// Asks the model which of the words are people's names, and their nominative form
    /// ("Сашо" → "Саша"). Without the model, nothing is confirmed.
    static func confirmNames(_ words: [String]) async -> [String: String] {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), case .available = availability, !words.isEmpty {
            let item = DynamicGenerationSchema(
                name: "Word",
                properties: [
                    .init(name: "word", schema: .init(referenceTo: "Candidate")),
                    .init(name: "isPersonName", description: "Це ім’я людини?", schema: .init(type: Bool.self)),
                    .init(
                        name: "name", description: "Ім’я в називному відмінку, як воно звучить у розмові",
                        schema: .init(type: String.self)),
                ])
            let root = DynamicGenerationSchema(
                name: "Answer",
                properties: [.init(name: "words", schema: .init(arrayOf: .init(referenceTo: "Word")))])
            guard
                let schema = try? GenerationSchema(
                    root: root, dependencies: [item, DynamicGenerationSchema(name: "Candidate", anyOf: words)])
            else { return [:] }
            let session = LanguageModelSession(
                model: SystemLanguageModel(guardrails: .permissiveContentTransformations),
                instructions: "Ти визначаєш, чи є слово ім’ям людини (зокрема зменшувальним: Саша, Женя, Оля). Звичайні слова — не імена.")
            let prompt = "Цими словами починались звертання в розмові: \(words.joined(separator: ", ")). Для кожного скажи, чи це ім’я людини."
            guard let reply = try? await session.respond(to: prompt, schema: schema) else { return [:] }
            var result: [String: String] = [:]
            for entry in (try? reply.content.value([GeneratedContent].self, forProperty: "words")) ?? [] {
                guard let word = try? entry.value(String.self, forProperty: "word"),
                    (try? entry.value(Bool.self, forProperty: "isPersonName")) == true
                else { continue }
                var name = ((try? entry.value(String.self, forProperty: "name")) ?? word)
                    .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                if name.isEmpty || name.contains(" ") || name.count > 14 { name = word }
                result[word] = name.prefix(1).uppercased() + name.dropFirst()
            }
            return result
        }
        #endif
        return [:]
    }

    private static let textFormat = """
        Відповідай рівно в такому форматі, без зайвого:
        НАЗВА: назва до 6 слів
        КОРОТКО: 2–3 речення про що розмова і чим закінчилась
        РІШЕННЯ:
        - рішення (або нічого, якщо рішень немає)
        ЗАДАЧІ:
        - що зробити — хто (або нічого, якщо задач немає)
        """

    /// Reads the plain-text form of the summary (the guardrail fallback).
    static func parseText(_ reply: String, userSpoke: Bool) -> Result? {
        enum Section { case none, decisions, tasks }
        var section = Section.none
        var title = "", tldr = ""
        var decisions: [String] = []
        var tasks: [MeetingTask] = []
        func value(_ line: String) -> String {
            guard let colon = line.firstIndex(of: ":") else { return "" }
            return String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        func clean(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"«»*[]")))
            let lowered = t.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if ["порожньо", "немає", "нема", "нічого", "-", "—"].contains(lowered) { return "" }
            return t.prefix(1).uppercased() + t.dropFirst()
        }
        for raw in reply.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
            let upper = line.uppercased()
            if upper.hasPrefix("НАЗВА") { title = clean(value(line)); section = .none }
            else if upper.hasPrefix("КОРОТКО") { tldr = clean(value(line)); section = .none }
            else if upper.hasPrefix("РІШЕННЯ") {
                section = .decisions
                let inline = clean(value(line))
                if !inline.isEmpty { decisions.append(inline) }
            } else if upper.hasPrefix("ЗАДАЧІ") { section = .tasks }
            else if let first = line.first, "-•*–".contains(first) {
                let item = clean(String(line.drop(while: { "-•*– ".contains($0) })))
                guard !item.isEmpty else { continue }
                switch section {
                case .decisions: decisions.append(item)
                case .tasks:
                    let parts = item.components(separatedBy: " — ")
                    var owner = parts.count > 1 ? clean(parts.last!) : ""
                    if owner == MeetingAssembler.me && !userSpoke { owner = "" }
                    let text = clean(parts.count > 1 ? parts.dropLast().joined(separator: " — ") : item)
                    if !text.isEmpty { tasks.append(MeetingTask(text: text, owner: owner.isEmpty ? nil : owner)) }
                case .none: break
                }
            } else if section == .none, !line.isEmpty, !tldr.isEmpty, title.isEmpty == false, upper.hasPrefix("КОРОТКО") == false {
                // A summary sentence that wrapped onto the next line.
                if decisions.isEmpty && tasks.isEmpty { tldr += " " + line }
            }
        }
        guard !title.isEmpty || !tldr.isEmpty else { return nil }
        return Result(
            title: title, tldr: tldr, decisions: Array(decisions.prefix(5)), tasks: Array(tasks.prefix(6)), names: [:])
    }

    private static func chunks(of lines: [String]) -> [String] {
        var result: [String] = []
        var current = ""
        for line in lines {
            if !current.isEmpty, current.count + line.count > chunkCharacters {
                result.append(current)
                current = ""
            }
            current += (current.isEmpty ? "" : "\n") + String(line.prefix(chunkCharacters))
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
