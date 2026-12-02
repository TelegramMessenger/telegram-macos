import Foundation
import Localization

public struct AIAssistantConversation: Codable, Equatable {
    public static let mainId: Int32 = 0
    public static let maximumId: Int32 = 2047
    public static let previewLimit = 120

    public var id: Int32
    public var title: String
    public var project: String?
    public var pinned: Bool
    public var created: Int32
    public var updated: Int32
    public var agent: Int?
    public var unread: Int
    public var peer: Int64?
    public var group: Int?
    public var chatList: Bool?
    public var preview: String?
    public var groupCreated: Int32?
    public var chatListPinned: Int32?
    public var temporary: Bool?

    public init(id: Int32, title: String, project: String? = nil, pinned: Bool = false, created: Int32, updated: Int32, agent: Int? = nil, unread: Int = 0, peer: Int64? = nil, group: Int? = nil, chatList: Bool? = nil, preview: String? = nil, groupCreated: Int32? = nil, chatListPinned: Int32? = nil, temporary: Bool? = nil) {
        self.chatListPinned = chatListPinned
        self.temporary = temporary
        self.group = group
        self.groupCreated = groupCreated
        self.chatList = chatList
        self.preview = preview
        self.peer = peer
        self.agent = agent
        self.id = id
        self.title = title
        self.project = project
        self.pinned = pinned
        self.created = created
        self.updated = updated
        self.unread = unread
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, project, pinned, created, updated, agent, unread, peer, group, chatList, preview, groupCreated, chatListPinned
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int32.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        project = try container.decodeIfPresent(String.self, forKey: .project)
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        created = try container.decode(Int32.self, forKey: .created)
        updated = try container.decode(Int32.self, forKey: .updated)
        agent = try container.decodeIfPresent(Int.self, forKey: .agent)
        unread = try container.decodeIfPresent(Int.self, forKey: .unread) ?? 0
        peer = try container.decodeIfPresent(Int64.self, forKey: .peer)
        group = try container.decodeIfPresent(Int.self, forKey: .group)
        chatList = try container.decodeIfPresent(Bool.self, forKey: .chatList)
        preview = try container.decodeIfPresent(String.self, forKey: .preview)
        groupCreated = try container.decodeIfPresent(Int32.self, forKey: .groupCreated)
        chatListPinned = try container.decodeIfPresent(Int32.self, forKey: .chatListPinned)
    }

    public var isMain: Bool {
        return id == AIAssistantConversation.mainId
    }

    public var isDisposable: Bool {
        return !isMain && !isTemporary && agent == nil && peer == nil && group == nil && chatList != true
    }

    public var isTemporary: Bool {
        return temporary == true
    }

    public static func nextChatListPin(after pins: [Int32], now: Int32 = Int32(Date().timeIntervalSince1970)) -> Int32 {
        return max(now, (pins.max() ?? 0) + 1)
    }

    public static func stamp(_ date: Date?) -> Int32? {
        return date.map { Int32(clamping: Int64($0.timeIntervalSince1970.rounded(.down))) }
    }

    public func chatKey(account: Int64) -> String {
        if isTemporary {
            return "\(account)-\(id)-\(created)"
        }
        return isMain ? String(account) : "\(account)-\(id)"
    }

    public static func isTemporary(chatKey: String) -> Bool {
        return chatKey.split(separator: "-", omittingEmptySubsequences: false).count == 3 && parse(chatKey: chatKey) != nil
    }

    public static func parse(chatKey: String) -> (account: Int64, conversation: Int32)? {
        let parts = chatKey.split(separator: "-", omittingEmptySubsequences: false)
        guard let first = parts.first, let account = Int64(first), account > 0 else {
            return nil
        }
        switch parts.count {
        case 1:
            return (account, mainId)
        case 2:
            guard let conversation = Int32(parts[1]), conversation > 0 else {
                return nil
            }
            return (account, conversation)
        case 3:
            guard let conversation = Int32(parts[1]), conversation > 0, let nonce = Int32(parts[2]), nonce > 0 else {
                return nil
            }
            return (account, conversation)
        default:
            return nil
        }
    }
}

public final class AIAssistantConversations {
    public static let defaultTitle = L.aiAssistant.conversationsNewChat
    public static let temporaryTitle = L.aiAssistant.conversationsTemporaryChat
    public static let mainTitle = L.aiAssistant.conversationsGeneral
    static let legacyMainTitle = "AI Assistant"

    public let directory: URL
    public private(set) var conversations: [AIAssistantConversation] = []
    public private(set) var projects: [String] = []
    public private(set) var current: Int32 = AIAssistantConversation.mainId

    private struct Stored: Codable {
        var conversations: [AIAssistantConversation]
        var projects: [String]?
        var current: Int32?
        var reserved: [Int32]?
    }

