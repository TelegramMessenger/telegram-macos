import ColorPalette
import ImageDecodeXPC
import AppAnalytics
import TelegramCore
import SwiftSignalKit
import LoomAppKit; import FoundationUtils
import Postbox
import AppKit
import TelegramMedia
import LocalAnimations
import LoomCore
import LoomUI
import InlineStickerLayer
import InputDataUI
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils

func canDeleteReactionsInChat(message: Message) -> Bool {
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

func reactionPeerModerationConfirmation(peer: Peer) -> String {
    return L.chat.reactionsDeleteAllFromPeerConfirm(peer.displayTitle)
}

func reactionPeerModerationMessage(messageId: MessageId, message: Message?, peer: Peer?) -> Message? {
    guard let message, message.id == messageId, let peer, peer.id == messageId.peerId else {
        return nil
    }
    var peers = message.peers
    peers[peer.id] = peer
    return message.withUpdatedPeers(peers)
}

func reactionPeerModerationMenu(openProfile: @escaping () -> Void, deleteReaction: @escaping () -> Void, timestamp: String? = nil) -> LoomMenuHost {
    let items = LoomMenuHost.items("chat.read.menu", bundle: .module, data: .record(["time": timestamp.map(Value.string) ?? .null]), handler: "moderation") { id in
        switch id.text {
        case "profile": openProfile()
        case "delete": deleteReaction()
        default: break
        }
    }
    return LoomMenuHost.menu(items)
}

final class ReactionPeerModerationBinding {
    private weak var item: ContextMenuItem?
    private let message: Message
    private let accountPeerId: PeerId
    private let reactionPeerId: PeerId
    private let reaction: MessageReaction.Reaction
    private let timestamp: String?
    private let openProfile: () -> Void
    private let deleteReaction: (Message) -> Void
    private var currentMessage: Message?

    init(item: ContextMenuItem, message: Message, accountPeerId: PeerId, reactionPeerId: PeerId, reaction: MessageReaction.Reaction, timestamp: String? = nil, openProfile: @escaping () -> Void, deleteReaction: @escaping (Message) -> Void) {
        self.item = item
        self.message = message
        self.accountPeerId = accountPeerId
        self.reactionPeerId = reactionPeerId
        self.reaction = reaction
        self.timestamp = timestamp
        self.openProfile = openProfile
        self.deleteReaction = deleteReaction
        update(peer: message.peers[message.id.peerId])
    }

    func update(peer: Peer?) {
        currentMessage = reactionPeerModerationMessage(messageId: message.id, message: message, peer: peer)
        guard let item else { return }
        if ReactionPeerMenu.canModerate(message: currentMessage, accountPeerId: accountPeerId, reactionPeerId: reactionPeerId, reaction: reaction) {
            if item.documentSubmenu == nil {
                item.documentSubmenu = reactionPeerModerationMenu(openProfile: openProfile, deleteReaction: { [weak self] in
                    guard let self, let message = self.currentMessage,
                          ReactionPeerMenu.canModerate(message: message, accountPeerId: self.accountPeerId, reactionPeerId: self.reactionPeerId, reaction: self.reaction) else {
                        return
                    }
                    self.deleteReaction(message)
                }, timestamp: timestamp)
            }
            item.handler = nil
        } else {
            item.documentSubmenu = nil
            item.handler = openProfile
        }
        item.redraw()
    }
}

final class MessageMenuAvatars {
    private static let document = try? LoomScreenSource.bundled(id: "chat.menu.avatars", bundle: .module).bundledDocument()
    private let images = ChatLoomImageMap(prefix: "menuAvatar", unique: true)
    private var slot: LoomViewSlot?
    private var slotWidth: CGFloat = 0
    private var model: Value = .null

    func row(width: CGFloat, photos: [CGImage]?, placeholder: NSColor, count: Int) -> LoomViewSlot? {
        guard width > 0, let document = Self.document else { return nil }
        let names = photos?.enumerated().map { images.name(String($0.offset), $0.element) } ?? Array(repeating: "", count: count)
        images.keep(Set(names))
        let next = Value.record(LoomRecord([
            "names": .list(names.map { .string($0) }),
            "color": .string(ChatLoomTextBubble.color(placeholder)),
            "width": .double(Double(width))
        ]))
        if let slot, let view = slot.view as? LoomView, slotWidth == width {
            if model != next {
                model = next
                view.runtime.set("stack", next)
                view.updateNow()
            }
            return slot
        }
        model = next
        let view = LoomView(document: document, initialState: ["stack": next], frame: NSMakeRect(0, 0, width, 18),
                            images: images, trust: .app, startsSources: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        let slot = LoomViewSlot(view)
        slot.hitPolicy = .none
        self.slot = slot
        slotWidth = width
        return slot
    }
}

final class MessageReadMenuItem: LoomMenuHostLiveItem {
    fileprivate let context: any AccountContextProtocol
    fileprivate let message: Message
    private let chatInteraction: ChatInteraction
    private let availableReactions: AvailableReactions?
    init(context: any AccountContextProtocol, chatInteraction: ChatInteraction, message: Message, availableReactions: AvailableReactions?) {
        self.context = context
        self.message = message
        self.availableReactions = availableReactions
        self.chatInteraction = chatInteraction
        super.init(document: "chat.read.menu", bundle: .module)
        let media = message.anyMedia as? TelegramMediaFile
        var facts: [String: Value] = [
            "pending": .bool(true), "initial": .int(message.reactionsAttribute?.reactions.reduce(0) { $0 + Int($1.count) } ?? 0),
            "hasReactions": .bool(message.hasReactions), "hasPeer": .bool(message.peers[message.id.peerId] != nil),
            "direct": .bool(message.id.peerId.namespace == Namespaces.Peer.CloudUser),
            "video": .bool(media?.isInstantVideo == true), "voice": .bool(media?.isVoice == true),
            "readers": .list([]), "reactions": .list([]), "more": .bool(false), "packs": .int(0)
        ]
        if message.id.peerId.namespace == Namespaces.Peer.CloudUser {
            let now = context.timestamp
            facts["sent"] = .int(Int(message.timestamp))
            facts["now"] = .int(Int(now))
        }
        let candidates = LoomMenuHost.rows("chat.read.menu", bundle: .module, data: .record(LoomRecord(facts)), handler: "measure")
        let widths = candidates.asList?.map { candidate -> CGFloat in
            ceil(LoomTextMeasure.containerSize(candidate.text, font: .normal(.text), width: .greatestFiniteMagnitude).width) + 2
        }
        facts["width"] = .double(Double(widths?.max() ?? 0))
        self.facts = facts
        onLoadMore = { [weak self] in self?.reactionList?.loadMore() }
        onFirstShow = { [weak self] in
            self?.render(displayOnly: true)
            self?.load()
        }
        render()
    }

    private var facts: [String: Value] = [:]
    private var people: [(Peer, MessageReaction.Reaction?, Int32?)] = []
    private var references: [StickerPackReference] = []
    private let disposable = MetaDisposable()
    private let avatarsDisposable = MetaDisposable()
    private var avatarIds: [PeerId]?
    private var avatars: [CGImage]?
    private let avatarStack = MessageMenuAvatars()
    private var avatarSlot: CGFloat = 0
    private var avatarCount = 0
    private var reactionList: EngineMessageReactionListContext?

    deinit {
        disposable.dispose()
        avatarsDisposable.dispose()
    }

    private var presentation: ColorPalette {
        (owningMenu?.presentationPalette as? ColorPalette) ?? theme.colors
    }

    private func updateAvatars(_ peers: [Peer]?) {
        let ids = peers?.map(\.id)
        guard ids != avatarIds else { return }
        avatarIds = ids
        let size = NSMakeSize(18, 18)
        avatars = nil
        if ids == nil {
            avatarsDisposable.set(nil)
            return
        }
        guard let peers, !peers.isEmpty else {
            avatars = []
            avatarsDisposable.set(nil)
            return
        }
        let context = self.context
        let signal: Signal<[(CGImage?, Bool)], NoError> = combineLatest(peers.map { peer in
            return peerAvatarImage(account: context.account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil), displayDimensions: NSMakeSize(size.width * System.backingScale, size.height * System.backingScale), font: .avatar(13), genCap: true, synchronousLoad: false)
        })
        avatarsDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] values in
            guard let self else { return }
            self.avatars = values.compactMap { $0.0 }
            self.render(displayOnly: true)
        }))
    }

    private var isTags: Bool {
        return self.chatInteraction.peerId == context.peerId
    }

    private func load() {
        let reactionList = context.engine.messages.messageReactionList(message: .init(self.message), readStats: nil, reaction: nil)
        self.reactionList = reactionList
        let customIds: [Int64] = message.effectiveReactions(isTags: isTags)?.compactMap { value in
            switch value.value {
            case let .custom(fileId):
                return fileId
            default:
                return nil
            }
        } ?? []
        let customFiles = context.engine.stickers.resolveInlineStickers(fileIds: customIds) |> map { $0.map { $0.value } } |> map(Optional.init)
        let stats: Signal<MessageReadStats?, NoError> = context.engine.messages.messageReadStats(id: message.id)
        let reactions = reactionList.state |> map(Optional.init)
        let combined = combineLatest(queue: .mainQueue(), reactions, stats, customFiles)
        disposable.set(combined.start(next: { [weak self] reactions, stats, files in
            self?.updateState(reactions: reactions, stats: stats, files: files)
        }))
    }

    private func updateState(reactions: EngineMessageReactionListContext.State?, stats: MessageReadStats?, files: [TelegramMediaFile]?) {
        let timestamps = stats?.readTimestamps ?? [:]
        let direct = message.id.peerId.namespace == Namespaces.Peer.CloudUser
        people.removeAll(keepingCapacity: true)
        func record(_ peer: Peer, reaction: MessageReaction.Reaction?, timestamp: Int32?) -> Value {
            let index = people.count
            people.append((peer, reaction, timestamp))
            return .record(["index": .int(index), "reacted": .bool(reaction != nil), "peer": .int(Int(peer.id.toInt64())), "name": .string(peer.displayTitle),
                            "shortName": .string(peer.compactDisplayTitle), "time": timestamp.map { .int(Int($0)) } ?? .null])
        }
        facts["pending"] = .bool(false)
        facts["reactions"] = .list((reactions?.items ?? []).map { record($0.peer._asPeer(), reaction: $0.reaction, timestamp: $0.timestamp ?? timestamps[$0.peer.id]) })
        facts["readers"] = .list((stats?.peers ?? []).map { record($0._asPeer(), reaction: nil, timestamp: timestamps[$0.id]) })
        facts["more"] = .bool(reactions?.canLoadMore == true)
        facts["total"] = .int(reactions?.totalCount ?? 0)
        references = (files ?? []).compactMap { $0.emojiReference }.uniqueElements
        facts["packs"] = .int(references.count)
        render()
    }

    private func render(displayOnly: Bool = false) {
        let chatInteraction = self.chatInteraction
        let message = self.message
        let context = self.context
        let availableReactions = self.availableReactions
        let people = self.people
        let references = self.references
        let placeholder = presentation.grayText.withAlphaComponent(0.5)
        var natives: [String: Any] = ["read.placeholder": placeholder]
        if displayOnly {
            natives["read.avatars"] = avatarStack.row(width: avatarSlot, photos: avatars, placeholder: placeholder, count: avatarCount)
            updateDisplay(.record(LoomRecord(facts)), handler: "avatars", natives: natives)
            return
        }
        let row = update(.record(LoomRecord(facts)), natives: natives, custom: { [weak chatInteraction] fields in
            guard let index = fields["index"]?.asInt, people.indices.contains(index) else { return [] }
            let peer = people[index]
            let title = fields["title"]?.text ?? ""
            let reaction: ReactionPeerMenu.Source?
            if let value = peer.1, let file = availableReactions?.reactions.first(where: { $0.value == value })?.staticIcon {
                reaction = .builtin(file._parse())
            } else if case let .custom(fileId) = peer.1 {
                let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                reaction = .custom(fileId, message.associatedMedia[mediaId] as? TelegramMediaFile)
            } else {
                reaction = nil
            }
            return [ReactionPeerMenu(title: title, handler: {
                chatInteraction?.openInfo(peer.0.id, false, nil, nil)
            }, peer: peer.0, context: context, reaction: reaction, readTimestamp: peer.2, message: message, selfSaved: false, reactionValue: peer.1)]
        }, pick: { [weak chatInteraction] id in
            if let index = id.asInt, people.indices.contains(index) {
                chatInteraction?.openInfo(people[index].0.id, false, nil, nil)
            } else if id.text == "packs" {
                let sources = references.map { ChatMediaStickerPackPreviewSource.emoji($0) }
                ChatMediaUIHooks.shared.showStickerPack(context, context.peerId, sources)
            } else if id.text == "premium", let peer = message.peers[message.id.peerId] {
                LoomScreens.present("premium.privacy_upsell", context: context, state: ["readTime": true, "peerId": .string(String(peer.id.toInt64()))])
            }
        })
        let photos = row["photos"]?.asList?.compactMap { id in people.first { Int($0.0.id.toInt64()) == id.asInt }?.0 } ?? []
        if case let .record(accessory) = row["accessory"] {
            avatarSlot = CGFloat(accessory["slot"]?.asDouble ?? 0)
            avatarCount = accessory["count"]?.asInt ?? 0
        } else {
            avatarSlot = 0
            avatarCount = 0
        }
        updateAvatars(row["loading"] == nil ? photos : nil)
        if avatarSlot > 0 { render(displayOnly: true) }
    }

    static func canViewReadStats(message: Message, chatInteraction: ChatInteraction, appConfig: AppConfiguration) -> Bool {
        
        guard let peer = message.peers[message.id.peerId] else { return false }
        let cached = chatInteraction.presentation.cachedData
        let user = cached as? CachedUserData
        let channel = cached as? CachedChannelData
        let group = peer as? TelegramGroup
        let reactions = message.reactionsAttribute
        let data: Value = .record([
            "scheduled": .bool(chatInteraction.mode == .scheduled), "bot": .bool(peer.isBot),
            "reactions": .int(reactions?.reactions.count ?? 0), "canView": .bool(reactions?.canViewList == true),
            "group": .bool(group != nil), "supergroup": .bool(peer.isSupergroup),
            "size": group.map { .int($0.participantCount) } ?? channel.map { .int(Int($0.participantsSummary.memberCount ?? 0)) } ?? .null,
            "user": .bool(peer is TelegramUser), "privateDates": user.map { .bool($0.flags.contains(.readDatesPrivate)) } ?? .null,
            "incoming": .bool(message.flags.contains(.Incoming)), "own": .bool(message.author?.id == chatInteraction.interactionContext.peerId),
            "action": .bool(message.media.contains { $0 is TelegramMediaAction }),
            "unconsumed": .bool(message.attributes.contains { ($0 as? ConsumableContentMessageAttribute)?.consumed == false }),
            "sent": .int(Int(message.timestamp)), "now": .int(Int(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)),
            "maxSize": (appConfig.data?["chat_read_mark_size_threshold"] as? Double).map { .int(Int($0)) } ?? .null,
            "expiry": (appConfig.data?["chat_read_mark_expire_period"] as? Double).map { .int(Int($0)) } ?? .null
        ])
        return LoomMenuHost.rows("chat.read.menu", bundle: .module, data: data, handler: "visibility").asList?.isEmpty == false
    }

}

