import Foundation

struct CursorAgents {
    struct Agent: Equatable {
        let id: String
        var color: String
        var label: String
        var lastUsed: Date
        var configured: Bool?
    }

    static let colors = ["#2AABEE", "#A06BF5", "#F59E0B", "#22C55E", "#F43F5E", "#14B8A6"]
    static let activeWindow: TimeInterval = 120
    static let fallbackId = "main"

    private(set) var agents: [String: Agent] = [:]

    mutating func use(id: String, label: String, now: Date) -> [(agent: Agent, labeled: Bool)] {
        let wasActive = agents[id].map { now.timeIntervalSince($0.lastUsed) < CursorAgents.activeWindow } ?? false
        var agent = agents[id] ?? Agent(id: id, color: CursorAgents.colors[0], label: label, lastUsed: now, configured: nil)
        if !label.isEmpty, label != agent.label {
            agent.label = label
            if agent.configured == true {
                agent.configured = nil
            }
        }
        if !wasActive {
            let taken = Set(agents.values.filter { $0.id != id && now.timeIntervalSince($0.lastUsed) < CursorAgents.activeWindow }.map(\.color))
            let color = CursorAgents.colors.first { !taken.contains($0) } ?? CursorAgents.colors[agents.count % CursorAgents.colors.count]
            if color != agent.color {
                agent.color = color
                agent.configured = nil
            }
        }
        agent.lastUsed = now
        agents[id] = agent
        let active = agents.values.filter { now.timeIntervalSince($0.lastUsed) < CursorAgents.activeWindow }
        let labeled = active.count > 1
        return active.filter { $0.configured != labeled }.sorted { $0.id < $1.id }.map { ($0, labeled) }
    }

    mutating func configured(_ id: String, labeled: Bool) {
        agents[id]?.configured = labeled
    }

    static func arguments(for agent: Agent, labeled: Bool) -> [String] {
        var arguments = ["--agent-id", agent.id, "--size", "0.7", "--fill", agent.color, "--rim", "#FFFFFF", "--accent", agent.color]
        if labeled, !agent.label.isEmpty {
            arguments += ["--label", agent.label, "--max-words", "4"]
        }
        return arguments
    }

    static func agentId(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return fallbackId
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cleaned = String(String.UnicodeScalarView(raw.unicodeScalars.map { allowed.contains($0) ? $0 : "_" }))
        return String(("chat-" + cleaned).prefix(64))
    }

    static func label(_ raw: String?) -> String {
        return String((raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }
}
