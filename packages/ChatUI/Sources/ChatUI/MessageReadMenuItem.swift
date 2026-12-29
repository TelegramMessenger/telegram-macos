import ColorPalette
import ImageDecodeXPC
import AppAnalytics
import TelegramCore; import FeatureNavigation
import SwiftSignalKit
import PlatformServices; import FoundationUtils
import TelegramMedia
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import InlineStickerLayer
import InputDataUI
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils

func canDeleteReactionsInChat(message: EngineRawMessage) -> Bool {
    guard message.id.namespace == Namespaces.Message.Cloud,
          message.reactionsAttribute?.canViewList == true else {
        return false
    }
    switch message.peers[message.id.peerId] {
    case let channel as TelegramChannel:
        guard case .group = channel.info, channel.participationStatus == .member else {
            return false
        }
        return channel.hasPermission(.deleteAllMessages)
    case let group as TelegramGroup:
        guard group.membership == .Member else {
            return false
        }
        switch group.role {
        case .creator:
            return true
        case let .admin(rights, _):
            return rights.rights.contains(.canDeleteMessages)
        case .member:
            return false
        }
    default:
        return false
    }
}

func reactionPeerModerationMessage(messageId: EngineMessage.Id, message: EngineRawMessage?, peer: EngineRawPeer?) -> EngineRawMessage? {
    guard let message, message.id == messageId, let peer, peer.id == messageId.peerId else {
        return nil
    }
    var peers = message.peers
    peers[peer.id] = peer
    return message.withUpdatedPeers(peers)
}

final class MessageReadMenuItem: LoomMenuHostLiveItem {
    private struct Facts: LoomEncodableRecord {
        struct Person: Encodable {
            let index: Int, peer: Int64, reacted: Bool, shortName: String, time: Int32?
        }

        var pending = true
        let initial: Int, hasReactions, hasPeer, direct, video, voice: Bool, sent, now: Int32
        var reactions: [Person] = [], readers: [Person] = [], more = false, total = 0, packs = 0

        init(_ message: EngineRawMessage, now: Int32) {
            let media = message.anyMedia as? TelegramMediaFile
            initial = message.reactionsAttribute?.reactions.reduce(0) { $0 + Int($1.count) } ?? 0
            hasReactions = message.hasReactions
            hasPeer = message.peers[message.id.peerId] != nil
            direct = message.id.peerId.namespace == Namespaces.Peer.CloudUser
            (video, voice) = (media?.isInstantVideo == true, media?.isVoice == true)
            (sent, self.now) = (message.timestamp, now)
        }
    }

    private struct Person: Hashable {
        let id: EnginePeer.Id, reaction: MessageReaction.Reaction?, time: Int32?
    }

    private let context: any AccountContextProtocol
    private weak var chatInteraction: ChatInteraction?
    private let availableReactions: AvailableReactions?
    private let avatars: any LoomPeerAvatarSource
    private var message: EngineRawMessage
    private var people: [(key: Person, peer: EngineRawPeer)] = []
    private var rows: [Person: ChatPeerMenuItem] = [:]
    private var references: [StickerPackReference] = []
    private var reactionList: EngineMessageReactionListContext?
    private let disposable = MetaDisposable()

    init(context: any AccountContextProtocol, chatInteraction: ChatInteraction, message: EngineRawMessage, availableReactions: AvailableReactions?) {
        self.context = context
        self.chatInteraction = chatInteraction
        self.message = message
        self.availableReactions = availableReactions
        self.avatars = ChatPeerMenuItem.avatars(context.account)
        super.init(document: "chat.read.menu", bundle: .module, images: avatars)
        onLoadMore = { [weak self] in self?.reactionList?.loadMore() }
        onFirstShow = { [weak self] in self?.load() }
        render(Facts(message, now: context.timestamp))
    }

    deinit {
        disposable.dispose()
    }

