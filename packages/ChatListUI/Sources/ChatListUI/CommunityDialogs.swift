import FoundationUtils
import HiddenChats
import InAppSettings
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

public final class CommunityDialogs: LoomBoundLibrary {
    private let context: any AccountContextProtocol
    public let id: PeerId
    private var snapshot: CommunityViewSnapshot?
    private let requests = DisposableSet()
    private var rowMenu: ChatListRowMenu?
    private var externalResults: (query: String, messages: CachedSearchMessages)?
    private var searchMessages: CachedSearchMessages?
    private var searchPage = 0
    private var query = ""
    private var criteria: [Value] = []
    private var tagged = false
    private var filter = ""

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let id = arguments.state["communityId"].flatMap(PeerId.init(loomArgument:)) else { return nil }
        (self.context, self.id) = (context, id)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["windowControlsInset"] = .double(Double(AppActions.perform(.chatListMainEffectiveNavigation, context, ())?.navigationBarLeftPosition ?? 0))
        screen.state["titleActionWidth"] = .int(LoomSkinHost.chat?.titleActionWidth ?? 0)
        screen.images = ChatListLoomRows.dialogAvatars(context)
    }

    deinit { requests.dispose() }

    public typealias Feed = (TelegramCommunity?, CachedCommunityData?, [PeerId: EnginePeer], Set<PeerId>, Set<PeerId>, LoomRecord, (EnginePeer) -> LoomRecord)

    public var feed: Signal<Feed, NoError> {
        let context = self.context
        let data = AppActions.perform(.featureCommunityViewSnapshot, context, (id, true))
            ?? .single(CommunityViewSnapshot(community: nil, cachedData: nil, peers: [:], memberCounts: [:], previews: [:]))
        let selection = context.globalPeerHandler.get() |> map { $0?.peerId } |> distinctUntilChanged
        let layout = (.single(context.layout) |> then(context.layoutValue)) |> distinctUntilChanged
        let folders = chatListFilterPreferences(engine: context.engine)
            |> map { Value.record(["sidebar": .bool($0.sidebar), "hasFilters": .bool(!$0.isEmpty)]) } |> distinctUntilChanged
        let visibility = HiddenChatsContext.context(for: context.account).visibility
        return combineLatest(data, visibility, selection, layout, folders, context.engine.communityActivities(id))
        |> deliverOnMainQueue
        |> map { [weak self] snapshot, hidden, selected, layout, folders, activities in
            self?.snapshot = snapshot
            let limit: Int32 = context.appConfiguration.getGeneralValue("community_peers_limit", orElse: 100)
            let fields: LoomRecord = ["clock": ChatListRowItem.dialogClock, "linkedLimit": .int(Int(limit)),
                                      "selected": selected.map { .string(String($0.toInt64())) } ?? .null,
                                      "compact": .bool(layout == .minimisize), "folders": folders, "frozen": .bool(context.isFrozen)]
            let row: (EnginePeer) -> LoomRecord = { peer in
                let preview = snapshot.previews[peer.id]
                let space = PeerActivitySpace(peerId: peer.id, category: .global)
                let activity = ChatListLoomRows.activityRecord(activities.activities[space] ?? [], peerId: peer.id)
                let messages = preview?.messages ?? []
                let rendered = peer._asPeer()
                let sender = messages.first.flatMap { ChatListMessageSender.previewSender($0, in: rendered) }
                let fields = ChatListRowItem.dialogFields(peer: rendered, peerId: peer.id, messages: messages, renderedPeer: EngineRenderedPeer(peer: peer), pinned: false, muted: preview?.readCounters.isMuted == true, context: context)
                return fields.merging([
                    "sender": sender.map { .string($0.peer.displayTitle) } ?? .null, "senderIsMe": .bool(sender?.peer.id == context.peerId),
                    "mention": .bool((preview?.unseen.mentionCount ?? 0) > 0), "reaction": .bool((preview?.unseen.reactionCount ?? 0) > 0), "poll": .bool((preview?.unseen.pollVoteCount ?? 0) > 0),
                    "isForum": .bool(peerIsChannelForum(rendered)),
                    "forumAsTabs": .bool(rendered.displayForumAsTabs(splitState: context.layout)),
                    "members": .int(Int(snapshot.memberCounts[peer.id] ?? 0)), "previewCount": .int(messages.count),
                    "timestamps": .list(messages.map { .int(Int($0.timestamp)) }),
                    "unread": .int(Int(preview?.readCounters.count ?? 0)), "markedUnread": .bool(preview?.readCounters.markedUnread == true),
                    "badgeMuted": .bool(preview?.readCounters.isMuted == true), "activity": activity.record, "typing": .string(activity.key)
                ])
            }
            return (snapshot.community, snapshot.cachedData, snapshot.peers, hidden.hiddenPeerIds, hidden.privatePeerIds ?? [], fields, row)
        } |> deliverOnPrepareQueue
    }

    public var admin: Bool {
        snapshot?.community?.adminRights != nil || snapshot?.community?.flags.contains(.isCreator) == true
    }

    private var canAdd: Bool {
        let limit: Int32 = context.appConfiguration.getGeneralValue("community_peers_limit", orElse: 100)
        return snapshot != nil && (snapshot?.cachedData?.linkedPeers.count ?? 0) < limit
            && (admin || snapshot?.community?.defaultBannedRights?.flags.contains(.banManageLinkedPeers) != true)
    }

    public func remember(_ id: PeerId, window: Bool) -> Signal<PeerId, NoError> {
        guard let peer = peer(id) else { return .complete() }
        return context.engine.storeSearchPeer(peer._asPeer()) |> deliverOnMainQueue |> afterCompleted { [weak self] in
            if let self, window { AppActions.perform(.chatListOpenPeerInNewWindow, self.context, id) }
        }
    }

    public func peer(_ id: PeerId) -> EnginePeer? { snapshot?.peers[id] }

    public func openRequests() {
        guard admin, (snapshot?.cachedData?.pendingRequests ?? 0) > 0 else { return }
        LoomScreens.open("community.requests", context: context, native: ["communityId": id], presentation: .modal)
    }

    public func edit() {
        if admin { LoomScreens.open("community.edit", context: context, native: ["communityId": id], presentation: .push) }
    }

    public func pick(_ title: String, _ call: LoomCall) {
        guard canAdd else { return }
        let excluded = snapshot?.cachedData?.linkedPeers.map(\.peerId) ?? []
        let pick = LoomPeerPicker.present(window: context.window, context: context, title: title, source: .communityChats(excludePeerIds: excluded), limit: 1)
        requests.add((pick |> take(1) |> deliverOnMainQueue).start(next: { ids in
            if let peer = ids.first { call.send("communityViewChatPicked", [.string(String(peer.toInt64()))]) }
        }))
    }

    public func add(_ peer: PeerId) {
        guard canAdd, snapshot?.cachedData?.linkedPeers.contains(where: { $0.peerId == peer }) != true else { return }
        let context = self.context
        let community = id
        LoomScreens.open("community.add", context: context, state: ["communityId": .string(String(community.toInt64())), "peerId": .string(String(peer.toInt64()))], presentation: .modal, onResult: { _ in
            context.account.viewTracker.forceUpdateCachedPeerData(peerId: community)
        })
    }

    public func open(_ peer: PeerId, message: MessageId?, thread: Int64?) {
        let navigation = context.bindings.rootNavigation()
        if let message, filter == "publicPosts" || filter == "myMessages",
           let match = searchMessages?.result.messages.first(where: { $0.id == message }),
           AppActions.perform(.chatFocusHashtagSearchMessage, context, (hashtag, filter == "myMessages", match)) == true { return }
        if let thread {
            _ = (ForumUI.openTopic(thread, peerId: peer, context: context, messageId: message) |> take(1)).startStandalone()
            return
        }
        if let message, AppActions.perform(.chatFocusMessage, context, (peer, .init(messageId: message, string: nil), true, false)) == true { return }
        let animated = context.layout == .single
        AppActions.perform(.chatListNavigateToChat, context, (navigation, .peer(peer), .init(messageId: message), nil, false, animated, animated ? .push : ViewControllerStyle.none, false))
    }

    private var hashtag: String { query.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression) }

    public func showTagged(_ text: String, mine: Bool) {
        guard tagged, text == query else { return }
        AppActions.perform(.chatShowHashtagSearchMessages, context, (hashtag, mine, searchMessages.map { ($0.result, $0.state) }))
    }

    public func menu(_ peerId: PeerId, search: Bool, call: LoomCall) {
        guard !context.isFrozen, let peer = peer(peerId), let view = call.origin as? LoomView else { return }
        let context = self.context
        let show: (ChatListRowMenu?) -> Void = { [weak self] menu in
            guard let self, let menu else { return }
            self.rowMenu = menu
            if !search { menu.opened() }
            call.send("rowMenu", [menu.record])
        }
        if search {
            let menu = searchPeerMenu(peer: peer._asPeer(), context: context, target: .community(id), canPin: true, openInWindow: {
                call.send("openPeerWindow", [.string(String(peerId.toInt64()))])
            })
            requests.add((menu |> deliverOnMainQueue).start(next: show))
        } else {
            let preview = snapshot?.previews[peerId]
            let item = ChatListRowItem(view.bounds.size, context: context, stableId: .chatId(.chatList(peer.id), peer.id, -1), mode: .chat, messages: preview?.messages ?? [], readState: preview?.readCounters, renderedPeer: EngineRenderedPeer(peer: peer))
            requests.add((item.loomMenu() |> take(1) |> deliverOnMainQueue).start(next: show))
        }
    }

    public func select(_ item: Value, hover: Bool) {
        if hover { rowMenu?.hover(item) } else { rowMenu?.perform(item) }
    }

    public static func openGlobalSearch(in screen: LoomScreenController, context: any AccountContextProtocol, query: String, peer: EnginePeer?, cached: CachedSearchMessages?, isSuperTag: Bool) {
        let publicPosts: Bool
        if let peer, !isSuperTag {
            if case let .channel(channel) = peer, case .broadcast = channel.info {
                publicPosts = !(channel.addressName ?? "").isEmpty
            } else {
                publicPosts = false
            }
        } else {
            publicPosts = peer == nil
        }
        let open = { [weak screen] in
            guard let screen else { return }
            guard let session: CommunityDialogs = screen.host() else { return }
            session.externalResults = cached.map { (query, $0) }
            if session.query == query, publicPosts, let cached {
                session.searchMessages = cached
            }
            screen.handle("globalSearch", [.string(query), .string(peer.map { String($0.id.toInt64()) } ?? ""), .bool(publicPosts)])
        }
        switch context.layout {
        case .single where !query.isEmpty:
            context.bindings.rootNavigation().back()
            Queue.mainQueue().justDispatch(open)
        case .minimisize where !query.isEmpty:
            context.bindings.needFullsize()
            Queue.mainQueue().justDispatch(open)
        default:
            open()
        }
    }

    public func previous(_ criteria: [Value], _ query: String, _ tagged: Bool, _ filter: String) -> (SearchMessagesResult, SearchMessagesState, Int)? {
        if criteria.isEmpty { externalResults = nil }
        if criteria != self.criteria {
            self.criteria = criteria
            self.query = query
            self.tagged = tagged
            self.filter = filter
            searchMessages = filter == "publicPosts" && externalResults?.query == query ? externalResults?.messages : nil
            searchPage = 0
        }
        return searchMessages.map { ($0.result, $0.state, searchPage) }
    }

    public func cache(_ result: SearchMessagesResult, _ state: SearchMessagesState, _ page: Int) {
        searchMessages = CachedSearchMessages(result: result, state: state)
        searchPage = page
    }

    public func message(_ message: Message) -> Value {
        let id = message.id
        let peer = message.peers[id.peerId]
        let rendered = EngineRenderedPeer(peerId: id.peerId, peers: peer.map { [id.peerId: EnginePeer($0)] } ?? [:], associatedMedia: [:])
        let row = ChatListRowItem.dialogFields(peer: peer, peerId: id.peerId, messages: [message], renderedPeer: rendered, pinned: false, muted: false, context: context)
        return .record(row.merging([
            "message": .int(Int(id.id)), "namespace": .int(Int(id.namespace)),
            "isForum": .bool(peer.map(peerIsChannelForum) == true),
        ]))
    }
}
