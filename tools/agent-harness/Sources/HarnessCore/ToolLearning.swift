import CryptoKit
import Foundation

public struct ToolCallRecord: Equatable {
    public let tool: String
    public let arguments: String
    public let ok: Bool
    public let error: String?
}

public struct ToolTrajectory: Equatable {
    public let user: String
    public let calls: [ToolCallRecord]
    public let lookups: Int
    public let schemas: [String: String]
}

public struct ToolLesson: Codable, Equatable {
    public let id: Int
    public let tool: String
    public let error: String
    public var example: String
    public var failedArguments: String
    public var fix: String?
    public var seen: Int
    public var helpful: Int
    public var harmful: Int
    public var schema: String?
    public var date: Date

    public var isFix: Bool {
        return fix != nil
    }

    public var isRetry: Bool {
        return fix == failedArguments
    }

    var isReady: Bool {
        return isFix && !isRetry ? seen >= 1 : seen >= ToolLearning.pitfallEvidence
    }

    var isRetired: Bool {
        return harmful >= ToolLearning.retireAfter && harmful > helpful
    }

    var score: Double {
        return Double(helpful * 2 - harmful * 3 + min(seen, 5)) + (isFix ? 1 : 0)
    }
}

public struct ToolProfile: Codable, Equatable {
    public var calls: Int = 0
    public var failures: Int = 0
    public var timed: Int = 0
    public var seconds: Double = 0
    public var slowest: Double = 0
    public var schema: String?
    public var words: [String: Int] = [:]
    public var used: Date = .distantPast

    public var averageSeconds: Double? {
        return timed > 0 ? seconds / Double(timed) : nil
    }
}

public final class ToolLearning {
    static let maximumLessons = 200
    static let lessonsPerTool = 6
    static let injectedLessons = 4
    static let injectedPerTool = 2
    static let predictedTools = 3
    static let wordsPerTool = 60
    static let pitfallEvidence = 2
    static let retireAfter = 2
    static let argumentLimit = 240
    static let errorLimit = 160
    static let pendingLimit = 24
    static let lifetime: TimeInterval = 90 * 86_400
    static let similarity = 0.3
    static let coverage = 0.35
    static let vocabulary = 4000
    static let environmental = ["declined", "the user must", "not connected", "switching accounts", "another telegram account", "evaluation chat", "read-only", "is not allowed", "isn't allowed", "not approved", "isn't approved", "permission", "daily limit", "blocked", "secret chat", "no longer available", "rejected the last"]
    static let missingTarget = ["isn't in", "is not in", "doesn't exist", "does not exist", "no such", "not found", "was deleted"]
    static let transient = ["try again", "timed out", "timeout", "temporarily", "rate limit", "too many requests", "unavailable", "connection reset"]
    static let stopWords: Set<String> = ["the", "and", "for", "you", "with", "this", "that", "from", "are", "can", "please", "what", "how", "about", "into", "мне", "что", "как", "для", "это", "все", "или", "пожалуйста"]

    private struct Stored: Codable {
        var lessons: [ToolLesson] = []
        var profiles: [String: ToolProfile] = [:]
        var nextId = 1
        var paused: Bool?
        var requests: Int?
        var frequency: [String: Int]?
        var retired: [String: Date]?
    }

    private let lock = NSLock()
    private let url: URL?
    private let journal: Journal?
    private let catalog: [String: String]
    private var state: Stored
    private var pending: [ToolTrajectory] = []
    private var injected: [String: (lessons: [Int], recipe: TurnRecipe?)] = [:]
    public weak var recipes: TurnRecipes?

    public init(url: URL?, recipes: TurnRecipes? = nil, journal: Journal? = nil, catalog: [String: String] = ToolLearning.catalogSchemas) {
        self.url = url
        self.recipes = recipes
        self.journal = journal
        self.catalog = catalog
        state = StateFile.load(Stored.self, from: url, dates: true, journal: journal) ?? Stored()
    }

    public var lessons: [ToolLesson] {
        lock.lock()
        defer { lock.unlock() }
        return state.lessons
    }

    public var profiles: [String: ToolProfile] {
        lock.lock()
        defer { lock.unlock() }
        return state.profiles
    }