    private func load() {
        let context = self.context, captured = self.message
        let isTags = chatInteraction?.peerId == context.peerId
        let messages: Signal<EngineRawMessage, NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: captured.id))
        |> map { message -> EngineRawMessage in message?._asMessage() ?? captured }
        |> distinctUntilChanged(isEqual: { (lhs: EngineRawMessage, rhs: EngineRawMessage) in lhs.reactionsAttribute == rhs.reactionsAttribute && lhs.anyMedia?.id == rhs.anyMedia?.id })
        |> deliverOnMainQueue
        let loaded = messages |> mapToSignal { [weak self] message -> Signal<(EngineRawMessage, EngineMessageReactionListContext.State, MessageReadStats?, [StickerPackReference]), NoError> in
            let list = context.engine.messages.messageReactionList(message: .init(message), readStats: nil, reaction: nil)
            self?.reactionList = list
            let customIds = message.effectiveReactions(isTags: isTags)?.compactMap { reaction -> Int64? in
                if case let .custom(fileId) = reaction.value { fileId } else { nil }
            } ?? []
            let packs = context.engine.stickers.resolveInlineStickers(fileIds: customIds) |> map { $0.values.compactMap(\.emojiReference).uniqueElements }
            return combineLatest(list.state, context.engine.messages.messageReadStats(id: message.id), packs) |> map { (message, $0, $1, $2) }
        }
        let latest = loaded |> mapToSignal { message, state, stats, packs -> Signal<(EngineRawMessage, EngineMessageReactionListContext.State, MessageReadStats?, [StickerPackReference], [EnginePeer.Id: EngineRawPeer]), NoError> in
            let ids = Set(state.items.map(\.peer.id) + (stats?.peers.map(\.id) ?? []))
            guard !ids.isEmpty else { return .single((message, state, stats, packs, [:])) }
            return context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })) |> map { peers in
                (message, state, stats, packs, peers.compactMapValues { $0?._asPeer() })
            }
        }
        disposable.set((latest |> deliverOnMainQueue).start(next: { [weak self] message, state, stats, packs, peers in
            self?.apply(message, state: state, stats: stats, packs: packs, latest: peers)
        }))
    }

    private func apply(_ message: EngineRawMessage, state: EngineMessageReactionListContext.State, stats: MessageReadStats?, packs: [StickerPackReference], latest: [EnginePeer.Id: EngineRawPeer]) {
        let times = stats?.readTimestamps ?? [:]
        self.message = message
        references = packs
        people = []
        func person(_ peer: EnginePeer, _ reaction: MessageReaction.Reaction?, _ time: Int32?) -> Facts.Person {
            let peer = latest[peer.id] ?? peer._asPeer()
            people.append((Person(id: peer.id, reaction: reaction, time: time), peer))
            return .init(index: people.count - 1, peer: peer.id.toInt64(), reacted: reaction != nil, shortName: peer.compactDisplayTitle, time: time)
        }
        var facts = Facts(message, now: context.timestamp)
        facts.pending = false
        facts.reactions = state.items.map { person($0.peer, $0.reaction, $0.timestamp ?? times[$0.peer.id]) }
        facts.readers = stats?.peers.map { person($0, nil, times[$0.id]) } ?? []
        (facts.more, facts.total, facts.packs) = (state.canLoadMore, state.totalCount, packs.count)
        avatars.update(people.map(\.peer))
        render(facts)
    }

    private func render(_ facts: Facts) {
        let previous = rows
        rows = [:]
        update(facts.loomValue, custom: { [weak self] fields in
            guard let self, let index = fields["index"]?.asInt, people.indices.contains(index) else { return [] }
            let (key, peer) = people[index]
            let row = previous[key] ?? makeRow(key, peer)
            rows[key] = row
            return [row]
        }, pick: { [weak self] id in self?.pick(id) })
    }

    private func makeRow(_ person: Person, _ peer: EngineRawPeer) -> ChatPeerMenuItem {
        var artwork: ChatPeerMenuItem.Reaction?
        if let value = person.reaction, let file = availableReactions?.reactions.first(where: { $0.value == value })?.staticIcon {
            artwork = .builtin(file._parse())
        } else if case let .custom(fileId) = person.reaction {
            artwork = .custom(fileId, message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile)
        }
        return ChatPeerMenuItem(peer, context: context, artwork: artwork, reaction: person.reaction, time: person.time, message: message) { [weak chatInteraction] in
            chatInteraction?.openInfo(person.id, false, nil, nil)
        }
    }

    private func pick(_ id: Value) {
        if case let .record(fields) = id, let peer = fields["peer"]?.asInt {
            chatInteraction?.openInfo(EnginePeer.Id(Int64(peer)), false, nil, nil)
        } else if id.text == "packs" {
            context.showStickerPacks(references.map { .emoji($0) })
        } else if id.text == "premium" {
            LoomScreens.present("premium.privacy_upsell", context: context, state: ["readTime": true, "peerId": .string(String(message.id.peerId.toInt64()))])
        }
    }

    private struct Eligibility: LoomEncodableRecord {
        let scheduled, bot: Bool, reactions: Int, canView, group, supergroup: Bool, size: Int?, user: Bool, privateDates: Bool?
        let incoming, own, action, unconsumed: Bool, sent, now: Int, maxSize, expiry: Double?
    }

    static func canViewReadStats(message: EngineRawMessage, chatInteraction: ChatInteraction, appConfig: AppConfiguration) -> Bool {
        guard let peer = message.peers[message.id.peerId] else { return false }
        let cached = chatInteraction.presentation.cachedData
        let group = peer as? TelegramGroup
        let reactions = message.reactionsAttribute
        let facts = Eligibility(
            scheduled: chatInteraction.mode == .scheduled, bot: peer.isBot,
            reactions: reactions?.reactions.count ?? 0, canView: reactions?.canViewList == true,
            group: group != nil, supergroup: peer.isSupergroup,
            size: group?.participantCount ?? (cached as? CachedChannelData).map { Int($0.participantsSummary.memberCount ?? 0) },
            user: peer is TelegramUser, privateDates: (cached as? CachedUserData)?.flags.contains(.readDatesPrivate),
            incoming: message.flags.contains(.Incoming), own: message.author?.id == chatInteraction.interactionContext.peerId,
            action: message.media.contains { $0 is TelegramMediaAction },
            unconsumed: message.attributes.contains { ($0 as? ConsumableContentMessageAttribute)?.consumed == false },
            sent: Int(message.timestamp), now: Int(Date.timeIntervalSinceReferenceDate + NSTimeIntervalSince1970),
            maxSize: appConfig.data?["chat_read_mark_size_threshold"] as? Double, expiry: appConfig.data?["chat_read_mark_expire_period"] as? Double
        )
        return LoomMenuHost.rows("chat.read.menu", bundle: .module, data: facts.loomValue, handler: "visibility").asList?.isEmpty == false
    }
}

