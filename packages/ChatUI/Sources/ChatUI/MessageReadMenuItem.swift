import ImageDecodeXPC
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
import PremiumStatusUI
import PremiumUI
import Strings
import TelegramContext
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
    return "Delete all reactions from \(peer.displayTitle) on this message, including any paid Stars reactions?" //TODOLANG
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
    menu.addItem(ContextMenuItem(strings().chatContextPeerOpenInfo, handler: openProfile, itemImage: MenuAnimation.menu_open_profile.value))
    menu.addItem(ContextMenuItem(strings().deleteGroupMessagesDeleteAllReactions, handler: deleteReaction, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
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

public final class MessageReadMenuRowItem : AppMenuRowItem {
    
    public enum State {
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
                        return strings().chatContextReacted("\(reactions.totalCount)", "\(read.count)")
                    } else {
                        return strings().chatContextReactedFastOther(reactions.totalCount)
                    }
                } else if let peers = read {
                    if peers.isEmpty {
                        if message.id.peerId.namespace == Namespaces.Peer.CloudUser {
                            return strings().chatMessageReadStatsShowDate
                        } else {
                            return strings().chatMessageReadStatsEmptyViews
                        }
                    } else if peers.count == 1 {
                        if message.id.peerId.namespace == Namespaces.Peer.CloudUser, let readTimestamp = readTimestamps[peers[0].id] {
                            return stringForRelativeTimestamp(relativeTimestamp: readTimestamp, relativeTo: context.timestamp)
                        }
                        return peers[0].compactDisplayTitle.prefixWithDots(20)
                    } else {
                        if let media = message.anyMedia as? TelegramMediaFile {
                            if media.isInstantVideo {
                                return strings().chatMessageReadStatsWatchedOther(peers.count)
                            } else if media.isVoice {
                                return strings().chatMessageReadStatsListenedOther(peers.count)
                            } else {
                                return strings().chatMessageReadStatsSeenOther(peers.count)
                            }
                        } else {
                            return strings().chatMessageReadStatsSeenOther(peers.count)
                        }
                    }
                } else {
                    if message.id.peerId.namespace == Namespaces.Peer.CloudUser {
                        return strings().chatMessageReadStatsShowDate
                    } else {
                        return strings().chatMessageReadStatsEmptyViews
                    }
                }
            case .loading:
                if let attr = message.reactionsAttribute {
                    let count = attr.reactions.reduce(0, {
                        $0 + Int($1.count)
                    })
                    if count != 0 {
                        return strings().chatContextReactedFastOther(count)
                    } else {
                        return ""
                    }
                } else {
                    return ""
                }
            }
        }
    }
    
    public override var textMaxWidth: CGFloat {
        let value = super.textMaxWidth
        if self.state.isEmpty {
            return value
        }
        if state.photos(message).isEmpty {
            return value
        }
        return value - 60
    }
    
    fileprivate let message: Message
    fileprivate let context: any AccountContextProtocol
    private let disposable = MetaDisposable()
    private let chatInteraction: ChatInteraction
    
    fileprivate var state: State = .loading
    private let availableReactions: AvailableReactions?
    private let reactions: EngineMessageReactionListContext

    public override var accessibilityLabel: String? {
        let text = state.text(message, context: context)
        return text.isEmpty ? strings().voiceOverCommonLoading : text
    }
    
    private let menu = ContextMenu()
    
    public init(interaction: AppMenuBasicItem.Interaction, chatInteraction: ChatInteraction, item: ContextMenuItem, presentation: AppMenu.Presentation, context: any AccountContextProtocol, message: Message, availableReactions: AvailableReactions?) {
        self.message = message
        self.context = context
        
        
        self.reactions = context.engine.messages.messageReactionList(message: .init(self.message), readStats: nil, reaction: nil)
        self.chatInteraction = chatInteraction
        self.availableReactions = availableReactions
        super.init(.zero, item: item, interaction: interaction, presentation: presentation)
        
        self.load()
    }
    
    public var isTags: Bool {
        return self.chatInteraction.peerId == context.peerId
    }
    
    public func load() {
        
        let customIds:[Int64] = message.effectiveReactions(isTags: isTags)?.compactMap { value in
            switch value.value {
            case let .custom(fileId):
                return fileId
            default:
                return nil
            }
        } ?? []
        
        let customFiles = context.engine.stickers.resolveInlineStickers(fileIds: customIds) |> map { $0.map { $0.value } } |> map(Optional.init)
        let stats: Signal<MessageReadStats?, NoError> = context.engine.messages.messageReadStats(id: message.id)
        let reactions = self.reactions.state |> map(Optional.init)
        let combined = combineLatest(queue: .mainQueue(), reactions, stats, customFiles)
        
        let readStats: Signal<State, NoError> = .single((nil, nil, nil)) |> then(combined)
            |> deliverOnMainQueue
            |> map { reactions, readStats, customFiles in
                if reactions == nil && readStats == nil {
                    return .loading
                } else {
                    return .stats(read: readStats?.peers.map { $0._asPeer() }, readTimestamps: readStats?.readTimestamps ?? [:], reactions: reactions, customFiles: customFiles)
                }
            }

        disposable.set(readStats.start(next: { [weak self] state in
            self?.updateState(state, animated: true)
        }))
    }
    
    private func updateState(_ state: State, animated: Bool) {
        
        self.state = state
        
        let chatInteraction = self.chatInteraction
        let message = self.message
        let context = self.context
        let availableReactions = self.availableReactions
        let makeItem:(_ peer: (Peer, MessageReaction.Reaction?, Int32?)) -> ContextMenuItem = { [weak chatInteraction] peer in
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


            let item = ReactionPeerMenu(title: title, handler: {
                chatInteraction?.openInfo(peer.0.id, false, nil, nil)
            }, peer: peer.0, context: context, reaction: reaction, readTimestamp: peer.2, message: message, reactionValue: peer.1)
            let signal:Signal<(CGImage?, Bool), NoError>
            signal = peerAvatarImage(account: context.account, photo: .peer(peer.0, peer.0.smallProfileImage, peer.0.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer.0), nil, nil), displayDimensions: NSMakeSize(18 * System.backingScale, 18 * System.backingScale), font: .avatar(13), genCap: true, synchronousLoad: false) |> deliverOnMainQueue
            _ = signal.start(next: { [weak item] image, _ in
                if let image = image {
                    item?.image = NSImage(cgImage: image, size: NSMakeSize(18, 18))
                }
            })
            return item
        }
       
        var items = state.peers.map {
            makeItem($0)
        }
        
        let hasReactions = state.peers.contains(where: { $0.1 != nil })
        let hasRead = state.peers.contains(where: { $0.2 != nil })

        if items.count > 1 || hasReactions || hasRead, message.id.peerId.namespace != Namespaces.Peer.CloudUser {
            
            let references:[StickerPackReference] = state.emojiReferences.uniqueElements
            
            if !references.isEmpty {
                
                items.append(ContextSeparatorItem())
                
                let sources:[ChatMediaStickerPackPreviewSource] = references.map {
                    .emoji($0)
                }
                let text = strings().chatContextMessageContainsEmojiOther(sources.count)
                
                let item = MessageContainsPacksMenuItem(title: text, handler: {
                    showModal(with: ChatMediaUIHooks.shared.makeStickerPackPreview(context, context.peerId, sources), for: context.window)
                }, packs: references, context: context)
                
                items.append(item)
            }
            
            
            menu.items = items

            
            self.item.submenu = menu
            if let view = self.view as? AppMenuRowView, view.mouseInside() {
                view.presentSubmenuAfterDelay()
            } else if self.isSelected {
                self.interaction?.presentSubmenu(self.item)
            }
            
            menu.loadMore = { [weak self] in
                if let state = self?.state {
                    switch state {
                    case let .stats(_, _, reactions, _):
                        if let reactions = reactions, reactions.canLoadMore {
                            self?.reactions.loadMore()
                        }
                    default:
                        break
                    }
                }
            }
            self.item.handler = nil
        } else {
            self.item.submenu = nil
            self.interaction?.cancelSubmenu(self.item)
            if let item = items.first {
                self.item.handler = item.handler
            } else {
                self.item.handler = nil
            }
            
        }
        
        self.item.title = state.text(self.message, context: context)
        
        
        
    }
    
    deinit {
        disposable.dispose()
    }
    
    public override var effectiveSize: NSSize {
        var size = super.effectiveSize
        
        let viewSize = NSMakeSize(15 * CGFloat(3) - (CGFloat(3) - 1) * 1, 15)
        size.width += viewSize.width + 6

        size.width += 100
        
        return size
    }
    
    public override func viewClass() -> AnyClass {
        return MessageReadMenuItemView.self
    }
}

