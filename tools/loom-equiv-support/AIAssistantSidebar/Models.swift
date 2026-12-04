import Foundation
import LoomCore

enum AIAssistantSidebar {
    static let collapsedProjects: Set<String> = []
    static let sectionOrder: [String] = []
}

struct FixturePeer: Equatable {
    let id: Int64
}

struct PeerEquatable: Equatable {
    let peer: FixturePeer
    init(_ peer: FixturePeer) { self.peer = peer }
}

struct LoomPeerAvatars {
    static func name(_ id: Int64) -> String { "peer:\(id)" }
    func update(_ peers: [FixturePeer]) {}
}

struct FixtureStore {
    let conversations: [AIAssistantConversation]
    let projects: [String]
    let current: Int32
}

struct FixtureChats {
    let store: FixtureStore
    let hooks: [LocalAgentHook]
    let blank: Set<Int32>
    let busy: Set<Int32>
    let groupPeers: [Int32: Int64]

    func isBlank(_ id: Int32) -> Bool { blank.contains(id) }
    func isBusy(_ id: Int32) -> Bool { busy.contains(id) }
    func isInChatList(_ id: Int32) -> Bool { store.conversation(id)?.chatList == true }
    func groupPeer(_ chat: AIAssistantConversation) -> FixturePeer? { groupPeers[chat.id].map(FixturePeer.init) }
    func group(for chat: AIAssistantConversation) -> LocalAgentGroup? { nil }
}

public struct SidebarInput {
    public var conversations: [AIAssistantConversation] = []
    public var projects: [String] = []
    public var current: Int32 = 0
    public var query = ""
    public var blank: Set<Int32> = []
    public var busy: Set<Int32> = []
    public var hooks: [LocalAgentHook] = []
    public var titles: [Int64: String] = [:]
    public var tasks: [LocalAgentTask] = []
    public var automations: [LocalAgentAutomation] = []
    public var agents: [LocalAgentCustomAgent] = []
    public var groupPeers: [Int32: Int64] = [:]
    public var agentPeers: [Int: Int64] = [:]
    public var peers: [Int64] = []
    public var animated: Set<String> = []
    public var groupsSupported = false

    public init() {}
}

final class SidebarFixture {
    let chats: FixtureChats
    let offline = false
    let images = LoomPeerAvatars()
    var avatars: [String: LocalAgentAvatar] = [:]

    init(_ input: SidebarInput) {
        let store = FixtureStore(conversations: input.conversations, projects: input.projects, current: input.current)
        chats = FixtureChats(store: store, hooks: input.hooks, blank: input.blank, busy: input.busy, groupPeers: input.groupPeers)
    }
}

public func sidebarValue(_ input: SidebarInput) -> Value {
    let presenter = SidebarFixture(input)
    var snapshot = AIAssistantSidebarSnapshot()
    snapshot.query = input.query
    snapshot.peers = Dictionary(uniqueKeysWithValues: input.peers.map { ($0, PeerEquatable(FixturePeer(id: $0))) })
    snapshot.agentPeers = input.agentPeers.mapValues { PeerEquatable(FixturePeer(id: $0)) }
    snapshot.groupsSupported = input.groupsSupported
    snapshot.agents = input.agents
    snapshot.tasks = input.tasks
    snapshot.hookTitles = input.titles
    snapshot.automations = input.automations
    snapshot.animatedAvatars = input.animated
    presenter.reload(&snapshot)
    return presenter.record(snapshot)
}

public func removalValue(_ name: String, _ routines: [LocalAgentRoutine], _ groups: [LocalAgentGroup]) -> Value {
    aiAgentRemovalData(name: name, routines: routines, groups: groups)
}

struct FixtureDragView {
    let headers: [String]
    let endY: CGFloat?

    func element(id: String) -> CGRect? {
        if id == "sidebar-end" {
            return endY.map { CGRect(x: 0, y: $0, width: 300, height: 8) }
        }
        guard let i = headers.firstIndex(where: { id == "section:" + $0 }) else { return nil }
        return CGRect(x: 0, y: i == 0 ? 0 : 34 + 44 * (i - 1), width: 300, height: i == 0 ? 34 : 44)
    }

    func rect(of element: CGRect) -> CGRect { element }
}

final class FixtureDragCall {
    var events: [String: [Value]] = [:]
    func send(_ name: String, _ arguments: [Value]) { events[name] = arguments }
}
