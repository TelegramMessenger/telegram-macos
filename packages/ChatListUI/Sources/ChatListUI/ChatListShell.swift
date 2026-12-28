import Foundation
import InputDataUI
import Localization
import LoomCore
import LoomUI
import TelegramUtils

extension PeerListMode {
    var shellMode: String {
        switch self {
        case .plain: return "plain"
        case .folder(let group): return group == .archive ? "archive" : "folder"
        case .filter: return "filter"
        case .forum: return "forum"
        case .savedMessagesChats: return "saved"
        case .community: return "community"
        }
    }
}

struct ChatListSlots {
    let fields: LoomRecord

    init(_ value: Value? = nil) {
        if case let .record(record) = value { fields = record } else { fields = [:] }
    }

    subscript(_ key: String) -> Bool { fields[key]?.isTruthy == true }
    var value: Value { .record(fields) }
    func text(_ key: String) -> String { fields[key]?.asString ?? "" }
    func number(_ key: String) -> CGFloat { CGFloat(fields[key]?.asFiniteDouble ?? 0) }

    func rect(_ key: String) -> CGRect {
        guard let values = fields[key]?.asList, values.count == 4 else { return .zero }
        return CGRect(x: values[0].asDouble ?? 0, y: values[1].asDouble ?? 0,
                      width: values[2].asDouble ?? 0, height: values[3].asDouble ?? 0)
    }
}

final class ChatListShell {
    private static let source = LoomScreenSource.bundled(id: "chatlist.shell", bundle: .module)

    private static let bundled: Document = {
        if let document = try? source.bundledDocument() { return document }
        assertionFailure("Missing chatlist.shell")
        return Document(nodes: [Node(kind: .spacer)])
    }()

    #if DEBUG
    static let documentChanged = Notification.Name("ChatListShell.documentChanged")
    private static var live: Document?
    private(set) static var generation = 0
    private static var observed: (revisions: LoomLiveRevisions?, observation: LoomScreenSource.DevelopmentObservation)?

    private static var document: Document {
        let revisions = LoomScreenSource.liveDocuments?.revisions
        if observed == nil || observed?.revisions !== revisions {
            live = try? source.developmentDocument()
            generation += 1
            observed = (revisions, source.observeDevelopment { document in
                live = document
                generation += 1
                NotificationCenter.default.post(name: documentChanged, object: nil)
            })
        }
        return live ?? bundled
    }

    private var built: (session: any LoomStateSession, generation: Int)?
    private var isStale: Bool { built?.generation != Self.generation }

    private var session: any LoomStateSession {
        let document = Self.document
        if let built, built.generation == Self.generation { return built.session }
        let session = LoomRuntime(document: document, environment: LoomStrings.shared, libraries: .standard, trust: .app)
        built = (session, Self.generation)
        placement = Layout()
        viewportLayout = Layout()
        dockLayout = Layout()
        bottomLayout = Layout()
        listInput = nil
        if let configuration { session.handle("configure", [configuration]) }
        panels = ChatListSlots(session.value(of: "panels"))
        return session
    }
    #else
    private static let document = bundled
    private let isStale = false
    private lazy var session: any LoomStateSession = LoomRuntime(document: Self.document, environment: LoomStrings.shared, libraries: .standard, trust: .app)
    #endif

    private(set) lazy var panels = ChatListSlots(session.value(of: "panels"))
    private(set) var configuration: Value?
    private struct Layout {
        var input: [CGFloat] = []
        var slots = ChatListSlots()

        mutating func resolve(_ session: any LoomStateSession, _ handler: String, _ output: String, _ values: [CGFloat]) -> ChatListSlots {
            if input != values {
                input = values
                session.handle(handler, values.map { .double(Double($0)) })
                slots = ChatListSlots(session.value(of: output))
            }
            return slots
        }
    }

    private var placement = Layout()
    private var viewportLayout = Layout()
    private var dockLayout = Layout()
    private var bottomLayout = Layout()