private final class MessageReadMenuItemView : AppMenuRowView {
    
    private var photos:[PeerId]? = nil
    
    final class AvatarContentView: View {
        private var disposable: Disposable?
        private var images:[CGImage] = []
        init(context: any AccountContextProtocol, message: Message, peers:[Peer]?, size: NSSize) {
            
            
            let count: CGFloat = peers != nil ? CGFloat(peers!.count) : 3
            let viewSize = NSMakeSize(size.width * count - (count - 1) * 1, size.height)
            
            super.init(frame: CGRect(origin: .zero, size: viewSize))
            
            if let peers = peers {
                let signal:Signal<[(CGImage?, Bool)], NoError> = combineLatest(peers.map { peer in
                    return peerAvatarImage(account: context.account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(size.width * System.backingScale, size.height * System.backingScale), font: .avatar(13), genCap: true, synchronousLoad: false)
                })
                
                
                let disposable = (signal
                    |> deliverOnMainQueue).start(next: { [weak self] values in
                        guard let strongSelf = self else {
                            return
                        }
                        let images = values.compactMap { $0.0 }
                        strongSelf.updateImages(images)
                    })
                self.disposable = disposable
            } else {
                let image = generateImage(NSMakeSize(size.width, size.height), scale: System.backingScale, rotatedContext: { size, ctx in
                    ctx.clear(size.bounds)
                    ctx.setFillColor(AppMenu.Presentation.current(theme.colors).disabledTextColor.withAlphaComponent(0.5).cgColor)
                    ctx.fillEllipse(in: size.bounds)
                })!
                self.images = [image, image, image]
            }
           
        }
        
