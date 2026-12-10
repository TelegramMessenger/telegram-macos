import ImageDecodeXPC
import ChatPermissions
import Foundation
import AppAnalytics
import TelegramCore
import SwiftSignalKit
import TGUIKit
import Postbox
import AppKit
import TelegramMedia
import LocalAnimations
import Localization
import PremiumStatusViews
import FeatureNavigation
import InputDataUI
import Strings
import TelegramContext
import InlineStickers
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import AlertsUI

public func canDeleteReactionsInChat(message: Message) -> Bool {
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

func reactionPeerModerationMenu(openProfile: @escaping () -> Void, deleteReaction: @escaping () -> Void, timestamp: String? = nil) -> ContextMenu {
    let menu = ContextMenu()
    menu.addItem(ContextMenuItem(L.chat.contextPeerOpenInfo, handler: openProfile, itemImage: MenuAnimation.menu_open_profile.value))
    menu.addItem(ContextMenuItem(L.deleteGroupMessages.deleteAllReactions, handler: deleteReaction, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
    if let timestamp {
        menu.addItem(ContextSeparatorItem())
        let item = ContextMenuItem(timestamp, itemImage: MenuAnimation.menu_reactions.value, removeTail: false)
        item.isEnabled = false
        menu.addItem(item)
    }
    return menu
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
            if item.submenu == nil {
                item.submenu = reactionPeerModerationMenu(openProfile: openProfile, deleteReaction: { [weak self] in
                    guard let self, let message = self.currentMessage,
                          ReactionPeerMenu.canModerate(message: message, accountPeerId: self.accountPeerId, reactionPeerId: self.reactionPeerId, reaction: self.reaction) else {
                        return
                    }
                    self.deleteReaction(message)
                }, timestamp: timestamp)
            }
            item.handler = nil
        } else {
            item.submenu = nil
            item.handler = openProfile
        }
        item.redraw?()
    }
}

public enum MessageReadMenuState {
    case loading
    case stats(read: [Peer]?, readTimestamps: [PeerId: Int32], reactions: EngineMessageReactionListContext.State?, customFiles: [TelegramMediaFile]?)
    public var isEmpty: Bool {
        switch self {
        case .loading:
            return false
        case let .stats(read, _ , reactions, _):
            var readIsEmpty = true
            var reactionsIsEmpty = true
            if let read = read {
                readIsEmpty = read.isEmpty
            }
            if let reactions = reactions {
                reactionsIsEmpty = reactions.items.isEmpty
            }
            return readIsEmpty && reactionsIsEmpty
        }
    }
    
    public func isLoading(_ message: Message, context: any AccountContextProtocol) -> Bool {
        return self.text(message, context: context).isEmpty
    }
    
    public var emojiReferences: [StickerPackReference] {
        switch self {
        case .loading:
            return []
        case let .stats(_, _, _, files):
            return files?.compactMap { $0.emojiReference } ?? []
        }
    }
    
    public func photos(_ message: Message) -> [Peer] {
        switch self {
        case .loading:
            return []
        case let .stats(read, _, reactions, _):
            var photos:[Peer] = []
            if message.id.peerId.namespace == Namespaces.Peer.CloudUser {
                return []
            }
            if let reactions = reactions {
                photos = Array(reactions.items.map { $0.peer._asPeer() }.prefix(3))
            }
            if photos.isEmpty {
                if photos.count < 3, let read = read {
                    let read = read.filter { read in
                        return !photos.contains(where: { $0.id == read.id })
                    }
                    photos += Array(read.prefix(3 - photos.count))
                }
            }
            var contains:Set<PeerId> = Set()
            photos = photos.reduce([], { current, value in
                if !contains.contains(value.id) {
                    contains.insert(value.id)
                    return current + [value]
                }
                return current
            })
            return photos
        }
    }
    
    public var peers:[(Peer, MessageReaction.Reaction?, Int32?)] {
        switch self {
        case let .stats(read, readTimestamps, reactions, _):
            let readPeers = read ?? []
            let reactionPeers = reactions?.items.map { ($0.peer._asPeer(), $0.reaction, $0.timestamp ?? readTimestamps[$0.peer.id]) } ?? []
            let read:[(Peer, MessageReaction.Reaction?, Int32?)] = readPeers.map { ($0, nil, readTimestamps[$0.id]) }.filter({ value in
                return !reactionPeers.contains(where: {
                    $0.0.id == value.0.id
                })
            })
            return reactionPeers + read
        default:
            return []
        }
    }
 
    
    public func text(_ message: Message, context: any AccountContextProtocol) -> String {
        switch self {
        case let .stats(read, readTimestamps, reactions, _):
            if let reactions = reactions, !reactions.items.isEmpty {
                if let read = read, read.count > reactions.totalCount {
                    return L.chat.contextReacted("\(reactions.totalCount)", "\(read.count)")
                } else {
                    return L.chat.contextReactedFast(reactions.totalCount)
                }
            } else if let peers = read {
                if peers.isEmpty {
                    if message.id.peerId.namespace == Namespaces.Peer.CloudUser {
                        return L.chat.messageReadStatsShowDate
                    } else {
                        return L.chat.messageReadStatsEmptyViews
                    }
                } else if peers.count == 1 {
                    if message.id.peerId.namespace == Namespaces.Peer.CloudUser, let readTimestamp = readTimestamps[peers[0].id] {
                        return stringForRelativeTimestamp(relativeTimestamp: readTimestamp, relativeTo: context.timestamp)
                    }
                    return peers[0].compactDisplayTitle.prefixWithDots(20)
                } else {
                    if let media = message.anyMedia as? TelegramMediaFile {
                        if media.isInstantVideo {
                            return L.chat.messageReadStatsWatched(peers.count)
                        } else if media.isVoice {
                            return L.chat.messageReadStatsListened(peers.count)
                        } else {
                            return L.chat.messageReadStatsSeen(peers.count)
                        }
                    } else {
                        return L.chat.messageReadStatsSeen(peers.count)
                    }
                }
            } else {
                if message.id.peerId.namespace == Namespaces.Peer.CloudUser {
                    return L.chat.messageReadStatsShowDate
                } else {
                    return L.chat.messageReadStatsEmptyViews
                }
            }
        case .loading:
            if let attr = message.reactionsAttribute {
                let count = attr.reactions.reduce(0, {
                    $0 + Int($1.count)
                })
                if count != 0 {
                    return L.chat.contextReactedFast(count)
                } else {
                    return ""
                }
            } else {
                return ""
            }
        }
    }
}






public final class MessageReadMenuItem : ContextMenuItem {
    
   
        
    fileprivate let context: any AccountContextProtocol
    fileprivate let message: Message
    private let chatInteraction: ChatInteraction
    private let availableReactions: AvailableReactions?
    public init(context: any AccountContextProtocol, chatInteraction: ChatInteraction, message: Message, availableReactions: AvailableReactions?) {
        self.context = context
        self.message = message
        self.availableReactions = availableReactions
        self.chatInteraction = chatInteraction
        super.init("", handler: nil, itemImage: message.hasReactions ? MenuAnimation.menu_reactions.value : MenuAnimation.menu_seen.value, removeTail: true)
        self.title = readState.text(message, context: context)
    }
    
    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    

    private var readState: MessageReadMenuState = .loading
    private var started = false
    private let disposable = MetaDisposable()
    private let avatarsDisposable = MetaDisposable()
    private var avatarIds: [PeerId]?
    private var avatars: CGImage?
    private var reactionList: EngineMessageReactionListContext?
    private let readMenu = ContextMenu()

    deinit {
        disposable.dispose()
        avatarsDisposable.dispose()
    }

    private var presentation: AppMenu.Presentation {
        return (menu as? ContextMenu)?.presentation ?? .current(theme.colors)
    }

    public override var rowFields: [String: Any] {
        if !started {
            started = true
            load()
        }
        let isLoading = readState.isLoading(message, context: context)
        var fields: [String: Any] = [:]
        if isLoading {
            fields["loading"] = presentation.disabledTextColor.withAlphaComponent(0.5)
        }
        guard !isPrivate else {
            fields["minTitle"] = reservedTitleWidth
            return fields
        }
        let ids: [PeerId]? = isLoading ? nil : (readState.isEmpty ? [] : readState.photos(message).map { $0.id })
        updateAvatars(ids, isLoading: isLoading)
        let visibleAvatars = ids?.isEmpty == true ? nil : avatars
        let reservedSlot = MessageReadMenuItem.avatarsWidth(reservedAvatarCount)
        var slot = reservedSlot
        if case .stats = readState, let ids {
            slot = max(MessageReadMenuItem.avatarsWidth(ids.count), visibleAvatars?.backingSize.width ?? 0)
        }
        var accessory: [String: Any] = ["slot": slot, "height": MessageReadMenuItem.avatarSize, "gap": CGFloat(4)]
        if let visibleAvatars {
            accessory["image"] = visibleAvatars
            accessory["width"] = visibleAvatars.backingSize.width
        }
        fields["accessory"] = accessory
        fields["arrowSpace"] = true
        if isLoading {
            fields["extra"] = reservedTitleWidth + MessageReadMenuItem.arrowSpacing
        } else {
            fields["minTitle"] = reservedTitleWidth + reservedSlot - slot
            fields["fixedTitle"] = true
        }
        return fields
    }

    private static let arrowSpacing: CGFloat = 23
    private static let avatarSize: CGFloat = 18

    private static func avatarsWidth(_ count: Int) -> CGFloat {
        return count > 0 ? avatarSize * CGFloat(count) - CGFloat(count - 1) : 0
    }

    private var isPrivate: Bool {
        return message.id.peerId.namespace == Namespaces.Peer.CloudUser
    }

    private var reactionCount: Int {
        return message.reactionsAttribute?.reactions.reduce(0, { $0 + Int($1.count) }) ?? 0
    }

    private var reservedAvatarCount: Int {
        return reactionCount > 0 ? min(3, reactionCount) : 3
    }

    private lazy var reservedTitleWidth: CGFloat = {
        let candidates: [String]
        if reactionCount > 0 {
            candidates = [L.chat.contextReacted("\(reactionCount)", "999"), L.chat.contextReactedFast(reactionCount)]
        } else if isPrivate {
            candidates = [
                L.chat.messageReadStatsShowDate,
                stringForRelativeTimestamp(relativeTimestamp: message.timestamp, relativeTo: context.timestamp),
                stringForRelativeTimestamp(relativeTimestamp: context.timestamp, relativeTo: context.timestamp)
            ]
        } else {
            let file = message.anyMedia as? TelegramMediaFile
            let seen = file?.isInstantVideo == true ? L.chat.messageReadStatsWatched(99) : file?.isVoice == true ? L.chat.messageReadStatsListened(99) : L.chat.messageReadStatsSeen(99)
            candidates = [seen, L.chat.messageReadStatsEmptyViews]
        }
        return candidates.map { self.titleWidth($0) }.max() ?? 0
    }()

    private var measuredTitle: (title: String, width: CGFloat)?

    private func titleWidth(_ string: String) -> CGFloat {
        if let measuredTitle, measuredTitle.title == string {
            return measuredTitle.width
        }
        let attr: NSAttributedString = .initialize(string: string, color: theme.colors.text, font: .normal(.text))
        let width = ceil(attr.sizeFittingWidth(.greatestFiniteMagnitude).width) + 2
        measuredTitle = (string, width)
        return width
    }

    private func updateAvatars(_ ids: [PeerId]?, isLoading: Bool) {
        guard ids != avatarIds || (avatars == nil && ids == nil) else { return }
        avatarIds = ids
        let size = NSMakeSize(18, 18)
        if ids == nil {
            let image = generateImage(size, scale: System.backingScale, rotatedContext: { size, ctx in
                ctx.clear(size.bounds)
                ctx.setFillColor(self.presentation.disabledTextColor.withAlphaComponent(0.5).cgColor)
                ctx.fillEllipse(in: size.bounds)
            })!
            avatars = MessageReadMenuItem.compose([image, image, image], size: size)
            avatarsDisposable.set(nil)
            return
        }
        let peers = readState.photos(message)
        guard !peers.isEmpty else {
            avatars = nil
            avatarsDisposable.set(nil)
            return
        }
        let context = self.context
        let signal: Signal<[(CGImage?, Bool)], NoError> = combineLatest(peers.map { peer in
            return peerAvatarImage(account: context.account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(size.width * System.backingScale, size.height * System.backingScale), font: .avatar(13), genCap: true, synchronousLoad: false)
        })
        avatarsDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] values in
            guard let self else { return }
            self.avatars = MessageReadMenuItem.compose(values.compactMap { $0.0 }, size: size)
            self.redraw?()
        }))
    }

    static func compose(_ images: [CGImage], size: NSSize) -> CGImage? {
        let count = CGFloat(images.count)
        guard count > 0 else { return nil }
        let viewSize = NSMakeSize(size.width * count - (count - 1) * 1, size.height)
        return generateImage(viewSize, contextGenerator: { viewSize, context in
            context.clear(viewSize.bounds)
            let mergedImageSize: CGFloat = viewSize.height
            let mergedImageSpacing: CGFloat = viewSize.height - 2
            context.setBlendMode(.copy)
            var currentX = mergedImageSize + mergedImageSpacing * (count - 1) - mergedImageSize
            for image in images {
                let imageRect = CGRect(origin: CGPoint(x: currentX, y: 0.0), size: CGSize(width: mergedImageSize, height: mergedImageSize))
                context.setFillColor(NSColor.clear.cgColor)
                context.fillEllipse(in: imageRect.insetBy(dx: -1.0, dy: -1.0))
                context.draw(image, in: imageRect)
                currentX -= mergedImageSpacing
            }
        }, scale: System.backingScale)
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
        let readStats: Signal<MessageReadMenuState, NoError> = .single((nil, nil, nil)) |> then(combined)
            |> deliverOnMainQueue
            |> map { reactions, readStats, customFiles in
                if reactions == nil && readStats == nil {
                    return .loading
                } else {
                    return .stats(read: readStats?.peers.map { $0._asPeer() }, readTimestamps: readStats?.readTimestamps ?? [:], reactions: reactions, customFiles: customFiles)
                }
            }
        disposable.set(readStats.start(next: { [weak self] state in
            self?.updateState(state)
        }))
    }

    private func updateState(_ state: MessageReadMenuState) {
        self.readState = state
        let chatInteraction = self.chatInteraction
        let message = self.message
        let context = self.context
        let availableReactions = self.availableReactions
        let makeItem: (_ peer: (Peer, MessageReaction.Reaction?, Int32?)) -> ContextMenuItem = { [weak chatInteraction] peer in
            let title = peer.0.displayTitle.prefixWithDots(25)
            let reaction: ReactionPeerMenu.Source?
            if let value = peer.1 {
                let file = availableReactions?.reactions.first(where: {
                    $0.value == value
                })?.staticIcon
                if let file = file {
                    reaction = .builtin(file._parse())
                } else {
                    switch value {
                    case let .custom(fileId):
                        let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                        reaction = .custom(fileId, message.associatedMedia[mediaId] as? TelegramMediaFile)
                    default:
                        reaction = nil
                    }
                }
            } else {
                reaction = nil
            }
            return ReactionPeerMenu(title: title, handler: {
                chatInteraction?.openInfo(peer.0.id, false, nil, nil)
            }, peer: peer.0, context: context, reaction: reaction, readTimestamp: peer.2, message: message, selfSaved: false, reactionValue: peer.1)
        }
        var items = readState.peers.map {
            makeItem($0)
        }
        let hasReactions = readState.peers.contains(where: { $0.1 != nil })
        let hasRead = readState.peers.contains(where: { $0.2 != nil })
        if items.count > 1 || hasReactions || hasRead, message.id.peerId.namespace != Namespaces.Peer.CloudUser {
            let references: [StickerPackReference] = readState.emojiReferences.uniqueElements
            if !references.isEmpty {
                items.append(ContextSeparatorItem())
                let sources: [ChatMediaStickerPackPreviewSource] = references.map {
                    .emoji($0)
                }
                let text = L.chat.contextMessageContainsEmoji(sources.count)
                items.append(MessageContainsPacksMenuItem(title: text, handler: {
                    if let preview = ChatMediaUIHooks.shared.makeStickerPackPreview(context, context.peerId, sources) {
                        showModal(with: preview, for: context.window)
                    }
                }, packs: references, context: context))
            }
            readMenu.items = items
            submenu = readMenu
            readMenu.loadMore = { [weak self] in
                guard let self, case let .stats(_, _, reactions, _) = self.readState, let reactions, reactions.canLoadMore else { return }
                self.reactionList?.loadMore()
            }
            handler = nil
        } else {
            submenu = nil
            if readState.isEmpty, !readState.isLoading(message, context: context), message.id.peerId.namespace == Namespaces.Peer.CloudUser, let peer = message.peers[message.id.peerId] {
                handler = {
                    if let controller = AppActions.perform(.featureMakePremiumShowReadStatusModal, context, .init(peer)) ?? nil {
                        showModal(with: controller, for: context.window)
                    }
                }
            } else {
                handler = items.first?.handler
            }
        }
        let title = readState.text(message, context: context)
        if self.title != title {
            self.title = title
        } else {
            redraw?()
        }
    }
    
    public static func canViewReadStats(message: Message, chatInteraction: ChatInteraction, appConfig: AppConfiguration) -> Bool {
        
        guard let peer = message.peers[message.id.peerId] else {
            return false
        }
        
        if chatInteraction.mode == .scheduled {
            return false
        }
        if peer.isBot {
            return false
        }
        
        if let attr = message.reactionsAttribute, !attr.reactions.isEmpty {
            if !attr.canViewList {
                return false
            }
            if peer.isGroup || peer.isSupergroup {
                return true
            }
        }
        
        if message.flags.contains(.Incoming) && message.author?.id != chatInteraction.interactionContext.peerId {
            return false
        }
        for media in message.media {
            if let _ = media as? TelegramMediaAction {
                return false
            }
        }

        for attr in message.attributes {
            if let attr = attr as? ConsumableContentMessageAttribute {
                if !attr.consumed {
                    return false
                }
            }
        }
        var maxParticipantCount = 50
        var maxTimeout = 7 * 86400
        if let data = appConfig.data {
            if let value = data["chat_read_mark_size_threshold"] as? Double {
                maxParticipantCount = Int(value)
            }
            if let value = data["chat_read_mark_expire_period"] as? Double {
                maxTimeout = Int(value)
            }
        }

        switch peer {
        case let channel as TelegramChannel:
            if case .broadcast = channel.info {
                return false
            } else {
                if let cachedData = chatInteraction.presentation.cachedData as? CachedChannelData {
                    let members = cachedData.participantsSummary.memberCount ?? 0
                    if members > maxParticipantCount {
                        return false
                    }
                } else {
                    return false
                }
            }
            
        case let group as TelegramGroup:
            if group.participantCount > maxParticipantCount {
                return false
            }
        case _ as TelegramUser:
            if let cachedData = chatInteraction.presentation.cachedData as? CachedUserData {
                if cachedData.flags.contains(.readDatesPrivate) {
                    return false
                }
            } else {
                return false
            }
        default:
            return false
        }

        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        if Int64(message.timestamp) + Int64(maxTimeout) < Int64(timestamp) {
            return false
        }

        return true
    }

}