public final class ChatPeerMenuItem: LoomMenuHostLiveItem {
    public enum Reaction {
        case builtin(TelegramMediaFile)
        case custom(Int64, TelegramMediaFile?)
    }

    struct Forward {
        let perform: (EnginePeer.Id, Int64?) -> Void
        let allows: (EngineRawPeer) -> Bool
    }

    private struct Facts: Equatable, LoomEncodableRecord {
        struct Member: Equatable, Encodable {
            let id: Int64, name: String
        }

        struct Topic: Equatable, Encodable {
            let id: Int64?, name, icon: String, allowed, general, hidden: Bool, peer: Member?
        }

        struct Linked: Equatable, Encodable {
            let id: Int64, community, allowed: Bool
        }

        struct Forward: Equatable, Encodable {
            let community: Bool
            var pending: Bool, topics: [Topic] = [], linked: [Linked] = []
        }

        let id: Int64, title: String?, look: String?, now: Int32, time: Int32?, reacted, artwork: Bool, wrap, limit: Int?
        var name = "", shortName = "", mark: String?, moderate = false, locked = false, forward: Forward?
    }

    private static weak var shared: (any LoomPeerAvatarSource)?
    private static weak var sharedAccount: Account?

    static func avatars(_ account: Account) -> any LoomPeerAvatarSource {
        if let shared, sharedAccount === account { return shared }
        let source = LoomPeerAvatars.make(account: account, fallback: ChatTopicImages(account: account), placeholderFont: { _ in .avatar(13) })
        (shared, sharedAccount) = (source, account)
        return source
    }

