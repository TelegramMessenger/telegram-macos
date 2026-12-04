import ChatHistoryModel
import FoundationUtils
import ChatModeTypes
import ChatUI
import Cocoa
import CommunityUI
import HiddenChats
import InAppSettings
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum CommunityListLoomLibrary {
    typealias Snapshot = CommunityViewLoomLibrary.Snapshot

    private final class Session {
        var snapshot: Snapshot?
        var searchScope: SearchScope?
        var searchMessages: CachedSearchMessages?
        var searchPage = 0
        var externalResults: (query: String, messages: CachedSearchMessages)?
        let requests = DisposableSet()

        deinit {
            requests.dispose()
        }
    }

    private struct SearchScope: Equatable {
        let query: String
        let peer: PeerId?
        let tagged: Bool
        let filter: String
        let messageSource: SearchControllerMessaagesSourceValue

        var searchesPublicPosts: Bool {
            filter == "publicPosts"
        }

        var messageTags: MessageTags? {
            switch filter {
            case "photos": return .photo
            case "videos": return .video
            case "links": return .webPage
            case "music": return .music
            case "voice": return .voiceOrInstantVideo
            case "gif": return .gif
            case "files": return .file
            default: return nil
            }
        }
    }

    static func make<Context: AccountContextProtocol>(context: Context, communityId: PeerId) -> ChatListLoomLibrary.Screen {
        let libraries = LoomTelegramLibraries.registry()
        let images = ChatListLoomLibrary.avatars(context: context)
        let hiddenChats = HiddenChatsContext.context(for: context.account)
        let session = Session()

        libraries.implementSource("communityList.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                _ = screen.hostObject("communityListSession") { session }
            }
            let snapshot = CommunityViewLoomLibrary.snapshot(context: context, communityId: communityId)
            let selection = context.globalPeerHandler.get() |> map { $0?.peerId } |> distinctUntilChanged
            let layout = (.single(context.layout) |> then(context.layoutValue)) |> distinctUntilChanged
            let foldersSidebar = chatListFilterPreferences(engine: context.engine)
                |> map { $0.sidebar && !$0.isEmpty }
                |> distinctUntilChanged
            let prepared = combineLatest(snapshot, hiddenChats.visibility, selection, layout, foldersSidebar)
                |> deliverOnPrepareQueue
                |> map { snapshot, visibility, selection, layout, foldersSidebar in
                    (snapshot, record(snapshot, context: context, visibility: visibility, selected: selection, layout: layout, foldersSidebar: foldersSidebar))
                }
                |> deliverOnMainQueue
            let disposable = prepared.start(next: { snapshot, data in
                session.snapshot = snapshot
                images.update(snapshot.peers.values.map { $0._asPeer() })
                update(data)
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("communityList.search") { args, _, update in
            guard args.count == 7, args[0].isTruthy else {
                session.searchScope = nil
                session.searchMessages = nil
                session.externalResults = nil
                session.searchPage = 0
                update(searchRecord([], loading: false, hasMore: false))
                return {}
            }
            let source: SearchControllerMessaagesSourceValue
            switch args[6].text {
            case "private": source = .privateChats
            case "groups": source = .groupChats
            case "channels": source = .channels
            default: source = .allChats
            }
            let scope = SearchScope(query: args[1].text, peer: peerId(args[2]), tagged: args[3].isTruthy, filter: args[5].text, messageSource: source)
            let page = args[4].asInt ?? 0
            if session.searchScope != scope {
                session.searchScope = scope
                if scope.searchesPublicPosts, let external = session.externalResults, external.query == scope.query {
                    session.searchMessages = external.messages
                } else {
                    session.searchMessages = nil
                }
                session.searchPage = 0
            }
            let previous = session.searchMessages
            let messages = searchMessages(context: context, communityId: communityId, scope: scope, page: page, loadedPage: session.searchPage, previous: previous)
            let peers = searchPeers(context: context, communityId: communityId, scope: scope)
            let disposable = (combineLatest(peers, messages, hiddenChats.visibility) |> deliverOnMainQueue).start(next: { peers, result, visibility in
                if let result, !result.loading {
                    session.searchMessages = result.messages
                    session.searchPage = page
                }
                let visiblePeers = peers.filter { visibility.isVisible($0.id) }
                let visibleMessages = result?.messages?.result.messages.filter { visibility.isVisible($0) } ?? []
                images.update(visiblePeers.map { $0._asPeer() } + visibleMessages.compactMap { $0.peers[$0.id.peerId] })
                let rows = visiblePeers.map(searchPeerRecord) + visibleMessages.map { searchMessageRecord($0, context: context) }
                update(searchRecord(rows, loading: result?.loading == true, hasMore: result?.messages?.result.completed == false))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("communityList.requests") { _, _ in
            guard isAdmin(session.snapshot?.community), (session.snapshot?.cachedData?.pendingRequests ?? 0) > 0 else { return }
            LoomScreens.open("community.requests", context: context, native: ["communityId": communityId], presentation: .modal)
        }
        libraries.implementAction("community.openViewEdit") { _, _ in
            guard isAdmin(session.snapshot?.community) else { return }
            LoomScreens.open("community.edit", context: context, native: ["communityId": communityId], presentation: .push)
        }
        libraries.implementAction("community.pickViewChat") { args, call in
            guard let snapshot = session.snapshot, canAdd(snapshot, context: context), let title = args.first?.text else { return }
            let excluded = snapshot.cachedData?.linkedPeers.map(\.peerId) ?? []
            let pick = (AppActions.perform(.communitySelectChatToAdd, context, (title, excluded)) ?? .single([]))
                |> take(1)
                |> deliverOnMainQueue
            session.requests.add(pick.start(next: { ids in
                if let id = ids.first {
                    call.send("communityViewChatPicked", [.string(String(id.toInt64()))])
                }
            }))
        }
        libraries.implementAction("community.openViewAddChat") { args, _ in
            guard let id = args.first.flatMap(peerId), let snapshot = session.snapshot, canAdd(snapshot, context: context),
                  snapshot.cachedData?.linkedPeers.contains(where: { $0.peerId == id }) != true else { return }
            LoomScreens.open("community.add", context: context, state: ["communityId": .string(String(communityId.toInt64())), "peerId": .string(String(id.toInt64()))], presentation: .modal, onResult: { _ in
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
            })
        }
        libraries.implementAction("community.setViewCollapsed") { args, _ in
            guard case let .bool(collapsed)? = args.first else { return }
            _ = context.engine.peers.toggleCommunityCollapsedInDialogs(communityId: communityId, collapsed: collapsed).startStandalone()
        }
        libraries.implementAction("communityList.updateSelection") { _, _ in
            AppActions.perform(.chatListUpdateGlobalPeer, context, ())
        }
        libraries.implementAction("communityList.openForum") { args, _ in
            guard let id = args.first.flatMap(peerId) else { return }
            ForumUI.open(id, addition: false, context: context, fullWidth: true)
        }
        libraries.implementAction("communityList.openChat") { args, _ in
            guard let id = args.first.flatMap(peerId) else { return }
            let messageId: MessageId?
            if args.count >= 3, let message = args[1].asInt, let namespace = args[2].asInt,
               let message = Int32(exactly: message), let namespace = Int32(exactly: namespace) {
                messageId = MessageId(peerId: id, namespace: namespace, id: message)
            } else {
                messageId = nil
            }
            if let messageId, let scope = session.searchScope, scope.searchesPublicPosts || scope.filter == "myMessages",
               let message = session.searchMessages?.result.messages.first(where: { $0.id == messageId }),
               let current = context.bindings.rootNavigation().controller as? ChatController<Context> {
                let hashtag = scope.query.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
                let onlyMy = scope.filter == "myMessages"
                if case .searchHashtag(hashtag, onlyMy) = current.mode.customChatContents?.kind {
                    current.focusExistingMessage(message)
                    return
                }
            }
            if args.count == 4, let thread = Int64(args[3].text) {
                _ = (ForumUI.openTopic(thread, peerId: id, context: context, messageId: messageId) |> take(1)).startStandalone()
            } else {
                openChat(id, messageId: messageId, context: context)
            }
        }
        libraries.implementAction("communityList.showTaggedMessages") { args, _ in
            guard args.count == 2, let scope = session.searchScope, scope.tagged, scope.query == args[0].text else { return }
            let query = scope.query.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
            let onlyMy = args[1].isTruthy
            let navigation = context.bindings.rootNavigation()
            let current = navigation.controller as? ChatController<Context>
            if case .searchHashtag(query, onlyMy) = current?.mode.customChatContents?.kind {
                current?.navigationController?.view.shake()
            } else {
                let initialState = session.searchMessages.map { ($0.result, $0.state) }
                let contents = HashtagSearchGlobalChatContents(context: context, kind: .searchHashtag(hashtag: query, onlyMy: onlyMy),
                                                               query: query, onlyMy: onlyMy, initialState: initialState)
                navigation.push(ChatAdditionController(context: context, chatLocation: .peer(context.peerId), mode: .customChatContents(contents: contents)))
            }
        }
        libraries.implementAction("communityList.chatMenu") { args, call in
            guard !context.isFrozen, let id = args.first.flatMap(peerId), let snapshot = session.snapshot,
                  let peer = snapshot.peers[id], let view = call.origin as? LoomView,
                  let event = view.menuEvent ?? NSApp.currentEvent else { return }
            let item = legacyChat(view.bounds.size, context: context, peer: peer, preview: snapshot.previews[id], hidden: false)
            session.requests.add(presentMenu(item.menuItems(in: .zero), event: event, view: view))
        }
        libraries.implementAction("communityList.searchMenu") { args, call in
            guard !context.isFrozen, let id = args.first.flatMap(peerId),
                  let peer = session.snapshot?.peers[id]?._asPeer(), let view = call.origin as? LoomView,
                  let event = view.menuEvent ?? NSApp.currentEvent else { return }
            let items = searchPeerContextMenuItems(peer: peer, context: context, target: .community(communityId), canPin: true)
                |> map { items -> [ContextMenuItem] in
                    let open = ContextMenuItem(L.account.openInWindow, handler: {
                        _ = context.engine.peers.addRecentlySearchedPeer(peerId: id).startStandalone()
                        _ = (storedMessageFromSearchPeer(account: context.account, peer: peer) |> deliverOnMainQueue).startStandalone(completed: {
                            AppActions.perform(.chatListOpenPeerInNewWindow, context, id)
                        })
                    }, itemImage: MenuAnimation.menu_open_with.value)
                    return [open, ContextSeparatorItem()] + items
                }
            session.requests.add(presentMenu(items, event: event, view: view))
        }
        libraries.implementAction("communityList.rememberSearchPeer") { args, _ in
            guard let id = args.first.flatMap(peerId), let peer = session.snapshot?.peers[id]?._asPeer() else { return }
            _ = storedMessageFromSearchPeer(account: context.account, peer: peer).startStandalone()
            _ = context.engine.peers.addRecentlySearchedPeer(peerId: id).startStandalone()
        }
        libraries.implementAction("communityList.unhide") { args, _ in
            guard !context.isFrozen, let id = args.first.flatMap(peerId),
                  hiddenChats.current.privatePeerIds?.contains(id) == true else { return }
            _ = hiddenChats.unhide([id]).startStandalone()
        }
        libraries.implementAction("community.changeViewLink") { args, call in
            guard args.count == 2, let id = args.first.flatMap(peerId), !context.isFrozen, isAdmin(session.snapshot?.community),
                  session.snapshot?.cachedData?.linkedPeers.contains(where: { $0.peerId == id }) == true else { return }
            let update = context.engine.peers.toggleCommunityPeerLink(communityId: communityId, peerId: id,
                                                                     action: args[1] == .null ? .unlink : .link(visible: args[1].isTruthy))
            session.requests.add((update |> deliverOnMainQueue).start(error: { _ in call.send("communityViewFailed", []) }))
        }

        return .init(libraries: libraries, images: images)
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
            let session = screen.hostObject("communityListSession") { Session() }
            session.externalResults = cached.map { (query, $0) }
            if session.searchScope?.query == query, publicPosts, let cached {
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

    public static func addChatIcon(_ color: NSColor) -> CGImage? {
        generateImage(NSMakeSize(22, 22), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: CGRect(origin: .zero, size: size))
            ctx.setBlendMode(.clear)
            ctx.setLineWidth(3)
            ctx.setLineCap(.round)
            let inset: CGFloat = 6
            ctx.move(to: CGPoint(x: size.width / 2, y: inset))
            ctx.addLine(to: CGPoint(x: size.width / 2, y: size.height - inset))
            ctx.move(to: CGPoint(x: inset, y: size.height / 2))
            ctx.addLine(to: CGPoint(x: size.width - inset, y: size.height / 2))
            ctx.strokePath()
        })
    }

    private static func presentMenu(_ signal: Signal<[ContextMenuItem], NoError>, event: NSEvent, view: LoomView) -> Disposable {
        (signal |> take(1) |> deliverOnMainQueue).start(next: { [weak view] items in
            guard let view, view.window != nil, !items.isEmpty else { return }
            let menu = ContextMenu()
            for item in items { menu.addItem(item) }
            AppMenu.show(menu: menu, event: event, for: view)
        })
    }

    private static func peerId(_ value: Value) -> PeerId? {
        Int64(value.text).map { PeerId($0) }
    }

    private static func isAdmin(_ community: TelegramCommunity?) -> Bool {
        community?.adminRights != nil || community?.flags.contains(.isCreator) == true
    }

    private static func canAdd(_ snapshot: Snapshot, context: any AccountContextProtocol) -> Bool {
        let limit: Int32 = context.appConfiguration.getGeneralValue("community_peers_limit", orElse: 100)
        return (snapshot.cachedData?.linkedPeers.count ?? 0) < Int(limit)
            && (isAdmin(snapshot.community) || snapshot.community?.defaultBannedRights?.flags.contains(.banManageLinkedPeers) != true)
    }

    private static func record(_ snapshot: Snapshot, context: any AccountContextProtocol, visibility: HiddenChatsVisibility, selected: PeerId?, layout: SplitViewState, foldersSidebar: Bool) -> Value {
        let hidden = visibility.hiddenPeerIds.subtracting(visibility.privatePeerIds ?? [])
        let chats = (snapshot.cachedData?.linkedPeers ?? []).compactMap { link -> Value? in
            guard !hidden.contains(link.peerId), let peer = snapshot.peers[link.peerId] else { return nil }
            return chatRecord(peer: peer, preview: snapshot.previews[link.peerId], context: context,
                              members: snapshot.memberCounts[link.peerId] ?? 0, readable: link.canViewHistory || peer.addressName != nil,
                              hidden: link.visible == false, canUnhide: visibility.privatePeerIds?.contains(link.peerId) == true)
        }
        return .record([
            "title": .string(snapshot.community?.title ?? ""), "ready": .bool(true), "items": .list(chats),
            "admin": .bool(isAdmin(snapshot.community)), "addAllowed": .bool(canAdd(snapshot, context: context)),
            "pending": .int(Int(snapshot.cachedData?.pendingRequests ?? 0)), "collapsed": .bool(snapshot.community?.collapsedInDialogs == true),
            "selected": .string(selected.map { String($0.toInt64()) } ?? ""), "frozen": .bool(context.isFrozen),
            "compact": .bool(layout == .minimisize), "foldersSidebar": .bool(foldersSidebar),
        ])
    }

    static func chatRecord(peer: EnginePeer, preview: CommunityViewLoomLibrary.Preview?, context: any AccountContextProtocol, members: Int32, readable: Bool, hidden: Bool, canUnhide: Bool = false) -> Value {
        let messages = preview?.messages ?? []
        let value = ChatListLoomLibrary.savedRecord(peer: peer._asPeer(), peerId: peer.id, messages: messages, renderedPeer: EngineRenderedPeer(peer: peer), pinned: false, muted: false, context: context)
        guard case var .record(row) = value else { return value }
        if case let .channel(channel) = peer, case .member = channel.participationStatus {
            row["joined"] = .bool(true)
        } else {
            row["joined"] = .bool(false)
        }
        if case let .user(user) = peer { row["bot"] = .bool(user.botInfo != nil) }
        let renderedPeer = peer._asPeer()
        row["forum"] = .bool(TelegramUtilsHooks.shared.peerIsForum(renderedPeer) && !renderedPeer.displayForumAsTabs(splitState: context.layout))
        row["readable"] = .bool(readable)
        row["hidden"] = .bool(hidden)
        row["canUnhide"] = .bool(canUnhide)
        row["members"] = .int(Int(members))
        row["hasPreview"] = .bool(!messages.isEmpty)
        row["timestamp"] = .int(Int(messages.map(\.timestamp).max() ?? 0))
        row["unread"] = .int(Int(preview?.readCounters.count ?? 0))
        row["markedUnread"] = .bool(preview?.readCounters.markedUnread == true)
        row["badgeMuted"] = .bool(preview?.readCounters.isMuted == true)
        return .record(row)
    }

    static func legacyChat(_ size: NSSize, context: any AccountContextProtocol, peer: EnginePeer, preview: CommunityViewLoomLibrary.Preview?, hidden: Bool) -> ChatListRowItem {
        let item = ChatListRowItem(size, context: context, stableId: .chatId(.chatList(peer.id), peer.id, -1), mode: .chat,
                                   messages: preview?.messages ?? [], readState: preview?.readCounters, renderedPeer: EngineRenderedPeer(peer: peer))
        item.communityHidden = hidden
        item.disableCommunityDropdown = true
        return item
    }

    private static func openChat<Context: AccountContextProtocol>(_ id: PeerId, messageId: MessageId?, context: Context) {
        let navigation = context.bindings.rootNavigation()
        if let modalAction = navigation.modalAction as? ChatListForwardAction, id == context.peerId {
            _ = Sender.forwardMessages(messageIds: modalAction.messages.map(\.id), context: context, peerId: id, replyId: nil, threadId: nil).start()
            _ = showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 1.0).start()
            modalAction.afterInvoke()
            navigation.removeModalAction()
        } else if let messageId, let chat = navigation.controller as? ChatController<Context>,
                  chat.chatInteraction.peerId == id, chat.mode == .history {
            chat.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
        } else {
            let animated = context.layout == .single
            AppActions.perform(.chatListNavigateToChat, context, (navigation, .peer(id), .init(messageId: messageId), nil, false, animated, animated ? .push : ViewControllerStyle.none, false))
        }
    }

    private static func searchPeers(context: any AccountContextProtocol, communityId: PeerId, scope: SearchScope) -> Signal<[EnginePeer], NoError> {
        guard !scope.tagged, scope.messageTags == nil else { return .single([]) }
        let query = scope.query.lowercased()
        let terms = [query] + query.transformKeyboard
        return context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: communityId))
            |> map { ($0 as? CachedCommunityData)?.linkedPeers.map(\.peerId) ?? [] }
            |> distinctUntilChanged
            |> mapToSignal { ids -> Signal<[EnginePeer], NoError> in
                guard !ids.isEmpty else { return .single([]) }
                return context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
                    |> map { peers in
                        ids.compactMap { peers[$0] ?? nil }.filter { peer in
                            let title = peer._asPeer().displayTitle.lowercased()
                            return query.isEmpty || terms.contains(where: { title.contains($0) })
                        }
                    }
            }
    }

    private struct SearchUpdate {
        let messages: CachedSearchMessages?
        let loading: Bool
    }

    private static func searchMessages(context: any AccountContextProtocol, communityId: PeerId, scope: SearchScope, page: Int, loadedPage: Int, previous: CachedSearchMessages?) -> Signal<SearchUpdate?, NoError> {
        guard !scope.query.isEmpty || scope.messageTags != nil else { return .single(nil) }
        if let previous, page <= loadedPage || previous.result.completed {
            return .single(SearchUpdate(messages: previous, loading: false))
        }
        let signal: Signal<(SearchMessagesResult, SearchMessagesState), NoError>
        if scope.searchesPublicPosts && scope.messageTags == nil {
            let hashtag = scope.query.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
            signal = context.engine.messages.searchHashtagPosts(hashtag: hashtag, state: previous?.state, limit: 100)
        } else {
            let location: SearchMessagesLocation
            if let peer = scope.peer, !scope.tagged || scope.filter == "thisChat" || scope.filter == "chats" {
                location = .peer(peerId: peer, fromId: nil, tags: scope.messageTags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
            } else {
                location = .general(scope: scope.messageSource.scope, groupId: nil, tags: scope.messageTags, minDate: nil, maxDate: nil, folderId: nil, communityId: scope.tagged ? nil : communityId)
            }
            signal = context.engine.messages.searchMessages(location: location, query: scope.query, state: previous?.state)
        }
        return .single(SearchUpdate(messages: previous, loading: true))
            |> then(signal |> delay(0.2, queue: prepareQueue) |> map { result, state in
                SearchUpdate(messages: CachedSearchMessages(result: result, state: state), loading: false)
            })
    }

    private static func searchRecord(_ items: [Value], loading: Bool, hasMore: Bool) -> Value {
        .record(["items": .list(items), "loading": .bool(loading), "hasMore": .bool(hasMore)])
    }

    private static func searchPeerRecord(_ peer: EnginePeer) -> Value {
        let id = String(peer.id.toInt64())
        return .record(["id": .string("peer-\(id)"), "peer": .string(id), "title": .string(peer._asPeer().displayTitle),
                        "avatar": .string(LoomPeerAvatars.name(peer.id))])
    }

    private static func searchMessageRecord(_ message: Message, context: any AccountContextProtocol) -> Value {
        let id = message.id
        let peer = message.peers[id.peerId]
        let rendered = EngineRenderedPeer(peerId: id.peerId, peers: peer.map { [id.peerId: EnginePeer($0)] } ?? [:], associatedMedia: [:])
        let value = ChatListLoomLibrary.savedRecord(peer: peer, peerId: id.peerId, messages: [message], renderedPeer: rendered, pinned: false, muted: false, context: context)
        guard case var .record(row) = value else { return value }
        row["id"] = .string("message-\(id.peerId.toInt64())-\(id.namespace)-\(id.id)")
        row["peer"] = .string(String(id.peerId.toInt64()))
        row["message"] = .int(Int(id.id))
        row["namespace"] = .int(Int(id.namespace))
        if let thread = message.threadId, let peer, TelegramUtilsHooks.shared.peerIsForum(peer) {
            row["thread"] = .string(String(thread))
        } else {
            row["thread"] = .null
        }
        return .record(row)
    }
}
