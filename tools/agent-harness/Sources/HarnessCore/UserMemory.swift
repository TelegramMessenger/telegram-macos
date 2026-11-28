import Foundation

public struct MemoryItem: Codable, Equatable {
    public enum Kind: String, Codable, CaseIterable {
        case profile
        case preference
        case person
        case project
        case routine
        case fact
    }

    public let id: Int
    public var text: String
    public var kind: Kind
    public var source: String
    public var created: Date
    public var updated: Date
    public var uses: Int

    public var shownSource: String {
        return source == "Teleharness" ? "Dictator" : source
    }

    public var json: [String: Any] {
        return ["id": id, "text": text, "kind": kind.rawValue, "source": shownSource, "updated": ISO8601DateFormatter().string(from: updated)]
    }
}

public struct ConversationTurn: Codable, Equatable {
    public let chat: String
    public let user: String
    public let reply: String
    public let date: Date
}

public final class UserMemory {
    public static let maxItems = 400
    public static let maxTextLength = 500
    public static let cardLimit = 3500
    public static let maxTurns = 1500
    public static let reflectEvery: TimeInterval = 20 * 3600
    public static let reflectAfterTurns = 6

    private struct Stored: Codable {
        var items: [MemoryItem]
        var turns: [ConversationTurn]
        var lastReflection: Date?
        var nextId: Int
    }

    private let url: URL?
    private let journal: Journal
    private let lock = NSLock()
    private var saveScheduled = false
    private let now: () -> Date
    private var stored = Stored(items: [], turns: [], lastReflection: nil, nextId: 1)
    public var onChange: (() -> Void)?
    public var index: MemoryIndex?

    public init(url: URL?, journal: Journal, now: @escaping () -> Date = Date.init) {
        self.url = url
        self.journal = journal
        self.now = now
        if let value = StateFile.load(Stored.self, from: url, dates: true, journal: journal) {
            stored = value
        }
    }

    public var all: [MemoryItem] {
        lock.lock()
        defer { lock.unlock() }
        return stored.items
    }

    public var turns: [ConversationTurn] {
        lock.lock()
        defer { lock.unlock() }
        return stored.turns
    }

    public var lastReflection: Date? {
        lock.lock()
        defer { lock.unlock() }
        return stored.lastReflection
    }

    static func normalized(_ text: String) -> String {
        return String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ")
    }

    public static let recallQueryLimit = 240

    static func recallQuery(_ text: String) -> String {
        var own = ""
        var quoted = ""
        var depth = 0
        for character in text {
            if character == "[" {
                depth += 1
                own.append(" ")
            } else if character == "]", depth > 0 {
                depth -= 1
                quoted.append(" ")
            } else if depth > 0 {
                quoted.append(character)
            } else {
                own.append(character)
            }
        }
        func squeezed(_ value: String) -> String {
            return value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        var query = squeezed(own)
        if query.count < 30 {
            let context = squeezed(quoted)
            if !context.isEmpty {
                query = (query + " " + String(context.prefix(150))).trimmingCharacters(in: .whitespaces)
            }
        }
        guard query.count > recallQueryLimit else {
            return query
        }
        let half = recallQueryLimit / 2
        let head = query.prefix(half)
        let tail = query.suffix(half)
        let headWords = head.split(separator: " ").dropLast().joined(separator: " ")
        let tailWords = tail.split(separator: " ").dropFirst().joined(separator: " ")
        return (headWords.isEmpty ? String(head) : headWords) + " … " + (tailWords.isEmpty ? String(tail) : tailWords)
    }

    static func problem(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "text is required"
        }
        if trimmed.count > maxTextLength {
            return "keep one memory under \(maxTextLength) characters; split it into several"
        }
        var run = 0
        for character in trimmed {
            run = character.isNumber ? run + 1 : (character == " " || character == "-" ? run : 0)
            if run >= 12 {
                return "this looks like a card, account or code number; never store secrets in memory"
            }
        }
        return nil
    }