    static func canModerate(message: EngineRawMessage?, accountPeerId: EnginePeer.Id, reactionPeerId: EnginePeer.Id, reaction: MessageReaction.Reaction?) -> Bool {
        guard let message, let reaction, reaction != .stars, accountPeerId != reactionPeerId else { return false }
        return canDeleteReactionsInChat(message: message)
    }

    private let context: any AccountContextProtocol
    private let avatars: any LoomPeerAvatarSource
    private let origin: AnalyticsContext
    private let reaction: MessageReaction.Reaction?
    private let message: EngineRawMessage?
    private let forward: Forward?
    private let open: () -> Void
    private let artwork: LoomMenuLayerAccessory?
    private var mark: LoomMenuLayerAccessory?
    private var peer: EngineRawPeer
    private var chat: EngineRawPeer?
    private var facts: Facts
    private var linked: [ChatPeerMenuItem] = []
    private var confirming = false
    private let disposable = DisposableSet()

    public convenience init(_ peer: EngineRawPeer, title: String, context: any AccountContextProtocol, selfSaved: Bool, open: @escaping () -> Void) {
        self.init(peer, title: title, context: context, selfSaved: selfSaved, message: nil, open: open)
    }

    init(_ peer: EngineRawPeer, title: String? = nil, context: any AccountContextProtocol, artwork: Reaction? = nil, reaction: MessageReaction.Reaction? = nil, time: Int32? = nil, selfSaved: Bool = false, message: EngineRawMessage?, forward: Forward? = nil, wrap: Int? = nil, limit: Int? = nil, analyticsContext: AnalyticsContext? = nil, open: @escaping () -> Void) {
        let inherited = message?.containsSecretMedia == true ? Analytics.shared.unresolvedContext() : (analyticsContext ?? Analytics.shared.unresolvedContext())
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message?.id.peerId ?? peer.id, inherited: inherited).restricting(peerId: peer.id)
        let moderates = message != nil && reaction != nil && reaction != .stars && peer.id != context.peerId
        self.context = context
        self.avatars = Self.avatars(context.account)
        self.origin = origin
        self.reaction = moderates ? reaction : nil
        self.message = message
        self.forward = forward
        self.open = moderates ? { origin.withChatPresentation(open) } : open
        self.artwork = artwork.map { Self.artwork($0, context: context) }
        self.peer = peer
        self.chat = message.flatMap { $0.peers[$0.id.peerId] }
        let look = selfSaved && peer.id == context.peerId ? LoomPeerAvatars.savedLookName(peer.id, accountPeerId: context.peerId) : nil
        self.facts = Facts(id: peer.id.toInt64(), title: title, look: look, now: context.timestamp, time: time, reacted: artwork != nil, artwork: artwork != nil, wrap: wrap, limit: limit)
        super.init(document: "chat.peer.menu", bundle: .module, images: avatars)
        let isForum = peerIsChannelForum(peer) || (peer.isAdmin && peer.isMonoForum)
        facts.forward = forward.map { _ in .init(community: peer.isCommunity, pending: !peer.isCommunity && isForum) }
        origin.withChatPresentation {
            show(peer)
            if peer.isCommunity, forward != nil { observeLinkedChats() }
            let state = context.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id),
                TelegramEngine.EngineData.Item.Peer.Peer(id: message?.id.peerId ?? peer.id),
                TelegramEngine.EngineData.Item.Peer.CachedData(id: peer.id)
            )
            disposable.add(origin.preservingPresentation(state |> deliverOnMainQueue).start(next: { [weak self] peer, chat, cached in
                self?.receive(peer?._asPeer(), chat: chat?._asPeer(), isCached: cached is CachedUserData)
            }))
        }
    }

    deinit {
        disposable.dispose()
    }

    func receive(_ latest: EngineRawPeer?, chat: EngineRawPeer?, isCached: Bool) {
        self.chat = chat
        let latest = latest ?? peer
        facts.locked = isCached && reaction == nil && !latest.isCommunity && (latest as? TelegramUser)?.maybePremiumRequired == true && !context.isPremium
        if latest.isEqual(peer) { refresh() } else { show(latest) }
    }

    private func show(_ latest: EngineRawPeer) {
        let context = self.context
        peer = latest
        avatars.update([latest])
        (facts.name, facts.shortName) = (latest.displayTitle, latest.compactDisplayTitle)
        mark = nil
        if latest.id != context.peerId, let size = PremiumStatusControl.controlSize(latest, false, left: false) {
            mark = LoomMenuLayerAccessory(size: size) {
                LoomEmojiStatusLayer(peer: latest, account: context.account, context: context, isBig: false, selected: false)
            }
        }
        facts.mark = mark.map { _ in PremiumStatusControl.accessibilityLabel(latest, left: false) ?? "" }
        rendered = nil
        refresh()
    }

    private var rendered: Facts?

    private func refresh() {
        facts.moderate = canModerate
        guard facts != rendered else { return }
        rendered = facts
        var natives: [String: Any] = [:]
        natives["peer.mark"] = mark
        natives["peer.artwork"] = artwork
        update(facts.loomValue, natives: natives, custom: { [weak self] fields in
            self?.linkedRow(fields).map { [$0] } ?? []
        }, pick: { [weak self] id in self?.pick(id) })
        if facts.forward?.pending == true, documentSubmenu == nil {
            let menu = LoomMenuHost()
            menu.asyncItemsProvider = { [weak self] in self?.loadTopics($0) ?? EmptyDisposable }
            documentSubmenu = menu
        }
    }

    private var canModerate: Bool {
        guard let message else { return false }
        return Self.canModerate(message: reactionPeerModerationMessage(messageId: message.id, message: message, peer: chat), accountPeerId: context.peerId, reactionPeerId: peer.id, reaction: reaction)
    }

    private func pick(_ id: Value) {
        guard case let .record(fields) = id else { return open() }
        if let thread = fields["thread"]?.asInt {
            forward?.perform(peer.id, Int64(thread))
        } else if let toast = fields["toast"]?.asString {
            let context = self.context
            LoomAppUI.toast(toast, button: fields["ok"]?.asString, for: context.window, callback: { _ in
                context.showPremium()
            })
        } else {
            deleteReactions(fields)
        }
    }

    private func deleteReactions(_ copy: LoomRecord) {
        guard !confirming, canModerate, let reaction, let messageId = message?.id else { return }
        confirming = true
        let context = self.context, peerId = peer.id
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId.peerId, inherited: self.origin).restricting(peerId: peerId)
        func authorized(_ next: @escaping (Bool) -> Void) {
            origin.withChatPresentation {
                let state = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId), TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId)) |> deliverOnMainQueue
                _ = origin.preservingPresentation(state).startStandalone(next: { message, chat in
                    next(Self.canModerate(message: reactionPeerModerationMessage(messageId: messageId, message: message?._asMessage(), peer: chat?._asPeer()), accountPeerId: context.peerId, reactionPeerId: peerId, reaction: reaction))
                })
            }
        }
        authorized { [weak self] allowed in
            guard allowed else {
                self?.confirming = false
                return
            }
            let presentation = origin.beginPresentation()
            LoomAppUI.ask(copy["text"]?.text ?? "", title: copy["title"]?.asString, ok: copy["ok"]?.asString, for: context.window) { [weak self] answer in
                defer { presentation.end() }
                self?.confirming = false
                guard answer.ok else { return }
                authorized { allowed in
                    guard allowed else { return }
                    _ = origin.preservingPresentation(context.engine.messages.deleteReaction(messageId: messageId, authorId: peerId)).startStandalone()
                }
            }
        }
    }

    private func observeLinkedChats() {
        let context = self.context, peerId = peer.id
        context.account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)
        let peers = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
        |> mapToSignal { ($0 as? CachedCommunityData).map { .single($0.linkedPeers.map(\.peerId).filter { $0 != peerId }) } ?? .never() }
        |> distinctUntilChanged
        |> mapToSignal { ids -> Signal<[EngineRawPeer], NoError> in
            guard !ids.isEmpty else { return .single([]) }
            return context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })) |> map { peers in
                ids.compactMap { peers[$0]??._asPeer() }
            }
        }
        disposable.add((peers |> deliverOnMainQueue).start(next: { [weak self] in self?.receive(linked: $0) }))
    }

    private func receive(linked peers: [EngineRawPeer]) {
        guard let forward else { return }
        let previous = linked
        linked = peers.map { peer in
            previous.first { $0.peer.id == peer.id } ?? ChatPeerMenuItem(peer, context: context, selfSaved: true, message: message, forward: forward, limit: 30) { forward.perform(peer.id, nil) }
        }
        facts.forward?.linked = peers.map { .init(id: $0.id.toInt64(), community: $0.isCommunity, allowed: !$0.isCommunity && forward.allows($0)) }
        refresh()
    }

    private func linkedRow(_ fields: LoomRecord) -> ChatPeerMenuItem? {
        linked.first { Int($0.peer.id.toInt64()) == fields["peer"]?.asInt }
    }

    private func loadTopics(_ completion: @escaping ([ContextMenuItem]) -> Void) -> Disposable {
        let list = chatListViewForLocation(chatListLocation: .forum(peerId: peer.id), location: .Initial(100, nil), filter: nil, account: context.account)
        |> filter { !$0.list.isLoading } |> map(\.list.items) |> take(1) |> deliverOnMainQueue
        return list.start(next: { [weak self] items in
            self?.receive(topics: items)
            completion(self?.documentSubmenu?.items ?? [])
        })
    }

    func receive(topics items: [EngineChatList.Item]) {
        let members = items.compactMap(threadPeer)
        avatars.update(members)
        facts.forward?.topics = items.compactMap { item in
            guard let data = item.threadData else { return nil }
            let allowed = message.map { peer.accepts($0, isThreadMode: true, threadData: data) } ?? peer.canSendMessage(true, threadData: data)
            let thread: Int64? = if case let .forum(id) = item.id { id } else { nil }
            return .init(id: thread, name: data.info.title, icon: ChatTopicImages.name(data.info, general: thread == 1), allowed: allowed, general: thread == 1, hidden: data.isHidden,
                         peer: threadPeer(item).map { .init(id: $0.id.toInt64(), name: $0.displayTitle) })
        }
        facts.forward?.pending = false
        refresh()
    }

    private func threadPeer(_ item: EngineChatList.Item) -> EngineRawPeer? {
        guard peer.isMonoForum, case let .forum(id) = item.id else { return nil }
        return item.messages.first?.peers[EnginePeer.Id(id)]
    }

    private static func artwork(_ reaction: Reaction, context: any AccountContextProtocol) -> LoomMenuLayerAccessory {
        let size = NSMakeSize(16, 16)
        return LoomMenuLayerAccessory(size: size) {
            let layer: InlineStickerItemLayer = switch reaction {
            case let .builtin(file): .init(account: context.account, file: file, size: size)
            case let .custom(fileId, file): .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size)
            }
            return LoomAnimatedEmoji(layer)
        }
    }
}
