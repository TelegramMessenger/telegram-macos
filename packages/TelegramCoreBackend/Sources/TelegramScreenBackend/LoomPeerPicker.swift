import Foundation
import HiddenChats
import InputDataUI
import Localization
import LoomCore
import FoundationUtils
import LoomTelegram; import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

public typealias PeerPickerTopAction = (name: String, run: () -> Void)
public typealias PeerPickerFactsPayload = (request: String, groups: [String: [(peer: EngineRawPeer, presence: EngineRawPeerPresence?, flags: [String: Bool])]], fields: [String: Value])

public enum PeerPickerHooks {
    public static var stringForRight: (TelegramChatAdminRightsFlags, Bool, TelegramChatBannedRights?) -> String = { _, _, _ in "" }
    public static var createGroupDirectly: (any AccountContextProtocol, [EnginePeer.Id], CreateGroupRequires, @escaping (EnginePeer.Id) -> Void) -> Void = { _, _, _, _ in }
    public static var openChat: (any AccountContextProtocol, EnginePeer.Id) -> Void = { _, _ in }
}

public enum PeerPickerSource {
    case contacts(settings: PeerPickerSettings = [.contacts, .remote], excludePeerIds: [EnginePeer.Id] = [], blocks: [PeerPickerBlock] = [], defaultSelected: [EnginePeer.Id] = [], topAction: PeerPickerTopAction? = nil, isLookSavedMessage: Bool = true, savedStatus: String? = nil, linkInvation: ((Int) -> Void)? = nil)
    case chats(settings: PeerPickerSettings = [.contacts, .remote], excludePeerIds: [EnginePeer.Id] = [], premiumBlock: Bool = false, miniappsBlock: Bool = false, topAction: PeerPickerTopAction? = nil)
    case communityChats(excludePeerIds: [EnginePeer.Id] = [])
    case groupMembers(peerId: EnginePeer.Id, participants: Atomic<[EnginePeer.Id: RenderedChannelParticipant]>? = nil)
    case channelMembers(peerId: EnginePeer.Id, manager: PeerChannelMemberCategoriesContextsManager, settings: PeerPickerSettings = [.remote], topAction: PeerPickerTopAction? = nil, participants: Atomic<[EnginePeer.Id: RenderedChannelParticipant]>? = nil, contextMenu: ((EngineRawPeer, @escaping () -> Void) -> Signal<[ContextMenuItem], NoError>)? = nil)
    case channelOwner(peerId: EnginePeer.Id, manager: PeerChannelMemberCategoriesContextsManager, participants: Atomic<[EnginePeer.Id: RenderedChannelParticipant]>? = nil)
    case botRequest(peerType: ReplyMarkupButtonRequestPeerType, create: () -> Void)
    case facts(provider: (String) -> Signal<PeerPickerFactsPayload, NoError>, linkInvation: ((Int) -> Void)?, performPeerAction: ((EnginePeer.Id, Int) -> Void)?)
}

private let loadingStates: [ChannelMemberListLoadingState] = [.loading(initial: true), .loading(initial: false)]

private enum PickerItem {
    case requirements(Value)
    case action(String, () -> Void)
    case separator(PeerPickerSection)
    case peer(peer: EngineRawPeer, presence: EngineRawPeerPresence?, enabled: Bool, ignoreStatus: Bool, isLookSaved: Bool, savedStatus: String?)
    case searchEmpty
    case botRequestEmpty(Value, create: () -> Void)
}

final class PeerPickerSession: LoomBoundLibrary, LoomPageBackend {
    let context: any AccountContextProtocol
    let source: PeerPickerSource
    let limit: Int32
    let selectedPeerIds: Set<EnginePeer.Id>
    let confirmation: ([EnginePeer.Id]) -> Signal<Bool, NoError>
    let presentation: TelegramPresentationTheme?
    let avatars: any LoomPeerAvatarSource
    private let queryPromise = ValuePromise<String>("", ignoreRepeated: true)
    private let recentLimit = ValuePromise<Int>(100, ignoreRepeated: true)
    private let cachedPeers = Atomic<[EnginePeer.Id: EngineRawPeer]>(value: [:])
    private var actions: [String: () -> Void] = [:]
    private var peerAction: ((EnginePeer.Id, Int) -> Void)?
    private var revision = 0
    private let entriesDisposable = MetaDisposable(), confirmDisposable = MetaDisposable(), menuDisposable = MetaDisposable()
    private let loadDisposable = MetaDisposable(), adminsDisposable = MetaDisposable()
    private lazy var moreRows: (Int) -> Void = { [recentLimit] in recentLimit.set($0) }
    private weak var screen: LoomScreenController?
    private var hasMore = false