extension ContextMenuItem {
    public static func makeItemAvatar(_ item: ContextMenuItem, account: Account, peer: Peer, source: PeerPhoto, selfAsSaved: Bool = true) {
        let signal:Signal<(CGImage?, Bool), NoError>
        
        if peer.id == account.peerId, selfAsSaved {
            let icon = theme.icons.searchSaved
            signal = generateEmptyPhoto(NSMakeSize(18, 18), type: .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(10, 10)), cornerRadius: nil), bubble: false) |> deliverOnMainQueue |> map { ($0, true) }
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
        if let peer = peer as? TelegramUser {
            if peer.maybePremiumRequired, !context.isPremium {
                let premRequired = getCachedDataView(peerId: peer.id, postbox: context.account.postbox)
                |> map { $0 as? CachedUserData }
                |> filter { $0 != nil }
                |> take(1)
                |> map { $0!.flags.contains(.premiumRequired) }
                |> deliverOnMainQueue
                
                _ = premRequired.startStandalone(next: { [weak item] value in
                    //item?.isEnabled = !value
                    let image = TelegramThemeHooks.shared.image(.menuLock)
                    item?.state = .on
                    item?.stateOnImage = image
                    item?.handler = {
                        showModalText(for: context.window, text: L.peer.forwardPremiumRequired(peer.compactDisplayTitle), button: L.alert.learnMore, callback: { _ in
                            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, nil, false, nil, nil))
                        })
                    }
                    item?.redraw?()
                    
                })
            }
        }
    }
}