        override func draw(_ layer: CALayer, in context: CGContext) {
            super.draw(layer, in: context)
            
            
            let mergedImageSize: CGFloat = frame.height
            let mergedImageSpacing: CGFloat = frame.height - 2
            
            context.setBlendMode(.copy)
            context.setFillColor(NSColor.clear.cgColor)
            context.fill(bounds)
            
            context.setBlendMode(.copy)
            
            
            var currentX = mergedImageSize + mergedImageSpacing * CGFloat(images.count - 1) - mergedImageSize
            for i in 0 ..< self.images.count {
                
                let image = self.images[i]
                                
                context.saveGState()
                
                context.translateBy(x: frame.width / 2.0, y: frame.height / 2.0)
                context.scaleBy(x: 1.0, y: -1.0)
                context.translateBy(x: -frame.width / 2.0, y: -frame.height / 2.0)
                
                let imageRect = CGRect(origin: CGPoint(x: currentX, y: 0.0), size: CGSize(width: mergedImageSize, height: mergedImageSize))
                context.setFillColor(NSColor.clear.cgColor)
                context.fillEllipse(in: imageRect.insetBy(dx: -1.0, dy: -1.0))
                
                context.draw(image, in: imageRect)
                
                currentX -= mergedImageSpacing
                context.restoreGState()
            }
        }
        
        private func updateImages(_ images: [CGImage]) {
            self.images = images
            needsDisplay = true
        }
        
        deinit {
            disposable?.dispose()
        }
        
        required convenience init?(coder decoder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        required init(frame frameRect: NSRect) {
            fatalError("init(frame:) has not been implemented")
        }
    }


    private var avatars: AvatarContentView?
    private var loadingView: View?

    private var isLoading: Bool = false
    
    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? MessageReadMenuRowItem else {
            return
        }
        if item.state.isLoading(item.message, context: item.context) {
            if loadingView == nil {
                loadingView = View(frame: NSMakeRect(0, 0, 20, 6))
                loadingView?.layer?.cornerRadius = 3
                loadingView?.backgroundColor = item.presentation.disabledTextColor.withAlphaComponent(0.5)
                self.addSubview(loadingView!)
            }
        } else {
            if let loadingView = loadingView {
                performSubviewRemoval(loadingView, animated: animated)
                self.loadingView = nil
            }
        }
        let avatars: AvatarContentView?
        