    private let picked: (([EnginePeer.Id]) -> Void)?, closed: (() -> Void)?, isGroupCreation: Bool

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let facts: ((String) -> Signal<PeerPickerFactsPayload, NoError>)? = arguments.native("facts")
        source = arguments.native("source") ?? facts.map { .facts(provider: $0, linkInvation: arguments.native("linkInvation"), performPeerAction: arguments.native("performPeerAction")) } ?? .contacts()
        self.context = context
        isGroupCreation = arguments.id == "create.group.members"
        limit = arguments.native("limit") ?? .max
        selectedPeerIds = arguments.state["initialPeers"].flatMap(Self.peerIds(from:)).map(Set.init) ?? arguments.native("selectedPeerIds") ?? []
        presentation = arguments.native("dark") == true ? darkAppearance : arguments.native("presentation")
        confirmation = arguments.native("confirmation") ?? { _ in .single(true) }
        (picked, closed) = (arguments.native("onResult"), arguments.native("onClose"))
        avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.environment = presentation.flatMap { InputDataUIHooks.loomEnvironment($0) }
        screen.presentation = presentation
        if let status = screen.state["status"] { screen.state["subtitle"] = status }
        screen.state = initialState(extra: screen.state)
        (screen.libraries, screen.images) = (libraries(), avatars)
        if !isGroupCreation, limit == 1 { screen.meta["button"] = .null }
    }

    func finish(_ result: Value) { if let picked, let ids = Self.peerIds(from: result) { picked(ids) } }
    func close() { closed?() }
    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .cachePeers(inputIds) = write.fields else { return false }
        let cached = cachedPeers.with { $0 }
        let peers = inputIds.compactMap { backend.peerId($0.text).flatMap { cached[$0] } }.filter { $0 is TelegramUser || $0 is TelegramGroup || $0 is TelegramChannel || $0 is TelegramSecretChat || $0 is TelegramCommunity }
        if peers.isEmpty { call.reply(.null) } else { backend.complete(call, backend.engine.loomCachePickerPeers(peers)) }
        return true
    }

    deinit {
        entriesDisposable.dispose()
        confirmDisposable.dispose()
        menuDisposable.dispose()
        loadDisposable.dispose()
        adminsDisposable.dispose()
    }

    func initialState(extra: [String: Value] = [:]) -> [String: Value] {
        var categories: [EngineRawPeer] = [], peerIds: [Value] = []
        for id in selectedPeerIds.sorted() {
            if id.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace {
                categories.append(TelegramFilterCategory(category: .init(rawValue: Int32(id.id._internalGetInt64Value()))))
            } else {
                peerIds.append(.string(String(id.toInt64())))
            }
        }
        if !categories.isEmpty { remember(categories) }
        var state = extra
        state["initialPeerIds"] = .list(peerIds)
        state["initData"] = .record([
            "ready": .bool(true),
            "selected": .list(categories.map { .record(["peerId": .string(String($0.id.toInt64())), "title": .string($0.compactDisplayTitle), "avatar": .string("peer:\($0.id.toInt64())")]) }),
            "limit": .int(Int(limit)),
        ])
        return state
    }

    func libraries() -> LoomLibraries {
        LoomTelegramLibraries.requests { [weak self] command, args, call in
            self?.handle(command, args: args, call: call)
            call.reply(.null)
        }
    }

    func attach(_ screen: LoomScreenController) {
        if isGroupCreation {
            screen.pageInsets = .init(top: 0, left: 0, bottom: 0, right: 0)
            screen.observe("headerTitle") { [weak screen] in screen?.titleText = $0.asString }
        }
        self.screen = screen
        _ = screen.hostObject("peers.picker.session") { self }
        let query = queryPromise.get() |> distinctUntilChanged
        let visibility = HiddenChatsContext.context(for: context.account).visibility
        let signal: Signal<(Value, Bool), NoError>
        if case let .facts(provider, linkInvation, performPeerAction) = source {
            self.peerAction = performPeerAction
            let lastQuery = Atomic<String>(value: "")
            signal = combineLatest(query |> mapToSignal { provider($0) }, visibility) |> deliverOnMainQueue |> map { [weak self] payload, vis in
                let updated = lastQuery.swap(payload.request) != payload.request && !payload.request.isEmpty
                return (self?.encodeFacts(payload, visibility: vis, linkInvation: linkInvation, updated: updated) ?? .null, updated)
            }
        } else {
            let showsStrangers: Bool = switch source {
            case let .contacts(settings, _, _, _, _, _, _, _): settings.contains(.remote)
            case .channelMembers: true
            default: false
            }
            signal = combineLatest(makeItems(query: query), visibility) |> deliverOnMainQueue |> map { [weak self] pack, vis in
                let (items, updated, req) = pack
                let filtered = items.filter { item in
                    guard case let .peer(peer, _, _, _, _, _) = item else { return true }
                    return vis.allowsActivity(from: peer.id) || vis.showsAsStranger(peer.id, addressName: peer.addressName, query: showsStrangers ? req : "")
                }
                return (self?.encodeItems(filtered, query: req, updated: updated) ?? .null, updated)
            }
        }
        entriesDisposable.set(signal.start(next: { [weak screen] value, updated in
            guard let screen, value != .null else { return }
            screen.set("list", value)
            screen.handle("change", [.string("list")])
            if updated, let view = screen.loomView, let scroll = view.firstScroll(), scroll.scrollOffset.y != 0 {
                view.scroll(scroll, toOffset: 0, animated: false)
            }
        }))
    }

    private func handle(_ command: String, args: [Value], call: LoomCall) {
        switch command {
        case "search": queryPromise.set(args.first?.text ?? "")
        case "loadMore": moreRows(args.first?.asInt ?? 100)
        case "inviteToBot":
            guard (args.count == 3 || args.count == 4), let bot = Int64(args[1].text), let recipients = Self.peerIds(from: args[2]) else { return }
            let run: Value? = args.count == 4 ? args[3] : nil
            let reply = { (code: String) in
                var response: [Value] = [.string(code), args[2]]
                if let run { response.append(run) }
                call.send(args[0].text, response)
            }
            confirmDisposable.set((context.engine.messages.inviteUsersToBot(botPeerId: EnginePeer.Id(bot), userPeerIds: recipients) |> deliverOnMainQueue).start(next: { reply("") }, error: { reply(String(describing: $0)) }))
        case "confirm":
            guard args.count >= 2 else { return }
            let peerIds = Self.peerIds(from: args[1]) ?? []
            let idStrings = peerIds.map { Value.string(String($0.toInt64())) }
            confirmDisposable.set((confirmation(peerIds) |> then(.single(false)) |> take(1) |> deliverOnMainQueue).start(next: { accepted in
                call.send(args[0].text, [.bool(accepted), .list(idStrings)])
            }))
        case "proceed":
            if let ids = args.first { screen?.onResult?(ids) }
        case "action":
            if let id = args.first?.text { actions[id]?() }
        case "peerAction":
            guard args.count >= 2, let raw = Int64(args[0].text), let idx = Int(args[1].text) else { return }
            peerAction?(EnginePeer.Id(raw), idx)
        case "menu":
            guard let raw = args.first?.text, let id = Int64(raw), let peer = cachedPeers.with({ $0[EnginePeer.Id(id)] }),
                  case let .channelMembers(_, _, _, _, _, menu?) = source, let screen = call.ownerScreen else { return }
            menuDisposable.set((menu(peer) { [weak screen] in screen?.finish(.null) } |> deliverOnMainQueue).start(next: { [weak screen] items in
                if !items.isEmpty { screen?.loomView?.showMenu(items) }
            }))
        default: break
        }
    }

    private func remember(_ peers: [EngineRawPeer]) {
        _ = cachedPeers.modify { $0.merging(peers.map { ($0.id, $0) }) { $1 } }
        avatars.update(peers)
    }

    private static let peerShape = LoomShapeBuilder([
        "account", "addressName", "avatar", "bot", "channel", "emojiStatus", "enabled", "fake",
        "group", "id", "ignoreStatus", "index", "kind", "lookSaved", "peerId", "premium",
        "presence", "savedStatus", "scam", "shortTitle", "title", "verificationIcon", "verified",
    ])

    private func peerRecord(_ peer: EngineRawPeer, presence: EngineRawPeerPresence?, rowId: String, index: Int, enabled: Bool, ignoreStatus: Bool, isLookSaved: Bool, savedStatus: String?) -> Value {
        let avatar = isLookSaved ? LoomPeerAvatars.savedLookName(peer.id, accountPeerId: context.peerId) : "peer:\(peer.id.toInt64())"
        return Self.peerShape.make([
            .bool(peer.id == context.peerId), peer.addressName.map(Value.string) ?? .null,
            .string(avatar), .bool(peer.isBot), .bool(peer.isChannel), .bool(peer.emojiStatus != nil),
            .bool(enabled), .bool(peer.isFake), .bool(peer.isGroup || peer.isSupergroup), .string(rowId), .bool(ignoreStatus), .int(index),
            .string("peer"), .bool(isLookSaved), .string(String(peer.id.toInt64())),
            .bool(peer.isPremium), UserPresenceFacts.record(presence as? TelegramUserPresence),
            savedStatus.map(Value.string) ?? .null, .bool(peer.isScam), .string(peer.compactDisplayTitle),
            .string(peer.displayTitle), .bool(peer.verificationIconFileId != nil), .bool(peer.isVerified),
        ])
    }

    private func answer(_ items: [Value], updated: Bool, _ fields: [String: Value]) -> Value {
        if updated { revision += 1 }
        return .record(["ready": true, "revision": .int(revision), "items": .list(items), "now": .int(Int(Date().timeIntervalSince1970)), "timeDifference": .double(context.timeDifference)].merging(fields) { $1 })
    }

    private func encodeItems(_ items: [PickerItem], query: String, updated: Bool) -> Value {
        var peers: [EngineRawPeer] = [], seen: Set<EnginePeer.Id> = []
        actions = [:]
        func entry(_ kind: String, _ offset: Int, id: String? = nil, _ fields: [String: Value] = [:]) -> Value {
            .record(["id": .string(id ?? "\(kind):\(offset)"), "kind": .string(kind), "index": .int(offset)].merging(fields) { $1 })
        }
        let rows = items.enumerated().map { offset, item -> Value in
            switch item {
            case let .requirements(needs): return entry("requirements", -10, ["requirements": needs])
            case let .action(name, run):
                actions["action:" + name] = run
                return entry("actionButton", 0, id: "action:" + name, ["action": .string(name)])
            case let .separator(section): return entry("separator", offset, ["section": .string(section.rawValue)])
            case let .peer(peer, presence, enabled, ignoreStatus, isLookSaved, savedStatus):
                peers.append(peer)
                let id = "peer:\(peer.id.toInt64())"
                return peerRecord(peer, presence: presence, rowId: seen.insert(peer.id).inserted ? id : "\(id):\(offset)", index: offset, enabled: enabled, ignoreStatus: ignoreStatus, isLookSaved: isLookSaved, savedStatus: savedStatus)
            case .searchEmpty: return entry("searchEmpty", offset)
            case let .botRequestEmpty(needs, create):
                actions["botRequestEmpty"] = create
                return entry("botRequestEmpty", offset, id: "botRequestEmpty", ["requirements": needs])
            }
        }
        remember(peers)
        return answer(rows, updated: updated, ["query": .string(query), "more": .bool(hasMore)])
    }

    private func encodeFacts(_ payload: PeerPickerFactsPayload, visibility: HiddenChatsVisibility, linkInvation: ((Int) -> Void)?, updated: Bool) -> Value {
        var peers: [EngineRawPeer] = [], record = payload.fields
        record["request"] = .string(payload.request)
        for (group, rows) in payload.groups {
            let visible = rows.filter { visibility.allowsActivity(from: $0.peer.id) }
            peers.append(contentsOf: visible.map(\.peer))
            record[group] = .list(visible.map { row in
                var fields: [String: Value] = row.flags.mapValues { .bool($0) }
                fields["row"] = peerRecord(row.peer, presence: row.presence, rowId: "peer:\(row.peer.id.toInt64())", index: 0, enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil)
                return .record(fields)
            })
        }
        remember(peers)
        actions = [:]
        if let linkInvation { for i in 0..<2 { actions["link:\(i)"] = { linkInvation(i) } } }
        return answer([], updated: updated, ["facts": .record(record)])
    }

    private static func items(_ rows: [PeerPickerRow], isLookSaved: Bool = true, savedStatus: String? = nil) -> [PickerItem] {
        rows.map { row in
            switch row {
            case let .section(section): .separator(section)
            case let .peer(peer, presence, enabled): .peer(peer: peer, presence: presence, enabled: enabled, ignoreStatus: false, isLookSaved: isLookSaved, savedStatus: savedStatus)
            }
        }
    }

    private func makeItems(query: Signal<String, NoError>) -> Signal<([PickerItem], Bool, String), NoError> {
        let account = context.account, engine = context.engine
        let limits = recentLimit.get()
        func chatPeers(_ query: String, settings: PeerPickerSettings = [], exclude: Set<EnginePeer.Id>? = nil) -> Signal<[EngineRawPeer], NoError> {
            switch settings.chatSource(for: query) {
            case let .search(text):
                return engine.contacts.searchTypedPeers(text) |> map { $0.compactMap { $0.chatMainPeer?._asPeer() } }
            case let .localChannels(count):
                return engine.messages.getAllLocalChannels(count: count) |> mapToSignal(engine.data.loomReadStoredPeers)
                    |> map { $0.map { $0._asPeer() } }
            case let .recent(count):
                let filter = exclude.map { settings.chatFilter(exclude: $0) }
                return limits |> mapToSignal { engine.loomReadTailChatList(groupId: .root, filterPredicate: filter, count: max(count, $0)) } |> map { value in
                    value.0.entries.reversed().compactMap { if case let .MessageEntry(d) = $0 { return d.renderedPeer.chatMainPeer }; return nil }
                }
            }
        }
        func contacts(_ query: String) -> Signal<[EngineRawPeer], NoError> {
            combineLatest(query.typedSpellings.map { engine.contacts.searchContacts(query: $0) }) |> map { uniquePeers(from: $0.flatMap { $0.0.map { $0._asPeer() } }) }
        }
        func debounceMemberSearch(_ text: String) -> Signal<String, NoError> {
            text.isEmpty ? .single(text) : .single(text) |> delay(0.2, queue: .mainQueue())
        }
        let prev = Atomic<String?>(value: nil)
        func answer(_ items: [PickerItem], _ q: String, isLoading: Bool = false) -> ([PickerItem], Bool, String) {
            (items.isEmpty && !isLoading ? [.searchEmpty] : items, prev.swap(q) != q, q)
        }
        switch source {
        case let .contacts(settings, excludeIds, blocks, defaultSelected, topAction, isLookSaved, savedStatus, linkInvation):
            let exclude = Set(excludeIds)
            let excludeBots = settings.contains(.excludeBots)
            return query |> mapToSignal { [context] q in
                if q.isEmpty {
                    let accountPeer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
                    return combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)), accountPeer, context.engine.peers.recentPeers(), HiddenChatsContext.context(for: account).visibility)
                        |> deliverOn(prepareQueue)
                        |> map { view, accPeer, recent, vis in
                            var items: [PickerItem] = []
                            if let linkInvation { items.append(.action("inviteViaLink", { linkInvation(0) })) }
                            if let topAction { items.append(.action(topAction.name, topAction.run)) }
                            if let accPeer = accPeer?._asPeer() {
                                let frequent: [EngineRawPeer]? = if case let .peers(list) = recent { list } else { nil }
                                let rows = PeerPickerRules.contactRows(contacts: view.peers.map { $0._asPeer() }, account: accPeer, recent: frequent, blocks: blocks, defaultSelected: defaultSelected, excluded: exclude, excludeBots: excludeBots, visibility: vis, presence: { view.presences[$0]?._asPresence() })
                                items += Self.items(rows, isLookSaved: isLookSaved, savedStatus: savedStatus)
                            }
                            return answer(items, q)
                        }
                }
                let lower = q.lowercased()
                let local = contacts(q)
                let remote: Signal<([EngineRawPeer], Bool), NoError> = settings.contains(.remote)
                    ? .single(([], true)) |> then(Signal<Void, NoError>.single(()) |> delay(0.2, queue: Queue.concurrentDefaultQueue()) |> mapToSignal { _ in
                        context.engine.contacts.searchRemotePeers(query: lower) |> map { ($0.map { $0.peer._asPeer() } + $1.map { $0.peer._asPeer() }, false) }
                    })
                    : .single(([], false))
                return combineLatest(local, remote) |> runOn(prepareQueue) |> mapToSignal { localPeers, remotePair in
                    let matches = PeerPickerRules.contactMatches(local: localPeers, remote: remotePair.0, query: q, settings: settings, visibility: HiddenChatsContext.context(for: account).current, accountPeerId: account.peerId)
                    return engine.data.get(EngineDataMap(matches.local.map { EngineItem.Peer.Presence(id: $0.id) })) |> map { presences in
                        return answer(Self.items(PeerPickerRules.contactMatchRows(matches, excluded: exclude, presences: presences.compactMapValues { $0?._asPresence() }), isLookSaved: isLookSaved, savedStatus: savedStatus), q, isLoading: remotePair.1)
                    }
                }
            }
        case let .chats(settings, excludeIds, premiumBlock, miniappsBlock, topAction):
            let exclude = Set(excludeIds)
            return query |> mapToSignal { q in
                return chatPeers(q, settings: settings, exclude: exclude) |> deliverOn(prepareQueue) |> map { peers in
                    var items: [PickerItem] = []
                    if let topAction { items.append(.action(topAction.name, topAction.run)) }
                    func addCat(_ cat: ChatListFilterPeerCategories) {
                        items.append(.separator(.userTypes))
                        items.append(.peer(peer: TelegramFilterCategory(category: cat), presence: nil, enabled: true, ignoreStatus: true, isLookSaved: true, savedStatus: nil))
                        items.append(.separator(.chats))
                    }
                    if premiumBlock { addCat(.premiumUsers) }
                    if miniappsBlock { addCat(.miniApps) }
                    items += peers.filter { settings.allows($0, exclude: exclude) }.map { .peer(peer: $0, presence: nil, enabled: true, ignoreStatus: true, isLookSaved: true, savedStatus: nil) }
                    return answer(items, q)
                }
            }
        case let .communityChats(excludeIds):
            let exclude = Set(excludeIds)
            return context.engine.peers.adminedPublicChannels(scope: .forCommunity) |> map { $0.map { $0.peer._asPeer() } } |> mapToSignal { peers in
                query |> map { q in
                    return answer(PeerPickerRules.communityChats(peers, query: q, excluded: exclude, title: { $0.displayTitle }).map { .peer(peer: $0, presence: nil, enabled: true, ignoreStatus: true, isLookSaved: true, savedStatus: nil) }, q)
                }
            }
        case let .groupMembers(peerId, participants):
            return query |> mapToSignal { q in
                return engine.loomProfileView(peerId: peerId) |> map { pv in
                    guard let cached = pv.cachedData as? CachedGroupData, let list = cached.participants,
                          let rendered = PeerPickerRules.groupMembers(list.participants, peers: pv.peers, query: q, accountPeerId: account.peerId, title: { $0.displayTitle }) else {
                        return (q.isEmpty ? [.searchEmpty] : [], prev.swap(q) != q, q)
                    }
                    _ = participants?.swap(rendered.reduce(into: [:]) { $0[$1.peer.id] = $1 })
                    return answer(Self.items(rendered.filter { $0.peer.id != account.peerId }.map(PeerPickerRules.row)), q)
                }
            }
        case let .channelMembers(peerId, manager, settings, topAction, participants, _):
            return query |> mapToSignal(debounceMemberSearch) |> mapToSignal { [context, weak self] q in
                let promise = Promise<[RenderedChannelParticipant]>()
                var loading = false
                let (members, control) = manager.recent(peerId: peerId, searchQuery: q.isEmpty ? nil : q, requestUpdate: true) { state in
                    loading = loadingStates.contains(state.loadingState)
                    self?.hasMore = state.loadingState == .ready(hasMore: true)
                    if !loading || q.isEmpty { promise.set(.single(state.list)) }
                }
                self?.loadDisposable.set(members)
                self?.moreRows = { _ in manager.loadMore(peerId: peerId, control: control) }
                let remote: Signal<([(EngineRawPeer, EngineRawPeerPresence?)], [(EngineRawPeer, EngineRawPeerPresence?)], Bool), NoError>
                if !q.isEmpty && settings.contains(.remote) {
                    let lower = q.lowercased()
                    remote = combineLatest(contacts(q), context.engine.contacts.searchRemotePeers(query: lower) |> map { ($0.map { $0.peer._asPeer() }, $1.map { $0.peer._asPeer() }) })
                        |> mapToSignal { loc, rem in
                            let allLocal = loc + rem.0
                            return engine.data.get(EngineDataMap(allLocal.map { EngineItem.Peer.Presence(id: $0.id) })) |> map { presences in
                                let found = PeerPickerRules.memberMatches(local: allLocal, remote: rem.1, query: q, visibility: HiddenChatsContext.context(for: account).current, presences: presences.compactMapValues { $0?._asPresence() })
                                return (found.contacts, found.global, false)
                            }
                        }
                } else {
                    remote = .single(([], [], false))
                }
                return combineLatest(promise.get(), remote) |> map { list, extra in
                    var items: [PickerItem] = []
                    if let topAction { items.append(.action(topAction.name, topAction.run)) }
                    items += Self.items(PeerPickerRules.memberRows(list, contacts: extra.0, global: extra.1, accountPeerId: account.peerId))
                    _ = participants?.swap(list.reduce(into: [:]) { $0[$1.peer.id] = $1 })
                    return answer(items, q, isLoading: loading)
                }
            }
        case let .channelOwner(peerId, manager, participants):
            return query |> mapToSignal(debounceMemberSearch) |> mapToSignal { [weak self] q in
                let adminsP = Promise<[RenderedChannelParticipant]>(), membersP = Promise<[RenderedChannelParticipant]>()
                var loadA = false, loadM = false
                self?.adminsDisposable.set(manager.admins(peerId: peerId) { state in
                    loadA = loadingStates.contains(state.loadingState)
                    adminsP.set(.single(state.list))
                }.0)
                let (found, control) = manager.recent(peerId: peerId, searchQuery: q.isEmpty ? nil : q, requestUpdate: true) { state in
                    loadM = loadingStates.contains(state.loadingState)
                    self?.hasMore = state.loadingState == .ready(hasMore: true)
                    membersP.set(.single(state.list))
                }
                self?.loadDisposable.set(found)
                self?.moreRows = { _ in manager.loadMore(peerId: peerId, control: control) }
                return combineLatest(adminsP.get(), membersP.get()) |> map { admins, members in
                    var map = admins.reduce(into: [EnginePeer.Id: RenderedChannelParticipant]()) { $0[$1.peer.id] = $1 }
                    for m in members where map[m.peer.id] == nil { map[m.peer.id] = m }
                    _ = participants?.swap(map)
                    return answer(Self.items(PeerPickerRules.ownerRows(admins: admins, members: members, query: q, accountPeerId: account.peerId, title: { $0.displayTitle })), q, isLoading: loadA || loadM)
                }
            }
        case let .botRequest(peerType, create):
            return query |> mapToSignal { q in
                return chatPeers(q) |> deliverOn(prepareQueue) |> map { peers in
                    let (req, hasHeader) = PeerPickerRules.botRequirements(peerType, rightTitle: { PeerPickerHooks.stringForRight($0, $1, nil) })
                    var items: [PickerItem] = peers.filter { PeerPickerRules.matchesBotRequest($0, peerType) }.map { .peer(peer: $0, presence: nil, enabled: true, ignoreStatus: true, isLookSaved: true, savedStatus: nil) }
                    if items.isEmpty && q.isEmpty { items.append(.botRequestEmpty(req, create: create)) }
                    if hasHeader && !q.isEmpty {
                        if items.isEmpty { items.append(.searchEmpty) }
                        items.insert(.requirements(req), at: 0)
                        switch peerType {
                        case .group: items.append(.action("createGroup", create))
                        case .channel: items.append(.action("createChannel", create))
                        default: break
                        }
                    }
                    return (items, prev.swap(q) != q, q)
                }
            }
        case .facts:
            return .never()
        }
    }

    static func peerIds(from value: Value) -> [EnginePeer.Id]? {
        guard case let .list(items) = value else { return nil }
        return items.compactMap { Int64($0.text).map(EnginePeer.Id.init) }
    }
}

