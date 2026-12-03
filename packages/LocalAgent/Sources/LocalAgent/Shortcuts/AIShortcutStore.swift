import Foundation

public struct AIShortcutChip: Equatable {
    public enum Kind: Equatable {
        case pinned
        case suggested
    }

    public let shortcut: AIShortcut
    public let kind: Kind
}

public final class AIShortcutStore {
    public static let globalScope = "*"
    public static let maxPinned = 12
    static let maxRepeatsPerScope = 40

    public struct Step: Codable, Equatable {
        public var action: String
        public var params: String
    }

    public struct Repeat: Codable, Equatable {
        public var prompt: String
        public var count: Int
        public var steps: [Step]?
    }

    static let maxObservedSteps = 3
    static let observeWindow: TimeInterval = 180

    private struct Stored: Codable {
        var shortcuts: [AIShortcut] = []
        var pins: [String: [String]] = [:]
        var hidden: [String: [String]] = [:]
        var usage: [String: [String: Int]] = [:]
        var repeats: [String: [String: Repeat]] = [:]
        var startersAdded: Bool?
    }

    public let file: URL?
    private var stored = Stored()
    private var storageUnavailable = false
    private var answering: [String: (key: String, started: Date, steps: [Step]?)] = [:]

    public init(file: URL?) {
        self.file = file
        if let file, FileManager.default.fileExists(atPath: file.path) {
            if let data = try? AIAssistantEncryptedStorage.read(from: file), let decoded = try? JSONDecoder().decode(Stored.self, from: data) {
                stored = decoded
            } else {
                storageUnavailable = true
            }
        }
        if stored.pins.keys.contains(where: { $0 != AIShortcutStore.globalScope }) {
            var merged = stored.pins[AIShortcutStore.globalScope] ?? []
            for scope in stored.pins.keys.sorted() where scope != AIShortcutStore.globalScope {
                for id in stored.pins[scope] ?? [] where !merged.contains(id) && merged.count < AIShortcutStore.maxPinned {
                    merged.append(id)
                }
            }
            stored.pins = [AIShortcutStore.globalScope: merged]
            write()
        }
        if file != nil, stored.startersAdded != true {
            addStarters()
        }
    }

    public static let defaultStarters = ["factcheck", "summary", "missed", "reply"]

    private func addStarters() {
        stored.startersAdded = true
        let now = Int32(Date().timeIntervalSince1970)
        let starters = AIShortcutStore.defaultStarters.compactMap { AIShortcutSuggester.template($0) }
        for template in starters where !pinnedIds.contains(template.shortcut.id) && !stored.shortcuts.contains(where: { $0.script == template.shortcut.script || $0.title.lowercased() == template.shortcut.title.lowercased() }) {
            var shortcut = template.shortcut
            shortcut.id = UUID().uuidString.lowercased()
            shortcut.updated = now
            stored.shortcuts.append(shortcut)
            if pinnedIds.count < AIShortcutStore.maxPinned {
                pinnedIds.append(shortcut.id)
            }
        }
        write()
    }

    public static func scope(peer: Int64?, conversation: Int32) -> String {
        if let peer {
            return "peer:\(peer)"
        }
        return "chat:\(conversation)"
    }

    public var shortcuts: [AIShortcut] {
        return stored.shortcuts
    }

    public var starters: [AIShortcut] {
        let saved = Set(stored.shortcuts.map(\.script))
        return AIShortcutSuggester.templates.map(\.shortcut).filter { !saved.contains($0.script) }
    }

    public func shortcut(_ id: String) -> AIShortcut? {
        if let found = stored.shortcuts.first(where: { $0.id == id }) {
            return found
        }
        if id.hasPrefix("template-"), let template = AIShortcutSuggester.template(String(id.dropFirst("template-".count))) {
            return template.shortcut
        }
        return nil
    }

    @discardableResult
    public func save(_ shortcut: AIShortcut) -> AIShortcut {
        var value = shortcut
        value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.updated = Int32(Date().timeIntervalSince1970)
        if value.id.hasPrefix("template-") || value.id.hasPrefix("repeat-") {
            let original = value.id
            value.id = UUID().uuidString.lowercased()
            for scope in stored.pins.keys {
                stored.pins[scope] = stored.pins[scope]?.map { $0 == original ? value.id : $0 }
            }
        }
        if let index = stored.shortcuts.firstIndex(where: { $0.id == value.id }) {
            stored.shortcuts[index] = value
        } else {
            stored.shortcuts.append(value)
        }
        write()
        return value
    }

    public func delete(_ id: String) {
        stored.shortcuts.removeAll { $0.id == id }
        for scope in stored.pins.keys {
            stored.pins[scope]?.removeAll { $0 == id }
        }
        write()
    }

    private var pinnedIds: [String] {
        get {
            return stored.pins[AIShortcutStore.globalScope] ?? []
        }
        set {
            stored.pins[AIShortcutStore.globalScope] = newValue
        }
    }

    public var pinned: [AIShortcut] {
        return pinnedIds.compactMap { shortcut($0) }
    }

    public func isPinned(_ id: String) -> Bool {
        return pinnedIds.contains(id)
    }

    public func pin(_ id: String) {
        guard !pinnedIds.contains(id), pinnedIds.count < AIShortcutStore.maxPinned else {
            return
        }
        pinnedIds.append(id)
        write()
    }

    public func unpin(_ id: String) {
        pinnedIds.removeAll { $0 == id }
        write()
    }

    public func movePin(_ id: String, to index: Int) {
        var list = pinnedIds
        guard let from = list.firstIndex(of: id) else {
            return
        }
        list.remove(at: from)
        list.insert(id, at: max(0, min(index, list.count)))
        pinnedIds = list
        write()
    }