        let photos = item.state.photos(item.message)
        
        let updated = photos.map { $0.id }
        if updated != self.photos || self.isLoading != item.state.isLoading(item.message, context: item.context), item.message.id.peerId.namespace != Namespaces.Peer.CloudUser {
            self.photos = updated
            self.isLoading = item.state.isLoading(item.message, context: item.context)
            if self.isLoading {
                avatars = .init(context: item.context, message: item.message, peers: nil, size: NSMakeSize(18, 18))
            } else {
                if !item.state.isEmpty {
                    avatars = .init(context: item.context, message: item.message, peers: item.state.photos(item.message), size: NSMakeSize(18, 18))
                } else {
                    avatars = nil
                }
            }
            if let avatars = self.avatars {
                performSubviewRemoval(avatars, animated: animated)
            }
            self.avatars = avatars
            if let avatars = avatars {
                addSubview(avatars)
                avatars.centerY(x: self.rightX - contentView.frame.width - 2)
                if animated {
                    avatars.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
        }
        needsLayout = true
    }
    
    override func layout() {
        super.layout()
        
        guard let item = self.item as? MessageReadMenuRowItem else {
            return
        }
        if let avatars = avatars {
            if item.item.submenu != nil {
                avatars.centerY(x: self.rightX - avatars.frame.width - 4)
            } else {
                avatars.centerY(x: self.rightX - avatars.frame.width)
            }
        }
        if let loadingView = loadingView {
            let contentSize = avatars?.frame.width ?? 0
            loadingView.setFrameSize(NSMakeSize(self.rightX - self.textX - 10 - contentSize, loadingView.frame.height))
            loadingView.centerY(x: self.textX)
        }
    }
    
    override func invokeClick() {
        guard let item = self.item as? MessageReadMenuRowItem else {
            return
        }
        if item.state.isEmpty, !item.state.isLoading(item.message, context: item.context), item.message.id.peerId.namespace == Namespaces.Peer.CloudUser, let peer = item.message.peers[item.message.id.peerId] {
            showModal(with: PremiumShowStatusController(context: item.context, peer: .init(peer), source: .read), for: item.context.window)
            item.interaction?.close()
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
    }
    
    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func rowItem(presentation: AppMenu.Presentation, interaction: AppMenuBasicItem.Interaction) -> TableRowItem {
        return MessageReadMenuRowItem(interaction: interaction, chatInteraction: chatInteraction, item: self, presentation: presentation, context: context, message: message, availableReactions: availableReactions)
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
    
    public static func makeEmoji(_ item: ContextMenuItem, context: any AccountContextProtocol, file: TelegramMediaFile) {
     
        let size = NSMakeSize(18, 18)
        
        let aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
        
        let signal = chatMessageAnimatedSticker(postbox: context.account.postbox, file: .standalone(media: file), small: false, scale: System.backingScale, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)

        let arguments = TransformImageArguments(corners: .init(), imageSize: size, boundingSize: aspectSize, intrinsicInsets: .init(), emptyColor: nil)
        
        let result = signal |> map { data -> TransformImageResult in
            let context = data.execute(arguments, data.data)
            let image = context?.generateImage()
            return TransformImageResult(image, context?.isHighQuality ?? false)
        } |> deliverOnMainQueue
                
        item.contextObject = result.start(next: { [weak item] result in
            item?.image = result.image.flatMap({
                NSImage(cgImage: $0, size: size)
            })
        })
        
    }
    
    public static func makeFolderPreview(_ item: ContextMenuItem, context: any AccountContextProtocol, peerReference: PeerReference, story: EngineStoryItem) {
     
        var signal: Signal<ImageDataTransformation, NoError>?
        
        
        let size = NSMakeSize(18, 18)
        var dimensions: NSSize = size
                
        if let image = story.media._asMedia() as? TelegramMediaImage {
            dimensions = image.representations.first?.dimensions.size ?? dimensions
        } else if let file = story.media._asMedia() as? TelegramMediaFile {
            dimensions = file.dimensions?.size ?? dimensions
        }
        
        let arguments = TransformImageArguments(corners: ImageCorners(radius: 4), imageSize: dimensions.aspectFilled(size), boundingSize: size, intrinsicInsets: NSEdgeInsets(), resizeMode: .none)

        if let image = story.media._asMedia() as? TelegramMediaImage  {
            let reference = ImageMediaReference.story(peer: peerReference, id: story.id, media: image)
            signal = chatMessagePhoto(account: context.account, imageReference: reference, toRepresentationSize: NSMakeSize(10000, 10000), scale: System.backingScale, synchronousLoad: false, autoFetchFullSize: true)
        } else if let file = story.media._asMedia() as? TelegramMediaFile {
            let fileReference = FileMediaReference.story(peer: peerReference, id: story.id, media: file)
            signal = chatMessageVideo(account: context.account, fileReference: fileReference, scale: System.backingScale)
        }

        if let signal {
            let result = signal |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { data -> TransformImageResult in
                let context = data.execute(arguments, data.data)
                let image = context?.generateImage()
                return TransformImageResult(image, context?.isHighQuality ?? false)
            } |> deliverOnMainQueue
                    
            item.contextObject = result.start(next: { [weak item] result in
                item?.image = result.image.flatMap({
                    NSImage(cgImage: $0, size: size)
                })
            })
        }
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
                        showModalText(for: context.window, text: strings().peerForwardPremiumRequired(peer.compactDisplayTitle), button: strings().alertLearnMore, callback: { _ in
                            prem(with: PremiumBoardingController(context: context), for: context.window)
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
                    verifyAlert(for: context.window, header: strings().deleteGroupMessagesDeleteAllReactions, information: reactionPeerModerationConfirmation(peer: peer), ok: strings().confirmDelete, successHandler: { _ in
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
    
    public override func rowItem(presentation: AppMenu.Presentation, interaction: AppMenuBasicItem.Interaction) -> TableRowItem {
        return ReactionPeerMenuItem(item: self, peer: peer, interaction: interaction, presentation: presentation, context: context, reaction: self.reaction, readTimestamp: self.readTimestamp, afterNameBadge: afterNameBadge)
    }
    
    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

func reactionPeerMenuSubmenuInset(_ item: AppMenuRowItem) -> CGFloat {
    return item.item.submenu != nil && item.showMoreIfNeeded ? 6 : 0
}

private final class ReactionPeerMenuItem : AppMenuRowItem {
    
    
    fileprivate let context: any AccountContextProtocol
    fileprivate let reaction: ReactionPeerMenu.Source?
    fileprivate let peer: Peer
    fileprivate let readTimestamp: Int32?
    fileprivate let afterNameBadge: CGImage?
    init(item: ContextMenuItem, peer: Peer, interaction: AppMenuBasicItem.Interaction, presentation: AppMenu.Presentation, context: any AccountContextProtocol, reaction: ReactionPeerMenu.Source?, readTimestamp: Int32?, afterNameBadge: CGImage? = nil) {
        self.context = context
        self.reaction = reaction
        self.peer = peer
        self.readTimestamp = readTimestamp
        self.afterNameBadge = afterNameBadge
        super.init(.zero, item: item, interaction: interaction, presentation: presentation)
        
        if item.image == nil {
            let image = generateImage(NSMakeSize(imageSize, imageSize), rotatedContext: { size, ctx in
                ctx.clear(size.bounds)
                ctx.setFillColor(presentation.borderColor.cgColor)
                ctx.fillEllipse(in: size.bounds)
            })!
            item.image = NSImage(cgImage: image, size: NSMakeSize(imageSize, imageSize))
        }
    }
    
    override var accessibilityValue: String? {
        var parts: [String] = []
        if let reaction {
            switch reaction {
            case let .builtin(file):
                parts.append(file.customEmojiText ?? file.stickerText ?? strings().voiceOverCommonReactions)
            case let .custom(_, file):
                parts.append(file?.customEmojiText ?? file?.stickerText ?? strings().voiceOverCommonReactions)
            case .stars:
                parts.append(strings().voiceOverCommonStars)
            }
        }
        if let readTimestamp {
            parts.append(stringForRelativeTimestamp(relativeTimestamp: readTimestamp, relativeTo: context.timestamp))
        }
        if let value = super.accessibilityValue {
            parts.append(value)
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    override var textSize: CGFloat {
        if let readTimestamp = self.readTimestamp {
            let string = stringForRelativeTimestamp(relativeTimestamp: readTimestamp, relativeTo: context.timestamp)
            let attr: NSAttributedString = .initialize(string: string, color: presentation.textColor, font: .medium(.text))
            let size = attr.sizeFittingWidth(.greatestFiniteMagnitude)
            return max(size.width + leftInset * 2 + innerInset * 2, super.textSize)
        } else {
            return super.textSize
        }
    }
    
    override var effectiveSize: NSSize {
        var size = super.effectiveSize
        
        if let _ = reaction {
            size.width += 16 + 2 + self.innerInset + reactionPeerMenuSubmenuInset(self)
        }
        
        if let s = PremiumStatusControl.controlSize(peer, false, left: false), peer.id != context.peerId {
            size.width += s.width + 2
        }
        if let afterNameBadge {
            size.width += afterNameBadge.backingSize.width + 2
        }
        return size
    }
    
    override func viewClass() -> AnyClass {
        return ReactionPeerMenuItemView.self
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
        return strings().timeTodayAt(stringForShortTimestamp(hours: hours, minutes: minutes))
    } else {
        return DateSelectorUtil.chatFullDateFormatter.string(from: Date.init(timeIntervalSince1970: TimeInterval(relativeTimestamp)))
    }
}

private final class ReadTimestampView : View {
    private let textView = TextView()
    private var readLayer: InlineStickerItemLayer?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        textView.isEventLess = true
        addSubview(textView)
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func update(timestamp: Int32, relativeTo: Int32, maxSize: NSSize, context: any AccountContextProtocol, presentation: AppMenu.Presentation, isReaction: Bool) -> NSSize {
        let string = stringForRelativeTimestamp(relativeTimestamp: timestamp, relativeTo: relativeTo)
        let textLayout = TextViewLayout(.initialize(string: string, color: presentation.textColor, font: .medium(.text)), maximumNumberOfLines: 1)
        textLayout.measure(width: maxSize.width - 20)
        self.textView.update(textLayout)
        
        let readSize = NSMakeSize(16, 16)
        readLayer = .init(account: context.account, file: isReaction ? MenuAnimation.menu_reactions.file : MenuAnimation.menu_seen.file, size: readSize, playPolicy: .onceEnd, getColors: { file in
            var colors:[LottieColor] = []
            colors.append(.init(keyPath: "", color: presentation.textColor))
            return colors
        }, ignorePreview: true)
        readLayer?.isPlayable = true
        readLayer?.frame = CGRect(origin: CGPoint.init(x: 2, y: (maxSize.height - readSize.height) / 2), size: readSize)
        self.layer?.addSublayer(readLayer!)
        return NSMakeSize(self.textView.frame.width + 20, maxSize.height)

    }
    
    override func layout() {
        super.layout()
        self.textView.centerY(x: 20)
    }
}

class ReactionPeerMenuRowView: AppMenuRowView {
    override func invokeClick() {
        if let item = self.item as? AppMenuRowItem, item.item.submenu != nil, item.item.handler == nil {
            if item.item.isEnabled {
                item.interaction?.presentSubmenu(item.item)
            }
        } else {
            super.invokeClick()
        }
    }
}

private final class ReactionPeerMenuItemView : ReactionPeerMenuRowView {
    private let imageView = AnimationLayerContainer(frame: NSMakeRect(0, 0, 16, 16))
    private var statusControl: PremiumStatusControl?
    private let delayDisposable = MetaDisposable()
    private var timestamp: ReadTimestampView?
    
    private var afterNameImageView: ImageView?
    
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(imageView)
    }
    
    deinit {
        delayDisposable.dispose()
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layout() {
        super.layout()
        
        guard let item = item as? ReactionPeerMenuItem else {
            return
        }
        
        var maxX: CGFloat = self.textX + item.text.layoutSize.width + 2
        
        if let statusControl = statusControl {
            statusControl.centerY(x: maxX)
            maxX += statusControl.frame.width + 2

        }

        imageView.centerY(x: self.rightX - imageView.frame.width - reactionPeerMenuSubmenuInset(item))

        if let timestamp = timestamp {
            timestamp.centerY(x: self.textX)
        }
        
        if let afterNameBadge = afterNameImageView {
            afterNameBadge.centerY(x: maxX)
        }
    }
    
    override func updateState(_ state: ControlState) {
        super.updateState(state)
        
        
        let state = containerView.controlState

        
        if currentState != state {
            if state == .Hover {
                delayDisposable.set(delaySignal(0.05).start(completed: { [weak self] in
                    self?.applyState(state)
                }))
            } else {
                delayDisposable.set(nil)
                self.applyState(state)
            }
        }
        
        self.currentState = state
    }
    private var currentState: ControlState?
    func applyState(_ state: ControlState) {
        guard let item = self.item as? ReactionPeerMenuItem else {
            return
        }
        if state == .Hover, item.item.submenu == nil, let timestamp = item.readTimestamp {
            contentView.change(pos: NSMakePoint(0, -contentView.frame.height), animated: true, duration: 0.35, timingFunction: .spring)
            contentView.change(opacity: 0, animated: true)

            let current: ReadTimestampView
            if let view = self.timestamp {
                current = view
            } else {
                current = ReadTimestampView(frame: .zero)
                self.timestamp = current
                self.containerView.addSubview(current)
                
                let size = current.update(timestamp: timestamp, relativeTo: item.context.timestamp, maxSize: NSMakeSize(item.textMaxWidth, contentView.frame.height), context: item.context, presentation: item.presentation, isReaction: item.reaction != nil)
                current.frame = CGRect(origin: CGPoint(x: self.textX, y: focus(size).minY), size: size)
                
                current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                
                current.layer?.animatePosition(from: NSMakePoint(current.frame.minX, current.frame.height), to: current.frame.origin)
            }
            
            
        } else {
            contentView.change(pos: NSMakePoint(0, 0), animated: true, duration: 0.35, timingFunction: .spring)
            contentView.change(opacity: 1, animated: true)
            
            if let view = self.timestamp {
                performSubviewRemoval(view, animated: true)
                self.timestamp = nil
                view.layer?.animatePosition(from: view.frame.origin, to: NSMakePoint(view.frame.minX, view.frame.height),duration: 0.35, timingFunction: .spring, removeOnCompletion: false)
            }
        }
    }
    override func set(item: TableRowItem, animated: Bool = false) {
        let previous = self.item as? ReactionPeerMenuItem
        super.set(item: item, animated: animated)
        
        guard let item = item as? ReactionPeerMenuItem else {
            return
        }
        
        if item.peer.id != item.context.peerId {
            let control = PremiumStatusControl.control(item.peer, account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, left: false, isSelected: false, cached: self.statusControl, animated: animated)
            if let control = control {
                self.statusControl = control
                self.addSubview(control)
            } else if let view = self.statusControl {
                performSubviewRemoval(view, animated: animated)
                self.statusControl = nil
            }
        } else if let view = self.statusControl {
            performSubviewRemoval(view, animated: animated)
            self.statusControl = nil
        }
        
        if let afterNameBadge = item.afterNameBadge {
            let current: ImageView
            if let view = self.afterNameImageView {
                current = view
            } else {
                current = ImageView()
                current.isAccessibilityDecorative = true
                addSubview(current)
                self.afterNameImageView = current
            }
            current.image = afterNameBadge
            current.sizeToFit()
        } else if let view = self.afterNameImageView {
            performSubviewRemoval(view, animated: animated)
            self.afterNameImageView = nil
        }
        
        
        statusControl?.alphaValue = item.item.isEnabled ? 1 : 0.6
        
        self.imageView.isHidden = item.reaction == nil
        
        let reactionSize = NSMakeSize(16, 16)
        
        if let reaction = item.reaction {
            
            
            if previous?.reaction != item.reaction {
                let layer: InlineStickerItemLayer
                switch reaction {
                case let .custom(fileId, file):
                    layer = .init(account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: reactionSize)
                case let .builtin(file):
                    layer = .init(account: item.context.account, file: file, size: reactionSize)
                case let .stars(file, _):
                    layer = .init(account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, emoji: .init(fileId: file.fileId.id, file: file, emoji: ""), size: reactionSize)
                }
                let isLite = item.context.isLite(.emoji)
                self.imageView.updateLayer(layer, isLite: isLite, animated: animated)
            }
            
        }
        needsLayout = true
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
    
    public override func rowItem(presentation: AppMenu.Presentation, interaction: AppMenuBasicItem.Interaction) -> TableRowItem {
        return MessageContainsPacksItem(item: self, packs: packs, interaction: interaction, presentation: presentation, context: context)
    }
    
    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}



public final class MessageContainsPacksItem : AppMenuRowItem {

    public let packs: [StickerPackReference]
    public let context: any AccountContextProtocol
    
    public init(item: ContextMenuItem, packs: [StickerPackReference], interaction: AppMenuBasicItem.Interaction, presentation: AppMenu.Presentation, context: any AccountContextProtocol) {
        self.packs = packs
        self.context = context
        super.init(.zero, item: item, interaction: interaction, presentation: presentation)
    }
    
    public override var height: CGFloat {
        return 28 + 13
    }
    
//    override var effectiveSize: NSSize {
//        var size = super.effectiveSize
//        if let _ = reaction {
//            size.width += 16 + 2 + self.innerInset
//        }
//        if let s = PremiumStatusControl.controlSize(peer, false) {
//            size.width += s.width + 2
//        }
//        return size
//    }
    
    public override func viewClass() -> AnyClass {
        return MessageContainsPacksItemView.self
    }

}

private final class MessageContainsPacksItemView: AppMenuRowView {
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
            }
    
    required convenience init?(coder: NSCoder) {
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
        
    }
    
    public override var cuttail: Int? {
        return nil
    }
    
    public override func rowItem(presentation: AppMenu.Presentation, interaction: AppMenuBasicItem.Interaction) -> TableRowItem {
        return MessageAuthorMenuRowItem(item: self, messageId: messageId, interaction: interaction, presentation: presentation, context: context)
    }
    
    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}


public final class MessageAuthorMenuRowItem : AppMenuRowItem {

    public let context: any AccountContextProtocol
    public let messageId: MessageId
    
    public enum State : Equatable {
        case loading
        case peer(EnginePeer)
    }
    
    fileprivate var state: State = .loading {
        didSet {
            updateState(state)
        }
    }
    
    private let disposable = MetaDisposable()
    
    public init(item: ContextMenuItem, messageId: MessageId, interaction: AppMenuBasicItem.Interaction, presentation: AppMenu.Presentation, context: any AccountContextProtocol) {
        self.messageId = messageId
        self.context = context
        super.init(.zero, item: item, interaction: interaction, presentation: presentation)
        
        let signal = context.engine.messages.requestMessageAuthor(id: messageId) |> deliverOnMainQueue
        
        disposable.set(signal.startStrict(next: { [weak self] peer in
            if let peer {
                self?.state = .peer(peer)
            }
        }))
    }
    
    private func updateState(_ state: State) {
        guard let menuItem = menuItem as? MessageAuthorMenuItem else {
            return
        }
        switch state {
        case .loading:
            break
        case let .peer(peer):
//            ContextMenuItem.makeItemAvatar(menuItem, account: context.account, peer: peer._asPeer(), source: .peer(peer._asPeer(), peer.smallProfileImage, peer.nameColor, peer.displayLetters, nil, nil))
            menuItem.title = strings().monoforumSentBy(peer._asPeer().displayTitle)
            menuItem.peerId = peer.id
        }
        
        self.redraw(animated: false)
    }
    
    deinit {
        disposable.dispose()
    }
    
    
    public override func viewClass() -> AnyClass {
        return MessageAuthorMenuItemView.self
    }

    public override var accessibilityLabel: String? {
        switch state {
        case .loading:
            return strings().voiceOverCommonLoading
        case .peer:
            return super.accessibilityLabel
        }
    }

}

private final class MessageAuthorMenuItemView: AppMenuRowView {
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard item is MessageAuthorMenuRowItem else {
            return
        }
    }
}
