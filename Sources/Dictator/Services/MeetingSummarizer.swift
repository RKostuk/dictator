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

            let others = speakers.filter { $0 != MeetingAssembler.me }
            let cast = "Учасники: Я (користувач застосунку)" + (others.isEmpty ? "" : ", " + others.joined(separator: ", ")) + ".\n\n"
            var material: String
            if chunks.count == 1 {
                material = cast + "Розмова:\n" + chunks[0]
            } else {
                var notes: [String] = []
                for chunk in chunks.prefix(Self.maxChunks) {
                    let session = LanguageModelSession(instructions: notesInstructions)
                    let reply = try await session.respond(to: cast + "Фрагмент розмови:\n\(chunk)")
                    notes.append(reply.content.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                material = cast + "Нотатки з розмови по частинах:\n" + notes.joined(separator: "\n")
            }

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
                guard var result = Self.parseText(reply.content, others: Set(others), userSpoke: speakers.contains(MeetingAssembler.me))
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
        Ти занотовуєш фрагмент робочої розмови. Пиши \(language) — мовою розмови, лише те, що справді прозвучало. \
        Кожен рядок розмови — «Мовець: слова». «Я» — користувач застосунку, «Співрозмовник…» — інші учасники. \
        Коли співрозмовник каже «я зроблю» — це він, а не «Я». \
        Дай 3–8 коротких пунктів: про що говорили, конкретні деталі (цифри, дати, суми, назви), що вирішили, \
        хто що пообіцяв зробити — з міткою мовця, наприклад «Співрозмовник 2 надішле договір до п’ятниці». \
        Рядки з ★ і коментарі користувача обов’язково занотуй. \
        Якщо видно справжнє ім’я когось із «Співрозмовник…» (назвався або до нього звернулись на ім’я) — окремим пунктом: «Співрозмовник N — ім’я». \
        Кожен пункт з нового рядка, починай з «- ».
        """ }

    private static func summaryInstructions(_ language: String) -> String { """
        Ти уважний секретар, що підсумовує робочі розмови. Пиши \(language) — мовою розмови. \
        Тільки те, що справді прозвучало, нічого не вигадуй. Розпізнавання мови буває неточним — розумій за змістом.

        Як читати розмову: кожен рядок — «Мовець: слова». «Я» — користувач застосунку. \
        «Співрозмовник», «Співрозмовник 1», «Співрозмовник 2»… — інші учасники. \
        Коли співрозмовник каже «я зроблю», «я надішлю» — це робить він, а не «Я».

        Назва — тема по суті, 3–6 слів, без слів «розмова», «мітинг», «обговорення».
        Коротко — 2–4 речення: що обговорили і до чого дійшли, з важливими деталями (цифри, дати, суми, назви). \
        Без загальників на кшталт «розмова закінчилась».
        Рішення — що вирішили або погодили. Не повторюй тут задачі.
        Задачі — лише конкретні дії, які хтось пообіцяв зробити або кому їх доручили. \
        Кожну дію — рівно один раз: не повторюй ту саму задачу іншими словами. \
        Виконавець — той, хто взявся або кому доручили: «Я» лише тоді, коли сам користувач пообіцяв це зробити \
        або йому прямо доручили; співрозмовник — коли взявся він чи доручили йому; «Невідомо» — коли не сказано. \
        Якщо задач немає — порожній список, це нормально.
        Моменти з ★ і коментарі користувача — найважливіше: обов’язково відобрази їх.
        """ }

    /// The owner the model picks when the conversation does not say who.
    static let unknownOwner = "Невідомо"

    #if canImport(FoundationModels)
    @available(macOS 26, *)
    private static func schema(others: [String]) throws -> GenerationSchema {
        // The owner is chosen from the people on the call: free text let the model write
        // «Я» for everything. Never a one-choice enum: the model fails on those (error 1032).
        let owners = [MeetingAssembler.me] + others + [unknownOwner]
        let task = DynamicGenerationSchema(
            name: "Task",
            properties: [
                .init(
                    name: "text", description: "Що саме зробити — конкретна дія з деталями (що, до коли), без імені виконавця",
                    schema: .init(type: String.self)),
                .init(
                    name: "basis", description: "Хто в розмові взявся за це або кому доручили — коротко",
                    schema: .init(type: String.self)),
                .init(
                    name: "owner",
                    description: "Виконавець: «Я» лише якщо користувач сам пообіцяв або йому доручили; інакше той, хто взявся; «Невідомо», якщо не сказано",
                    schema: .init(referenceTo: "Owner")),
            ])
        var properties: [DynamicGenerationSchema.Property] = [
            .init(name: "title", description: "Тема по суті, 3–6 слів", schema: .init(type: String.self)),
            .init(
                name: "tldr", description: "2–4 речення: що обговорили, до чого дійшли, з деталями",
                schema: .init(type: String.self)),
            .init(
                name: "decisions", description: "Рішення, про які домовились (може бути порожньо)",
                schema: .init(arrayOf: .init(type: String.self), maximumElements: 5)),
            .init(
                name: "tasks", description: "Задачі, кожна один раз (може бути порожньо)",
                schema: .init(arrayOf: .init(referenceTo: "Task"), maximumElements: 8)),
        ]
        var dependencies = [task, DynamicGenerationSchema(name: "Owner", anyOf: owners)]
        if others.count == 1 {
            properties.append(
                .init(
                    name: "otherName",
                    description: "Справжнє ім’я співрозмовника, якщо воно прямо звучить у розмові; інакше порожньо",
                    schema: .init(type: String.self)))
        } else if others.count > 1 {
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
            let owner = normalizedOwner(
                (try? item.value(String.self, forProperty: "owner")) ?? "", others: others, userSpoke: userSpoke)
            return MeetingTask(text: text, owner: owner)
        }
        let (decisionsKept, tasksKept) = deduplicated(decisions: decisions, tasks: tasks)
        var names: [String: String] = [:]
        if others.count == 1, let label = others.first,
            let raw = try? content.value(String.self, forProperty: "otherName")
        {
            let name = clean(raw)
            if isPlausibleName(name) { names[label] = name }
        }
        for person in (try? content.value([GeneratedContent].self, forProperty: "people")) ?? [] {
            guard let label = try? person.value(String.self, forProperty: "label"), others.contains(label),
                let raw = try? person.value(String.self, forProperty: "name")
            else { continue }
            let name = clean(raw)
            guard isPlausibleName(name) else { continue }
            names[label] = name
        }
        // Two labels can't be the same person.
        let duplicated = Set(Dictionary(grouping: names.values, by: { $0 }).filter { $0.value.count > 1 }.keys)
        names = names.filter { !duplicated.contains($0.value) }
        guard !title.isEmpty || !tldr.isEmpty else { return nil }
        return Result(title: title, tldr: tldr, decisions: decisionsKept, tasks: tasksKept, names: names)
    }
    #endif

    // MARK: Cleaning the model's answer

    /// A name, not a sentence or a placeholder.
    private static func isPlausibleName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return !name.isEmpty && name.split(separator: " ").count <= 3 && name != MeetingAssembler.me
            && !lowered.hasPrefix("співрозмовник") && !lowered.contains("невідом") && !lowered.contains("порожн")
    }

    /// The model's owner as one of the call's labels, a name, or nil when nobody was said.
    static func normalizedOwner(_ raw: String, others: Set<String>, userSpoke: Bool) -> String? {
        let owner = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"«»*[]().")))
        let lowered = owner.lowercased()
        let meWords: Set<String> = ["я", "користувач", "користувачка", "користувач застосунку", "мені", "user", "me"]
        let nobody: Set<String> = [
            "", "невідомо", "невідомий", "порожньо", "немає", "нема", "ніхто", "-", "—", "unknown", "none", "n/a",
        ]
        if nobody.contains(lowered) { return nil }
        if meWords.contains(lowered) {
            // "Я" for a meeting the user never spoke in is the model guessing.
            return userSpoke ? MeetingAssembler.me : nil
        }
        if others.contains(owner) { return owner }
        if let label = others.first(where: { $0.lowercased() == lowered }) { return label }
        // "всі", "ми", "команда" and the like: a shared task, not one person's.
        if ["всі", "усі", "ми", "команда", "обидва", "разом"].contains(lowered) { return nil }
        // A name said in the call ("Оля"), not a sentence.
        return owner.split(separator: " ").count <= 3 ? owner.prefix(1).uppercased() + owner.dropFirst() : nil
    }

    /// Word stems for comparing phrasings: Ukrainian endings change ("договір"/"договору").
    private static func stems(_ text: String) -> Set<String> {
        let stop: Set<String> = ["та", "і", "й", "до", "на", "в", "у", "з", "із", "за", "по", "для", "що", "це", "the", "and", "to"]
        return Set(
            text.lowercased()
                .filter { !"'’ʼ`".contains($0) }  // п’ятниця, пʼятниця, п'ятниця: one word
                .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
                .map(String.init)
                .filter { $0.count > 1 && !stop.contains($0) }
                .map { String($0.prefix(5)) })
    }

    /// Two phrasings of the same action: most words of the shorter one are in the longer one.
    static func sameAction(_ a: String, _ b: String) -> Bool {
        let x = stems(a), y = stems(b)
        guard !x.isEmpty, !y.isEmpty else { return a.lowercased() == b.lowercased() }
        let shared = Double(x.intersection(y).count)
        return shared / Double(min(x.count, y.count)) >= 0.75
    }

    /// The small model repeats itself: the same task several times, the same thing as a
    /// decision and as a task. Keeps each action once — as a task when it is one.
    static func deduplicated(decisions: [String], tasks: [MeetingTask]) -> ([String], [MeetingTask]) {
        var keptTasks: [MeetingTask] = []
        for task in tasks {
            if let index = keptTasks.firstIndex(where: { sameAction($0.text, task.text) }) {
                // Keep the first wording, but take an owner the repeat knew and it did not.
                if keptTasks[index].owner == nil, let owner = task.owner { keptTasks[index].owner = owner }
                continue
            }
            keptTasks.append(task)
        }
        var keptDecisions: [String] = []
        for decision in decisions
        where !keptDecisions.contains(where: { sameAction($0, decision) })
            && !keptTasks.contains(where: { sameAction($0.text, decision) })
        {
            keptDecisions.append(decision)
        }
        return (keptDecisions, keptTasks)
    }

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
        - що зробити — виконавець: Я, мітка співрозмовника, ім’я або Невідомо (кожна задача один раз; або нічого)
        """

    /// Reads the plain-text form of the summary (the guardrail fallback).
    static func parseText(_ reply: String, others: Set<String> = [], userSpoke: Bool) -> Result? {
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
                    var parts = item.components(separatedBy: " — ")
                    if parts.count == 1 { parts = item.components(separatedBy: " - ") }
                    let owner = parts.count > 1 ? normalizedOwner(parts.last!, others: others, userSpoke: userSpoke) : nil
                    let text = clean(parts.count > 1 ? parts.dropLast().joined(separator: " — ") : item)
                    if !text.isEmpty { tasks.append(MeetingTask(text: text, owner: owner)) }
                case .none: break
                }
            } else if section == .none, !line.isEmpty, !tldr.isEmpty, title.isEmpty == false, upper.hasPrefix("КОРОТКО") == false {
                // A summary sentence that wrapped onto the next line.
                if decisions.isEmpty && tasks.isEmpty { tldr += " " + line }
            }
        }
        guard !title.isEmpty || !tldr.isEmpty else { return nil }
        let (decisionsKept, tasksKept) = deduplicated(decisions: decisions, tasks: tasks)
        return Result(
            title: title, tldr: tldr, decisions: Array(decisionsKept.prefix(5)), tasks: Array(tasksKept.prefix(8)),
            names: [:])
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
