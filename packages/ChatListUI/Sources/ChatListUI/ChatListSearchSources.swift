import ChatModeTypes
import Foundation
import InputDataUI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramContext
import TelegramUtils
import PlatformServices; import FoundationUtils
import LoomCore
import HiddenChats
import ChatHistoryModel

struct SearchRawOutput {
    var payload: ChatListSearchPayload
    var loading = false, clearsLocation = false
    var messageState: SearchMessagesState? = nil
    var messageResult: SearchMessagesResult? = nil
}

private extension ChatListSearchPayload {
    mutating func record(_ peer: EngineRawPeer, rendered: EngineRenderedPeer? = nil) {
        allPeers.append(peer)
        peersById[peer.id.toInt64()] = peer
        guard let rendered else { return }
        renderedPeersById[rendered.peerId.toInt64()] = rendered
        if let main = rendered.chatOrMonoforumMainPeer?._asPeer(), main.id != peer.id { allPeers.append(main) }
    }

    mutating func plain(_ peer: EngineRawPeer, subscribers: Int? = nil, storyStats: EnginePeerStoryStats? = nil, rendered: EngineRenderedPeer? = nil) -> Value {
        record(peer, rendered: rendered ?? EngineRenderedPeer(peer: EnginePeer(peer)))
        return ChatListSearchRaw.peer(peer, storyStats: storyStats, subscribers: subscribers)
    }

    mutating func topics(_ items: [EngineChatList.Item]) -> Value {
        .list(items.map { item in
            topicsByKey["topic." + ChatListSearchRaw.topicId(item.index)] = item
            if let peer = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer() { allPeers.append(peer) }
            return ChatListSearchRaw.topic(item)
        })
    }

    mutating func messages(_ result: SearchMessagesResult, target: SearchControllerTarget, accountPeerId: EnginePeer.Id, threadInfo: [EngineMessage.Id: MessageHistoryThreadData], collect: Int = .max) -> Value {
        for message in result.messages.prefix(collect) {
            let (renderedPeer, _) = searchMessagePeer(message, target: target, accountPeerId: accountPeerId)
            if let peer = renderedPeer.chatMainPeer?._asPeer() { allPeers.append(peer) }
            if let sender = ChatListMessageSender.resolve(message), sender.importedSignature == nil { allPeers.append(sender.peer) }
        }
        return .list(result.messages.map { message in
            let info = threadInfo[message.id]
            let readState = result.readStates[message.id.peerId].map { EnginePeerReadCounters(state: $0, isMuted: false) }
            let key = ChatListSearchRaw.messageKey(message.id)
            messagesByKey[key] = ChatListSearchMessageRef(message: message, readState: readState, threadInfo: info)
            return ChatListSearchRaw.message(message, key: key, hasThreadInfo: info != nil, readState: readState, threadInfo: info)
        })
    }

    mutating func output(_ fields: [String: Value], loading: Bool = false, clearsLocation: Bool = false, messageState: SearchMessagesState? = nil, messageResult: SearchMessagesResult? = nil) -> SearchRawOutput {
        raw = .record(LoomRecord(fields))
        return SearchRawOutput(payload: self, loading: loading, clearsLocation: clearsLocation, messageState: messageState, messageResult: messageResult)
    }
}

private struct ActiveLocal {
    var accountPeer: EngineRawPeer?, inLinkPeer: EngineRawPeer?
    var localPeers: [EngineRenderedPeer] = []
    var localUnread: [EnginePeer.Id: UnreadSearchBadge] = [:]
    var localStories: [EnginePeer.Id: EnginePeerStoryStats?] = [:]
    var topics: [EngineChatList.Item] = []
    var communityPeers: [EnginePeer] = [], savedPeers: [EnginePeer] = []
    var savedIsSelf = false
}

private struct ActiveRemote {
    var local: [FoundPeer] = [], remote: [FoundPeer] = []
    var ads: [AdPeer] = []
    var unread: [EnginePeer.Id: UnreadSearchBadge] = [:]
    var loading = false
}

private struct ActiveMessages {
    var result: SearchMessagesResult? = nil
    var state: SearchMessagesState? = nil
    var threadInfo: [EngineMessage.Id: MessageHistoryThreadData] = [:]
    var loading = false
}

func cleanHashtag(_ text: String) -> String {
    text.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
}

