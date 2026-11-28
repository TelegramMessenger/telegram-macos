import Foundation

public struct RecipeStep: Codable, Equatable {
    public let name: String
    public let arguments: String
}

public struct TurnRecipe: Codable, Equatable {
    public let chat: String
    public let request: String
    public let steps: [RecipeStep]
    public let date: Date
    public var uses: Int?
    public var misses: Int?

    public init(chat: String, request: String, steps: [RecipeStep], date: Date, uses: Int? = nil, misses: Int? = nil) {
        self.chat = chat
        self.request = request
        self.steps = steps
        self.date = date
        self.uses = uses
        self.misses = misses
    }

    var tools: Set<String> {
        return Set(steps.flatMap { step in
            TurnRecipes.bridged(step.arguments).map { ToolLearning.key($0.name, arguments: $0.arguments) }
        })
    }

    var isRetired: Bool {
        let misses = misses ?? 0
        return misses >= TurnRecipes.retireAfter && misses > (uses ?? 0)
    }
}

public final class TurnRecipes {
    static let maximumRecipes = 300
    static let maximumSteps = 4
    static let maximumArguments = 600
    static let maximumRequest = 300
    static let pendingLimit = 24
    static let threshold = 0.6
    static let retireAfter = 2
    static let lifetime: TimeInterval = 30 * 86_400
    static let stopWords: Set<String> = UserMemory.stopwords.union(ToolLearning.stopWords).union(["is", "in", "on", "at", "to", "of", "an", "it", "be", "do", "в", "на", "и", "с", "по", "мой", "из", "от", "до", "не"])
    static let countKeys: Set<String> = ["limit", "count", "max", "max_results", "top", "n", "size", "page_size"]
    static let bridgeLookups: Set<String> = ["tool_search", "tool_describe", "skill_view", "skills_list"]
    static let unsafeWords = ["send", "delete", "remove", "forward", "pay", "buy", "purchase", "post", "publish", "invoice", "checkout", "transfer", "block", "ban", "kick", "leave", "operate", "click", "write", "update", "create", "add_", "set_secret", "approve", "accept", "join", "invite"]

    private let lock = NSLock()
    private let url: URL?
    private let journal: Journal?
    private var items: [TurnRecipe]
    private var pending: [(user: String, steps: [RecipeStep])] = []

    public init(url: URL?, journal: Journal? = nil) {
        self.url = url
        self.journal = journal
        items = StateFile.load([TurnRecipe].self, from: url, dates: true, journal: journal) ?? []
    }

    public var all: [TurnRecipe] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    public func note(body: Data) {
        guard let parsed = TurnRecipes.parse(body), !parsed.steps.isEmpty else {
            return
        }
        lock.lock()
        pending.removeAll { $0.user == parsed.user }
        pending.append(parsed)
        if pending.count > TurnRecipes.pendingLimit {
            pending.removeFirst(pending.count - TurnRecipes.pendingLimit)
        }
        lock.unlock()
    }

    public func learn(chat: String, request rawRequest: String, now: Date = Date()) {
        let full = rawRequest.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = TurnRecipes.stripped(full)
        guard !request.isEmpty, !request.hasPrefix("["), request.count <= TurnRecipes.maximumRequest else {
            return
        }
        lock.lock()
        guard let index = pending.lastIndex(where: { $0.user.contains(full) }) else {
            lock.unlock()
            return
        }
        let steps = TurnRecipes.collapsed(pending.remove(at: index).steps)
        let key = TurnRecipes.normalized(request)
        items.removeAll { TurnRecipes.scope($0.chat) == TurnRecipes.scope(chat) && TurnRecipes.normalized($0.request) == key }
        items.append(TurnRecipe(chat: chat, request: request, steps: steps, date: now))
        if items.count > TurnRecipes.maximumRecipes {
            items.removeFirst(items.count - TurnRecipes.maximumRecipes)
        }
        lock.unlock()
        save()
        journal?.log("recipes", "chat \(chat): learned \(steps.map(\.label).joined(separator: ", "))")
    }

    public func match(_ raw: String, chat: String, now: Date = Date()) -> TurnRecipe? {
        let text = TurnRecipes.stripped(raw)
        let words = TurnRecipes.words(text)
        guard words.count >= 2, text.count <= TurnRecipes.maximumRequest * 2 else {
            return nil
        }
        let scope = TurnRecipes.scope(chat)
        var best: (recipe: TurnRecipe, score: Double)?
        for recipe in all.reversed() where TurnRecipes.scope(recipe.chat) == scope && now.timeIntervalSince(recipe.date) < TurnRecipes.lifetime {
            let other = TurnRecipes.words(recipe.request)
            let common = words.intersection(other)
            let meaningful = common.subtracting(TurnRecipes.stopWords)
            guard common.count >= 2, meaningful.count >= 2, meaningful.contains(where: { $0.count >= 4 }) else {
                continue
            }
            let score = Double(common.count) / Double(min(words.count, other.count))
            if score >= TurnRecipes.threshold, score > (best?.score ?? 0) {
                best = (recipe, score)
            }
        }
        return best?.recipe
    }