public enum LoomPeerPicker {
    public static func close(in window: PlatformWindow) {
        for case let modal as LoomScreenModal in LoomModals.controllers(in: window) where modal.screen.screenId == "app.peer_picker" {
            modal.closeDirectly()
        }
    }

    public static func present(
        window: PlatformWindow, context: any AccountContextProtocol, title: String, status: String? = nil,
        source: PeerPickerSource = .contacts(), limit: Int32 = .max, query: String = "",
        confirmation: @escaping ([EnginePeer.Id]) -> Signal<Bool, NoError> = { _ in .single(true) },
        selectedPeerIds: Set<EnginePeer.Id> = [], purpose: String = "", bot: TelegramUser? = nil, dark: Bool = false,
        presentation: TelegramPresentationTheme? = nil, morphSource: LoomModalSource = .automatic
    ) -> Signal<[EnginePeer.Id], NoError> {
        let resultPromise = Promise<[EnginePeer.Id]>(), dismissed = DisposableSet(), selected = Atomic(value: false), closed = Atomic(value: false)
        var native: [String: Any] = ["source": source, "limit": limit, "title": title, "selectedPeerIds": selectedPeerIds, "dark": dark, "confirmation": confirmation, "onResult": { (ids: [EnginePeer.Id]) in _ = selected.swap(true); resultPromise.set(.single(ids)) }, "onClose": { if !selected.with({ $0 }) { _ = closed.swap(true); dismissed.dispose() } }]
        if let status { native["status"] = status }
        if let presentation { native["presentation"] = presentation }
        let state: [String: Value] = [
            "purpose": .string(purpose), "query": .string(query),
            "bot": bot.map { ["id": .string(String($0.id.toInt64())), "title": .string($0.displayTitle)] } ?? .null
        ]
        let open = { if LoomScreens.present("app.peer_picker", context: context, state: state, native: native, source: morphSource, window: window) == nil { _ = closed.swap(true); dismissed.dispose() } }
        if Thread.isMainThread { open() } else { Queue.mainQueue().async(open) }
        return Signal { subscriber in
            if closed.with({ $0 }) { subscriber.putCompletion(); return EmptyDisposable }
            let disposable = (resultPromise.get() |> take(1)).start(next: subscriber.putNext, completed: subscriber.putCompletion)
            dismissed.add(ActionDisposable { disposable.dispose(); subscriber.putCompletion() })
            return disposable
        }
    }

