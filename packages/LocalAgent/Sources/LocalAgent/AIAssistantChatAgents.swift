import Foundation

public enum AIAssistantChatAgents {
    public struct Named: Equatable {
        public let id: Int
        public let name: String

        public init(id: Int, name: String) {
            self.id = id
            self.name = name
        }
    }

    public enum Change: Equatable {
        case update(hook: Int, chats: [Int64])
        case remove(hook: Int)
    }

    public static func agents(in chat: Int64, hooks: [LocalAgentHook]) -> [Int] {
        var result: [Int] = []
        for hook in hooks where !hook.paused {
            guard let agent = hook.agent, hook.chats?.contains(chat) == true, !result.contains(agent) else {
                continue
            }
            result.append(agent)
        }
        return result
    }

    public static func hooks(of agent: Int, in chat: Int64, hooks: [LocalAgentHook]) -> [LocalAgentHook] {
        return hooks.filter { $0.agent == agent && $0.chats?.contains(chat) == true }
    }

    public static func removal(of agent: Int, from chat: Int64, hooks: [LocalAgentHook]) -> [Change] {
        return self.hooks(of: agent, in: chat, hooks: hooks).map { hook in
            let rest = (hook.chats ?? []).filter { $0 != chat }
            return rest.isEmpty ? .remove(hook: hook.id) : .update(hook: hook.id, chats: rest)
        }
    }

    public static func addressed(_ text: String, agents: [Named]) -> (agent: Int, text: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = agents.filter { !fold($0.name).isEmpty }.sorted { $0.name.count > $1.name.count }
        let folded = fold(trimmed)
        for agent in sorted {
            let name = fold(agent.name)
            for prefix in ["@" + name, name] where folded.hasPrefix(prefix) {
                let rest = trimmed.dropFirst(prefix.count)
                guard let next = rest.first else {
                    return (agent.id, trimmed)
                }
                guard next.isWhitespace || [",", ":", "!", "?", "."].contains(next) else {
                    continue
                }
                let body = rest.drop { $0.isWhitespace || [",", ":", "!", "."].contains($0) }.trimmingCharacters(in: .whitespacesAndNewlines)
                return (agent.id, body.isEmpty ? trimmed : body)
            }
        }
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        for word in words where word.hasPrefix("@") {
            let handle = fold(String(word.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: ",.:!?")))
            if let agent = sorted.first(where: { fold($0.name).replacingOccurrences(of: " ", with: "") == handle }) {
                return (agent.id, trimmed)
            }
        }
        return nil
    }

    public static func kickTarget(_ text: String) -> String? {
        var words = text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let first = words.first else {
            return nil
        }
        let verbs: Set<String> = ["/kick", "kick", "remove", "убери", "удали", "выгони"]
        guard verbs.contains(fold(first)) else {
            return nil
        }
        words.removeFirst()
        let tails: [[String]] = [["from", "this", "chat"], ["from", "the", "chat"], ["from", "chat"], ["из", "этого", "чата"], ["из", "чата"]]
        for tail in tails where words.count > tail.count && words.suffix(tail.count).map(fold) == tail {
            words.removeLast(tail.count)
            break
        }
        let name = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " @,.!?"))
        return name.isEmpty ? nil : name
    }

    public static func match(_ name: String, agents: [Named]) -> Int? {
        let wanted = fold(name.trimmingCharacters(in: CharacterSet(charactersIn: " @")))
        guard !wanted.isEmpty else {
            return nil
        }
        if let exact = agents.first(where: { fold($0.name) == wanted }) {
            return exact.id
        }
        let inflected = agents.filter { agent in
            let base = fold(agent.name)
            guard !base.isEmpty else {
                return false
            }
            if wanted.hasPrefix(base), wanted.count - base.count <= 2 {
                return true
            }
            if let last = base.last, "аяоеиыьй".contains(last), base.count > 2 {
                let stem = String(base.dropLast())
                return wanted.hasPrefix(stem) && wanted.count - stem.count <= 2
            }
            return false
        }
        return inflected.count == 1 ? inflected[0].id : nil
    }

    static func fold(_ text: String) -> String {
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "ё", with: "е")
    }
}
