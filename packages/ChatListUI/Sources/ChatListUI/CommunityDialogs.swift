import FoundationUtils
import HiddenChats
import InAppSettings
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramUtils

public final class CommunityDialogs: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol
    private let id: EnginePeer.Id
    private var snapshot: CommunityViewSnapshot?
    private let requests = DisposableSet()
    private var rowMenu: ChatListRowMenu?
    private var externalResults: (query: String, messages: CachedSearchMessages)?
    private var searchMessages: CachedSearchMessages?
    private var searchPage = 0
    private var found = ChatListLoomRows.RowFrames()
    private var query = ""
    private var criteria: [Value] = []
    private var tagged = false
    private var filter = ""

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let id = arguments.state["communityId"].flatMap(EnginePeer.Id.init(loomArgument:)) else { return nil }
        (self.context, self.id) = (context, id)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["windowControlsInset"] = .double(Double(context.mainNavigation.navigationBarLeftPosition))
        screen.state["titleActionWidth"] = .int(LoomSkinHost.chat?.titleActionWidth ?? 0)
        screen.images = ChatListLoomRows.dialogAvatars(context)
    }

    public func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    deinit { requests.dispose() }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let updates: Signal<LoomAppDataUpdate, NoError>
        switch read.fields {
        case .communityDialogs: updates = feed
        case let .searchCommunity(active, query, peer, tagged, page, filter, source):
            updates = search(active, query, peer, tagged, page, filter, source, backend.hooks.visibility)
        default: return nil
        }
        return (updates |> deliverOnMainQueue).start(next: emit).dispose
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let peers = context.engine.peers
        switch action.fields {
        case let .collapseCommunity(collapsed):
            context.sayIfRefused(peers.toggleCommunityCollapsedInDialogs(communityId: id, collapsed: collapsed))
        case let .changeCommunityLink(peerId, visible):
            guard !context.isFrozen, admin, let target = EnginePeer.Id(loomArgument: .string(peerId)), peer(target) != nil else { break }
            _ = (peers.toggleCommunityPeerLink(communityId: id, peerId: target, action: visible.map { .link(visible: $0) } ?? .unlink) |> deliverOnMainQueue)
                .startStandalone(error: { _ in call.send("communityViewFailed", []) })
        case let .rememberCommunityPeer(peerId, window):
            guard let target = EnginePeer.Id(loomArgument: .string(peerId)), let peer = peer(target) else { break }
            _ = peers.addRecentlySearchedPeer(peerId: target).startStandalone()
            _ = (context.engine.storeSearchPeer(peer._asPeer()) |> deliverOnMainQueue).startStandalone(completed: { [context] in
                if window == true { AppActions.perform(.chatListOpenPeerInNewWindow, context, target) }
            })
        default: return DialogAvatars.performSaved(action, backend, context: context)
        }
        return true
    }

    private var feed: Signal<LoomAppDataUpdate, NoError> {
        let context = self.context, shown = Atomic<ChatListLoomRows.RowFrames?>(value: nil)
        let data = AppActions.perform(.featureCommunityViewSnapshot, context, (id, true))
            ?? .single(CommunityViewSnapshot(community: nil, cachedData: nil, peers: [:], memberCounts: [:], previews: [:]))
        let selection = context.openChatLocations |> map { $0?.peerId } |> distinctUntilChanged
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
            return (snapshot, hidden, fields, activities)
        } |> deliverOnPrepareQueue |> map { snapshot, hidden, fields, activities in
            let frames = ChatListLoomRows.RowFrames()
            defer { _ = shown.swap(frames) }
            let row: (EnginePeer) -> LoomRecord = { peer in
                let preview = snapshot.previews[peer.id]
                let space = PeerActivitySpace(peerId: peer.id, category: .global)
                let activity = ChatListLoomRows.activityRecord(activities.activities[space] ?? [], peerId: peer.id)
                let messages = (preview?.messages ?? []).map { $0._asMessage() }
                let rendered = peer._asPeer()
                let sender = messages.first.flatMap { ChatListMessageSender.previewSender($0, in: rendered) }
                let fields = ChatListRowItem.dialogFields(peer: rendered, peerId: peer.id, messages: messages, renderedPeer: EngineRenderedPeer(peer: peer), pinned: false, muted: preview?.isMuted == true, context: context, frames: frames)
                return fields.merging([
                    "sender": sender.map { .string($0.peer.displayTitle) } ?? .null, "senderIsMe": .bool(sender?.peer.id == context.peerId),
                    "mention": .bool((preview?.unseen.mentionCount ?? 0) > 0), "reaction": .bool((preview?.unseen.reactionCount ?? 0) > 0), "poll": .bool((preview?.unseen.pollVoteCount ?? 0) > 0),
                    "isForum": .bool(peerIsChannelForum(rendered)),
                    "forumAsTabs": .bool(rendered.displayForumAsTabs(splitState: context.layout)),
                    "members": .int(Int(snapshot.memberCounts[peer.id] ?? 0)), "previewCount": .int(messages.count),
                    "timestamps": .list(messages.map { .int(Int($0.timestamp)) }),
                    "unread": .int(Int(preview?.readCounters.count ?? 0)), "markedUnread": .bool(preview?.readCounters.markedUnread == true),
                    "badgeMuted": .bool(preview?.isMuted == true), "activity": activity.record, "typing": .string(activity.key)
                ])
            }
            let community = snapshot.community, links = snapshot.cachedData?.linkedPeers ?? []
            var avatars: [EngineRawPeer] = []
            let chats = links.compactMap { link -> Value? in
                let canUnhide = hidden.privatePeerIds?.contains(link.peerId) == true
                guard canUnhide || !hidden.hiddenPeerIds.contains(link.peerId), let peer = snapshot.peers[link.peerId] else { return nil }
                avatars.append(peer._asPeer())
                let member = if case let .channel(channel) = peer, case .member = channel.participationStatus { true } else { false }
                return .record(row(peer).merging(["member": .bool(member), "bot": .bool((peer._asPeer() as? TelegramUser)?.botInfo != nil),
                    "canViewHistory": .bool(link.canViewHistory), "hasAddress": .bool(peer.addressName != nil),
                    "linkVisible": link.visible.map(Value.bool) ?? .null, "canUnhide": .bool(canUnhide)]))
            }
            return LoomAppDataUpdate(.record(fields.merging(["ready": true, "items": .list(chats), "title": .optionalString(community?.title),
                "isCreator": .bool(community?.flags.contains(.isCreator) == true), "hasAdminRights": .bool(community?.adminRights != nil),
                "bansLinkManagement": .bool(community?.defaultBannedRights?.flags.contains(.banManageLinkedPeers) == true),
                "linkedCount": .int(links.count), "pending": .optionalInt(snapshot.cachedData?.pendingRequests), "collapsed": community?.collapsedInDialogs.map(Value.bool) ?? .null])), native: avatars)
        }
    }

    private func search(_ active: Bool, _ query: String, _ peer: String, _ tagged: Bool, _ page: Int, _ filter: String, _ source: String,
                        _ visibility: Signal<LoomTelegramReadVisibility, NoError>) -> Signal<LoomAppDataUpdate, NoError> {
        guard active else {
            _ = previous([], "", false, "")
            return .single(LoomAppDataUpdate(["peers": [], "messages": [], "loading": false, "completed": .null, "clock": ChatListRowItem.dialogClock]))
        }
        let scope: TelegramSearchPeersScope = switch source {
        case "private": .privateChats
        case "groups": .groups
        case "channels": .channels
        default: .everywhere
        }
        let tags: [String: EngineMessage.Tags] = ["photos": .photo, "videos": .video, "links": .webPage, "music": .music, "voice": .voiceOrInstantVideo, "gif": .gif, "files": .file]
        let tag = tags[filter], previous = previous([.string(query), .string(peer), .bool(tagged), .string(filter), .string(source)], query, tagged, filter), engine = context.engine, id = id
        let peers: Signal<[EnginePeer], NoError>
        if tagged || tag != nil { peers = .single([]) } else {
            peers = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: id)) |> map { ($0 as? CachedCommunityData)?.linkedPeers.map(\.peerId) ?? [] }
            |> distinctUntilChanged |> mapToSignal { ids -> Signal<[EnginePeer], NoError> in
                guard !ids.isEmpty else { return .single([]) }
                let requests = EngineDataList(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))
                return engine.data.subscribe(requests) |> map { $0.compactMap { $0 } }
            }
        }
        typealias Page = (result: SearchMessagesResult?, loading: Bool)
        let messages: Signal<Page, NoError>
        if query.isEmpty && tag == nil { messages = .single((nil, false)) } else if let previous, page <= previous.2 || previous.0.completed {
            messages = .single((previous.0, false))
        } else {
            let request: Signal<(SearchMessagesResult, SearchMessagesState), NoError>
            if filter == "publicPosts" {
                let hashtag = query.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
                request = engine.messages.searchHashtagPosts(hashtag: hashtag, state: previous?.1, limit: 100)
            } else {
                let location: SearchMessagesLocation
                if let peer = EnginePeer.Id(loomArgument: .string(peer)), !tagged || filter == "thisChat" || filter == "chats" {
                    location = .peer(peerId: peer, fromId: nil, tags: tag, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                } else { location = .general(scope: scope, groupId: nil, tags: tag, minDate: nil, maxDate: nil, folderId: nil, communityId: tagged ? nil : id) }
                request = engine.messages.searchMessages(location: location, query: query, state: previous?.1)
            }
            messages = .single((previous?.0, true)) |> then(request |> delay(0.2, queue: .mainQueue()) |> map { [weak self] result, state -> Page in
                self?.cache(result, state, page)
                return (result, false)
            })
        }
        return combineLatest(queue: .mainQueue(), peers, messages, visibility) |> map { [weak self] peers, page, visibility in
            let frames = ChatListLoomRows.RowFrames()
            defer { self?.found = frames }
            let contacts = peers.filter { visibility.isVisible($0.id) }, matches = page.result?.messages.filter { visibility.isVisible($0.id.peerId) } ?? []
            let images = contacts.map { $0._asPeer() } + matches.compactMap { $0.peers[$0.id.peerId] }
            let names = contacts.map { peer -> Value in ["id": .peerKey(peer.id), "title": .string(peer._asPeer().displayTitle), "avatar": .string(peer.id.avatarName)] }
            return LoomAppDataUpdate(["peers": .list(names), "messages": .list(matches.compactMap { self?.message($0, frames) }), "loading": .bool(page.loading),
                                      "completed": page.result.map { .bool($0.completed) } ?? .null, "clock": ChatListRowItem.dialogClock], native: images)
        }
    }

    private var admin: Bool {
        snapshot?.community?.adminRights != nil || snapshot?.community?.flags.contains(.isCreator) == true
    }

    private var canAdd: Bool {
        let limit: Int32 = context.appConfiguration.getGeneralValue("community_peers_limit", orElse: 100)
        return snapshot != nil && (snapshot?.cachedData?.linkedPeers.count ?? 0) < limit
            && (admin || snapshot?.community?.defaultBannedRights?.flags.contains(.banManageLinkedPeers) != true)
    }

    private func peer(_ id: EnginePeer.Id) -> EnginePeer? { snapshot?.peers[id] }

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

    public func add(_ peer: EnginePeer.Id) {
        guard canAdd, snapshot?.cachedData?.linkedPeers.contains(where: { $0.peerId == peer }) != true else { return }
        let context = self.context
        let community = id
        LoomScreens.open("community.add", context: context, state: ["communityId": .string(String(community.toInt64())), "peerId": .string(String(peer.toInt64()))], presentation: .modal, onResult: { _ in
            context.account.viewTracker.forceUpdateCachedPeerData(peerId: community)
        })
    }

    public func open(_ peer: EnginePeer.Id, message: EngineMessage.Id?, thread: Int64?) {
        if let message, filter == "publicPosts" || filter == "myMessages",
           let match = searchMessages?.result.messages.first(where: { $0.id == message }),
           AppActions.perform(.chatFocusHashtagSearchMessage, context, (hashtag, filter == "myMessages", .message(match))) == true { return }
        if let thread {
            _ = (ForumUI.openTopic(thread, peerId: peer, context: context, messageId: message) |> take(1)).startStandalone()
            return
        }
        if let message, AppActions.perform(.chatFocusMessage, context, (peer, .init(messageId: message, string: nil), true, false)) == true { return }
        let animated = context.layout == .single
        context.openChat(.peer(peer), focus: .init(messageId: message), animated: animated, style: animated ? .push : ViewControllerStyle.none)
    }

    private var hashtag: String { query.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression) }

    public func showTagged(_ text: String, mine: Bool) {
        guard tagged, text == query else { return }
        AppActions.perform(.chatShowHashtagSearchMessages, context, (hashtag, mine, searchMessages.map { ($0.result, $0.state) }))
    }

    public func menu(_ peerId: EnginePeer.Id, search: Bool, call: LoomCall) {
        guard !context.isFrozen, let peer = peer(peerId), let view = call.origin as? any LoomPageView else { return }
        let context = self.context
        let show: (ChatListRowMenu?) -> Void = { [weak self] menu in
            guard let self, let menu else { return }
            self.rowMenu = menu
            if !search { menu.opened() }
            call.send("rowMenu", [menu.record])
        }
        if search {
            let menu = searchPeerMenu(peer: peer, context: context, target: .community(id), canPin: true, openInWindow: {
                call.send("openPeerWindow", [.string(String(peerId.toInt64()))])
            })
            requests.add((menu |> deliverOnMainQueue).start(next: show))
        } else {
            let preview = snapshot?.previews[peerId]
            let item = ChatListRowItem(view.bounds.size, context: context, stableId: .chatId(.chatList(peer.id), peer.id, -1), mode: .chat, messages: preview?.messages ?? [], readState: preview?.readCounters, renderedPeer: EngineRenderedPeer(peer: peer), isMuted: preview?.isMuted == true)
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

    private func previous(_ criteria: [Value], _ query: String, _ tagged: Bool, _ filter: String) -> (SearchMessagesResult, SearchMessagesState, Int)? {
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

    private func cache(_ result: SearchMessagesResult, _ state: SearchMessagesState, _ page: Int) {
        searchMessages = CachedSearchMessages(result: result, state: state)
        searchPage = page
    }

    private func message(_ message: EngineRawMessage, _ frames: ChatListLoomRows.RowFrames) -> Value {
        let id = message.id
        let peer = message.peers[id.peerId]
        let rendered = EngineRenderedPeer(peerId: id.peerId, peers: peer.map { [id.peerId: EnginePeer($0)] } ?? [:], associatedMedia: [:])
        let row = ChatListRowItem.dialogFields(peer: peer, peerId: id.peerId, messages: [message], renderedPeer: rendered, pinned: false, muted: false, context: context, frames: frames)
        return .record(row.merging([
            "message": .int(Int(id.id)), "namespace": .int(Int(id.namespace)),
            "isForum": .bool(peer.map(peerIsChannelForum) == true),
        ]))
    }
}