extension ContextMenuItem {
    public static func makeItemAvatar(_ item: ContextMenuItem, account: Account, peer: Peer, source: PeerPhoto, selfAsSaved: Bool = true) {
        let signal:Signal<(CGImage?, Bool), NoError>
        
        if peer.id == account.peerId, selfAsSaved {
            let icon = theme.icons[.searchSaved]
            signal = Signal.single((renderEmptyPhoto(NSMakeSize(18, 18), type: .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(10, 10)), cornerRadius: nil), bubble: false), true)) |> deliverOnMainQueue
        } else {
            signal = peerAvatarImage(account: account, photo: source, displayDimensions: NSMakeSize(18 * System.backingScale, 18 * System.backingScale), font: .avatar(13), genCap: true, synchronousLoad: false) |> deliverOnMainQueue
        }
        item.contextObject = signal.start(next: { [weak item] image, _ in
            if let image = image {
                item?.image = NSImage(cgImage: image, size: NSMakeSize(18, 18))
            }
        })
    }
    
}

extension ContextMenuItem {
    public static func checkPremiumRequired(_ item: ContextMenuItem, context: any AccountContextProtocol, peer: Peer) {
        if let peer = peer as? TelegramUser, peer.maybePremiumRequired, !context.isPremium {
            let premRequired = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peer.id))
            |> filter { $0 is CachedUserData }
            |> take(1)
            |> deliverOnMainQueue