struct ChatListSearchSources {
    let context: any AccountContextProtocol
    let target: SearchControllerTarget
    let options: AppSearchOptions
    let communityId: EnginePeer.Id?
    let pages: Signal<SearchMessagesCache?, NoError>
    let stories: Signal<StoryListContext.State?, NoError>
    let completePage: (Int) -> Void

    private var engine: TelegramEngine { context.engine }

    func raw(_ input: ChatListSearchInput, onStage: Signal<Bool, NoError>) -> Signal<(SearchRawOutput, SearchPage, ChatListSearchInput), NoError> {
        let page = SearchPage(input.scope, target: target, options: options, forumIcon: input.forumIcon)
        let results = rows(input, on: page) |> map { ($0, page, input) }
        guard page == .recent || page == .channels || page == .bots else { return results }
        return onStage |> mapToSignal { $0 ? results : .complete() }
    }

    private func rows(_ input: ChatListSearchInput, on page: SearchPage) -> Signal<SearchRawOutput, NoError> {
        let scope = input.scope
        let tags = scope.tags ?? SearchTags(messageTags: nil, peerTag: nil)
        switch page {
        case .results: return active(scope, tags: tags)
        case .recent: return recent()
        case .bots: return bots()
        case .channels: return channels()
        case .posts: return globalPosts(scope, tags: tags)
        case .topics: return forumTopics(query: scope.query, iconId: input.forumIcon)
        case .target, .nothing: return emptyTarget()
        }
    }

    private func forumTopics(query: String, iconId: Int64?) -> Signal<SearchRawOutput, NoError> {
        let loading = SearchRawOutput(payload: ChatListSearchPayload(raw: .record(LoomRecord(["target": .string("forum"), "topics": .list([]), "loading": .bool(options.contains(.chats))]))), loading: options.contains(.chats))
        guard options.contains(.chats), case let .forum(peerId) = target, let iconId else { return .single(loading) }
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return .single(loading) |> then(engine.messages.searchForumTopics(peerId: peerId, query: clean.isEmpty ? nil : clean, iconEmojiId: iconId) |> map { topics in
            var b = ChatListSearchPayload(raw: .null)
            let raw = b.topics(topics)
            return b.output(["target": .string("forum"), "query": .string(query), "topics": raw, "loading": .bool(false)])
        })
    }