    private struct Loaded: Decodable {
        let conversations: [AIAssistantConversation]
        let projects: [String]?
        let current: Int32?
        let reserved: [Int32]
        let dropped: Int

        private enum CodingKeys: String, CodingKey {
            case conversations
            case projects
            case current
            case reserved
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let list = try container.decode(AIAssistantLossyArray<AIAssistantConversation>.self, forKey: .conversations)
            var dropped = list.dropped
            conversations = list.elements
            do {
                projects = try container.decodeIfPresent([String].self, forKey: .projects)
            } catch {
                projects = nil
                dropped += 1
            }
            do {
                current = try container.decodeIfPresent(Int32.self, forKey: .current)
            } catch {
                current = nil
                dropped += 1
            }
            do {
                let kept = try container.decodeIfPresent(AIAssistantLossyArray<Int32>.self, forKey: .reserved)
                reserved = kept?.elements ?? []
                dropped += kept?.dropped ?? 0
            } catch {
                reserved = []
                dropped += 1
            }
            self.dropped = dropped
        }
    }

    private var file: URL {
        return directory.appendingPathComponent("conversations.json")
    }

    var temporaryDirectory: URL {
        return directory.appendingPathComponent("temporary")
    }

    public init(directory: URL) {
        self.directory = directory
        AIAssistantEncryptedStorage.removeItem(at: temporaryDirectory)
        AIAssistantEncryptedStorage.migrate(directory: directory)
        let existed = FileManager.default.fileExists(atPath: file.path)
        let loaded = AIAssistantDamagedFile.load(Loaded.self, from: file, dropped: { $0.dropped })
        storageUnavailable = loaded.unavailable
        uncopied = loaded.damaged && !loaded.keptAside
        let stored = loaded.value
        if let stored {
            conversations = stored.conversations
            projects = stored.projects ?? []
            current = stored.current ?? AIAssistantConversation.mainId
            reserved = Set(stored.reserved.filter { $0 > AIAssistantConversation.mainId && $0 <= AIAssistantConversation.maximumId })
        }
        if !existed || loaded.damaged || loaded.unavailable {
            let orphaned = historiesOnDisk().subtracting(conversations.map(\.id))
            if !orphaned.subtracting(reserved).isEmpty {
                reserved.formUnion(orphaned)
                AIAssistantStorageLog.write("storage: \(orphaned.count) chat folder(s) in \(directory.lastPathComponent) belong to chats that \(existed ? "can't be read" : "are in no list"); their numbers are not given to new chats")
                reservedChanged = existed && loaded.keptAside
            }
        }
        if !conversations.contains(where: \.isMain) {
            let now = Int32(Date().timeIntervalSince1970)
            conversations.insert(AIAssistantConversation(id: AIAssistantConversation.mainId, title: AIAssistantConversations.mainTitle, created: now, updated: now), at: 0)
        }
        if let index = conversations.firstIndex(where: \.isMain), conversations[index].title == AIAssistantConversations.legacyMainTitle {
            conversations[index].title = AIAssistantConversations.mainTitle
        }
        if conversation(current) == nil {
            current = AIAssistantConversation.mainId
        }
        reserved.subtract(conversations.map(\.id))
        if reservedChanged {
            save()
        }
    }

    @discardableResult
    public func reloadIfUnavailable() -> Bool {
        guard storageUnavailable else { return isStorageAvailable }
        guard AIAssistantEncryptedStorage.isAvailable(for: file) else { return false }
        let recovered = AIAssistantConversations(directory: directory)
        guard !recovered.storageUnavailable else { return false }
        conversations = recovered.conversations
        projects = recovered.projects
        current = recovered.current
        reserved = recovered.reserved
        uncopied = recovered.uncopied
        reservedChanged = recovered.reservedChanged
        storageUnavailable = false
        return true
    }

    public private(set) var reserved: Set<Int32> = []
    private var reservedChanged = false
    private var uncopied = false
    private var storageUnavailable = false

    public var isStorageAvailable: Bool {
        return !storageUnavailable && AIAssistantEncryptedStorage.isAvailable(for: file)
    }

    private func historiesOnDisk() -> Set<Int32> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(names.compactMap { name -> Int32? in
            guard name.hasPrefix("chat-"), let id = Int32(name.dropFirst("chat-".count)), id > AIAssistantConversation.mainId, id <= AIAssistantConversation.maximumId else {
                return nil
            }
            return id
        })
    }

    public func conversation(_ id: Int32) -> AIAssistantConversation? {
        return conversations.first { $0.id == id }
    }

    public func conversation(chatKey: String, account: Int64) -> AIAssistantConversation? {
        guard let parsed = AIAssistantConversation.parse(chatKey: chatKey), parsed.account == account, let found = conversation(parsed.conversation), found.chatKey(account: account) == chatKey else {
            return nil
        }
        return found
    }