    public static func presentBotInvite(context: any AccountContextProtocol, window: PlatformWindow, bot: TelegramUser) {
        guard canInviteUsersToBot(bot) else { return }
        _ = present(window: window, context: context, title: "", source: .contacts(settings: [.contacts, .remote, .excludeBots], excludePeerIds: [context.peerId, bot.id], isLookSavedMessage: false),
                    limit: Int32(botInviteRecipientLimit), purpose: "bot.invite", bot: bot)
    }

    public static func selectSpecificPeer(context: any AccountContextProtocol, peerType: ReplyMarkupButtonRequestPeerType, messageId: EngineMessage.Id, buttonId: Int32, maxQuantity: Int32) {
        presentSpecificPeer(context: context, peerType: peerType, botPeerId: messageId.peerId, maxQuantity: maxQuantity, window: context.hostWindow, send: { context.engine.peers.sendBotRequestedPeer(messageId: messageId, buttonId: buttonId, requestedPeerIds: $0) }, completion: { _ in })
    }

    public static func selectSpecificPeerForWebView(context: any AccountContextProtocol, peerType: ReplyMarkupButtonRequestPeerType, botPeerId: EnginePeer.Id, requestId: String, buttonId: Int32, maxQuantity: Int32, window: PlatformWindow, completion: @escaping (Bool) -> Void) {
        presentSpecificPeer(context: context, peerType: peerType, botPeerId: botPeerId, maxQuantity: maxQuantity, window: window, send: { context.engine.peers.sendBotRequestedPeer(peerId: botPeerId, requestId: requestId, buttonId: buttonId, requestedPeerIds: $0) }, completion: completion)
    }