    private func communityPeers(_ peerId: EnginePeer.Id) -> Signal<[EnginePeer], NoError> {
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

    private func forumThreadInfo(_ result: SearchMessagesResult) -> Signal<[EngineMessage.Id: MessageHistoryThreadData], NoError> {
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
        let context = self.context, engine = self.engine, target = self.target, options = self.options, query = scope.query
        let isHashtag = query.hasPrefix("#") || query.hasPrefix("$")

        var local: Signal<ActiveLocal, NoError> = .single(ActiveLocal())
        var remote: Signal<ActiveRemote, NoError> = .single(ActiveRemote())
        let location: SearchMessagesLocation
        switch target {
        case let .common(groupId):
            if !isHashtag, options.contains(.chats), tags.isEmpty {
                let inLink: Signal<EngineRawPeer?, NoError>
                if groupId == .root, let link = context.username(inLink: query) {
                    inLink = HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in
                        resolveUsername(username: link.username, context: context)
                    }
                } else { inLink = .single(nil) }
                let matches = combineLatest(query.typedSpellings.map { engine.contacts.searchLocalPeers(query: $0) }) |> map { Array($0.joined()) }
                let peers = (groupId == .root ? matches : (matches |> mapToSignal { engine.searchPeersInGroup($0, group: groupId) }))
                |> mapToSignal { peers in
                    engine.searchUnreadBadges(peers.map { ($0.peerId, $0.peer?._asPeer()) }, requiresMembership: false) |> map { (peers, $0) }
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
            let text = tags.text ?? query, search = location.withUpdatedSouce(scope.messagesSource)
            let found = pages |> mapToSignal { [completePage] cache -> Signal<ActiveMessages, NoError> in
                let page = cache?.scope == scope ? cache : nil
                let state = page?.messages.state
                let request = tags.publicPosts
                    ? (engine.messages.searchHashtagPosts(hashtag: cleanHashtag(text), state: state, limit: 100) |> map { ($0, Optional($1)) })
                    : engine.searchMessagesWithCache(location: search, query: text, state: state)
                var signal = request |> delay(0.2, queue: prepareQueue)
                if let id = page?.pageRequest { signal = signal |> afterCompleted { completePage(id) } }
                if let cached = page?.messages { signal = .single((cached.result, cached.state)) |> then(signal) }
                return signal |> mapToSignal { result, state in
                    forumThreadInfo(result) |> map { ActiveMessages(result: result, state: state, threadInfo: $0, loading: state == nil) }
                }
            }
            messages = .single(ActiveMessages(loading: true)) |> then(HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in found })
        }

        var hashtag: Signal<(SearchMessagesResult?, CachedSearchMessages?), NoError> = .single((nil, nil))
        if tags.isEmpty, isHashtag {
            hashtag = .single((nil, nil)) |> then(engine.messages.searchHashtagPosts(hashtag: cleanHashtag(query), state: nil, limit: 100)
            |> map { (Optional($0.0), Optional(CachedSearchMessages(result: $0.0, state: $0.1))) }
            |> delay(0.2, queue: .mainQueue()))
        }

        let ownId = context.peerId, accountPeerId = Value.peerKey(ownId)
        return combineLatest(queue: prepareQueue, local, remote, messages, stories, hashtag) |> map { local, remote, messages, storyState, hashtag in
            var b = ChatListSearchPayload(raw: .null, storyState: storyState, cachedHashtag: hashtag.1)
            if let peer = local.accountPeer { b.record(peer) }
            if let peer = local.inLinkPeer { b.record(peer, rendered: EngineRenderedPeer(peer: EnginePeer(peer))) }
            let localPeers: [Value] = local.localPeers.compactMap { rendered in
                guard let peer = rendered.peer?._asPeer(), let chatMain = rendered.chatMainPeer?._asPeer() else { return nil }
                b.record(peer, rendered: rendered)
                return ChatListSearchRaw.peer(peer, peerId: rendered.peerId, titlePeer: rendered.chatOrMonoforumMainPeer?._asPeer(), isSecret: rendered.peers[rendered.peerId]?._asPeer() is TelegramSecretChat, unread: local.localUnread[rendered.peerId] ?? .none, storyStats: local.localStories[chatMain.id] ?? nil)
            }
            let remoteLocal: [Value] = remote.local.map { found in
                let peer = found.peer._asPeer()
                b.record(peer, rendered: EngineRenderedPeer(peer: found.peer))
                return ChatListSearchRaw.peer(peer, unread: remote.unread[found.peer.id] ?? .none)
            }
            let ads: [Value] = remote.ads.map { ad in
                let peer = ad.peer._asPeer(), adId = ad.opaqueId.base64EncodedString()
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
            let found: Value = messages.result.map { b.messages($0, target: target, accountPeerId: ownId, threadInfo: target.isForum ? messages.threadInfo : $0.threadInfo) } ?? .list([])
            let hashtagMessages: Value = hashtag.0.map { b.messages($0, target: target, accountPeerId: ownId, threadInfo: $0.threadInfo, collect: 3) } ?? .list([])
            var stories: Value = .null
            if let storyState, !storyState.items.isEmpty {
                let storyPeers = storyState.items.prefix(3).compactMap { $0.peer?._asPeer() }
                b.allPeers.append(contentsOf: storyPeers)
                stories = .record(LoomRecord(["total": .int(Int(storyState.totalCount)), "avatars": .list(storyPeers.map { .string(LoomPeerAvatars.name($0.id)) })]))
            }
            let loading = remote.loading || messages.loading
            var fields: [String: Value] = [
                "target": .string(ChatListSearchRaw.targetName(target)), "query": .string(query), "listType": .string(tags.listType?.rawValue ?? ""),
                "publicPosts": .bool(tags.publicPosts), "myMessages": .bool(tags.myMessages),
                "messagesSource": .string(location.usesMessagesSource ? scope.messagesSource.id : ""),
                "includeChats": .bool(options.contains(.chats)), "hasTags": .bool(!tags.isEmpty), "accountPeerId": accountPeerId,
                "localPeers": .list(localPeers), "remoteLocalPeers": .list(remoteLocal), "remoteGlobalPeers": .list(remoteGlobal),
                "adPeers": .list(ads), "topics": topics, "communityPeers": .list(community),
                "savedPeers": .list(saved), "savedIsSelf": .bool(local.savedIsSelf), "messages": found,
                "hashtagMessages": hashtagMessages, "hashtagTotalCount": .int(Int(hashtag.0?.totalCount ?? 0)),
                "hasCachedHashtag": .bool(hashtag.1 != nil), "stories": stories, "loading": .bool(loading), "failed": .bool(messages.result?.requestError != nil)
            ]
            if let peer = local.accountPeer { fields["accountPeer"] = ChatListSearchRaw.peer(peer) }
            if let peer = local.inLinkPeer { fields["inLinkPeer"] = ChatListSearchRaw.peer(peer) }
            return b.output(fields, loading: loading, messageState: messages.result?.requestError == nil ? messages.state : nil, messageResult: messages.result)
        }
    }

    private func bots() -> Signal<SearchRawOutput, NoError> {
        let engine = self.engine
        let accountPeerId = Value.peerKey(context.peerId)
        func peers(_ ids: [EnginePeer.Id]) -> Signal<([EnginePeer.Id], [EnginePeer.Id: EnginePeer?]), NoError> {
            engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map { (ids, $0) }
        }
        let recommended = engine.peers.recommendedAppPeerIds() |> mapToSignal { ids in ids.map(peers) ?? .single(([], [:])) }
        return combineLatest(queue: prepareQueue, engine.peers.recentApps() |> mapToSignal(peers), recommended) |> map { recent, recommended in
            var b = ChatListSearchPayload(raw: .null)
            func bots(_ list: ([EnginePeer.Id], [EnginePeer.Id: EnginePeer?]), recent: Bool) -> Value {
                .list(list.0.compactMap { id in
                    guard case let .user(peer)? = list.1[id] ?? nil else { return nil }
                    if recent { b.recentAppIds.insert(peer.id.toInt64()) }
                    return b.plain(peer, subscribers: peer.subscriberCount.map(Int.init))
                })
            }
            let fields: [String: Value] = ["target": .string("common"), "query": .string(""), "accountPeerId": accountPeerId, "recentBots": bots(recent, recent: true), "recommendedBots": bots(recommended, recent: false)]
            return b.output(fields, clearsLocation: true)
        }
    }

    private func channels() -> Signal<SearchRawOutput, NoError> {
        let engine = self.engine
        let accountPeerId = Value.peerKey(context.peerId)
        let recommended = engine.peers.recommendedChannels(peerId: nil) |> map { $0?.channels.map { FoundPeer(peer: $0.peer, subscribers: $0.subscribers) } ?? [] }
        let joined = engine.messages.getAllLocalChannels(count: 100) |> mapToSignal { ids in
            engine.data.subscribe(
                EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))),
                EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.ParticipantCount.init(id:))),
                EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.StoryStats.init(id:)))
            ) |> map { (ids, $0) }
        }
        return combineLatest(queue: prepareQueue, recommended, joined) |> map { recommended, joined in
            var b = ChatListSearchPayload(raw: .null)
            let local: [Value] = joined.0.compactMap { id in
                guard let peer = (joined.1.0[id] ?? nil)?._asPeer() else { return nil }
                return b.plain(peer, subscribers: joined.1.1[id] ?? 0, storyStats: joined.1.2[id] ?? nil)
            }
            let others: [Value] = recommended.map { b.plain($0.peer._asPeer(), subscribers: $0.subscribers.map(Int.init), rendered: EngineRenderedPeer(peer: $0.peer)) }
            let fields: [String: Value] = ["target": .string("common"), "query": .string(""), "accountPeerId": accountPeerId, "localChannels": .list(local), "recommendedChannels": .list(others)]
            return b.output(fields, clearsLocation: true)
        }
    }

    private func globalPosts(_ scope: SearchScope, tags: SearchTags) -> Signal<SearchRawOutput, NoError> {
        let query = scope.query
        let approval = scope.approvedGlobalPostQuery
        if query.isEmpty || approval?.query != query {
            let isPremium = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId)) |> map { $0?.isPremium ?? false }
            return combineLatest(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.GlobalPostSearchState()), isPremium) |> map { postState, isPremium in
                let raw = Value.record(LoomRecord(["target": .string("common"), "query": .string(query), "approvedGlobalPosts": .bool(false), "isPremium": .bool(isPremium), "postState": ChatListSearchRaw.postState(postState)]))
                let unlock = postState.flatMap { $0.remainingFreeSearches <= 0 ? $0.unlockTimestamp : nil }
                return SearchRawOutput(payload: ChatListSearchPayload(raw: raw, postState: postState, unlockTimestamp: unlock))
            }
        }
        let engine = self.engine
        let target = self.target
        let completePage = self.completePage
        let ownId = context.peerId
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
                var b = ChatListSearchPayload(raw: .null)
                let messages = b.messages(result, target: target, accountPeerId: ownId, threadInfo: result.threadInfo)
                return b.output(["target": .string(ChatListSearchRaw.targetName(target)), "query": .string(query), "approvedGlobalPosts": .bool(true), "messages": messages, "loading": .bool(false), "failed": .bool(result.requestError != nil)], messageState: result.requestError == nil ? next : nil, messageResult: result)
            }
            guard cached == nil else { return result }
            let loading = Value.record(LoomRecord(["query": .string(query), "approvedGlobalPosts": .bool(true), "loading": .bool(true)]))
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
        |> mapToSignal { recent -> Signal<([EngineRawPeer], [EnginePeer.Id: UnreadSearchBadge], [EnginePeer.Id: Bool]), NoError> in
            guard case let .peers(peers) = recent else { return .single(([], [:], [:])) }
            return engine.searchPeerViews(peers.map(\.id)) |> mapToSignal { views in
                engine.searchUnreadBadges(views) |> map { unread in
                    var result: [EngineRawPeer] = []
                    var online: [EnginePeer.Id: Bool] = [:]
                    let timestamp = Int32(Date.timeIntervalSinceReferenceDate + NSTimeIntervalSince1970)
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
        let accountPeerId = Value.peerKey(context.peerId)
        return combineLatest(queue: prepareQueue, engine.searchLoadedPeer(context.peerId), top, recently) |> map { selfPeer, top, recent in
            var b = ChatListSearchPayload(raw: .null, topPeers: (selfPeer: selfPeer, peers: top.0, unread: top.1, online: top.2))
            b.record(selfPeer)
            b.allPeers.append(contentsOf: top.0.prefix(15))
            let topPeers: [Value] = top.0.map { peer in
                b.peersById[peer.id.toInt64()] = peer
                return ChatListSearchRaw.peer(peer, unread: top.1[peer.id] ?? .none, online: top.2[peer.id] == true, includeCompactTitle: true)
            }
            let recentPeers: [Value] = recent.0.compactMap { view in
                guard peerViewMainPeer(view) != nil else { return nil }
                let rendered = EngineRenderedPeer(peerId: view.peerId, peers: view.peers.mapValues { EnginePeer($0) }, associatedMedia: view.media)
                guard let peer = rendered.peer?._asPeer() else { return nil }
                b.record(peer, rendered: rendered)
                let result = stringStatus(for: view, context: context)
                let status = result.status
                let color = status.isEmpty ? nil : result.statusColor
                return ChatListSearchRaw.peer(peer, peerId: rendered.peerId, titlePeer: rendered.chatOrMonoforumMainPeer?._asPeer(), isSecret: view.peers[view.peerId] is TelegramSecretChat, unread: recent.1[view.peerId] ?? .none, storyStats: recent.2[view.peerId] ?? nil, status: status, statusColor: color.map(ChatListLoomRows.hex))
            }
            let fields: [String: Value] = ["target": .string("common"), "query": .string(""), "accountPeerId": accountPeerId, "accountPeer": ChatListSearchRaw.peer(selfPeer), "topPeers": .list(topPeers), "recentPeers": .list(recentPeers)]
            return b.output(fields, clearsLocation: true)
        }
    }

    private func emptyTarget() -> Signal<SearchRawOutput, NoError> {
        let accountPeerId = Value.peerKey(context.peerId)
        switch target {
        case let .forum(peerId):
            return engine.searchChatListItems(.forum(peerId: peerId), loaded: true) |> map { items in
                var b = ChatListSearchPayload(raw: .null)
                let topics = b.topics(items)
                return b.output(["target": .string("forum"), "topics": topics], clearsLocation: true)
            }
        case let .community(peerId):
            return communityPeers(peerId) |> map { peers in
                var b = ChatListSearchPayload(raw: .null)
                let raw: [Value] = peers.map { b.plain($0._asPeer()) }
                return b.output(["target": .string("community"), "accountPeerId": accountPeerId, "communityPeers": .list(raw)], clearsLocation: true)
            }
        default:
            return .single(SearchRawOutput(payload: ChatListSearchPayload(raw: .record(LoomRecord([:]))), clearsLocation: true))
        }
    }
}