            _ = premRequired.startStandalone(next: { [weak item] _ in
                let image = TelegramThemeHooks.shared.image(.menuLock)
                item?.state = .on
                item?.stateOnImage = image
                item?.handler = {
                    LoomAppUI.toast(L.peer.forwardPremiumRequired(peer.compactDisplayTitle), button: L.alert.learnMore, for: context.window, callback: { _ in
                        AppActions.perform(.featureShowPremiumBoarding, context, (context.window, nil, false, nil, nil))
                    })
                }
                item?.redraw()
                
            })
        }
    }
}

func forwardMenuTopicItems(_ list: [EngineChatList.Item], canSend: (EngineChatList.Item) -> Bool) -> [EngineChatList.Item] {
    let data = list.enumerated().map { index, item -> Value in
        .record(["index": .int(index), "topic": .bool(item.threadData != nil), "allowed": .bool(item.threadData != nil && canSend(item)),
                 "general": .bool(item.id == .forum(1)), "hidden": .bool(item.threadData?.isHidden == true)])
    }
    let indices = LoomMenuHost.rows("chat.forward.targets.menu", bundle: .module, data: .list(data), handler: "topics")
    return (indices.asList ?? []).compactMap { id in
        guard let index = id.asInt, list.indices.contains(index) else { return nil }
        return list[index]
    }
}

