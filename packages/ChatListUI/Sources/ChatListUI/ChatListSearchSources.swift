import Foundation
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import LoomAppKit; import FoundationUtils
import LoomCore
import HiddenChats
import ChatHistoryModel

struct SearchRawOutput {
    var payload: ChatListSearchPayload
    var loading = false
    var clearsLocation = false
    var messageState: SearchMessagesState? = nil
    var messageResult: SearchMessagesResult? = nil
}

struct ChatListSearchPayloadBuilder {
    let target: SearchControllerTarget
    let accountPeerId: PeerId
    var allPeers: [Peer] = []
    var peersById: [Int64: Peer] = [:]
    var renderedPeersById: [Int64: RenderedPeer] = [:]
    var messagesByKey: [String: ChatListSearchMessageRef] = [:]
    var adsById: [String: AdPeer] = [:]
    var topicsByKey: [String: EngineChatList.Item] = [:]

    init(target: SearchControllerTarget, accountPeerId: PeerId) {
        self.target = target
        self.accountPeerId = accountPeerId
    }

    mutating func record(_ peer: Peer, rendered: RenderedPeer? = nil) {
        allPeers.append(peer)
        peersById[peer.id.toInt64()] = peer
        guard let rendered else { return }
        renderedPeersById[rendered.peerId.toInt64()] = rendered
        if let main = rendered.chatOrMonoforumMainPeer, main.id != peer.id {
            allPeers.append(main)
        }
    }

    mutating func plain(_ peer: Peer, subscribers: Int? = nil, storyStats: PeerStoryStats? = nil, rendered: RenderedPeer? = nil) -> Value {
        record(peer, rendered: rendered ?? RenderedPeer(peer: peer))
        return ChatListSearchRaw.peer(peer, storyStats: storyStats, subscribers: subscribers)
    }

    mutating func topics(_ items: [EngineChatList.Item]) -> Value {
        .list(items.map { item in
            topicsByKey["topic." + ChatListSearchRaw.topicId(item.index)] = item
            if let peer = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer() { allPeers.append(peer) }
            return ChatListSearchRaw.topic(item)
        })
    }

    mutating func messages(_ result: SearchMessagesResult, threadInfo: [MessageId: MessageHistoryThreadData], collect: Int = .max) -> Value {
        for message in result.messages.prefix(collect) {
            let (renderedPeer, _) = searchMessagePeer(message, target: target, accountPeerId: accountPeerId)
            if let peer = EngineRenderedPeer(renderedPeer).chatMainPeer?._asPeer() { allPeers.append(peer) }
            if let sender = ChatListMessageSender.resolve(message), sender.importedSignature == nil {
                allPeers.append(sender.peer)
            }
        }
        return .list(result.messages.map { message in
            let info = threadInfo[message.id]
            let readState = result.readStates[message.id.peerId]
            let key = ChatListSearchRaw.messageKey(message.id)
            messagesByKey[key] = ChatListSearchMessageRef(message: message, readState: readState, threadInfo: info)
            return ChatListSearchRaw.message(message, key: key, hasThreadInfo: info != nil, readState: readState, threadInfo: info)
        })
    }

    func output(_ fields: [String: Value], loading: Bool = false, clearsLocation: Bool = false, storyState: StoryListContext.State? = nil, cachedHashtag: CachedSearchMessages? = nil, recentAppIds: Set<Int64> = [], messageState: SearchMessagesState? = nil, messageResult: SearchMessagesResult? = nil) -> SearchRawOutput {
        let payload = ChatListSearchPayload(raw: .record(LoomRecord(fields)), allPeers: allPeers, peersById: peersById, renderedPeersById: renderedPeersById, messagesByKey: messagesByKey, adsById: adsById, topicsByKey: topicsByKey, storyState: storyState, cachedHashtag: cachedHashtag, recentAppIds: recentAppIds)
        return SearchRawOutput(payload: payload, loading: loading, clearsLocation: clearsLocation, messageState: messageState, messageResult: messageResult)
    }
}

private struct ActiveLocal {
    var accountPeer: Peer? = nil
    var inLinkPeer: Peer? = nil
    var localPeers: [RenderedPeer] = []
    var localUnread: [PeerId: UnreadSearchBadge] = [:]
    var localStories: [PeerId: PeerStoryStats?] = [:]
    var topics: [EngineChatList.Item] = []
    var communityPeers: [EnginePeer] = []
    var savedPeers: [EnginePeer] = []
    var savedIsSelf = false
}

