import Foundation

public struct AgentGroup: Codable, Equatable {
    public let id: Int
    public var name: String
    public var members: [Int]
    public let created: Date
    public var discuss: Bool? = nil
    public var summary: Bool? = nil
    public var avatar: AgentAvatar? = nil

    public var lead: Int? {
        return members.first
    }

    public var json: [String: Any] {
        return ["id": id, "name": name, "members": members, "discuss": discuss ?? false, "summary": summary ?? false, "avatar": (avatar.flatMap { $0.isValid ? $0 : nil } ?? .default(for: id, group: true)).json, "created": ISO8601DateFormatter().string(from: created)]
    }
}

public final class AgentGroups {
    public static let maximum = 20
    public static let maximumMembers = 8

    private let lock = NSLock()
    private let url: URL?
    private let journal: Journal
    private let now: () -> Date
    private var items: [AgentGroup] = []
    private var nextId = 1
    public let agents: CustomAgents
    public var onChange: (() -> Void)?

    public init(url: URL?, journal: Journal, agents: CustomAgents, now: @escaping () -> Date = Date.init) {
        self.url = url
        self.journal = journal
        self.agents = agents
        self.now = now
        if let stored = StateFile.load(StoredGroups.self, from: url, dates: true, journal: journal) {
            items = stored.groups ?? []
            nextId = max(stored.next ?? 1, (items.map(\.id).max() ?? 0) + 1)
        }
    }

    public var all: [AgentGroup] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    public func group(_ id: Int) -> AgentGroup? {
        return all.first { $0.id == id }
    }

    public func find(_ reference: Any?) -> AgentGroup? {
        let all = self.all
        if let number = reference as? NSNumber {
            return all.first { $0.id == number.intValue }
        }
        guard let raw = (reference as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let id = Int(raw.hasPrefix("#") ? String(raw.dropFirst()) : raw) {
            return all.first { $0.id == id }
        }
        return all.first { $0.name.caseInsensitiveCompare(raw) == .orderedSame } ?? all.first { $0.name.localizedCaseInsensitiveContains(raw) }
    }

    public func groups(containing agent: Int) -> [AgentGroup] {
        return all.filter { $0.members.contains(agent) }
    }

    public static func memberIds(_ value: Any?, agents: CustomAgents) -> Result<[Int], HarnessFailure>? {
        guard let value, !(value is NSNull) else {
            return nil
        }
        guard let list = value as? [Any] else {
            return .failure(HarnessFailure("members must be a list of agent ids"))
        }
        var ids: [Int] = []
        for entry in list {
            guard let agent = agents.find(entry), !agent.isScratch else {
                return .failure(HarnessFailure("there is no agent \(entry); see list_agents"))
            }
            ids.append(agent.id)
        }
        return .success(ids)
    }

    func validate(members: [Int]) -> HarnessFailure? {
        guard !members.isEmpty else {
            return HarnessFailure("a group needs at least one agent")
        }
        guard members.count <= AgentGroups.maximumMembers else {
            return HarnessFailure("a group has at most \(AgentGroups.maximumMembers) agents")
        }
        guard Set(members).count == members.count else {
            return HarnessFailure("an agent can be in a group only once")
        }
        let known = Set(agents.visible.map(\.id))
        if let missing = members.first(where: { !known.contains($0) }) {
            return HarnessFailure("there is no agent #\(missing)")
        }
        return nil
    }

    public func create(name rawName: String, members: [Int], discuss: Bool? = nil, summary: Bool? = nil, avatar: AgentAvatar? = nil) -> Result<AgentGroup, HarnessFailure> {
        let name = CustomAgents.clean(rawName)
        guard !name.isEmpty else {
            return .failure(HarnessFailure("give the group a name"))
        }
        if let failure = validate(members: members) {
            return .failure(failure)
        }
        lock.lock()
        guard items.count < AgentGroups.maximum else {
            lock.unlock()
            return .failure(HarnessFailure("there are already \(AgentGroups.maximum) groups; remove one first"))
        }
        guard !items.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            lock.unlock()
            return .failure(HarnessFailure("a group named \"\(name)\" already exists"))
        }
        let group = AgentGroup(id: max(nextId, (items.map(\.id).max() ?? 0) + 1), name: name, members: members, created: now(), discuss: discuss, summary: summary, avatar: avatar)
        nextId = group.id + 1
        items.append(group)
        saveLocked()
        lock.unlock()
        journal.log("groups", "#\(group.id) created: \(name), \(members.count) agent(s)")
        onChange?()
        return .success(group)
    }