private func forwardTopicMenuItem(_ item: EngineChatList.Item, in peer: Peer, context: any AccountContextProtocol, callback: @escaping (PeerId, Int64?) -> Void) -> ContextMenuItem? {
    guard let threadData = item.threadData else {
        return nil
    }
    let threadId: Int64?
    if case let .forum(id) = item.id {
        threadId = id
    } else {
        threadId = nil
    }
    let threadMessage = item.messages.first
    let threadPeer = threadId.flatMap { peer.isMonoForum ? threadMessage?.peers[PeerId($0)] : nil }
    let data: Value = .record(["name": .string(threadData.info.title), "peerName": threadPeer.map { .string($0.displayTitle) } ?? .null])
    let items = LoomMenuHost.items("chat.forward.targets.menu", bundle: .module, data: data, handler: "topic") { id in
        if id.text == "forward", let threadId { callback(peer.id, threadId) }
    }
    guard let menuItem = items.first else { return nil }
    if let threadPeer {
        ContextMenuItem.makeItemAvatar(menuItem, account: context.account, peer: threadPeer, source: .peer(threadPeer, threadPeer.smallProfileImage, threadPeer.namePeerColor, peerDisplayLetters(threadPeer), threadMessage?._asMessage(), nil))
    } else {
        ContextMenuItem.makeItemAvatar(menuItem, account: context.account, peer: peer, source: .topic(threadData.info, threadId == 1))
    }
    ContextMenuItem.checkPremiumRequired(menuItem, context: context, peer: peer)
    return menuItem
}