func forwardMenuTopicItems(_ list: [EngineChatList.Item], canSend: (EngineChatList.Item) -> Bool) -> [EngineChatList.Item] {
    var items = list.reversed().filter { $0.threadData != nil && canSend($0) }
    if let index = items.firstIndex(where: { $0.id == .forum(1) && $0.threadData?.isHidden == true }) {
        items.insert(items.remove(at: index), at: 0)
    }
    return items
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
    let menuItem = ContextMenuItem(threadData.info.title, handler: {
        if let threadId {
            callback(peer.id, threadId)
        }
    })
    let threadMessage = item.messages.first
    if let threadId, peer.isMonoForum, let threadPeer = threadMessage?.peers[PeerId(threadId)] {
        ContextMenuItem.makeItemAvatar(menuItem, account: context.account, peer: threadPeer, source: .peer(threadPeer, threadPeer.smallProfileImage, threadPeer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(threadPeer), threadMessage?._asMessage(), nil))
        menuItem.title = threadPeer.displayTitle
    } else {
        ContextMenuItem.makeItemAvatar(menuItem, account: context.account, peer: peer, source: .topic(threadData.info, threadId == 1))
    }
    menuItem.attributedTitle = NSAttributedString(string: String(decoding: menuItem.title.utf16.prefix(16_384), as: UTF16.self), attributes: [.font: NSFont.medium(.text), .foregroundColor: theme.colors.text])
    ContextMenuItem.checkPremiumRequired(menuItem, context: context, peer: peer)
    return menuItem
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
    private let destination: Destination
    private let readTimestamp: Int32?
    private let disposable = MetaDisposable()
    private let afterNameBadge: CGImage?
    private let message: Message?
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
        self.destination = destination
        self.readTimestamp = readTimestamp
        self.afterNameBadge = afterNameBadge
        self.message = message

        super.init(title, handler: handler, removeTail: removeTail, overrideWidth: overrideWidth)

        if case .common = destination, let message, let reactionValue, peer.id != context.peerId, reactionValue != .stars {
            let timestamp = readTimestamp.map { stringForRelativeTimestamp(relativeTimestamp: $0, relativeTo: context.timestamp) }
            let binding = ReactionPeerModerationBinding(item: self, message: message, accountPeerId: context.peerId, reactionPeerId: peer.id, reaction: reactionValue, timestamp: timestamp, openProfile: {
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                handler()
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
                    verifyAlert(for: context.window, header: L.deleteGroupMessages.deleteAllReactions, information: reactionPeerModerationConfirmation(peer: peer), ok: L.confirm.delete, successHandler: { _ in
                        let presentation = origin.beginPresentation()
                        defer { presentation.end() }
                        let refreshedState = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId), TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId)) |> deliverOnMainQueue
                        _ = origin.preservingPresentation(refreshedState).startStandalone(next: { refreshedMessage, refreshedPeer in
                            guard let message = reactionPeerModerationMessage(messageId: messageId, message: refreshedMessage?._asMessage(), peer: refreshedPeer?._asPeer()),
                                  Self.canModerate(message: message, accountPeerId: context.peerId, reactionPeerId: peer.id, reaction: reactionValue) else { return }
                            _ = origin.preservingPresentation(context.engine.messages.deleteReaction(messageId: messageId, authorId: peer.id)).startStandalone()
                        })
                    }, onDeinit: {
                        confirmationPresentation.end()
                    })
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
                let menu = ContextMenu()
                for linkedPeer in peers {
                    if linkedPeer.isCommunity || !canSelect(linkedPeer) {
                        continue
                    }
                    let menuItem = ReactionPeerMenu(
                        title: linkedPeer.displayTitle,
                        handler: {
                            callback(linkedPeer.id, nil)
                        },
                        peer: linkedPeer,
                        context: context,
                        reaction: nil,
                        message: message,
                        destination: destination
                    )
                    menu.addItem(menuItem)
                }
                if !menu.items.isEmpty {
                    self?.submenu = menu
                }
            }))
        } else if TelegramUtilsHooks.shared.peerIsForum(peer) || (peer.isAdmin && peer.isMonoForum), case let .forward(callback, _) = destination {
            let menu = ContextMenu()
            self.submenu = menu
            menu.asyncItemsProvider = { [weak self] completion in
                let signal = ChatHistoryUIHooks.shared.forumChatListItems(peer.id, context.account) |> take(1) |> deliverOnMainQueue
                return signal.start(next: { list in
                    let topics = forwardMenuTopicItems(list, canSend: { item in
                        peer.canSendMessage(true, media: message?.media.first, threadData: item.threadData)
                    })
                    if topics.isEmpty, let self {
                        self.submenu = nil
                        self.redraw?()
                    }
                    completion(topics.compactMap { forwardTopicMenuItem($0, in: peer, context: context, callback: callback) })
                })
            }
        }
        ContextMenuItem.makeItemAvatar(self, account: context.account, peer: peer, source: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), message, nil), selfAsSaved: selfSaved)
        if self.image == nil {
            let size = NSMakeSize(18, 18)
            let presentation = AppMenu.Presentation.current(theme.colors)
            let placeholder = generateImage(size, rotatedContext: { size, ctx in
                ctx.clear(size.bounds)
                ctx.setFillColor(presentation.borderColor.cgColor)
                ctx.fillEllipse(in: size.bounds)
            })!
            self.image = NSImage(cgImage: placeholder, size: size)
        }
        if !peer.isCommunity, moderationBinding == nil {
            ContextMenuItem.checkPremiumRequired(self, context: context, peer: peer)
        }
    }
    
    deinit {
        disposable.dispose()
    }
    
    public override var id: Int64 {
        var value: Hasher = Hasher()
        value.combine(peer.id.toInt64())
        if let reaction = reaction {
            switch reaction {
            case let .builtin(file):
                value.combine("builtin")
                value.combine(file.fileId.id)
            case let .custom(fileId, _):
                value.combine("custom")
                value.combine(fileId)
            case let .stars(file, _):
                value.combine("stars")
                value.combine(file.fileId.id)
            }
        }
        return Int64(value.finalize().hashValue)
    }
    
    private lazy var statusView: ContextMenuRowView? = {
        guard peer.id != context.peerId, let size = PremiumStatusControl.controlSize(peer, false, left: false) else { return nil }
        let peer = self.peer
        let context = self.context
        return ContextMenuRowView(size: size, make: {
            return PremiumStatusControl.control(peer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: false, isSelected: false, cached: nil, animated: false) ?? NSView(frame: NSRect(origin: .zero, size: size))
        })
    }()

    private lazy var reactionView: ContextMenuRowView? = {
        guard let reaction else { return nil }
        let context = self.context
        let size = NSMakeSize(16, 16)
        return ContextMenuRowView(size: size, make: {
            let view = AnimationLayerContainer(frame: NSRect(origin: .zero, size: size))
            let layer: InlineStickerItemLayer
            switch reaction {
            case let .custom(fileId, file):
                layer = .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size)
            case let .builtin(file):
                layer = .init(account: context.account, file: file, size: size)
            case let .stars(file, _):
                layer = .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: file.fileId.id, file: file, emoji: ""), size: size)
            }
            view.updateLayer(layer, isLite: context.isLite(.emoji), animated: false)
            return view
        })
    }()

    public override var rowFields: [String: Any] {
        var fields: [String: Any] = [:]
        if let statusView {
            fields["nameMark"] = ["view": statusView, "label": PremiumStatusControl.accessibilityLabel(peer, left: false) ?? ""] as [String: Any]
        }
        if let afterNameBadge {
            fields["afterName"] = ["image": afterNameBadge, "width": afterNameBadge.backingSize.width, "height": afterNameBadge.backingSize.height] as [String: Any]
        }
        if let reactionView {
            fields["accessory"] = ["view": reactionView, "gap": submenu != nil ? 6 : 0] as [String: Any]
            fields["extra"] = 7
        }
        if let readTimestamp {
            let string = stringForRelativeTimestamp(relativeTimestamp: readTimestamp, relativeTo: context.timestamp)
            let attr: NSAttributedString = .initialize(string: string, color: theme.colors.text, font: .medium(.text))
            fields["minTitle"] = attr.sizeFittingWidth(.greatestFiniteMagnitude).width
            if submenu == nil {
                fields["hoverText"] = string
                fields["hoverLottie"] = reaction != nil ? MenuAnimation.menu_reactions.rawValue : MenuAnimation.menu_seen.rawValue
            }
        }
        return fields
    }

    
    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}






public func stringForRelativeTimestamp(relativeTimestamp: Int32, relativeTo timestamp: Int32) -> String {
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








public final class MessageContainsPacksMenuItem : ContextMenuItem {
   
    private let context: any AccountContextProtocol
    private let packs: [StickerPackReference]
    public init(title: String, handler:@escaping()->Void, packs: [StickerPackReference], context: any AccountContextProtocol) {
        self.packs = packs
        self.context = context
        super.init(title, handler: handler, itemImage: MenuAnimation.menu_smile.value, removeTail: false)
    }
    
    public override var cuttail: Int? {
        return nil
    }
    
    public override var rowFields: [String: Any] {
        return ["height": 39, "wrap": 0, "textTop": 4]
    }

    
    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}











public final class MessageAuthorMenuItem : ContextMenuItem {
   
    private let context: any AccountContextProtocol
    private let messageId: MessageId
    
    fileprivate var peerId: PeerId?
    
    public init(handler:@escaping(PeerId)->Void, messageId: MessageId, context: any AccountContextProtocol) {
        self.messageId = messageId
        self.context = context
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
    
    public override var cuttail: Int? {
        return nil
    }
    
    
    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}