    public func conversation(agent: Int) -> AIAssistantConversation? {
        return conversations.first { $0.agent == agent }
    }

    public func conversation(peer: Int64) -> AIAssistantConversation? {
        return conversations.first { $0.peer == peer && $0.agent == nil }
    }

    public func conversation(group: Int) -> AIAssistantConversation? {
        return conversations.first { $0.group == group }
    }

    public func chatConversation(peer: Int64, title: String) -> AIAssistantConversation {
        if var existing = conversation(peer: peer) {
            if let clean = AIAssistantConversations.clean(title), existing.title != clean {
                existing.title = clean
                update(existing.id) { $0.title = clean }
            }
            return existing
        }
        guard var created = make(title: title, project: nil, agent: nil, select: false) else {
            return main
        }
        update(created.id) { $0.peer = peer }
        created.peer = peer
        return created
    }

    public func groupConversation(group: Int, created: Date?, title: String) -> AIAssistantConversation? {
        let stamp = AIAssistantConversation.stamp(created)
        if var existing = conversation(group: group) {
            if existing.groupCreated == stamp {
                if let clean = AIAssistantConversations.clean(title), existing.title != clean {
                    existing.title = clean
                    update(existing.id) { $0.title = clean }
                }
                return existing
            }
            update(existing.id) {
                $0.group = nil
                $0.groupCreated = nil
            }
        }
        guard var made = make(title: title, project: nil, agent: nil, select: false) else {
            return nil
        }
        update(made.id) {
            $0.group = group
            $0.groupCreated = stamp
        }
        made.group = group
        made.groupCreated = stamp
        return made
    }

    public func conversationGroups(account: Int64, groups: [LocalAgentGroup]?) -> [String: [Int]] {
        var result: [String: [Int]] = [:]
        for conversation in conversations {
            guard let id = conversation.group else {
                continue
            }
            let group = groups?.first { $0.id == id && AIAssistantConversation.stamp($0.created) == conversation.groupCreated }
            result[conversation.chatKey(account: account)] = group?.members ?? []
        }
        return result
    }

    public func historyDirectory(_ id: Int32) -> URL {
        if conversation(id)?.isTemporary == true {
            return temporaryDirectory.appendingPathComponent("chat-\(id)")
        }
        return id == AIAssistantConversation.mainId ? directory : directory.appendingPathComponent("chat-\(id)")
    }

    public var pinned: [AIAssistantConversation] {
        return conversations.filter { $0.pinned && !$0.isTemporary }.sorted { $0.updated > $1.updated }
    }

    public var recents: [AIAssistantConversation] {
        return conversations.filter { !$0.pinned && !$0.isTemporary && $0.project == nil && $0.agent == nil && $0.group == nil }.sorted { $0.updated > $1.updated }
    }

    public func inProject(_ project: String) -> [AIAssistantConversation] {
        return conversations.filter { $0.project == project && !$0.pinned && !$0.isTemporary && $0.agent == nil && $0.group == nil }.sorted { $0.updated > $1.updated }
    }