private final class ReadReactionMenuArtwork: LoomHostedLayer {
    private let sticker: InlineStickerItemLayer
    private let isLite: Bool

    var layer: CALayer { sticker }
    var playsMedia: Bool { true }

    init(_ sticker: InlineStickerItemLayer, isLite: Bool) {
        self.sticker = sticker
        self.isLite = isLite
        sticker.isPlayable = false
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}

    func hosted(in view: NSView?) {
        sticker.superview = view
    }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && !isLite
    }
}

public final class ReactionPeerMenu : ContextMenuItem {
    public enum Source : Equatable {
        case builtin(TelegramMediaFile)
        case custom(Int64, TelegramMediaFile?)
        case stars(TelegramMediaFile, TelegramMediaFile?)
    }

    static func canModerate(message: Message?, accountPeerId: PeerId, reactionPeerId: PeerId, reaction: MessageReaction.Reaction?) -> Bool {
        guard let message, accountPeerId != reactionPeerId, let reaction else {
            return false
        }
        switch reaction {
        case .builtin, .custom:
            return canDeleteReactionsInChat(message: message)
        case .stars:
            return false
        }
    }
    public enum Destination {
        case common
        case forward(callback: (PeerId, Int64?)->Void, canSelect: (Peer)->Bool)
    }
    private let context: any AccountContextProtocol
    private let reaction: Source?
    private let peer: Peer
    private let readTimestamp: Int32?
    private let disposable = MetaDisposable()
    private let afterNameBadge: CGImage?
    private let analyticsContext: AnalyticsContext
    private var moderationBinding: ReactionPeerModerationBinding?