    @discardableResult
    public func remember(_ rawText: String, kind: MemoryItem.Kind = .fact, source: String) -> Result<MemoryItem, HarnessFailure> {
        if let problem = UserMemory.problem(rawText) {
            return .failure(HarnessFailure(problem))
        }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = UserMemory.normalized(text)
        lock.lock()
        if let index = stored.items.firstIndex(where: { item in
            let existing = UserMemory.normalized(item.text)
            return existing == key || (existing.count > 12 && key.contains(existing))
        }) {
            stored.items[index].text = text
            stored.items[index].kind = kind
            stored.items[index].updated = now()
            let item = stored.items[index]
            saveLocked()
            lock.unlock()
            self.index?.warm([item.text])
            onChange?()
            return .success(item)
        }
        let date = now()
        let item = MemoryItem(id: stored.nextId, text: text, kind: kind, source: String(source.prefix(60)), created: date, updated: date, uses: 0)
        stored.nextId += 1
        stored.items.append(item)
        if stored.items.count > UserMemory.maxItems {
            let victim = stored.items.enumerated().filter { $0.element.kind != .profile }.min { lhs, rhs in
                (lhs.element.uses, lhs.element.updated) < (rhs.element.uses, rhs.element.updated)
            }
            if let victim {
                stored.items.remove(at: victim.offset)
            }
        }
        saveLocked()
        lock.unlock()
        journal.log("memory", "remembered #\(item.id) (\(kind.rawValue)) from \(item.source)")
        index?.warm([item.text])
        onChange?()
        return .success(item)
    }

    public func update(id: Int, text: String?, kind: MemoryItem.Kind?) -> Result<MemoryItem, HarnessFailure> {
        if let text, let problem = UserMemory.problem(text) {
            return .failure(HarnessFailure(problem))
        }
        lock.lock()
        guard let index = stored.items.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return .failure(HarnessFailure("no memory #\(id); call recall or list_memory"))
        }
        if let text {
            stored.items[index].text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let kind {
            stored.items[index].kind = kind
        }
        stored.items[index].updated = now()
        let item = stored.items[index]
        saveLocked()
        lock.unlock()
        self.index?.warm([item.text])
        onChange?()
        return .success(item)
    }

    @discardableResult
    public func forget(id: Int) -> Bool {
        lock.lock()
        let before = stored.items.count
        stored.items.removeAll { $0.id == id }
        let removed = stored.items.count != before
        if removed {
            saveLocked()
        }
        lock.unlock()
        if removed {
            journal.log("memory", "forgot #\(id)")
            onChange?()
        }
        return removed
    }

    public func clear() {
        lock.lock()
        stored.items = []
        stored.turns = []
        saveLocked()
        lock.unlock()
        journal.log("memory", "cleared")
        onChange?()
    }

    public static let semanticFloor = 0.12
    public static let semanticMargin = 0.1
    public static let contextFloor = 0.35
    public static var contextTimeout: TimeInterval = 3
    public static var quickContextTimeout: TimeInterval = 0.25

    static let stopwords: Set<String> = ["the", "and", "for", "you", "your", "are", "was", "what", "which", "who", "whom", "when", "where", "why", "how", "did", "does", "can", "could", "should", "would", "will", "have", "has", "had", "not", "but", "with", "about", "this", "that", "these", "those", "there", "from", "into", "set", "get", "got", "any", "all", "some", "my", "me", "mine", "our", "its", "his", "her", "him", "they", "them", "their", "please", "tell", "know", "remember", "что", "как", "где", "когда", "кто", "это", "мне", "меня", "мой", "моя", "мои", "для", "или", "так", "уже", "еще", "ещё", "был", "была", "было", "есть"]

    static func keywords(_ text: String) -> [String] {
        return normalized(text).split(separator: " ").map(String.init).filter { $0.count > 2 && !stopwords.contains($0) }
    }

    static func turnText(_ turn: ConversationTurn) -> String {
        return "User: \(turn.user.prefix(600))\nAssistant: \(turn.reply.prefix(600))"
    }

    func rank(_ query: String, _ texts: [String], dates: [Date]) -> [(offset: Int, keyword: Int, semantic: Double?)] {
        let words = Set(UserMemory.keywords(query))
        let keywords = texts.map { text -> Int in
            let tokens = UserMemory.keywords(text)
            return words.reduce(0) { total, word in total + (tokens.contains { $0 == word || ($0.hasPrefix(word) && word.count > 3) } ? (word.count > 5 ? 3 : 2) : 0) }
        }
        let semantic = texts.isEmpty ? nil : index?.similarities(query, to: texts)
        let best = semantic?.max() ?? 0
        var hits: [(offset: Int, keyword: Int, semantic: Double?)] = []
        for offset in texts.indices {
            let similarity = semantic?[offset]
            let close = similarity.map { $0 >= UserMemory.semanticFloor && $0 >= best - UserMemory.semanticMargin } ?? false
            if keywords[offset] > 0 || close {
                hits.append((offset, keywords[offset], similarity))
            }
        }
        return hits.sorted { lhs, rhs in
            let left = (lhs.semantic ?? 0) + Double(lhs.keyword) * 0.05
            let right = (rhs.semantic ?? 0) + Double(rhs.keyword) * 0.05
            return left != right ? left > right : dates[lhs.offset] > dates[rhs.offset]
        }
    }