    public func search(_ query: String) -> [AIAssistantConversation] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = conversations.filter { !$0.isTemporary }
        guard !trimmed.isEmpty else {
            return shown.sorted { $0.updated > $1.updated }
        }
        return shown.filter { $0.title.localizedCaseInsensitiveContains(trimmed) || ($0.project?.localizedCaseInsensitiveContains(trimmed) ?? false) }.sorted { $0.updated > $1.updated }
    }

    public var shareable: [AIAssistantConversation] {
        return conversations.filter { !$0.isTemporary }.sorted { $0.updated == $1.updated ? $0.id < $1.id : $0.updated > $1.updated }
    }

    public var temporary: [AIAssistantConversation] {
        return conversations.filter(\.isTemporary)
    }

    public var nextFreeId: Int32? {
        let ids = Set(conversations.map(\.id)).union(reserved)
        if let highest = ids.max(), highest >= AIAssistantConversation.maximumId {
            return (1 ... AIAssistantConversation.maximumId).first { !ids.contains($0) }
        }
        return max(ids.max() ?? 0, AIAssistantConversation.mainId) + 1
    }

    @discardableResult
    public func create(title: String = AIAssistantConversations.defaultTitle, project: String? = nil, agent: Int? = nil) -> AIAssistantConversation {
        return make(title: title, project: project, agent: agent, select: true) ?? main
    }

    public func createUnselected(title: String, agent: Int) -> AIAssistantConversation? {
        return make(title: title, project: nil, agent: agent, select: false)
    }

    public func createTemporary() -> AIAssistantConversation? {
        return make(title: AIAssistantConversations.temporaryTitle, project: nil, agent: nil, select: true, temporary: true)
    }

    private var main: AIAssistantConversation {
        if let main = conversation(AIAssistantConversation.mainId) {
            return main
        }
        let now = Int32(Date().timeIntervalSince1970)
        return AIAssistantConversation(id: AIAssistantConversation.mainId, title: AIAssistantConversations.mainTitle, created: now, updated: now)
    }

    private func make(title: String, project: String?, agent: Int?, select: Bool, temporary: Bool = false) -> AIAssistantConversation? {
        guard !storageUnavailable, let id = nextFreeId else {
            return nil
        }
        AIAssistantHistory.removeDirectory(historyDirectory(id))
        let now = Int32(Date().timeIntervalSince1970)
        let conversation = AIAssistantConversation(id: id, title: AIAssistantConversations.clean(title) ?? AIAssistantConversations.defaultTitle, project: project.flatMap(AIAssistantConversations.clean), created: now, updated: now, agent: agent, temporary: temporary ? true : nil)
        conversations.append(conversation)
        if temporary {
            AIAssistantHistory.removeDirectory(historyDirectory(id))
        }
        if let project = conversation.project, !projects.contains(project) {
            projects.append(project)
        }
        if select {
            current = id
        }
        save()
        return conversation
    }

    public func select(_ id: Int32) {
        guard conversation(id) != nil, current != id else {
            return
        }
        current = id
        save()
    }

    public func update(_ id: Int32, _ f: (inout AIAssistantConversation) -> Void) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else {
            return
        }
        f(&conversations[index])
        conversations[index].title = AIAssistantConversations.clean(conversations[index].title) ?? AIAssistantConversations.defaultTitle
        conversations[index].project = conversations[index].project.flatMap(AIAssistantConversations.clean)
        if let preview = conversations[index].preview, preview.count > AIAssistantConversation.previewLimit {
            conversations[index].preview = String(preview.prefix(AIAssistantConversation.previewLimit))
        }
        if let project = conversations[index].project, !projects.contains(project) {
            projects.append(project)
        }
        save()
    }

    public func touch(_ id: Int32, firstMessage: String? = nil) {
        update(id) { conversation in
            conversation.updated = max(Int32(Date().timeIntervalSince1970), conversation.updated)
            if let firstMessage, !conversation.isTemporary, conversation.title == AIAssistantConversations.defaultTitle, let title = AIAssistantConversations.title(from: firstMessage) {
                conversation.title = title
            }
        }
    }

    public func addUnread(_ id: Int32, count: Int = 1) {
        update(id) { $0.unread += count }
    }

    @discardableResult
    public func markRead(_ id: Int32) -> Bool {
        guard let conversation = conversation(id), conversation.unread > 0 else {
            return false
        }
        update(id) { $0.unread = 0 }
        return true
    }

    public var totalUnread: Int {
        return conversations.reduce(0) { $0 + $1.unread }
    }

    @discardableResult
    public func delete(_ id: Int32) -> Bool {
        guard !storageUnavailable else { return false }
        guard id != AIAssistantConversation.mainId, let index = conversations.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let history = historyDirectory(id)
        conversations.remove(at: index)
        AIAssistantHistory.removeDirectory(history)
        if current == id {
            current = AIAssistantConversation.mainId
        }
        save()
        return true
    }

    public func addProject(_ name: String) -> String? {
        guard let name = AIAssistantConversations.clean(name) else {
            return nil
        }
        if !projects.contains(name) {
            projects.append(name)
            save()
        }
        return name
    }

    public func removeProject(_ name: String) {
        projects.removeAll { $0 == name }
        for index in conversations.indices where conversations[index].project == name {
            conversations[index].project = nil
        }
        save()
    }

    static func clean(_ value: String) -> String? {
        let line = value.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : String(line.prefix(80))
    }

    static func title(from message: String) -> String? {
        guard let line = clean(message) else {
            return nil
        }
        guard line.count > 40 else {
            return line
        }
        let cut = line.prefix(40)
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > 20 {
            return String(cut[..<space]) + "…"
        }
        return String(cut) + "…"
    }

    private func save() {
        guard !storageUnavailable else { return }
        if uncopied {
            guard AIAssistantDamagedFile.copied(beforeWritingOver: file) else {
                return
            }
            uncopied = false
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let kept = conversations.filter { !$0.isTemporary }
            let selected = kept.contains { $0.id == current } ? current : AIAssistantConversation.mainId
            try AIAssistantEncryptedStorage.write(JSONEncoder().encode(Stored(conversations: kept, projects: projects, current: selected, reserved: reserved.isEmpty ? nil : reserved.sorted())), to: file)
        } catch {
            AIAssistantStorageLog.write("storage: \(file.lastPathComponent) in \(directory.lastPathComponent) not saved (\(error.localizedDescription))")
        }
    }
}