    public init(title: String, handler:@escaping()->Void, peer: Peer, context: any AccountContextProtocol, reaction: Source?, readTimestamp: Int32? = nil, message: Message? = nil, destination: Destination = .common, afterNameBadge: CGImage? = nil, removeTail: Bool = true, overrideWidth: CGFloat? = nil, selfSaved: Bool = true, reactionValue: MessageReaction.Reaction? = nil, analyticsContext: AnalyticsContext? = nil) {
        let inherited = message?.containsSecretMedia == true ? Analytics.shared.unresolvedContext() : (analyticsContext ?? Analytics.shared.unresolvedContext())
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message?.id.peerId ?? peer.id, inherited: inherited).restricting(peerId: peer.id)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        self.analyticsContext = origin
        self.reaction = reaction
        self.peer = peer
        self.context = context
        self.readTimestamp = readTimestamp
        self.afterNameBadge = afterNameBadge

        super.init(title, handler: handler, removeTail: removeTail, overrideWidth: overrideWidth)

        if case .common = destination, let message, let reactionValue, peer.id != context.peerId, reactionValue != .stars {
            let timestamp = readTimestamp.map { stringForRelativeTimestamp(relativeTimestamp: $0, relativeTo: context.timestamp) }
            let binding = ReactionPeerModerationBinding(item: self, message: message, accountPeerId: context.peerId, reactionPeerId: peer.id, reaction: reactionValue, timestamp: timestamp, openProfile: {
                origin.withChatPresentation { handler() }
            }, deleteReaction: { [weak self] message in
                guard let self else { return }
                let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message.id.peerId, inherited: self.analyticsContext).restricting(peerId: peer.id)
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                let messageId = message.id
                let currentState = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId), TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId)) |> deliverOnMainQueue
                _ = origin.preservingPresentation(currentState).startStandalone(next: { currentMessage, currentPeer in
                    guard let message = reactionPeerModerationMessage(messageId: messageId, message: currentMessage?._asMessage(), peer: currentPeer?._asPeer()),
                          Self.canModerate(message: message, accountPeerId: context.peerId, reactionPeerId: peer.id, reaction: reactionValue) else { return }
                    let confirmationPresentation = origin.beginPresentation()
                    LoomAppUI.ask(reactionPeerModerationConfirmation(peer: peer), title: L.deleteGroupMessages.deleteAllReactions, ok: L.confirm.delete, for: context.window) { answer in
                        defer { confirmationPresentation.end() }
                        guard answer.ok else { return }
                        let presentation = origin.beginPresentation()
                        defer { presentation.end() }
                        let refreshedState = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId), TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId)) |> deliverOnMainQueue
                        _ = origin.preservingPresentation(refreshedState).startStandalone(next: { refreshedMessage, refreshedPeer in
                            guard let message = reactionPeerModerationMessage(messageId: messageId, message: refreshedMessage?._asMessage(), peer: refreshedPeer?._asPeer()),
                                  Self.canModerate(message: message, accountPeerId: context.peerId, reactionPeerId: peer.id, reaction: reactionValue) else { return }
                            _ = origin.preservingPresentation(context.engine.messages.deleteReaction(messageId: messageId, authorId: peer.id)).startStandalone()
                        })
                    }

                })
            })
            self.moderationBinding = binding
            let currentPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: message.id.peerId)) |> deliverOnMainQueue
            disposable.set(origin.preservingPresentation(currentPeer).start(next: { [weak binding] currentPeer in
                binding?.update(peer: currentPeer?._asPeer())
            }))
        }

        if peer.isCommunity, case let .forward(callback, canSelect) = destination {
            context.account.viewTracker.forceUpdateCachedPeerData(peerId: peer.id)

            let linkedPeerIds: Signal<[PeerId], NoError> = context.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Peer.CachedData(id: peer.id)
            )
            |> mapToSignal { cachedData -> Signal<[PeerId], NoError> in
                guard let cachedData = cachedData as? CachedCommunityData else {
                    return .never()
                }
                return .single(cachedData.linkedPeers.compactMap { linkedPeer in
                    return linkedPeer.peerId == peer.id ? nil : linkedPeer.peerId
                })
            }
            |> distinctUntilChanged

            let signal: Signal<[Peer], NoError> = linkedPeerIds
            |> mapToSignal { peerIds -> Signal<[Peer], NoError> in
                if peerIds.isEmpty {
                    return .single([])
                }
                return context.engine.data.subscribe(
                    EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })
                )
                |> map { peers -> [Peer] in
                    return peerIds.compactMap { peerId in
                        guard let peer = peers[peerId] ?? nil else {
                            return nil
                        }
                        return peer._asPeer()
                    }
                }
            }
            |> take(1)
            |> deliverOnMainQueue
            disposable.set(signal.start(next: { [weak self] peers in
                let data = peers.enumerated().map { index, linkedPeer -> Value in
                    .record(["index": .int(index), "community": .bool(linkedPeer.isCommunity),
                             "allowed": .bool(!linkedPeer.isCommunity && canSelect(linkedPeer)), "name": .string(linkedPeer.displayTitle)])
                }
                let items = LoomMenuHost.items("chat.forward.targets.menu", bundle: .module, data: .list(data), handler: "community", custom: { fields in
                    guard let index = fields["index"]?.asInt, peers.indices.contains(index) else { return [] }
                    let linkedPeer = peers[index]
                    return [ReactionPeerMenu(title: fields["title"]?.text ?? "", handler: {
                        callback(linkedPeer.id, nil)
                    }, peer: linkedPeer, context: context, reaction: nil, message: message, destination: destination)]
                }, pick: { _ in })
                if !items.isEmpty {
                    self?.documentSubmenu = LoomMenuHost.menu(items)
                }
            }))
        } else if peerIsChannelForum(peer) || (peer.isAdmin && peer.isMonoForum), case let .forward(callback, _) = destination {
            let menu = LoomMenuHost.menu([])
            self.documentSubmenu = menu
            menu.asyncItemsProvider = { [weak self] completion in
                let signal = (chatListViewForLocation(chatListLocation: .forum(peerId: peer.id), location: .Initial(100, nil), filter: nil, account: context.account) |> filter { !$0.list.isLoading } |> map(\.list.items)) |> take(1) |> deliverOnMainQueue
                return signal.start(next: { list in
                    let topics = forwardMenuTopicItems(list, canSend: { item in
                        peer.canSendMessage(true, media: message?.media.first, threadData: item.threadData)
                    })
                    if topics.isEmpty, let self {
                        self.documentSubmenu = nil
                        self.redraw()
                    }
                    completion(topics.compactMap { forwardTopicMenuItem($0, in: peer, context: context, callback: callback) })
                })
            }
        }
        ContextMenuItem.makeItemAvatar(self, account: context.account, peer: peer, source: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), message, nil), selfAsSaved: selfSaved)
        if !peer.isCommunity, moderationBinding == nil {
            ContextMenuItem.checkPremiumRequired(self, context: context, peer: peer)
        }
    }
    
    deinit {
        disposable.dispose()
    }
    
    private lazy var avatarPlaceholder = MessageMenuAvatars()

    private lazy var statusArtwork: LoomMenuLayerAccessory? = {
        guard peer.id != context.peerId, let size = PremiumStatusControl.controlSize(peer, false, left: false) else { return nil }
        let peer = self.peer
        let context = self.context
        return LoomMenuLayerAccessory(size: size) {
            LoomEmojiStatusLayer(peer: peer, account: context.account, context: context, isBig: false, selected: false)
        }
    }()

    private lazy var reactionArtwork: LoomMenuLayerAccessory? = {
        guard let reaction else { return nil }
        let context = self.context
        let size = NSMakeSize(16, 16)
        return LoomMenuLayerAccessory(size: size) {
            let layer: InlineStickerItemLayer
            switch reaction {
            case let .custom(fileId, file):
                layer = .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size)
            case let .builtin(file):
                layer = .init(account: context.account, file: file, size: size)
            case let .stars(file, _):
                layer = .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: file.fileId.id, file: file, emoji: ""), size: size)
            }
            return ReadReactionMenuArtwork(layer, isLite: context.isLite(.emoji))
        }
    }()

    public override var rowFields: [String: Any] {
        var fields: [String: Any] = [:]
        if image == nil, itemImage == nil {
            let colors = (owningMenu?.presentationPalette as? ColorPalette) ?? theme.colors
            fields["drawable"] = avatarPlaceholder.row(width: 18, photos: nil, placeholder: colors.grayIcon.withAlphaComponent(0.14), count: 1)
        }
        if let statusArtwork {
            fields["nameMark"] = ["layer": statusArtwork, "label": PremiumStatusControl.accessibilityLabel(peer, left: false) ?? ""] as [String: Any]
        }
        if let afterNameBadge {
            fields["afterName"] = ["image": afterNameBadge, "width": afterNameBadge.backingSize.width, "height": afterNameBadge.backingSize.height] as [String: Any]
        }
        if let reactionArtwork {
            fields["accessory"] = ["layer": reactionArtwork, "gap": documentSubmenu != nil ? 6 : 0] as [String: Any]
            fields["extra"] = 7
        }
        if let readTimestamp {
            let string = stringForRelativeTimestamp(relativeTimestamp: readTimestamp, relativeTo: context.timestamp)
            fields["minTitle"] = LoomTextMeasure.containerSize(string, font: .medium(.text), width: .greatestFiniteMagnitude).width
            if documentSubmenu == nil {
                fields["hoverText"] = string
                fields["hoverLottie"] = reaction != nil ? MenuAnimation.menu_reactions.rawValue : MenuAnimation.menu_seen.rawValue
            }
        }
        return fields
    }

}