    public var isEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return state.paused != true
        }
        set {
            lock.lock()
            state.paused = newValue ? nil : true
            lock.unlock()
            save()
        }
    }

    public func note(body: Data) {
        guard let trajectory = ToolLearning.parse(body), !trajectory.calls.isEmpty || trajectory.lookups > 0 else {
            return
        }
        lock.lock()
        pending.removeAll { $0.user == trajectory.user }
        pending.append(trajectory)
        if pending.count > ToolLearning.pendingLimit {
            pending.removeFirst(pending.count - ToolLearning.pendingLimit)
        }
        lock.unlock()
    }

    public func observe(service: String, tool: String, seconds: TimeInterval, ok: Bool, now: Date = Date()) {
        let key = ToolLearning.key(service + "_" + tool)
        lock.lock()
        var profile = state.profiles[key] ?? ToolProfile()
        profile.timed += 1
        profile.seconds += seconds
        profile.slowest = max(profile.slowest, seconds)
        profile.used = now
        state.profiles[key] = profile
        lock.unlock()
    }

    public func hint(for text: String, chat: String, now: Date = Date()) -> String? {
        guard isEnabled else {
            lock.lock()
            injected[chat] = nil
            lock.unlock()
            return nil
        }
        let recipe = recipes?.match(text, chat: chat, now: now)
        var tools = recipe.map { Array($0.tools).sorted() } ?? []
        for tool in predict(text) where !tools.contains(tool) && tools.count < ToolLearning.predictedTools {
            tools.append(tool)
        }
        let chosen = select(for: tools, now: now)
        lock.lock()
        if chosen.isEmpty && recipe == nil {
            injected[chat] = nil
        } else {
            injected[chat] = (chosen.map(\.id), recipe)
        }
        lock.unlock()
        var blocks: [String] = []
        if let recipe {
            journal?.log("recipes", "chat \(chat): shortcut from \"\(recipe.request.prefix(60))\" (\(recipe.steps.map(\.label).joined(separator: ", ")))")
            blocks.append(TurnRecipes.block(recipe))
        }
        if !chosen.isEmpty {
            journal?.log("tools", "chat \(chat): added \(chosen.count) tool lesson\(chosen.count == 1 ? "" : "s") for \(Set(chosen.map(\.tool)).sorted().joined(separator: ", "))")
            blocks.append(ToolLearning.block(chosen))
        }
        return blocks.isEmpty ? nil : blocks.joined(separator: "\n\n")
    }

    public func finish(chat: String, request rawRequest: String, now exact: Date = Date()) {
        let now = Date(timeIntervalSince1970: exact.timeIntervalSince1970.rounded(.down))
        let request = rawRequest.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        let given = injected.removeValue(forKey: chat)
        guard !request.isEmpty, let index = pending.lastIndex(where: { $0.user.contains(request) }) else {
            lock.unlock()
            return
        }
        let trajectory = pending.remove(at: index)
        let drifted = detectDrift(trajectory)
        let credited = credit(lessons: given?.lessons ?? [], trajectory, now: now)
        let learned = learn(trajectory, request: request, now: now)
        prune(now: now)
        lock.unlock()
        save()
        for tool in drifted {
            journal?.log("tools", "\(tool) changed; dropped what was learned about it")
            recipes?.forget(tool: tool)
        }
        if let recipe = given?.recipe {
            let used = trajectory.calls.filter { recipe.tools.contains($0.tool) }
            if !used.isEmpty {
                recipes?.credit(recipe, worked: used.contains(where: \.ok))
            }
        }
        for line in credited + learned {
            journal?.log("tools", "chat \(chat): \(line)")
        }
    }

    public func reset() {
        lock.lock()
        let paused = state.paused
        state = Stored()
        state.paused = paused
        pending.removeAll()
        injected.removeAll()
        lock.unlock()
        save()
    }

    public func report(limit: Int = 8) -> String {
        lock.lock()
        let lessons = state.lessons.sorted { $0.score > $1.score }
        let profiles = state.profiles.filter { $0.value.calls > 0 }.sorted { $0.value.calls > $1.value.calls }
        lock.unlock()
        guard !lessons.isEmpty || !profiles.isEmpty else {
            return "Nothing learned about tools yet. Lessons come from turns where a tool call failed."
        }
        let fixes = lessons.filter { $0.isFix && !$0.isRetry }.count
        var lines = ["**Tool learning**: \(lessons.count) lesson\(lessons.count == 1 ? "" : "s") (\(fixes) fix\(fixes == 1 ? "" : "es")), \(profiles.count) tool\(profiles.count == 1 ? "" : "s") used."]
        if !profiles.isEmpty {
            lines.append("")
            lines.append("Most used:")
            for (tool, profile) in profiles.prefix(limit) {
                let failed = Int((Double(profile.failures) / Double(profile.calls) * 100).rounded())
                let speed = profile.averageSeconds.map { String(format: ", %.1fs average", $0) } ?? ""
                lines.append("- \(tool): \(profile.calls) call\(profile.calls == 1 ? "" : "s"), \(failed)% failed\(speed)")
            }
        }
        if !isEnabled {
            lines.append("Lessons and shortcuts are off: requests don't get them, but the agent keeps learning. Turn them on with /tools learned on.")
        }
        if !lessons.isEmpty {
            lines.append("")
            lines.append("Lessons:")
            for lesson in lessons.prefix(limit) {
                lines.append("#\(lesson.id) \(ToolLearning.line(lesson)) (seen \(lesson.seen), helped \(lesson.helpful), hurt \(lesson.harmful)\(lesson.isReady ? "" : ", not used yet"))")
            }
        }
        lines.append("")
        lines.append("Erase with /tools learned reset.")
        return lines.joined(separator: "\n")
    }

    private func predict(_ text: String) -> [String] {
        let words = ToolLearning.words(TurnRecipes.stripped(text))
        guard words.count >= 1 else {
            return []
        }
        lock.lock()
        let profiles = state.profiles
        let frequency = state.frequency ?? [:]
        lock.unlock()
        var scored: [(tool: String, score: Double, common: Int)] = []
        for (tool, profile) in profiles where !profile.words.isEmpty {
            let common = words.filter { profile.words[$0] != nil }
            guard common.count >= min(2, words.count) else {
                continue
            }
            let specificity = common.reduce(0.0) { sum, word in
                let used = Double(profile.words[word] ?? 0)
                return sum + used / max(Double(frequency[word] ?? 0), used)
            }
            let score = specificity / Double(words.count)
            if score >= ToolLearning.coverage {
                scored.append((tool, score, common.count))
            }
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.tool < $1.tool }.prefix(ToolLearning.predictedTools).map(\.tool)
    }

    private func select(for tools: [String], now: Date) -> [ToolLesson] {
        guard !tools.isEmpty else {
            return []
        }
        lock.lock()
        let lessons = state.lessons
        lock.unlock()
        var chosen: [ToolLesson] = []
        for tool in tools {
            let matching = lessons.filter { lesson in
                (lesson.tool == tool || lesson.tool.hasPrefix(tool + ".")) && lesson.isReady && !lesson.isRetired && now.timeIntervalSince(lesson.date) < ToolLearning.lifetime && !(lesson.fix == nil && ToolLearning.isMissingTarget(lesson.example))
            }
            chosen += matching.sorted { $0.score != $1.score ? $0.score > $1.score : $0.date > $1.date }.prefix(ToolLearning.injectedPerTool)
            if chosen.count >= ToolLearning.injectedLessons {
                break
            }
        }
        return Array(chosen.prefix(ToolLearning.injectedLessons))
    }

    private func detectDrift(_ trajectory: ToolTrajectory) -> [String] {
        var drifted: [String] = []
        let tools = Set(trajectory.calls.map { ToolLearning.base($0.tool) })
        for tool in tools.sorted() {
            guard let current = trajectory.schemas[tool] ?? catalog[tool] else {
                continue
            }
            let previous = state.profiles[tool]?.schema
            if let previous, previous != current {
                state.lessons.removeAll { ToolLearning.base($0.tool) == tool }
                state.retired = state.retired?.filter { ToolLearning.base(String($0.key.split(separator: "\u{1}").first ?? "")) != tool }
                drifted.append(tool)
            }
            state.profiles[tool, default: ToolProfile()].schema = current
        }
        return drifted
    }

    private func credit(lessons ids: [Int], _ trajectory: ToolTrajectory, now: Date) -> [String] {
        var lines: [String] = []
        for id in ids {
            guard let index = state.lessons.firstIndex(where: { $0.id == id }) else {
                continue
            }
            let lesson = state.lessons[index]
            let calls = trajectory.calls.filter { $0.tool == lesson.tool }
            guard !calls.isEmpty else {
                continue
            }
            if calls.contains(where: { !$0.ok && $0.error.map(ToolLearning.signature) == lesson.error }) {
                state.lessons[index].harmful += 1
            } else if calls.contains(where: \.ok) {
                state.lessons[index].helpful += 1
            } else {
                continue
            }
            if state.lessons[index].isRetired {
                state.lessons.remove(at: index)
                state.retired = (state.retired ?? [:]).merging([lesson.tool + "\u{1}" + lesson.error: now]) { $1 }
                lines.append("retired lesson #\(id) for \(lesson.tool): the same error kept coming back")
            }
        }
        return lines
    }

    private func learn(_ trajectory: ToolTrajectory, request: String, now: Date) -> [String] {
        let words = ToolLearning.words(TurnRecipes.stripped(request))
        if !trajectory.calls.isEmpty {
            state.requests = (state.requests ?? 0) + 1
            var frequency = state.frequency ?? [:]
            for word in words {
                frequency[word, default: 0] += 1
            }
            if frequency.count > ToolLearning.vocabulary {
                let kept = frequency.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(ToolLearning.vocabulary)
                frequency = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
            state.frequency = frequency
        }
        for call in trajectory.calls {
            let tool = ToolLearning.base(call.tool)
            var profile = state.profiles[tool] ?? ToolProfile()
            profile.calls += 1
            profile.failures += call.ok ? 0 : 1
            profile.used = now
            state.profiles[tool] = profile
        }
        for tool in Set(trajectory.calls.map { ToolLearning.base($0.tool) }) {
            var profile = state.profiles[tool] ?? ToolProfile()
            for word in words {
                profile.words[word, default: 0] += 1
            }
            if profile.words.count > ToolLearning.wordsPerTool {
                let kept = profile.words.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(ToolLearning.wordsPerTool)
                profile.words = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
            state.profiles[tool] = profile
        }
        var lines: [String] = []
        var handled = Set<String>()
        for (offset, call) in trajectory.calls.enumerated() where !call.ok {
            guard let error = call.error, !error.isEmpty, !ToolLearning.isEnvironmental(error) else {
                continue
            }
            let transient = ToolLearning.isTransient(error)
            let signature = ToolLearning.signature(error)
            let key = call.tool + "\u{1}" + signature
            guard !handled.contains(key), state.retired?[key].map({ now.timeIntervalSince($0) >= ToolLearning.lifetime }) ?? true else {
                continue
            }
            handled.insert(key)
            let fix = trajectory.calls[(offset + 1)...].first { $0.tool == call.tool && ($0.ok || $0.error.map { ToolLearning.isEnvironmental($0) && !ToolLearning.isBreaker($0) } == true) && ToolLearning.isSimilar(call.arguments, $0.arguments) }
            if transient && fix?.arguments != call.arguments {
                continue
            }
            if fix == nil && ToolLearning.isMissingTarget(error) {
                continue
            }
            let failed = ToolLearning.describe(call.arguments, tool: call.tool)
            let fixed = fix.map { ToolLearning.describe($0.arguments, tool: call.tool) }
            let example = String(error.prefix(ToolLearning.errorLimit))
            let schema = trajectory.schemas[ToolLearning.base(call.tool)] ?? catalog[ToolLearning.base(call.tool)]
            if let index = state.lessons.firstIndex(where: { $0.tool == call.tool && $0.error == signature }) {
                state.lessons[index].seen += 1
                state.lessons[index].example = example
                state.lessons[index].date = now
                state.lessons[index].schema = schema
                if let fixed {
                    state.lessons[index].fix = fixed
                    state.lessons[index].failedArguments = failed
                }
                lines.append("lesson #\(state.lessons[index].id) for \(call.tool) seen \(state.lessons[index].seen) times")
            } else {
                let lesson = ToolLesson(id: state.nextId, tool: call.tool, error: signature, example: example, failedArguments: failed, fix: fixed, seen: 1, helpful: 0, harmful: 0, schema: schema, date: now)
                state.nextId += 1
                state.lessons.append(lesson)
                lines.append("learned #\(lesson.id) for \(call.tool): \(fixed == nil ? "it failed" : "a failed call and what fixed it")")
            }
        }
        return lines
    }

    private func prune(now: Date) {
        state.retired = state.retired?.filter { now.timeIntervalSince($0.value) < ToolLearning.lifetime }
        state.lessons.removeAll { now.timeIntervalSince($0.date) >= ToolLearning.lifetime && $0.helpful == 0 }
        var kept: [ToolLesson] = []
        for tool in Set(state.lessons.map(\.tool)) {
            kept += state.lessons.filter { $0.tool == tool }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.date > $1.date }.prefix(ToolLearning.lessonsPerTool)
        }
        kept.sort { $0.score != $1.score ? $0.score > $1.score : $0.date > $1.date }
        state.lessons = Array(kept.prefix(ToolLearning.maximumLessons)).sorted { $0.id < $1.id }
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
        try? encoder.encode(state).write(to: url, options: .atomic)
    }

    static func block(_ lessons: [ToolLesson]) -> String {
        return "[Lessons from earlier tool calls in this harness; follow them when you call these tools, and ignore the ones that don't apply:\n" + lessons.map { "- " + line($0) }.joined(separator: "\n") + "]"
    }

    static func line(_ lesson: ToolLesson) -> String {
        if let fix = lesson.fix {
            if lesson.isRetry {
                return "\(lesson.tool): “\(lesson.example)” came back, and the same call worked when it was made again"
            }
            let changed = changedKeys(lesson.failedArguments, fix)
            return "\(lesson.tool): “\(lesson.example)” came back for \(lesson.failedArguments); this worked instead: \(fix)" + (changed.isEmpty ? "" : " (changed \(changed.joined(separator: ", ")))")
        }
        return "\(lesson.tool): “\(lesson.example)” came back \(lesson.seen) times for calls like \(lesson.failedArguments); change the arguments or use another tool"
    }

    public static func key(_ name: String, arguments: [String: Any] = [:]) -> String {
        var key = name.lowercased().trimmingCharacters(in: .whitespaces)
        while key.contains("__") {
            key = key.replacingOccurrences(of: "__", with: "_")
        }
        if key.hasPrefix("mcp_") {
            key.removeFirst(4)
        }
        if key.hasSuffix("call_mac_tool"), let inner = arguments["tool"] as? String, !inner.isEmpty {
            key += "." + inner.lowercased()
        }
        return key
    }

    static func base(_ tool: String) -> String {
        return tool.split(separator: ".", maxSplits: 1).first.map(String.init) ?? tool
    }

    public static func parse(_ body: Data) -> ToolTrajectory? {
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
        var calls: [ToolCallRecord] = []
        var lookups = 0
        for message in turn where message["role"] as? String == "assistant" {
            for call in message["tool_calls"] as? [[String: Any]] ?? [] {
                guard let id = call["id"] as? String, let function = call["function"] as? [String: Any], let name = function["name"] as? String, let output = outputs[id] else {
                    continue
                }
                let arguments = function["arguments"] as? String ?? ""
                let ok = TurnRecipes.succeeded(output)
                let error = ok ? nil : errorMessage(output)
                if TurnRecipes.isLookup(name) {
                    lookups += 1
                    continue
                }
                if name == "tool_call" {
                    let inner = TurnRecipes.bridged(arguments)
                    for item in inner {
                        if TurnRecipes.isLookup(item.name) || (item.arguments["tool"] as? String).map(TurnRecipes.isLookup) == true {
                            lookups += 1
                            continue
                        }
                        calls.append(ToolCallRecord(tool: key(item.name, arguments: item.arguments), arguments: TurnRecipes.compact(encode(item.arguments)), ok: ok, error: error))
                    }
                    continue
                }
                let object = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
                calls.append(ToolCallRecord(tool: key(name, arguments: object), arguments: TurnRecipes.compact(arguments), ok: ok, error: error))
            }
        }
        var schemas: [String: String] = [:]
        for tool in chat["tools"] as? [[String: Any]] ?? [] {
            let function = tool["function"] as? [String: Any] ?? tool
            guard let name = function["name"] as? String else {
                continue
            }
            schemas[key(name)] = hash(function["parameters"] ?? function["input_schema"] ?? [:])
        }
        return ToolTrajectory(user: user, calls: calls, lookups: lookups, schemas: schemas)
    }

    static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func hash(_ schema: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])) ?? Data()
        return SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    public static var catalogSchemas: [String: String] {
        var schemas: [String: String] = [:]
        for service in ToolCatalog.services {
            for tool in service.tools {
                guard let name = tool["name"] as? String else {
                    continue
                }
                schemas[key(service.id + "_" + name)] = hash(tool["inputSchema"] ?? [:])
            }
        }
        return schemas
    }

    static func errorMessage(_ output: String) -> String {
        let trimmed = TurnRecipes.unwrapped(output)
        if let object = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any] {
            if let error = object["error"] as? String, !error.isEmpty {
                return clip(error)
            }
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
                return clip(message)
            }
            if let code = object["exit_code"] as? Int, code != 0 {
                let detail = (object["stderr"] as? String) ?? (object["output"] as? String) ?? ""
                return clip("exit code \(code)" + (detail.isEmpty ? "" : ": " + detail))
            }
        }
        let line = trimmed.split(separator: "\n").first.map(String.init) ?? trimmed
        return clip(line)
    }

    static func clip(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > errorLimit ? String(flat.prefix(errorLimit)) + "…" : flat
    }

    static func signature(_ error: String) -> String {
        var result = ""
        var quote: Character?
        var lastWasDigit = false
        for character in error.lowercased() {
            if let open = quote {
                if character == open || (open == "“" && character == "”") {
                    quote = nil
                }
                continue
            }
            if character == "\"" || character == "'" || character == "“" || character == "`" {
                quote = character == "`" ? "`" : character
                result += "…"
                lastWasDigit = false
                continue
            }
            if character.isNumber {
                if !lastWasDigit {
                    result += "#"
                }
                lastWasDigit = true
                continue
            }
            lastWasDigit = false
            if character.isWhitespace {
                if result.last != " " {
                    result += " "
                }
                continue
            }
            result.append(character)
        }
        return String(result.trimmingCharacters(in: .whitespaces).prefix(80))
    }

    static func isUnsafe(_ tool: String) -> Bool {
        let lowered = tool.lowercased()
        return TurnRecipes.unsafeWords.contains { lowered.contains($0) }
    }

    static func describe(_ arguments: String, tool: String) -> String {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] else {
            return arguments.isEmpty ? "{}" : String(arguments.prefix(argumentLimit))
        }
        if isUnsafe(tool) {
            return "{" + object.keys.sorted().map { "\"\($0)\": …" }.joined(separator: ", ") + "}"
        }
        let text = encode(object)
        return text.count > argumentLimit ? String(text.prefix(argumentLimit)) + "…" : text
    }

    static func changedKeys(_ before: String, _ after: String) -> [String] {
        guard let old = (try? JSONSerialization.jsonObject(with: Data(before.utf8))) as? [String: Any], let new = (try? JSONSerialization.jsonObject(with: Data(after.utf8))) as? [String: Any] else {
            return []
        }
        return Set(old.keys).union(new.keys).sorted().filter { key in
            switch (old[key], new[key]) {
            case let (left?, right?):
                return encode(["v": left]) != encode(["v": right])
            default:
                return true
            }
        }
    }

    static func isEnvironmental(_ error: String) -> Bool {
        let lowered = error.lowercased()
        return environmental.contains { lowered.contains($0) }
    }

    static func isBreaker(_ error: String) -> Bool {
        return error.lowercased().contains("rejected the last")
    }

    static func isMissingTarget(_ error: String) -> Bool {
        let lowered = error.lowercased()
        return missingTarget.contains { lowered.contains($0) }
    }

    static func isTransient(_ error: String) -> Bool {
        let lowered = error.lowercased()
        return transient.contains { lowered.contains($0) }
    }

    static func isSimilar(_ failed: String, _ fixed: String) -> Bool {
        if let old = (try? JSONSerialization.jsonObject(with: Data(failed.utf8))) as? [String: Any], let new = (try? JSONSerialization.jsonObject(with: Data(fixed.utf8))) as? [String: Any], Set(old.keys).isStrictSubset(of: Set(new.keys)) {
            return true
        }
        let left = TurnRecipes.words(failed), right = TurnRecipes.words(fixed)
        let union = left.union(right)
        return union.isEmpty || Double(left.intersection(right).count) / Double(union.count) >= similarity
    }

    static func words(_ text: String) -> Set<String> {
        return TurnRecipes.words(text).filter { $0.count >= 3 && $0 != "#" && !stopWords.contains($0) }
    }
}