private struct ActiveRemote {
    var local: [FoundPeer] = []
    var remote: [FoundPeer] = []
    var ads: [AdPeer] = []
    var unread: [PeerId: UnreadSearchBadge] = [:]
    var loading = false
}

private struct ActiveMessages {
    var result: SearchMessagesResult? = nil
    var state: SearchMessagesState? = nil
    var threadInfo: [MessageId: MessageHistoryThreadData] = [:]
    var loading = false
}

private func cleanHashtag(_ text: String) -> String {
    text.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
}

struct ChatListSearchSources {
    let context: any AccountContextProtocol
    let target: SearchControllerTarget
    let options: AppSearchOptions
    let communityId: PeerId?
    let pages: Signal<SearchMessagesCache?, NoError>
    let stories: Signal<StoryListContext.State?, NoError>
    let completePage: (Int) -> Void

    private var engine: TelegramEngine { context.engine }
    private var builder: ChatListSearchPayloadBuilder { ChatListSearchPayloadBuilder(target: target, accountPeerId: context.peerId) }
    private var accountPeerId: Value { .string(String(context.peerId.toInt64())) }

    func raw(_ input: ChatListSearchInput) -> Signal<SearchRawOutput, NoError> {
        let scope = input.scope
        let tags = scope.tags ?? SearchTags(messageTags: nil, peerTag: nil)
        let query = scope.query
        if case let .forum(peerId) = target, let icon = input.forumIcon {
            return forumTopics(peerId: peerId, query: query, iconId: icon)
        }
        if !query.isEmpty || !tags.isEmpty, tags.listType != .globalPosts {
            return active(scope, tags: tags)
        }
        if query.isEmpty, let listType = tags.listType, listType != .globalPosts {
            return directory(listType, query: query)
        }
        if tags.listType == .globalPosts {
            return globalPosts(scope, tags: tags)
        }
        if options.contains(.chats), case .common(.root) = target {
            return recent()
        }
        return emptyTarget()
    }

    private func paged(_ scope: SearchScope, _ make: @escaping (SearchMessagesState?) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError>) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError> {
        let completePage = self.completePage
        return pages |> mapToSignal { cache in
            let cached = cache?.scope == scope ? cache?.messages : nil
            var signal = make(cached?.state)
            if cache?.scope == scope, let request = cache?.pageRequest {
                signal = signal |> afterCompleted { completePage(request) }
            }
            if let cached {
                signal = .single((cached.result, cached.state)) |> then(signal)
            }
            return signal
        }
    }

    private func forumTopics(peerId: PeerId, query: String, iconId: Int64) -> Signal<SearchRawOutput, NoError> {
        let loading = SearchRawOutput(payload: ChatListSearchPayload(raw: .record(LoomRecord(["mode": .string("forumTopicsByIcon"), "target": .string("forum"), "topics": .list([]), "loading": .bool(options.contains(.chats))]))), loading: options.contains(.chats))
        guard options.contains(.chats) else { return .single(loading) }
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let builder = self.builder
        return .single(loading) |> then(engine.messages.searchForumTopics(peerId: peerId, query: clean.isEmpty ? nil : clean, iconEmojiId: iconId) |> map { topics in
            var b = builder
            let raw = b.topics(topics)
            return b.output(["mode": .string("forumTopicsByIcon"), "target": .string("forum"), "query": .string(query), "topics": raw, "loading": .bool(false)])
        })
    }

    private func communityPeers(_ peerId: PeerId) -> Signal<[EnginePeer], NoError> {
        let engine = self.engine
        return engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
        |> map { ($0 as? CachedCommunityData)?.linkedPeers.map(\.peerId) ?? [] }
        |> distinctUntilChanged
        |> mapToSignal { ids -> Signal<[EnginePeer], NoError> in
            guard !ids.isEmpty else { return .single([]) }
            return engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
            |> map { peerMap in ids.compactMap { peerMap[$0] ?? nil } }
        }
    }