func stringForRelativeTimestamp(relativeTimestamp: Int32, relativeTo timestamp: Int32) -> String {
    var t: time_t = time_t(relativeTimestamp)
    var timeinfo: tm = tm()
    localtime_r(&t, &timeinfo)
    
    var now: time_t = time_t(timestamp)
    var timeinfoNow: tm = tm()
    localtime_r(&now, &timeinfoNow)
    
    let dayDifference = timeinfo.tm_yday - timeinfoNow.tm_yday
    
    let hours = timeinfo.tm_hour
    let minutes = timeinfo.tm_min
    
    if dayDifference == 0 {
        return L.time.todayAt(stringForShortTimestamp(hours: hours, minutes: minutes))
    } else {
        return DateSelectorUtil.chatFullDateFormatter.string(from: Date.init(timeIntervalSince1970: TimeInterval(relativeTimestamp)))
    }
}

final class MessageContainsPacksMenuItem : ContextMenuItem {
   
    init(title: String, handler:@escaping()->Void) {
        super.init(title, handler: handler, itemImage: MenuAnimation.menu_smile.rawValue, removeTail: false)
    }

    override var rowFields: [String: Any] {
        return ["height": 39, "wrap": 0, "textTop": 4]
    }

}

final class MessageAuthorMenuItem : ContextMenuItem {
   
    fileprivate var peerId: PeerId?
    
    init(handler:@escaping(PeerId)->Void, messageId: MessageId, context: any AccountContextProtocol) {
        var invoke:()->Void = { }
        super.init("", handler: {
            invoke()
        }, removeTail: false)
        
        invoke = { [weak self] in
            if let peerId = self?.peerId {
                handler(peerId)
            }
        }
        let signal = context.engine.messages.requestMessageAuthor(id: messageId) |> deliverOnMainQueue
        authorDisposable.set(signal.startStrict(next: { [weak self] peer in
            guard let self, let peer else { return }
            self.peerId = peer.id
            self.title = L.monoforum.sentBy(peer._asPeer().displayTitle)
        }))
    }

    private let authorDisposable = MetaDisposable()

    deinit {
        authorDisposable.dispose()
    }

}