    public func move(_ id: String, to index: Int) {
        guard let from = stored.shortcuts.firstIndex(where: { $0.id == id }) else {
            return
        }
        let shortcut = stored.shortcuts.remove(at: from)
        stored.shortcuts.insert(shortcut, at: max(0, min(index, stored.shortcuts.count)))
        let order = Dictionary(uniqueKeysWithValues: stored.shortcuts.enumerated().map { ($0.element.id, $0.offset) })
        let pins = pinnedIds
        pinnedIds = pins.enumerated().sorted { lhs, rhs in
            let left = order[lhs.element] ?? Int.max, right = order[rhs.element] ?? Int.max
            return left != right ? left < right : lhs.offset < rhs.offset
        }.map(\.element)
        write()
    }

    public func hide(_ id: String, in scope: String) {
        var list = stored.hidden[scope] ?? []
        if !list.contains(id) {
            list.append(id)
        }
        stored.hidden[scope] = list
        write()
    }

    public func learn(_ prompt: String, in scope: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else {
            return
        }
        for intent in AIShortcutSuggester.intents(in: trimmed) {
            stored.usage[scope, default: [:]][intent, default: 0] += 1
            stored.usage[AIShortcutStore.globalScope, default: [:]][intent, default: 0] += 1
        }
        if let normalized = AIShortcutSuggester.normalize(trimmed) {
            var repeats = stored.repeats[scope] ?? [:]
            if var existing = repeats[normalized] {
                existing.count += 1
                existing.prompt = trimmed
                repeats[normalized] = existing
            } else {
                repeats[normalized] = Repeat(prompt: trimmed, count: 1)
                if repeats.count > AIShortcutStore.maxRepeatsPerScope, let weakest = repeats.min(by: { $0.value.count < $1.value.count })?.key, weakest != normalized {
                    repeats.removeValue(forKey: weakest)
                }
            }
            stored.repeats[scope] = repeats
            answering[scope] = (normalized, Date(), [])
        } else {
            answering[scope] = nil
        }
        write()
    }

    public func observe(action: String, params: [String: Any], in scope: String, now: Date = Date()) {
        guard let current = answering[scope], now.timeIntervalSince(current.started) < AIShortcutStore.observeWindow, var steps = current.steps else {
            return
        }
        let step = AIShortcutSuggester.replayStep(action: action, params: params)
        if let step, steps.count < AIShortcutStore.maxObservedSteps {
            if !steps.contains(step) {
                steps.append(step)
            }
            answering[scope] = (current.key, current.started, steps)
        } else {
            answering[scope] = (current.key, current.started, nil)
        }
        stored.repeats[scope]?[current.key]?.steps = answering[scope]?.steps.flatMap { $0.isEmpty ? nil : $0 }
        write()
    }

    public func suggestions(in scope: String, hasChat: Bool) -> [AIShortcut] {
        let hidden = Set(stored.hidden[scope] ?? [])
        let pinnedIds = Set(self.pinnedIds)
        let adopted = pinned.map(\.script)
        let local = stored.usage[scope] ?? [:]
        let global = stored.usage[AIShortcutStore.globalScope] ?? [:]
        var scored: [(shortcut: AIShortcut, score: Int)] = []
        for template in AIShortcutSuggester.templates where hasChat || !template.needsChat {
            let shortcut = template.shortcut
            guard !hidden.contains(shortcut.id), !pinnedIds.contains(shortcut.id), !adopted.contains(shortcut.script) else {
                continue
            }
            let count = local[template.id] ?? 0
            let total = global[template.id] ?? 0
            if count >= AIShortcutSuggester.scopeThreshold {
                scored.append((shortcut, count * 10))
            } else if total >= AIShortcutSuggester.globalThreshold {
                scored.append((shortcut, total))
            }
        }
        for (normalized, value) in stored.repeats[scope] ?? [:] where value.count >= AIShortcutSuggester.repeatThreshold {
            let id = AIShortcutSuggester.repeatId(normalized)
            guard !hidden.contains(id), !pinnedIds.contains(id), AIShortcutSuggester.intents(in: value.prompt).isEmpty || value.steps?.isEmpty == false else {
                continue
            }
            let script = AIShortcutSuggester.replayScript(prompt: value.prompt, steps: value.steps ?? []) ?? "ask: " + value.prompt.replacingOccurrences(of: "\n", with: " ")
            guard !adopted.contains(script) else {
                continue
            }
            scored.append((AIShortcut(id: id, title: AIShortcutSuggester.repeatTitle(value.prompt), icon: "🔁", script: script, created: 0), value.count * 10))
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.shortcut.id < $1.shortcut.id }.prefix(AIShortcutSuggester.maxSuggestions).map(\.shortcut)
    }

    public func suggestion(_ id: String, in scope: String) -> AIShortcut? {
        return suggestions(in: scope, hasChat: true).first { $0.id == id } ?? shortcut(id)
    }

    public func chips(in scope: String, hasChat: Bool) -> [AIShortcutChip] {
        let shown = pinned.filter { hasChat || !AIShortcutScript.needsChat($0.script) }
        return shown.map { AIShortcutChip(shortcut: $0, kind: .pinned) } + suggestions(in: scope, hasChat: hasChat).map { AIShortcutChip(shortcut: $0, kind: .suggested) }
    }

    private func write() {
        guard let file, !storageUnavailable else {
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(stored) {
            try? AIAssistantEncryptedStorage.write(data, to: file)
        }
    }
}