    func configure(_ state: PeerListState, swiping: Bool, scrolledAway: Bool = false) {
        let parentArchive = if case .forum(_, _, true) = state.mode { true } else { false }
        let proxy = state.proxySettings
        let input = Value.record([
            "mode": .string(state.mode.shellMode), "full": .bool(state.mode.isFullForum), "short": .bool(state.appear == .short),
            "mini": .bool(state.splitState == .minimisize), "single": .bool(state.splitState == .single), "contacts": .bool(state.isContacts), "boxed": .bool(state.isContacts && LoomSkinHost.presents("contacts.list")),
            "folders": .bool(!state.filterData.isEmpty), "sidebar": .bool(state.filterData.sidebar), "search": .bool(state.searchState == .Focus),
            "atTop": .bool(state.filterData.isTop), "away": .bool(scrolledAway), "swipe": .bool(swiping),
            "servers": .bool(!proxy.servers.isEmpty || proxy.effectiveActiveServer != nil), "apps": .bool(state.hasOpenMiniApps),
            "skin": .bool(LoomSkinHost.slots.contains("chatList.leading")), "titleActionWidth": .int(LoomSkinHost.chat?.titleActionWidth ?? 0),
            "tokens": LoomSkinHost.chat?.tokens ?? .record(LoomRecord()),
            "ownStories": .bool((state.stories?.accountItem?.storyCount ?? 0) > 0), "otherStories": .bool(state.stories?.items.isEmpty == false),
            "premium": .bool(state.peer?.peer.isPremium == true), "multiple": .bool(state.filterData.tabs.count > 1),
            "forumPeer": .bool(state.forumPeer != nil), "parentArchive": .bool(parentArchive)
        ])
        guard input != configuration || isStale else { return }
        configuration = input
        session.handle("configure", [input])
        panels = ChatListSlots(session.value(of: "panels"))
        placement.input.removeAll()
        viewportLayout.input.removeAll()
        dockLayout.input.removeAll()
    }

    func decide(_ event: String, _ args: Value...) -> Value { decide(event, arguments: args) }

    func decide(_ event: String, arguments: [Value]) -> Value {
        session.handle(event, arguments)
        return session.value(of: "decision") ?? .null
    }

    static let scopes: [Int32: ChatListSlots] = {
        let shell = ChatListShell()
        shell.session.handle("searchScopes", [])
        return Dictionary(uniqueKeysWithValues: (shell.session.value(of: "scopes")?.asList ?? []).map {
            let scope = ChatListSlots($0)
            return (Int32(scope.number("tag")), scope)
        })
    }()

    func caption(_ kind: String, _ facts: LoomRecord = [:]) -> ChatListSlots {
        session.handle("describe", [.string(kind), .record(facts)])
        return ChatListSlots(session.value(of: "caption"))
    }

    private var listInput: Value?
    private(set) var placeholder = ""
    private var banner = ""

    func listState(_ input: Value) -> String {
        if input != listInput {
            listInput = input
            session.handle("listState", [input])
            placeholder = session.value(of: "placeholder")?.asString ?? ""
            banner = session.value(of: "banner")?.asString ?? ""
        }
        return banner
    }

    func title(forum: String?) -> String {
        session.handle("title", [forum.map(Value.string) ?? .null])
        return session.value(of: "titleText")?.asString ?? ""
    }

    func arrange(width: CGFloat, buttons: CGFloat, sidebar: CGFloat, header: CGFloat, stories: CGFloat = 0, scale: CGFloat) -> ChatListSlots {
        placement.resolve(session, "arrange", "frames", [width, buttons, sidebar, header, stories, scale])
    }

    func viewport(_ size: CGSize, sidebar: CGFloat, stories: CGFloat) -> ChatListSlots {
        let session = self.session
        return viewportLayout.resolve(session, "measureViewport", "viewport", [size.width, size.height, sidebar, stories])
    }

    func swipeProgress(_ delta: CGFloat?, width: CGFloat, short: Bool = false) -> CGFloat? {
        decide("swipeProgress", delta.map { .double(Double($0)) } ?? .null, .double(Double(width)), .bool(short)).asFiniteDouble.map { CGFloat($0) }
    }

    func dock(_ size: CGSize, inset: CGFloat, downloads: Bool, undo: Bool) -> ChatListSlots {
        dockLayout.resolve(session, "dock", "dockFrames", [size.width, size.height, inset, downloads ? 1 : 0, undo ? 1 : 0, System.backingScale])
    }

    func bottom(_ size: CGSize, top: CGFloat, overlay: CGRect?, stacked: Bool, inset: CGFloat) -> ChatListSlots {
        bottomLayout.resolve(session, "bottom", "bottomFrames", [
            size.width, size.height, top, overlay?.minX ?? 0, overlay?.minY ?? 0, overlay?.width ?? -1, overlay?.height ?? 0,
            panels["scroll"] ? 1 : 0, stacked ? 1 : 0, panels["mini"] ? 1 : 0, inset
        ])
    }

    func search(_ state: PeerListState) -> (sections: [PeerListState.SelectedSearchTag], target: String) {
        session.handle("beginSearch", [.record([
            "mode": .string(state.mode.shellMode), "focus": .bool(state.searchState == .Focus),
            "full": .bool(state.mode.isFullForum), "mini": .bool(state.splitState == .minimisize),
            "short": .bool(state.appear == .short), "forum": .bool(state.forumPeer != nil),
            "peer": .bool(state.peerTag != nil), "downloads": .bool(state.hasDownloads),
            "hashtag": .bool(state.hashtag != nil)
        ])])
        let ids = session.value(of: "sections")?.asList ?? []
        return (ids.compactMap { $0.asInt.flatMap(Int32.init(exactly:)).flatMap(PeerListState.SelectedSearchTag.init(rawValue:)) },
                session.value(of: "target")?.asString ?? "")
    }
}