    public func update(id: Int, name rawName: String? = nil, members: [Int]? = nil, discuss: Bool? = nil, summary: Bool? = nil, avatar: AgentAvatar? = nil) -> Result<AgentGroup, HarnessFailure> {
        let name = rawName.map(CustomAgents.clean)
        if name?.isEmpty == true {
            return .failure(HarnessFailure("give the group a name"))
        }
        if let members, let failure = validate(members: members) {
            return .failure(failure)
        }
        lock.lock()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return .failure(HarnessFailure("no group #\(id)"))
        }
        if let name, items.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            lock.unlock()
            return .failure(HarnessFailure("a group named \"\(name)\" already exists"))
        }
        if let name {
            items[index].name = name
        }
        if let members {
            items[index].members = members
        }
        if let discuss {
            items[index].discuss = discuss
        }
        if let summary {
            items[index].summary = summary
        }
        if let avatar {
            items[index].avatar = avatar
        }
        let group = items[index]
        saveLocked()
        lock.unlock()
        journal.log("groups", "#\(id) updated")
        onChange?()
        return .success(group)
    }

    @discardableResult
    public func remove(id: Int) -> Bool {
        lock.lock()
        let before = items.count
        items.removeAll { $0.id == id }
        let removed = items.count != before
        if removed {
            saveLocked()
        }
        lock.unlock()
        if removed {
            journal.log("groups", "#\(id) removed")
            onChange?()
        }
        return removed
    }

    @discardableResult
    public func remove(member agent: Int) -> (left: [Int], removed: [Int]) {
        lock.lock()
        let containing = items.filter { $0.members.contains(agent) }.map(\.id)
        guard !containing.isEmpty else {
            lock.unlock()
            return ([], [])
        }
        for index in items.indices {
            items[index].members.removeAll { $0 == agent }
        }
        let emptied = items.filter { $0.members.isEmpty }.map(\.id)
        items.removeAll { $0.members.isEmpty }
        saveLocked()
        lock.unlock()
        journal.log("groups", "agent #\(agent) left its groups\(emptied.isEmpty ? "" : "; removed the empty group(s) \(emptied.map { "#\($0)" }.joined(separator: ", "))")")
        onChange?()
        return (containing.filter { !emptied.contains($0) }, emptied)
    }

    static func mentionRange(_ name: String, in lowered: String) -> Range<String.Index>? {
        return lowered.range(of: "(^|[^\\p{L}\\p{N}_])@" + NSRegularExpression.escapedPattern(for: name.lowercased()) + "($|[^\\p{L}\\p{N}_])", options: .regularExpression)
    }

    public static func addressees(_ members: [CustomAgent], text: String, to: [Int]?, replyTo: Int?) -> (ids: [Int], named: Bool) {
        let ids = members.map(\.id)
        if let to {
            let listed = ids.filter { to.contains($0) }
            if !listed.isEmpty {
                return (listed, true)
            }
        }
        let lowered = text.lowercased()
        if AgentGroups.mentions("all", in: lowered) || AgentGroups.mentions("everyone", in: lowered) {
            return (ids, false)
        }
        var remaining = lowered
        var mentioned = Set<Int>()
        for member in members.sorted(by: { $0.name.count > $1.name.count }) {
            if let range = AgentGroups.mentionRange(member.name, in: remaining) {
                mentioned.insert(member.id)
                remaining.replaceSubrange(range, with: String(repeating: " ", count: remaining[range].count))
            }
        }
        if !mentioned.isEmpty {
            return (ids.filter(mentioned.contains), true)
        }
        if let replyTo, ids.contains(replyTo) {
            return ([replyTo], true)
        }
        return (ids, false)
    }

    static func mentions(_ word: String, in lowered: String) -> Bool {
        return mentionRange(word, in: lowered) != nil
    }

    public static func history(_ value: Any?, for agent: Int) -> [ChatTurn] {
        return (value as? [[String: Any]] ?? []).compactMap { item in
            guard let role = item["role"] as? String, let text = item["text"] as? String else {
                return nil
            }
            if role == "user" || role == "summary" {
                return ChatTurn(role: role, text: text)
            }
            let author = (item["agent"] as? NSNumber)?.intValue
            if author == agent {
                return ChatTurn(role: "assistant", text: text)
            }
            let name = (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (author.map { "Agent #\($0)" } ?? "Assistant")
            return ChatTurn(role: "assistant", text: text, name: name)
        }
    }

    private func saveLocked() {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(StoredGroups(next: nextId, groups: items)).write(to: url, options: .atomic)
    }
}

struct StoredGroups: Codable {
    var next: Int?
    var groups: [AgentGroup]?

    private struct Lossy: Decodable {
        let group: AgentGroup?

        init(from decoder: Decoder) throws {
            group = try? AgentGroup(from: decoder)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case next
        case groups
    }

    init(next: Int?, groups: [AgentGroup]?) {
        self.next = next
        self.groups = groups
    }

    init(from decoder: Decoder) throws {
        if let list = try? decoder.singleValueContainer().decode([Lossy].self) {
            next = nil
            groups = list.compactMap(\.group)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        next = try? container.decodeIfPresent(Int.self, forKey: .next)
        groups = ((try? container.decodeIfPresent([Lossy].self, forKey: .groups)) ?? nil)?.compactMap(\.group)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(next, forKey: .next)
        try container.encodeIfPresent(groups, forKey: .groups)
    }
}

public struct AgentRemoval {
    public let agent: CustomAgent
    public let automations: Int
    public let hooks: Int
    public let left: [Int]
    public let groups: [Int]

    public var json: [String: Any] {
        return ["automations": automations, "hooks": hooks, "left": left, "removed": groups, "groups": groups]
    }
}

extension CustomAgents {
    public func remove(id: Int, automations: Automations?, appHooks: AppHooks?, groups: AgentGroups?) -> AgentRemoval? {
        guard let agent = all.first(where: { $0.id == id }), remove(id: id) else {
            return nil
        }
        let changed: (left: [Int], removed: [Int]) = groups?.remove(member: id) ?? ([], [])
        return AgentRemoval(agent: agent, automations: automations?.removeAll(agent: id) ?? 0, hooks: appHooks?.removeAll(agent: id) ?? 0, left: changed.left, groups: changed.removed)
    }
}