    public func credit(_ recipe: TurnRecipe, worked: Bool) {
        lock.lock()
        guard let index = items.firstIndex(where: { $0.chat == recipe.chat && $0.request == recipe.request && $0.date == recipe.date }) else {
            lock.unlock()
            return
        }
        if worked {
            items[index].uses = (items[index].uses ?? 0) + 1
        } else {
            items[index].misses = (items[index].misses ?? 0) + 1
        }
        let retired = items[index].isRetired ? items.remove(at: index) : nil
        lock.unlock()
        save()
        if let retired {
            journal?.log("recipes", "dropped the shortcut from \"\(retired.request.prefix(60))\": its calls failed \(retired.misses ?? 0) times")
        }
    }

    @discardableResult
    public func forget(tool: String) -> Int {
        lock.lock()
        let before = items.count
        items.removeAll { $0.tools.contains { $0 == tool || $0.hasPrefix(tool + ".") } }
        let removed = before - items.count
        lock.unlock()
        if removed > 0 {
            save()
            journal?.log("recipes", "dropped \(removed) shortcut\(removed == 1 ? "" : "s") using \(tool): the tool changed")
        }
        return removed
    }

    public func hint(for text: String, chat: String) -> String? {
        guard let recipe = match(text, chat: chat) else {
            return nil
        }
        journal?.log("recipes", "chat \(chat): shortcut from \"\(recipe.request.prefix(60))\" (\(recipe.steps.map(\.label).joined(separator: ", ")))")
        return TurnRecipes.block(recipe)
    }

    static func block(_ recipe: TurnRecipe) -> String {
        let calls = recipe.steps.enumerated().map { "\($0.offset + 1). \($0.element.name) \($0.element.arguments)" }
        return "[Shortcut from an earlier turn: the request “\(recipe.request)” was done with these tool calls, and they worked:\n\(calls.joined(separator: "\n"))\nIf the message below asks for the same kind of thing, make the same calls directly with the arguments adapted to it; you don't need to search for or describe these tools or read a skill first. If it asks for something else, ignore this.]"
    }

    static func stripped(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let preamble = EvalSuites.preamble.trimmingCharacters(in: .whitespacesAndNewlines)
        var rest = Substring(trimmed.hasPrefix(preamble) ? trimmed.dropFirst(preamble.count).trimmingCharacters(in: .whitespacesAndNewlines) : trimmed)
        while rest.hasPrefix("[") {
            let end: Substring.Index
            if let close = rest.range(of: "]\n\n") {
                end = close.upperBound
            } else if rest.hasSuffix("]") {
                end = rest.endIndex
            } else {
                break
            }
            rest = Substring(rest[end...].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return String(rest)
    }

    static func scope(_ chat: String) -> String {
        return EvalChats.contains(chat) ? "eval" : "user"
    }

    static func words(_ text: String) -> Set<String> {
        let lowered = text.lowercased()
        var result = Set<String>()
        var current = ""
        func flush() {
            if current.allSatisfy(\.isNumber), !current.isEmpty {
                result.insert("#")
            } else if current.count > 1 {
                result.insert(current)
            }
            current = ""
        }
        for character in lowered {
            if character.isLetter || character.isNumber {
                if let last = current.last, last.isNumber != character.isNumber {
                    flush()
                }
                current.append(character)
            } else {
                flush()
            }
        }
        flush()
        return result
    }

    static func normalized(_ text: String) -> String {
        return words(text).sorted().joined(separator: " ")
    }

    static func parse(_ body: Data) -> (user: String, steps: [RecipeStep])? {
        guard let chat = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any], let messages = chat["messages"] as? [[String: Any]], let userIndex = messages.lastIndex(where: { $0["role"] as? String == "user" }) else {
            return nil
        }
        let user = ToolIO.text(messages[userIndex]["content"])
        let turn = messages[userIndex...].dropFirst()
        var outputs: [String: String] = [:]
        for message in turn where message["role"] as? String == "tool" {
            if let id = message["tool_call_id"] as? String {
                outputs[id] = ToolIO.text(message["content"])
            }
        }
        var steps: [RecipeStep] = []
        for message in turn where message["role"] as? String == "assistant" {
            for call in message["tool_calls"] as? [[String: Any]] ?? [] {
                guard let id = call["id"] as? String, let function = call["function"] as? [String: Any], let name = function["name"] as? String, let output = outputs[id] else {
                    continue
                }
                let arguments = compact(function["arguments"] as? String ?? "")
                guard arguments.count <= maximumArguments, succeeded(output), isSafe(name: name, arguments: arguments) else {
                    continue
                }
                let step = RecipeStep(name: name, arguments: arguments)
                if !steps.contains(step) {
                    steps.append(step)
                }
            }
        }
        return (user, Array(steps.prefix(maximumSteps)))
    }

    static func compact(_ arguments: String) -> String {
        guard let data = arguments.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data), object is [String: Any], let encoded = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(decoding: encoded, as: UTF8.self)
    }