    public func search(_ query: String, limit: Int = 10) -> [MemoryItem] {
        return searchScored(query, limit: limit).map(\.item)
    }

    public func searchScored(_ query: String, limit: Int = 10) -> [(item: MemoryItem, relevance: Double?)] {
        lock.lock()
        let items = stored.items
        lock.unlock()
        let scored: [(item: MemoryItem, relevance: Double?)]
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scored = items.sorted { $0.updated > $1.updated }.prefix(limit).map { ($0, nil) }
        } else {
            scored = rank(query, items.map(\.text), dates: items.map(\.updated)).prefix(limit).map { (items[$0.offset], $0.semantic) }
        }
        let hits = scored.map(\.item)
        guard !hits.isEmpty else {
            return []
        }
        lock.lock()
        for hit in hits {
            if let index = stored.items.firstIndex(where: { $0.id == hit.id }) {
                stored.items[index].uses += 1
            }
        }
        scheduleSaveLocked()
        lock.unlock()
        return scored
    }

    public func searchConversations(_ query: String, limit: Int = 3, excluding chat: String? = nil) -> [ConversationTurn] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        lock.lock()
        let turns = stored.turns.filter { chat == nil || $0.chat != chat }
        lock.unlock()
        return rank(query, turns.map(UserMemory.turnText), dates: turns.map(\.date)).prefix(limit).map { turns[$0.offset] }
    }

    final class LinesBox {
        let lock = NSLock()
        var lines: [String] = []
        var finished = false
        var abandoned = false
    }

    static let sessionsRemembered = 100
    private var shownInSession: [String: Set<String>] = [:]
    public static let lateRecallLifetime: TimeInterval = 10 * 60
    static let followUpLength = 60
    private var lateRecalls: [String: (lines: [String], query: String, date: Date)] = [:]

    public func forgetShown(chat: String) {
        lock.lock()
        shownInSession.removeValue(forKey: chat)
        lock.unlock()
    }

    func keepLateRecall(_ lines: [String], query: String = "", chat: String, now: Date = Date()) {
        guard !lines.isEmpty else {
            return
        }
        lock.lock()
        lateRecalls[chat] = (lines, query, now)
        if lateRecalls.count > 50, let oldest = lateRecalls.min(by: { $0.value.date < $1.value.date })?.key {
            lateRecalls.removeValue(forKey: oldest)
        }
        lock.unlock()
    }

    func takeLateRecall(chat: String, for text: String = "", now: Date = Date()) -> [String] {
        lock.lock()
        let late = lateRecalls.removeValue(forKey: chat)
        lock.unlock()
        guard let late, now.timeIntervalSince(late.date) < UserMemory.lateRecallLifetime else {
            return []
        }
        let asked = UserMemory.recallQuery(text)
        guard asked.count >= UserMemory.followUpLength else {
            return late.lines
        }
        let wanted = Set(UserMemory.keywords(asked).map { String($0.prefix(5)) })
        let earlier = Set(UserMemory.keywords(late.query + " " + late.lines.joined(separator: " ")).map { String($0.prefix(5)) })
        return wanted.isDisjoint(with: earlier) ? [] : late.lines
    }

    public func context(for text: String, chat: String, includeMemories: Bool, deep: ((String) -> [String])? = nil, deepWait: TimeInterval = DeepMemory.contextTimeout, quick: Bool = false) -> String? {
        if !includeMemories {
            let card = Set(cardItems().map { UserMemory.normalized("- #\($0.id) \($0.text)") })
            lock.lock()
            shownInSession[chat] = card
            lock.unlock()
        }
        guard text.count >= 12, !text.hasPrefix("/"), !text.hasPrefix("[Agent Harness") else {
            return nil
        }
        let earlier = deep != nil ? takeLateRecall(chat: chat, for: text) : []
        let deep = quick ? nil : deep
        let query = UserMemory.recallQuery(text)
        let deadline = DispatchTime.now() + deepWait
        let deepBox = LinesBox()
        let deepDone = DispatchSemaphore(value: 0)
        if let deep {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let found = deep(query)
                deepBox.lock.lock()
                deepBox.lines = found
                deepBox.finished = true
                let late = deepBox.abandoned
                deepBox.lock.unlock()
                if late {
                    self?.keepLateRecall(found, query: query, chat: chat)
                }
                deepDone.signal()
            }
        }
        var lines = localContextLines(for: text, chat: chat, includeMemories: includeMemories, wait: quick ? UserMemory.quickContextTimeout : UserMemory.contextTimeout)
        if deep != nil {
            _ = deepDone.wait(timeout: deadline)
            deepBox.lock.lock()
            if deepBox.finished {
                lines += deepBox.lines
            } else {
                deepBox.abandoned = true
            }
            deepBox.lock.unlock()
        }
        lines += earlier
        lock.lock()
        var shown = shownInSession[chat] ?? []
        lines = lines.filter { shown.insert(UserMemory.normalized($0)).inserted }
        shownInSession[chat] = shown
        if shownInSession.count > UserMemory.sessionsRemembered, let other = shownInSession.keys.first(where: { $0 != chat }) {
            shownInSession.removeValue(forKey: other)
        }
        lock.unlock()
        guard !lines.isEmpty else {
            return nil
        }
        return "[Possibly related, from the memory on the user's Mac; ignore what doesn't fit:\n" + lines.joined(separator: "\n") + "\n]"
    }

    func keywordContextLines(for text: String) -> [String] {
        lock.lock()
        let items = stored.items
        lock.unlock()
        guard !items.isEmpty else {
            return []
        }
        let ranked = rank(text, items.map(\.text), dates: items.map(\.updated))
        return ranked.filter { $0.keyword >= 4 }.sorted { $0.keyword > $1.keyword }.prefix(3).map { "- #\(items[$0.offset].id) \(items[$0.offset].text)" }
    }

    func localContextLines(for text: String, chat: String, includeMemories: Bool, wait: TimeInterval = UserMemory.contextTimeout) -> [String] {
        guard let index, index.isEnabled else {
            return includeMemories ? keywordContextLines(for: text) : []
        }
        lock.lock()
        let items = includeMemories ? stored.items : []
        let turns = stored.turns.filter { $0.chat != chat }
        lock.unlock()
        let texts = items.map(\.text) + turns.map(UserMemory.turnText)
        guard !texts.isEmpty else {
            return []
        }
        var found: [Double]?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            found = index.similarities(text, to: texts)
            done.signal()
        }
        guard done.wait(timeout: .now() + wait) == .success, let scores = found else {
            return wait < UserMemory.contextTimeout && includeMemories ? keywordContextLines(for: text) : []
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        let memoryLines = items.indices.filter { scores[$0] >= UserMemory.contextFloor }.sorted { scores[$0] > scores[$1] }.prefix(5).map { "- #\(items[$0].id) \(items[$0].text)" }
        let turnLines = turns.indices.filter { scores[items.count + $0] >= UserMemory.contextFloor }.sorted { scores[items.count + $0] > scores[items.count + $1] }.prefix(2).map { offset -> String in
            let turn = turns[offset]
            return "- \(formatter.string(from: turn.date)), another chat: the user said “\(turn.user.prefix(300))”; you replied “\(turn.reply.prefix(300))”"
        }
        return memoryLines + turnLines
    }

    public func warmIndex() {
        lock.lock()
        let texts = stored.items.map(\.text) + stored.turns.map(UserMemory.turnText)
        lock.unlock()
        index?.prune(keeping: texts)
        index?.warm(texts)
    }

    public func card(limit: Int = UserMemory.cardLimit) -> String? {
        let lines = cardItems(limit: limit).map { "- [\($0.kind.rawValue)] \($0.text)" }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    func cardItems(limit: Int = UserMemory.cardLimit) -> [MemoryItem] {
        lock.lock()
        let items = stored.items
        lock.unlock()
        var chosen: [MemoryItem] = []
        var total = 0
        for kind in MemoryItem.Kind.allCases {
            let group = items.filter { $0.kind == kind }.sorted { ($0.uses, $0.updated) > ($1.uses, $1.updated) }
            for item in group {
                let length = "- [\(kind.rawValue)] \(item.text)".count
                guard total + length <= limit else {
                    break
                }
                total += length
                chosen.append(item)
            }
        }
        return chosen
    }

    static func withoutHarnessNotes(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.hasPrefix("[Agent Harness") else {
            return ""
        }
        while text.hasPrefix("[You ") || text.hasPrefix("[The user is ") {
            guard let end = text.range(of: "]\n") else {
                return text
            }
            text = String(text[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    public func record(chat: String, user: String, reply: String) {
        let userText = UserMemory.withoutHarnessNotes(user)
        guard !userText.isEmpty, !userText.hasPrefix("[Agent Harness") else {
            return
        }
        lock.lock()
        let turn = ConversationTurn(chat: chat, user: String(userText.prefix(2000)), reply: String(reply.prefix(2000)), date: now())
        stored.turns.append(turn)
        if stored.turns.count > UserMemory.maxTurns {
            stored.turns.removeFirst(stored.turns.count - UserMemory.maxTurns)
        }
        scheduleSaveLocked()
        lock.unlock()
        index?.warm([UserMemory.turnText(turn)])
    }

    public var dueForReflection: Bool {
        lock.lock()
        defer { lock.unlock() }
        let since = stored.lastReflection ?? .distantPast
        guard now().timeIntervalSince(since) >= UserMemory.reflectEvery else {
            return false
        }
        return stored.turns.filter { $0.date > since }.count >= UserMemory.reflectAfterTurns
    }

    public func reflectionPrompt(maxCharacters: Int = 30_000, usage: String? = nil) -> String {
        lock.lock()
        let since = stored.lastReflection ?? .distantPast
        let recent = stored.turns.filter { $0.date > since }
        let items = stored.items
        lock.unlock()
        let formatter = ISO8601DateFormatter()
        var transcript: [String] = []
        var total = 0
        for turn in recent.reversed() {
            let block = "[\(formatter.string(from: turn.date)) chat \(turn.chat)]\nUser: \(turn.user)\nYou: \(turn.reply)"
            guard total + block.count <= maxCharacters else {
                break
            }
            total += block.count
            transcript.append(block)
        }
        let known = items.isEmpty ? "(nothing yet)" : items.map { "#\($0.id) [\($0.kind.rawValue)] \($0.text)" }.joined(separator: "\n")
        return """
        [Agent Harness: daily memory review] You keep a long-term memory about the user on their Mac, shared by every chat, custom agent and automation. Below is what it holds and the user's conversations since the last review. Update it so tomorrow you know them a little better.

        Add small durable details: who they are, people in their life and how they relate, preferences and dislikes, routines and patterns (when they work, how they like answers), projects and goals, tools and accounts they use. Update items that changed, remove ones that turned out wrong or no longer matter. Skip one-off requests, anything temporary, and never store passwords, codes, keys, card or account numbers.

        Reply with only a JSON array of operations, no other text:
        {"op":"add","kind":"profile|preference|person|project|routine|fact","text":"..."}
        {"op":"update","id":3,"text":"...","kind":"..."}
        {"op":"remove","id":5}
        Reply [] if nothing should change.

        Memory now:
        \(known)

        Conversations:
        \(transcript.reversed().joined(separator: "\n\n"))
        """ + (usage.map { "\n\nHow they used Telegram lately (chat and feature names they opened, no message text); learn routines and who matters to them from it, as routine or person memories:\n" + $0 } ?? "")
    }

    @discardableResult
    public func applyReflection(_ reply: String) -> Int {
        lock.lock()
        stored.lastReflection = now()
        saveLocked()
        lock.unlock()
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"), start < end,
              let operations = (try? JSONSerialization.jsonObject(with: Data(reply[start ... end].utf8))) as? [[String: Any]] else {
            journal.log("memory", "the review returned no operations")
            return 0
        }
        var applied = 0
        for operation in operations.prefix(60) {
            let kind = (operation["kind"] as? String).flatMap(MemoryItem.Kind.init(rawValue:))
            let id = (operation["id"] as? NSNumber)?.intValue
            switch operation["op"] as? String {
            case "add":
                if let text = operation["text"] as? String, case .success = remember(text, kind: kind ?? .fact, source: "daily review") {
                    applied += 1
                }
            case "update":
                if let id, case .success = update(id: id, text: operation["text"] as? String, kind: kind) {
                    applied += 1
                }
            case "remove":
                if let id, forget(id: id) {
                    applied += 1
                }
            default:
                break
            }
        }
        journal.log("memory", "daily review applied \(applied) of \(operations.count) changes")
        return applied
    }

    static let saveDelay: TimeInterval = 2
    private(set) var writes = 0

    private func scheduleSaveLocked() {
        guard url != nil, !saveScheduled else {
            return
        }
        saveScheduled = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + UserMemory.saveDelay) { [weak self] in
            self?.flush()
        }
    }

    public func flush() {
        lock.lock()
        defer { lock.unlock() }
        guard saveScheduled else {
            return
        }
        saveLocked()
    }

    private func saveLocked() {
        saveScheduled = false
        guard let url else {
            return
        }
        writes += 1
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(stored).write(to: url, options: .atomic)
    }
}