    private static func presentSpecificPeer(context: any AccountContextProtocol, peerType: ReplyMarkupButtonRequestPeerType, botPeerId: EnginePeer.Id, maxQuantity: Int32, window: PlatformWindow, send: @escaping ([EnginePeer.Id]) -> Signal<Void, SendBotRequestedPeerError>, completion: @escaping (Bool) -> Void) {
        if case let .createBot(cb) = peerType {
            let modal = LoomScreens.present("compose.createbot", context: context, state: [
                "managerId": .string(String(botPeerId.toInt64())), "botUsername": .string(cb.suggestedUsername ?? ""),
                "botName": .string(cb.suggestedName ?? ""), "openAutomatically": false
            ], window: window, onResult: { result in
                guard let id = result.asString.flatMap(Int64.init) else { completion(false); return }
                _ = pendingToast(send([EnginePeer.Id(id)]), for: window).start(next: { completion(true) }, error: { _ in LoomAppUI.toast(translate(key: "UnknownError", []), for: window); completion(false) })
            })
            if modal == nil { completion(false) }
            return
        }
        let purpose = switch peerType {
        case let .user(user): user.isBot == true ? "request.bot" : "request.user"
        case .group: "request.group"
        case .channel, .createBot: "request.channel"
        }
        var handled = false
        let invoke: ([EnginePeer.Id]) -> Void = { ids in
            handled = true
            _ = pendingToast(send(ids), for: window).start(next: { completion(true) }, error: { _ in LoomAppUI.toast(translate(key: "UnknownError", []), for: window); completion(false) })
        }
        let create: () -> Void = {
            handled = true
            if case let .group(group) = peerType {
                var requires: CreateGroupRequires = []
                if group.hasUsername == true { requires.insert(.username) }
                if group.isForum == true { requires.insert(.forum) }
                LoomModals.closeAll(in: window)
                PeerPickerHooks.createGroupDirectly(context, [botPeerId], requires) { invoke([$0]) }
            } else if case let .channel(channel) = peerType {
                let onComplete: (EnginePeer.Id) -> Void = { id in PeerPickerHooks.openChat(context, id); invoke([id]) }
                guard LoomScreens.open("channel.create", context: context, native: ["requiresUsername": channel.hasUsername == true, "onComplete": onComplete], presentation: .push) != nil else { return }
                LoomModals.closeAll(in: window)
            }
        }
        _ = present(window: window, context: context, title: "", source: .botRequest(peerType: peerType, create: create), limit: maxQuantity, purpose: purpose).start(next: invoke, completed: { if !handled { completion(false) } })
    }
}