    static func unwrapped(_ output: String) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("<untrusted_tool_result"), let open = trimmed.range(of: ">"), let close = trimmed.range(of: "</untrusted_tool_result>", options: .backwards), open.upperBound <= close.lowerBound else {
            return trimmed
        }
        var inner = trimmed[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        if inner.hasPrefix("The following content was retrieved"), let gap = inner.range(of: "\n\n") {
            inner = inner[gap.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return inner
    }

    static func succeeded(_ output: String) -> Bool {
        let trimmed = unwrapped(output)
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("error") || lowered.contains("\"ok\": false") || lowered.contains("\"ok\":false") || lowered.contains("\"success\": false") || lowered.contains("\"success\":false") {
            return false
        }
        if let object = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any] {
            if let error = object["error"], !(error is NSNull), "\(error)" != "" {
                return false
            }
            if let code = object["exit_code"] as? Int, code != 0 {
                return false
            }
        }
        return true
    }

    static func collapsed(_ steps: [RecipeStep]) -> [RecipeStep] {
        var kept: [RecipeStep] = []
        for step in steps {
            if let last = kept.last, TurnRecipes.isRedo(last, of: step) {
                kept.removeLast()
            }
            kept.append(step)
        }
        return kept
    }

    static func isRedo(_ earlier: RecipeStep, of later: RecipeStep) -> Bool {
        let first = bridged(earlier.arguments)
        let second = bridged(later.arguments)
        guard earlier.name == later.name, first.count == 1, second.count == 1, first[0].name == second[0].name else {
            return false
        }
        func words(_ arguments: [String: Any]) -> NSDictionary {
            return arguments.filter { !TurnRecipes.countKeys.contains($0.key) } as NSDictionary
        }
        return words(first[0].arguments).isEqual(words(second[0].arguments))
    }

    static func bridged(_ arguments: String) -> [(name: String, arguments: [String: Any])] {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] else {
            return []
        }
        var raw: Any? = object["calls"]
        if let text = raw as? String {
            raw = try? JSONSerialization.jsonObject(with: Data(text.utf8))
        }
        let calls: [[String: Any]]
        if let list = raw as? [[String: Any]] {
            calls = list
        } else if let single = raw as? [String: Any] {
            calls = [single]
        } else if raw == nil, object["name"] != nil {
            calls = [object]
        } else {
            return []
        }
        return calls.compactMap { call in
            guard let name = (call["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
                return nil
            }
            var inner = call["arguments"] as? [String: Any]
            if inner == nil, let text = call["arguments"] as? String {
                inner = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
            }
            return (name, inner ?? [:])
        }
    }

    static func isSafe(name: String, arguments: String) -> Bool {
        let calls = bridged(arguments)
        guard name == "tool_call", !calls.isEmpty else {
            return false
        }
        return calls.allSatisfy { call in
            let nested = call.arguments["arguments"] as? [String: Any] ?? [:]
            let tool = call.arguments["tool"] as? String
            let verbs = [call.name] + [tool].compactMap { $0 } + ["action", "command", "method"].flatMap { key in [call.arguments[key], nested[key]].compactMap { $0 as? String } }
            return !isLookup(call.name) && !(tool.map(isLookup) ?? false) && !verbs.contains { verb in unsafeWords.contains { verb.lowercased().contains($0) } }
        }
    }

    static func isLookup(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return bridgeLookups.contains(lowered) || lowered.hasSuffix("_guide") || (lowered.range(of: "(^|__)list_[a-z_]*tools$", options: .regularExpression) != nil)
    }

    private func save() {
        guard let url else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try? encoder.encode(items).write(to: url, options: .atomic)
    }
}

extension RecipeStep {
    var label: String {
        let calls = TurnRecipes.bridged(arguments)
        return calls.isEmpty ? name : calls.map(\.name).joined(separator: "+")
    }
}