    private func forumThreadInfo(_ result: SearchMessagesResult) -> Signal<[MessageId: MessageHistoryThreadData], NoError> {
        guard case let .forum(peerId) = target else { return .single(result.threadInfo) }
        let missing = result.messages.filter { $0.id.peerId == peerId && result.threadInfo[$0.id] == nil && $0.threadId != nil }
        let threadIds = Set(missing.compactMap(\.threadId))
        guard !threadIds.isEmpty else { return .single(result.threadInfo) }
        let lookups = threadIds.map { threadId in
            engine.data.get(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: peerId, threadId: threadId)) |> map { (threadId, $0) }
        }
        return combineLatest(lookups) |> map { pairs in
            var threadInfo = result.threadInfo
            let byThread = Dictionary(pairs.compactMap { id, data in data.map { (id, $0) } }, uniquingKeysWith: { first, _ in first })
            for message in missing {
                if let threadId = message.threadId, let data = byThread[threadId] { threadInfo[message.id] = data }
            }
            return threadInfo
        }
    }

    private func active(_ scope: SearchScope, tags: SearchTags) -> Signal<SearchRawOutput, NoError> {
        let context = self.context
        let engine = self.engine
        let target = self.target
        let options = self.options
        let query = scope.query
        let isHashtag = query.hasPrefix("#") || query.hasPrefix("$")

        var local: Signal<ActiveLocal, NoError> = .single(ActiveLocal())
        var remote: Signal<ActiveRemote, NoError> = .single(ActiveRemote())
        let location: SearchMessagesLocation
        switch target {
        case let .common(groupId):
            if !isHashtag, options.contains(.chats), tags.isEmpty {
                let inLink: Signal<Peer?, NoError>
                if groupId == .root, let link = AppActions.perform(.chatListInApp, context, (query, nil)) ?? nil {
                    inLink = HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in
                        AppActions.perform(.chatResolveUsername, link.context, link.username) ?? .single(nil)
                    }
                } else { inLink = .single(nil) }
                let terms = ([query.lowercased()] + query.transformKeyboard).uniqueElements
                let matches = combineLatest(terms.map { engine.contacts.searchLocalPeers(query: $0) }) |> map { $0.joined().map(RenderedPeer.init) }
                let peers = (groupId == .root ? matches : (matches |> mapToSignal { engine.searchPeersInGroup($0, group: groupId) }))
                |> mapToSignal { peers in
                    engine.searchUnreadBadges(peers.map { ($0.peerId, $0.peer) }, requiresMembership: false) |> map { (peers, $0) }
                }
                |> mapToSignal { peers, unread in
                    engine.data.subscribe(EngineDataMap(peers.map(\.peerId).map(TelegramEngine.EngineData.Item.Peer.StoryStats.init(id:)))) |> map { (peers, unread, $0) }
                }
                local = combineLatest(peers, engine.searchLoadedPeer(context.peerId), inLink) |> map { peers, accountPeer, inLinkPeer in
                    ActiveLocal(accountPeer: groupId == .root ? accountPeer : nil, inLinkPeer: inLinkPeer, localPeers: peers.0, localUnread: peers.1, localStories: peers.2)
                }
            }
            if groupId != .root {
                location = .general(scope: .everywhere, groupId: groupId, tags: tags.messageTags, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
            } else {
                location = tags.location(.allChats, communityId: communityId)
                if tags.isEmpty, !isHashtag, options.contains(.chats), tags.listType != .bots {
                    let ads: Signal<[AdPeer], NoError> = query.length >= 4 ? engine.peers.searchAdPeers(query: query) : .single([])
                    let found = HiddenChatsEntry.shared.cleared(for: query)
                    |> mapToSignal { _ in combineLatest(engine.contacts.searchRemotePeers(query: query, scope: tags.scope(.allChats)), ads) }
                    |> delay(0.2, queue: prepareQueue)
                    |> mapToSignal { founds, ads in
                        engine.searchUnreadBadges((founds.0 + founds.1).map { ($0.peer.id, $0.peer._asPeer()) }, requiresMembership: true) |> map { unread in
                            ActiveRemote(local: founds.0, remote: founds.1, ads: ads, unread: unread)
                        }
                    }
                    remote = .single(ActiveRemote(loading: true)) |> then(found)
                }
            }
        case let .savedMessages(parentPeerId):
            let isSelf = parentPeerId == context.peerId
            let peers: Signal<[EnginePeer], NoError> = isSelf
                ? engine.messages.searchLocalSavedMessagesPeers(peerId: parentPeerId, query: query, indexNameMapping: [:])
                : engine.searchChatListItems(.savedMessagesChats(peerId: parentPeerId), loaded: false) |> map { $0.compactMap(\.renderedPeer.peer) }
            local = peers |> map { ActiveLocal(savedPeers: $0, savedIsSelf: isSelf) }
            location = .peer(peerId: parentPeerId, fromId: nil, tags: tags.messageTags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
        case let .forum(peerId):
            location = .peer(peerId: peerId, fromId: nil, tags: tags.messageTags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
            local = engine.searchChatListItems(.forum(peerId: peerId), loaded: true) |> map { ActiveLocal(topics: $0) }
        case let .community(peerId):
            location = tags.location(.allChats, communityId: peerId)
            local = communityPeers(peerId) |> map { ActiveLocal(communityPeers: $0) }
        }

        var messages: Signal<ActiveMessages, NoError> = .single(ActiveMessages())
        if options.contains(.messages) {
            let source = scope.messagesSource
            let found = paged(scope) { state in
                if tags.publicPosts {
                    return engine.messages.searchHashtagPosts(hashtag: cleanHashtag(tags.text ?? query), state: state, limit: 100) |> delay(0.2, queue: prepareQueue)
                }
                return engine.messages.searchMessages(location: location.withUpdatedSouce(source), query: tags.text ?? query, state: state) |> delay(0.2, queue: prepareQueue)
            }
            |> mapToSignal { result, state in
                forumThreadInfo(result) |> map { ActiveMessages(result: result, state: state, threadInfo: $0) }
            }
            messages = .single(ActiveMessages(loading: true)) |> then(HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in found })
        }

        var hashtag: Signal<(SearchMessagesResult?, CachedSearchMessages?), NoError> = .single((nil, nil))
        if tags.isEmpty, isHashtag {
            hashtag = .single((nil, nil)) |> then(engine.messages.searchHashtagPosts(hashtag: cleanHashtag(query), state: nil, limit: 100)
            |> map { (Optional($0.0), Optional(CachedSearchMessages(result: $0.0, state: $0.1))) }
            |> delay(0.2, queue: .mainQueue()))
        }

        let builder = self.builder
        let accountPeerId = self.accountPeerId
        return combineLatest(queue: prepareQueue, local, remote, messages, stories, hashtag) |> map { local, remote, messages, storyState, hashtag in
            var b = builder
            if let peer = local.accountPeer { b.record(peer) }
            if let peer = local.inLinkPeer { b.record(peer, rendered: RenderedPeer(peer: peer)) }
            let localPeers: [Value] = local.localPeers.compactMap { rendered in
                guard let peer = rendered.peer, let chatMain = rendered.chatMainPeer else { return nil }
                b.record(peer, rendered: rendered)
                return ChatListSearchRaw.peer(peer, peerId: rendered.peerId, titlePeer: rendered.chatOrMonoforumMainPeer, isSecret: rendered.peers[rendered.peerId] is TelegramSecretChat, unread: local.localUnread[rendered.peerId] ?? .none, storyStats: local.localStories[chatMain.id] ?? nil)
            }
            let remoteLocal: [Value] = remote.local.map { found in
                let peer = found.peer._asPeer()
                b.record(peer, rendered: RenderedPeer(found))
                return ChatListSearchRaw.peer(peer, unread: remote.unread[found.peer.id] ?? .none)
            }
            let ads: [Value] = remote.ads.map { ad in
                let peer = ad.peer._asPeer()
                let adId = ad.opaqueId.base64EncodedString()
                b.adsById[adId] = ad
                b.record(peer)
                return ChatListSearchRaw.peer(peer, adId: adId)
            }
            let remoteGlobal: [Value] = remote.remote.map { found in
                let peer = found.peer._asPeer()
                b.record(peer)
                return ChatListSearchRaw.peer(peer, unread: remote.unread[found.peer.id] ?? .none, subscribers: found.subscribers.map(Int.init))
            }
            let topics = b.topics(local.topics)
            let community: [Value] = local.communityPeers.map { b.plain($0._asPeer()) }
            let saved: [Value] = local.savedPeers.map { b.plain($0._asPeer()) }
            let found: Value = messages.result.map { b.messages($0, threadInfo: target.isForum ? messages.threadInfo : $0.threadInfo) } ?? .list([])
            let hashtagMessages: Value = hashtag.0.map { b.messages($0, threadInfo: $0.threadInfo, collect: 3) } ?? .list([])
            var stories: Value = .null
            if let storyState, !storyState.items.isEmpty {
                let storyPeers = storyState.items.prefix(3).compactMap { $0.peer?._asPeer() }
                b.allPeers.append(contentsOf: storyPeers)
                stories = .record(LoomRecord(["total": .int(Int(storyState.totalCount)), "avatars": .list(storyPeers.map { .string(LoomPeerAvatars.name($0.id)) })]))
            }
            let loading = remote.loading || messages.loading
            var fields: [String: Value] = [
                "mode": .string("active"),
                "target": .string(ChatListSearchRaw.targetName(target)),
                "query": .string(query),
                "listType": .string(ChatListSearchRaw.listTypeName(tags.listType)),
                "publicPosts": .bool(tags.publicPosts),
                "myMessages": .bool(tags.myMessages),
                "messagesSource": .string(scope.messagesSource.id),
                "includeChats": .bool(options.contains(.chats)),
                "hasTags": .bool(!tags.isEmpty),
                "accountPeerId": accountPeerId,
                "localPeers": .list(localPeers),
                "remoteLocalPeers": .list(remoteLocal),
                "remoteGlobalPeers": .list(remoteGlobal),
                "adPeers": .list(ads),
                "topics": topics,
                "communityPeers": .list(community),
                "savedPeers": .list(saved),
                "savedIsSelf": .bool(local.savedIsSelf),
                "messages": found,
                "hashtagMessages": hashtagMessages,
                "hashtagTotalCount": .int(Int(hashtag.0?.totalCount ?? 0)),
                "hasCachedHashtag": .bool(hashtag.1 != nil),
                "stories": stories,
                "loading": .bool(loading),
            ]
            if let peer = local.accountPeer { fields["accountPeer"] = ChatListSearchRaw.peer(peer) }
            if let peer = local.inLinkPeer { fields["inLinkPeer"] = ChatListSearchRaw.peer(peer) }
            return b.output(fields, loading: loading, storyState: storyState, cachedHashtag: hashtag.1, messageState: messages.state, messageResult: messages.result)
        }
    }

    private func directory(_ listType: SearchTags.ListType, query: String) -> Signal<SearchRawOutput, NoError> {
        let engine = self.engine
        let builder = self.builder
        let accountPeerId = self.accountPeerId
        func peers(_ ids: [PeerId]) -> Signal<([PeerId], [PeerId: EnginePeer?]), NoError> {
            engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map { (ids, $0) }
        }
        switch listType {
        case .bots:
            let recommended = engine.peers.recommendedAppPeerIds() |> mapToSignal { ids in ids.map(peers) ?? .single(([], [:])) }
            return combineLatest(queue: prepareQueue, engine.peers.recentApps() |> mapToSignal(peers), recommended) |> map { recent, recommended in
                var b = builder
                var recentAppIds = Set<Int64>()
                func bots(_ list: ([PeerId], [PeerId: EnginePeer?]), recent: Bool) -> Value {
                    .list(list.0.compactMap { id in
                        guard let peer = (list.1[id] ?? nil)?._asPeer() as? TelegramUser else { return nil }
                        if recent { recentAppIds.insert(peer.id.toInt64()) }
                        return b.plain(peer, subscribers: peer.subscriberCount.map(Int.init))
                    })
                }
                let fields: [String: Value] = ["mode": .string("directoryBots"), "target": .string("common"), "query": .string(query), "accountPeerId": accountPeerId, "recentBots": bots(recent, recent: true), "recommendedBots": bots(recommended, recent: false)]
                return b.output(fields, clearsLocation: true, recentAppIds: recentAppIds)
            }
        case .channels:
            let recommended = engine.peers.recommendedChannels(peerId: nil) |> map { $0?.channels.map { FoundPeer(peer: $0.peer, subscribers: $0.subscribers) } ?? [] }
            let joined = engine.messages.getAllLocalChannels(count: 100) |> mapToSignal { ids in
                engine.data.subscribe(
                    EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))),
                    EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.ParticipantCount.init(id:))),
                    EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.StoryStats.init(id:)))
                ) |> map { (ids, $0) }
            }
            return combineLatest(queue: prepareQueue, recommended, joined) |> map { recommended, joined in
                var b = builder
                let local: [Value] = joined.0.compactMap { id in
                    guard let peer = (joined.1.0[id] ?? nil)?._asPeer() else { return nil }
                    return b.plain(peer, subscribers: joined.1.1[id] ?? 0, storyStats: joined.1.2[id] ?? nil)
                }
                let others: [Value] = recommended.map { b.plain($0.peer._asPeer(), subscribers: $0.subscribers.map(Int.init), rendered: RenderedPeer($0)) }
                let fields: [String: Value] = ["mode": .string("directoryChannels"), "target": .string("common"), "query": .string(query), "accountPeerId": accountPeerId, "localChannels": .list(local), "recommendedChannels": .list(others)]
                return b.output(fields, clearsLocation: true)
            }
        case .globalPosts:
            return .single(SearchRawOutput(payload: ChatListSearchPayload(raw: .record(LoomRecord(["mode": .string("empty")]))), clearsLocation: true))
        }
    }

    private func globalPosts(_ scope: SearchScope, tags: SearchTags) -> Signal<SearchRawOutput, NoError> {
        let query = scope.query
        let approval = scope.approvedGlobalPostQuery
        if query.isEmpty || approval?.query != query {
            let isPremium = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId)) |> map { $0?._asPeer().isPremium ?? false }
            return combineLatest(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.GlobalPostSearchState()), isPremium) |> map { postState, isPremium in
                let raw = Value.record(LoomRecord(["mode": .string("globalPosts"), "target": .string("common"), "query": .string(query), "approvedGlobalPosts": .bool(false), "isPremium": .bool(isPremium), "postState": ChatListSearchRaw.postState(postState)]))
                let unlock = postState.flatMap { $0.remainingFreeSearches <= 0 ? $0.unlockTimestamp : nil }
                return SearchRawOutput(payload: ChatListSearchPayload(raw: raw, postState: postState, unlockTimestamp: unlock))
            }
        }
        let engine = self.engine
        let target = self.target
        let builder = self.builder
        let completePage = self.completePage
        let location = tags.location(.allChats, allowPaidStars: approval?.price?.value, communityId: communityId)
        return pages |> mapToSignal { cache in
            let cached = cache?.scope == scope ? cache?.messages : nil
            var signal = engine.messages.searchMessages(location: location, query: query, state: cached?.state)
            if cache?.scope == scope, let request = cache?.pageRequest {
                signal = signal |> afterCompleted { completePage(request) }
            }
            if let cached {
                signal = .single((cached.result, cached.state)) |> then(signal)
            }
            let result: Signal<SearchRawOutput, NoError> = signal |> map { result, next in
                var b = builder
                let messages = b.messages(result, threadInfo: result.threadInfo)
                return b.output(["mode": .string("globalPosts"), "target": .string(ChatListSearchRaw.targetName(target)), "query": .string(query), "approvedGlobalPosts": .bool(true), "messages": messages, "loading": .bool(false)], messageState: next, messageResult: result)
            }
            guard cached == nil else { return result }
            let loading = Value.record(LoomRecord(["mode": .string("globalPosts"), "query": .string(query), "approvedGlobalPosts": .bool(true), "loading": .bool(true)]))
            return .single(SearchRawOutput(payload: ChatListSearchPayload(raw: loading), loading: true)) |> then(result |> delay(0.2, queue: prepareQueue))
        }
    }

    private func recent() -> Signal<SearchRawOutput, NoError> {
        let context = self.context
        let engine = self.engine
        let recently = engine.peers.recentlySearchedPeers()
        |> mapToSignal { engine.searchPeerViews($0.map(\.peer.peerId)) }
        |> map { views in views.filter { !((peerViewMainPeer($0) as? TelegramGroup)?.migrationReference != nil) } }
        |> mapToSignal { views in
            engine.searchUnreadBadges(views) |> mapToSignal { unread in
                engine.data.subscribe(EngineDataMap(views.map(\.peerId).map(TelegramEngine.EngineData.Item.Peer.StoryStats.init(id:)))) |> map { (views, unread, $0) }
            }
        }
        |> deliverOnPrepareQueue
        let top = engine.peers.recentPeers()
        |> mapToSignal { recent -> Signal<([Peer], [PeerId: UnreadSearchBadge], [PeerId: Bool]), NoError> in
            guard case let .peers(peers) = recent else { return .single(([], [:], [:])) }
            return engine.searchPeerViews(peers.map(\.id)) |> mapToSignal { views in
                engine.searchUnreadBadges(views) |> map { unread in
                    var result: [Peer] = []
                    var online: [PeerId: Bool] = [:]
                    let timestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
                    for view in views {
                        guard let peer = peerViewMainPeer(view) else { continue }
                        var isActive = false
                        if let presence = view.peerPresences[peer.id] as? TelegramUserPresence {
                            (_, isActive, _) = userPresenceText(presence, timeDifference: context.timeDifference, relativeTo: timestamp)
                        }
                        online[peer.id] = isActive
                        result.append(peer)
                    }
                    return (result, unread, online)
                }
            }
        }
        |> deliverOnPrepareQueue
        let builder = self.builder
        let accountPeerId = self.accountPeerId
        return combineLatest(queue: prepareQueue, engine.searchLoadedPeer(context.peerId), top, recently) |> map { selfPeer, top, recent in
            var b = builder
            b.record(selfPeer)
            b.allPeers.append(contentsOf: top.0.prefix(15))
            let topPeers: [Value] = top.0.map { peer in
                b.peersById[peer.id.toInt64()] = peer
                return ChatListSearchRaw.peer(peer, unread: top.1[peer.id] ?? .none, online: top.2[peer.id] == true, includeCompactTitle: true)
            }
            let recentPeers: [Value] = recent.0.compactMap { view in
                guard peerViewMainPeer(view) != nil else { return nil }
                let rendered = RenderedPeer(peerId: view.peerId, peers: .init(view.peers), associatedMedia: view.media)
                guard let peer = rendered.peer else { return nil }
                b.record(peer, rendered: rendered)
                let result = stringStatus(for: view, context: context, theme: PeerStatusStringTheme(titleFont: .medium(.title)))
                let status = result.status
                let color = status.isEmpty ? nil : result.statusColor
                return ChatListSearchRaw.peer(peer, peerId: rendered.peerId, titlePeer: rendered.chatOrMonoforumMainPeer, isSecret: view.peers[view.peerId] is TelegramSecretChat, unread: recent.1[view.peerId] ?? .none, storyStats: recent.2[view.peerId] ?? nil, status: status, statusColor: color.map(ChatListLoomRows.hex))
            }
            let fields: [String: Value] = ["mode": .string("recent"), "target": .string("common"), "query": .string(""), "accountPeerId": accountPeerId, "accountPeer": ChatListSearchRaw.peer(selfPeer), "topPeers": .list(topPeers), "recentPeers": .list(recentPeers)]
            var output = b.output(fields, clearsLocation: true)
            output.payload.topPeers = (selfPeer: selfPeer, peers: top.0, unread: top.1, online: top.2)
            output.payload.isRecentMode = true
            return output
        }
    }

    private func emptyTarget() -> Signal<SearchRawOutput, NoError> {
        let builder = self.builder
        let accountPeerId = self.accountPeerId
        switch target {
        case let .forum(peerId):
            return engine.searchChatListItems(.forum(peerId: peerId), loaded: true) |> map { items in
                var b = builder
                let topics = b.topics(items)
                return b.output(["mode": .string("emptyTarget"), "target": .string("forum"), "topics": topics], clearsLocation: true)
            }
        case let .community(peerId):
            return communityPeers(peerId) |> map { peers in
                var b = builder
                let raw: [Value] = peers.map { b.plain($0._asPeer()) }
                return b.output(["mode": .string("emptyTarget"), "target": .string("community"), "accountPeerId": accountPeerId, "communityPeers": .list(raw)], clearsLocation: true)
            }
        default:
            return .single(SearchRawOutput(payload: ChatListSearchPayload(raw: .record(LoomRecord(["mode": .string("empty")]))), clearsLocation: true))
        }
    }
}
