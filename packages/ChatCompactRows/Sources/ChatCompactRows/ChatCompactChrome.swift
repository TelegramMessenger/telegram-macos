import Cocoa
import ChatCore
import ChatDrawnRows
import LoomCore
import LoomUI
import ChatModeTypes
import ColorPalette
import TelegramTheme
import TelegramIconsTheme
import LoomAppKit; import Colors
import InputView
import ChatHistoryModel
import Postbox
import InlineStickerLayer
import InputTextView
import TelegramContext
import TelegramCore
import TelegramUtils
import InputDataUI

private extension ChatItemType {
    var compactHeader: (rank: String?, type: AdminBadgeType, style: Header, full: Bool) {
        switch self {
        case let .Full(rank, type, header): return (rank, type, header, true)
        case let .Short(rank, type, header): return (rank, type, header, false)
        }
    }
}

public enum ChatCompactChrome {
    public static func admitsLog(_ additional: MessageEntryAdditionalData, interaction: ChatInteraction) -> Bool {
        guard interaction.isLogInteraction else { return additional.eventLog == nil }
        return additional.highlightFoundText.map { $0.query.isEmpty } ?? true
    }

    public enum Chat: Equatable {
        case user
        case group
        case channel
    }

    public static func plainSaved(_ interaction: ChatInteraction) -> Bool {
        guard case .thread(.saved) = interaction.mode else { return false }
        return interaction.chatLocation.peerId == interaction.interactionContext.peerId && interaction.chatLocation.threadMessage?.isMonoforumPost != true
    }

    public static func historyMode(_ interaction: ChatInteraction) -> Bool {
        switch interaction.mode {
        case .history, .thread, .preview, .pinned: return true
        default: return localConversation(interaction.mode)
        }
    }

    public static func localConversation(_ mode: ChatMode) -> Bool {
        mode.customChatContents?.kind.isLocalConversation == true
    }

    public static func localMessage(_ message: Message, mode: ChatMode) -> Bool {
        localConversation(mode) && message.id.namespace == Namespaces.Message.Local
    }

    public static func admitsMediaMessage(_ message: Message, mode: ChatMode, allowsPrivateContent: Bool) -> Bool {
        let namespace = message.id.namespace
        if mode == .scheduled { return Namespaces.Message.allScheduled.contains(namespace) }
        if ChatCompactTextEntry.businessInput(mode) { return Namespaces.Message.allQuickReply.contains(namespace) }
        return namespace == Namespaces.Message.Cloud
            || ChatCompactTextEntry.secret(message)
            || (allowsPrivateContent && ChatCompactVisibilityBadge.hasPrivateNamespace(message))
            || localMessage(message, mode: mode)
            || (namespace == Namespaces.Message.Local && !message.flags.isDisjoint(with: [.Unsent, .Failed]))
    }

    public static func showsSticker(_ file: TelegramMediaFile, in message: Message) -> Bool {
        if file.isAnimatedSticker {
            return !ChatCompactTextEntry.secret(message) || file.stickerReference != nil
        }
        return file.isChatStaticSticker || file.isVideoSticker
    }

    public static func isViewOnceVoiceOrRound(_ message: Message) -> Bool {
        guard message.autoclearTimeout != nil, let file = message.media.first as? TelegramMediaFile else { return false }
        return file.isVoice || file.isInstantVideo
    }

    public static func hidesSecretMediaTimer(_ message: Message) -> Bool {
        message.containsSecretMedia && message.autoclearTimeout != nil && !isViewOnceVoiceOrRound(message)
    }

    public static func listAvatarColumn(_ interaction: ChatInteraction) -> Bool {
        !interaction.assistantLayout
    }

    public static func hidesTimestamp(_ message: Message, mode: ChatMode, isIncoming: Bool, isList: Bool) -> Bool {
        guard isList, isIncoming, let contents = mode.customChatContents, contents.kind.isAIAssistant else { return false }
        return !ChatCompactTextEntry.typingDraft(message) && !contents.isStreaming(message)
    }

    public static func historyPeer(_ message: Message, chatPeerId: PeerId, chatPeer: Peer?, mode: ChatMode) -> Peer? {
        guard chatPeerId == message.id.peerId else {
            if let group = message.peers[message.id.peerId] as? TelegramGroup, group.migrationReference?.peerId == chatPeerId {
                return group
            }
            return localConversation(mode) ? message.peers[message.id.peerId] : nil
        }
        return message.peers[message.id.peerId] ?? chatPeer.flatMap { $0.id == message.id.peerId ? $0 : nil }
    }

    public static func fillsPhoto(_ interaction: ChatInteraction) -> Bool {
        interaction.isLogInteraction || interaction.mode.isSavedMode
    }

    public struct FilledAvatar {
        public let peer: Peer
        public let message: Message?
        public let frame: CGRect

        public init(peer: Peer, message: Message?, frame: CGRect) {
            self.peer = peer
            self.message = message
            self.frame = frame
        }
    }

    public static func hostsListAvatar(_ peer: Peer, hasStories: Bool) -> Bool {
        hasStories || (peer.isPremium && peer.hasVideo)
    }

    public static func addFilledAvatar(_ avatar: FilledAvatar, to chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        guard ChatLoomTextBubble.valid(avatar.frame) else { return false }
        addAvatar(avatar.peer, message: avatar.message, frame: avatar.frame, hosted: hostsListAvatar(avatar.peer, hasStories: false), to: &chrome)
        return true
    }

    static func addAvatar(_ peer: Peer, message: Message?, frame: CGRect, hosted: Bool, to chrome: inout ChatLoomDrawnRowChrome) {
        if hosted {
            chrome.hostedAvatars.append(frame)
        } else {
            chrome.avatars.append((peer: peer, message: message, name: ChatLoomDrawnChromeAvatars.name(peer, message: message),
                                        frame: frame))
        }
        chrome.regions.append((.avatar, frame))
        chrome.families.insert(.avatars)
    }

    public static func supportsHistory(_ message: Message, interaction: ChatInteraction, threadRoot: Bool = false) -> Bool {
        let location = interaction.chatLocation
        switch interaction.mode {
        case .history:
            guard let thread = location.threadMessage else { return true }
            return (thread.isForumPost || thread.isMonoforumPost) && location.threadMsgId != message.id
        case .preview:
            return true
        case .pinned:
            return location.threadMsgId != message.id
        case .thread(.comments), .thread(.replies):
            return location.threadId != nil && (threadRoot || location.threadMsgId != message.id)
        case .thread(.topic):
            return location.threadId != nil
        case .thread(.saved):
            return (plainSaved(interaction) || location.threadMessage?.isMonoforumPost == true) && location.threadMsgId != message.id
        default:
            return localConversation(interaction.mode) && location.threadMsgId == nil
        }
    }

    public static func isThreadRoot(_ message: Message, interaction: ChatInteraction) -> Bool {
        guard interaction.mode.isThreadMode, let thread = interaction.chatLocation.threadMessage else { return false }
        let top = thread.effectiveTopId
        if top == message.id { return true }
        if top.peerId != thread.peerId, message.id.peerId == top.peerId, message.id.namespace == top.namespace { return true }
        return message.id.peerId == thread.peerId && message.id.namespace == Namespaces.Message.Cloud && Int64(message.id.id) == thread.threadId
    }

    public static func threadRootPeer(_ message: Message, interaction: ChatInteraction) -> Peer? {
        isThreadRoot(message, interaction: interaction) ? message.peers[message.id.peerId] : nil
    }

    static func neighbors(_ message: Message, interaction: ChatInteraction, itemType: ChatItemType) -> MessageBubbleImageNeighbors {
        let header = itemType.compactHeader
        return neighbors(message, interaction: interaction, mergedAbove: header.style == .short, mergedBelow: !header.full, side: false)
    }

    public static func neighbors(_ message: Message, interaction: ChatInteraction, mergedAbove: Bool, mergedBelow: Bool, side: Bool) -> MessageBubbleImageNeighbors {
        isThreadRoot(message, interaction: interaction) ? .extracted : ChatHistoryMetrics.bubbleNeighbors(mergedAbove: mergedAbove, mergedBelow: mergedBelow, side: side)
    }

    public static func hasTopicLink(_ message: Message, renderType: ChatItemRenderType, itemType: ChatItemType, interaction: ChatInteraction) -> Bool {
        guard message.associatedThreadInfo != nil,
              interaction.mode == .history || (interaction.mode == .preview && interaction.chatLocation.threadId == nil),
              let peer = message.peers[message.id.peerId], peerIsChannelForum(peer),
              !peer.displayForumAsTabs(splitState: interaction.interactionContext.layout) else { return false }
        let header = itemType.compactHeader
        return renderType == .list ? header.full : header.style != .short
    }

    public static func chat(_ message: Message, interaction: ChatInteraction, text: Bool = false) -> Chat? {
        guard let peer = historyPeer(message, chatPeerId: interaction.peerId, chatPeer: interaction.peer, mode: interaction.mode) ?? threadRootPeer(message, interaction: interaction) else { return nil }
        switch message.id.peerId.namespace {
        case Namespaces.Peer.CloudUser:
            guard let user = peer as? TelegramUser, text || !isReviewsBot(user) else { return nil }
            return .user
        case Namespaces.Peer.SecretChat:
            guard peer is TelegramSecretChat else { return nil }
            return .user
        case Namespaces.Peer.CloudGroup:
            guard peer is TelegramGroup else { return nil }
            return .group
        case Namespaces.Peer.CloudChannel:
            guard let channel = peer as? TelegramChannel else { return nil }
            switch channel.info {
            case .broadcast: return .channel
            case .group: return .group
            }
        default:
            return nil
        }
    }

    public static func authorChat(_ peerId: PeerId, accountPeerId: PeerId) -> Bool {
        peerId == accountPeerId || peerId == repliesPeerId || peerId == verifyCodePeerId
    }

    public static func showsForward(_ message: Message, accountPeerId: PeerId) -> Bool? {
        guard let info = message.forwardInfo else { return false }
        let peerId = message.id.peerId
        guard authorChat(peerId, accountPeerId: accountPeerId) else { return true }
        guard peerId == repliesPeerId else { return false }
        guard message.attributes.contains(where: { $0 is SourceReferenceMessageAttribute }) else { return true }
        if info.source is TelegramChannel, info.author?.id != message.chatPeer(accountPeerId)?.id { return nil }
        return false
    }

    public static func isReviewsBot(_ peer: Peer) -> Bool {
        peer.addressName == "reviews_bot" || peer.addressName == "ReviewInsightsBot"
    }

    public static func reviewsShare(_ message: Message, peer: Peer?, interaction: ChatInteraction) -> Bool {
        guard !interaction.assistantLayout, !message.isCopyProtected(cachedData: interaction.presentation.cachedData) else { return false }
        let peers: [Peer?] = [peer, message.author, message.forwardInfo?.author, message.forwardInfo?.source]
        for case let peer? in peers {
            if isReviewsBot(peer) { return true }
            if peer is TelegramChannel { return false }
            if let user = peer as? TelegramUser, user.botInfo != nil { return false }
        }
        return false
    }

    public static func families(_ chat: Chat) -> ChatLoomBubbleFamilies {
        switch chat {
        case .user: return []
        case .group: return .groups
        case .channel: return .groups
        }
    }

    public static func badgeInteraction(_ item: ChatHistoryMessageRow, morphRegion: (() -> ModalMorphRegion?)?) -> Bool {
        guard case let .MessageEntry(message, _, _, _, itemType, _, _) = item.entry, let channel = item.chatInteraction.peer as? TelegramChannel,
              let authorId = message.author?.id else { return false }
        let (rank, rankType, _, _) = itemType.compactHeader
        guard let rank else { return false }
        let context = item.chatInteraction.interactionContext
        let canEdit = item.chatInteraction.mode != .preview
            && ((authorId == context.peerId && channel.hasPermission(.editRank)) || channel.hasPermission(.manageRanks))
        ChatHistoryRowActions.adminBadgeInteraction(morphRegion: morphRegion, context: item.context, chatInteraction: item.chatInteraction, message: message, authorId: authorId,
                                          canEdit: canEdit, tag: rank.trimmingCharacters(in: .whitespaces), rankType: rankType)
        return true
    }
}

extension ChatCompactChrome {
    public struct Header {
        public var author: ChatHostSelectableText
        public let badge: ChatHostSelectableText?
        public let badgeBox: NSColor?
        public var verification: Peer? = nil
        public var status: Status? = nil
        public var boost: Boost? = nil

        public struct Status {
            public let peer: Peer
            public let size: CGSize
            public let image: CGImage?
            public let color: NSColor
        }

        public var height: CGFloat { author.layoutSize.height }
        public var verificationInset: CGFloat { ChatAuthorVerification.inset(for: verification) }
        public var statusWidth: CGFloat { status?.size.width ?? 0 }
        public var boostWidth: CGFloat { boost?.width ?? 0 }
        public var nameWidth: CGFloat { author.layoutSize.width + 8 + verificationInset + statusWidth + (badge?.layoutSize.width ?? 0) + boostWidth }

        public func fits(blockWidth: CGFloat) -> Bool {
            author.layoutSize.width <= nameLimit(blockWidth: blockWidth)
        }

        public func nameLimit(blockWidth: CGFloat) -> CGFloat {
            max(1, blockWidth - (badge?.layoutSize.width ?? 0) - boostWidth - verificationInset - statusWidth - (status == nil ? 0 : 1))
        }

        public func measured(blockWidth: CGFloat) -> Header {
            guard let name = truncatedAuthor(blockWidth: blockWidth) else { return self }
            return Header(author: name, badge: badge, badgeBox: badgeBox, verification: verification, status: status)
        }

        public func truncatedAuthor(blockWidth: CGFloat) -> ChatHostSelectableText? {
            guard !fits(blockWidth: blockWidth), let spans = author.spans else { return nil }
            return ChatHostSelectableText(spans, width: nameLimit(blockWidth: blockWidth), lines: 1, mode: .textView, interactions: author.interactions)
        }
    }

    public struct Layout {
        private final class Storage<Content> {
            let value: Content

            init(_ value: Content) {
                self.value = value
            }
        }

        public let chat: Chat
        public let peer: Peer?
        private let storedHeader: Storage<Header>?
        public var header: Header? { storedHeader?.value }
        public var avatarInset: CGFloat
        private var storedChannel: Storage<Channel>?
        public var channel: Channel? {
            get { storedChannel?.value }
            set { storedChannel = newValue.map(Storage.init) }
        }
        public var markup: MarkupSource? = nil
        public var forward: ChatCompactForward.Source? = nil
        public var forwardShare = false
        public var forwardHasTrailingInset = false
        private var storedComments: Storage<Comments>?
        public var comments: Comments? {
            get { storedComments?.value }
            set { storedComments = newValue.map(Storage.init) }
        }
        public var reviewsShare = false
        public var source: MessageId? = nil
        public var pin: (icon: CGImage, frame: CGRect)? = nil
        public var botShare = false
        public var markupInset = ChatCompactChrome.markupInset
        private var storedEdit: Storage<Edit>?
        public var edit: Edit? {
            get { storedEdit?.value }
            set { storedEdit = newValue.map(Storage.init) }
        }
        private var storedPaid: Storage<Paid>?
        public var paid: Paid? {
            get { storedPaid?.value }
            set { storedPaid = newValue.map(Storage.init) }
        }
        public var monoforumInset: CGFloat = 0
        public var centeredThread = false

        public init(chat: Chat, peer: Peer?, header: Header?, avatarInset: CGFloat, channel: Channel? = nil, source: MessageId? = nil) {
            self.chat = chat
            self.peer = peer
            self.storedHeader = header.map(Storage.init)
            self.avatarInset = avatarInset
            self.storedChannel = channel.map(Storage.init)
            self.source = source
        }

        public var insets: ChatCompactCardGeometry.Chrome {
            ChatCompactCardGeometry.Chrome(avatarInset: avatarInset + monoforumInset, headerHeight: header?.height ?? 0, nameWidth: header?.nameWidth ?? 0,
                                           sideButtons: channel?.share == true || forwardShare || reviewsShare || source != nil || botShare ? 1 : 0, rightLead: paid?.lead ?? edit?.lead ?? ((channel?.rightLead ?? 0) + (pin?.frame.maxX ?? 0)),
                                           forwardInset: forward == nil ? 0 : ChatCompactForward.contentInset, forwardTrailingInset: forwardHasTrailingInset ? ChatCompactForward.contentInset : 0,
                                           bottomHeight: markup.map { $0.height + markupInset } ?? 0,
                                           commentsWidth: comments?.width ?? 0, commentsHeight: comments == nil ? 0 : Comments.height, centeredThread: centeredThread,
                                           wideAvatarInset: avatarInset == 0 && !centeredThread ? ChatCompactChrome.wideAvatarColumn(chat) : 0)
        }

        public mutating func attachEdit(_ messages: [Message], interaction: ChatInteraction, look: ChatHistoryStatus.Look) -> Bool {
            guard let message = messages.first else { return true }
            guard let edit = ChatCompactChrome.edit(message, interaction: interaction, look: look, lead: insets.rightLead, group: messages) else { return false }
            self.edit = edit
            return true
        }

        public func showsWideAvatar(rowWidth: CGFloat) -> Bool {
            ChatHistoryMetrics.current.isWide(rowWidth: rowWidth) && insets.wideAvatarInset > 0
        }

        public func insets(forward header: ChatCompactForward.Header?) -> ChatCompactCardGeometry.Chrome {
            var result = insets
            result.headerHeight += header?.height ?? 0
            result.forwardWidth = header.map { $0.text.layoutSize.width + ($0.source.psa ? ChatCompactForward.psaInset : 0) } ?? 0
            return result
        }
    }

    public static var avatarInset: CGFloat { ChatHistoryMetrics.current.avatarColumn }

    public static func wideAvatarColumn(_ chat: Chat) -> CGFloat {
        let metrics = ChatHistoryMetrics.current
        guard metrics.historyWideWidth > 0 else { return 0 }
        switch chat {
        case .group: return metrics.wideAvatarsInGroups ? metrics.avatarColumn : 0
        case .user: return metrics.wideAvatarsInPrivateChats ? metrics.avatarColumn : 0
        case .channel: return 0
        }
    }

    public static func mediaShares(_ message: Message, interaction: ChatInteraction, isIncoming: Bool, single: Bool) -> Bool {
        guard message.adAttribute == nil, !message.isScheduledMessage, !interaction.assistantLayout, !interaction.isLogInteraction,
              !ChatHistoryRowActions.authorIsChannel(message: message, account: interaction.interactionContext.account) else { return false }
        var peers: [Peer] = []
        if let peer = message.chatPeer(interaction.interactionContext.peerId) { peers.append(peer) }
        if let author = message.author { peers.append(author) }
        if let info = message.forwardInfo {
            if let author = info.author { peers.append(author) }
            if let source = info.source { peers.append(source) }
        }
        for peer in peers {
            if peer.addressName == "reviews_bot" || peer.addressName == "ReviewInsightsBot" { return true }
            if let channel = peer as? TelegramChannel {
                if case .broadcast = channel.info { return isIncoming }
                return false
            }
            if let user = peer as? TelegramUser, user.botInfo != nil { return single }
        }
        return false
    }

    public static func layout(_ message: Message, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                       isIncoming: Bool, showsAuthor: Bool = true, overlay: Bool = false, interactiveMedia: Bool = false, chatKind: Chat? = nil, text: Bool = false, lead: CGFloat = 0) -> Layout? {
        guard var layout = historyLayout(message, itemType: itemType, interaction: interaction, presentation: presentation, isIncoming: isIncoming, showsAuthor: showsAuthor,
                                         overlay: overlay, interactiveMedia: interactiveMedia, chatKind: chatKind, text: text, lead: lead) else { return nil }
        if isThreadRoot(message, interaction: interaction) {
            layout.avatarInset = 0
            layout.centeredThread = true
        }
        return layout
    }

    private static func historyLayout(_ message: Message, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                                      isIncoming: Bool, showsAuthor: Bool, overlay: Bool, interactiveMedia: Bool, chatKind: Chat?, text: Bool, lead: CGFloat) -> Layout? {
        guard let chat = chatKind ?? chat(message, interaction: interaction, text: text) else { return nil }
        let context = interaction.interactionContext
        let peer = message.chatPeer(context.peerId)
        if chat != .channel, showsAuthor, fillsName(itemType), let header = guestChatHeader(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming) {
            return Layout(chat: chat, peer: peer, header: header, avatarInset: chat == .group && isIncoming ? avatarInset : 0)
        }
        if chat == .channel {
            let profiles = hasProfiles(message)
            let channel = channel(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, overlay: overlay, interactiveMedia: interactiveMedia, profiles: profiles, lead: lead)
            if channel == nil, message.attributes.contains(where: { $0 is ViewCountMessageAttribute }) { return nil }
            if profiles, let author = message.author, author.id != message.id.peerId {
                let header = showsAuthor && fillsName(itemType) ? authorHeader(author, interaction: interaction, presentation: presentation, isIncoming: isIncoming, itemType: itemType) : nil
                return Layout(chat: chat, peer: author, header: header, avatarInset: avatarInset, channel: channel)
            }
            if fillsName(itemType), let via = viaBot(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming) {
                guard let text = line(via, interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
                return Layout(chat: chat, peer: peer, header: Header(author: text, badge: nil, badgeBox: nil), avatarInset: 0, channel: channel)
            }
            return Layout(chat: chat, peer: peer, header: nil, avatarInset: 0, channel: channel)
        }
        if chat == .user, authorChat(message.id.peerId, accountPeerId: context.peerId) {
            return savedLayout(message, itemType: itemType, interaction: interaction, presentation: presentation, isIncoming: isIncoming, showsAuthor: showsAuthor)
        }
        let (rank, rankType, header, _) = itemType.compactHeader
        let fillName = header == .normal
        let via = fillName ? viaBot(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming) : nil
        guard chat == .group, isIncoming, let author = peer else {
            guard let via else { return Layout(chat: chat, peer: peer, header: nil, avatarInset: 0) }
            guard let text = line(via, interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
            return Layout(chat: chat, peer: peer, header: Header(author: text, badge: nil, badgeBox: nil), avatarInset: 0)
        }
        guard fillName, showsAuthor else {
            guard fillName, let via, let text = line(via, interactions: LinkHooks.shared.globalLinkExecutor()) else { return Layout(chat: chat, peer: peer, header: nil, avatarInset: avatarInset) }
            return Layout(chat: chat, peer: peer, header: Header(author: text, badge: nil, badgeBox: nil), avatarInset: avatarInset)
        }
        let nameColor = authorColor(author, interaction: interaction, presentation: presentation, incoming: isIncoming)
        let name = ChatTextSpans.Segment(author.displayTitle, color: nameColor,
                                         link: ChatHistoryLink.peerInfo(link: "", peerId: author.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo))
        guard let authorText = line([name] + (via.map { [ChatTextSpans.Segment(" ", font: .normal(.text))] + $0 } ?? []), color: nameColor,
                                    interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
        var badge: ChatHostSelectableText?
        var badgeBox: NSColor?
        if let rank {
            let color = rankColor(rankType, presentation: presentation, fallback: presentation.chat.bubble(isIncoming, true).grayText)
            badge = rankBadge(rank, color: color)
            badgeBox = badge != nil && rankType != .none ? color : nil
        }
        let verification = ChatAuthorVerification.peer(author: author, chatId: message.id.peerId, displaysAuthor: true)
        guard let boost = boostBadge(message, color: nameColor) else { return nil }
        return Layout(chat: chat, peer: peer, header: Header(author: authorText, badge: badge, badgeBox: badgeBox, verification: verification,
                                                             status: authorStatus(author, message: message, color: nameColor), boost: boost), avatarInset: avatarInset)
    }

    public static func savedPeer(_ message: Message, context: any AccountContextProtocol) -> Peer? {
        guard let info = message.forwardInfo, info.author == nil, let signature = info.authorSignature else { return message.chatPeer(context.peerId) }
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(0)), accessHash: nil, firstName: signature, lastName: nil,
                            username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    public static func savedSource(_ message: Message, interaction: ChatInteraction) -> MessageId? {
        let context = interaction.interactionContext
        guard let source = message.attributes.lazy.compactMap({ ($0 as? SourceReferenceMessageAttribute)?.messageId }).first else { return nil }
        if message.id.peerId == repliesPeerId || ChatHistoryRowActions.authorIsChannel(message: message, account: context.account) { return source }
        guard interaction.peerId == context.peerId, source.peerId != context.peerId else { return nil }
        return source
    }

    private static func savedLayout(_ message: Message, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, showsAuthor: Bool) -> Layout? {
        let context = interaction.interactionContext
        let peer = savedPeer(message, context: context)
        var layout = Layout(chat: .user, peer: peer, header: nil, avatarInset: 0)
        layout.source = savedSource(message, interaction: interaction)
        guard isIncoming, let peer else { return layout }
        guard showsAuthor, fillsName(itemType), let header = authorHeader(peer, interaction: interaction, presentation: presentation, isIncoming: isIncoming) else {
            return Layout(chat: .user, peer: peer, header: nil, avatarInset: avatarInset, source: layout.source)
        }
        return Layout(chat: .user, peer: peer, header: header, avatarInset: avatarInset, source: layout.source)
    }

    public static func guestChatHeader(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool) -> Header? {
        guard let attribute = message.attributes.first(where: { $0 is GuestChatMessageAttribute }) as? GuestChatMessageAttribute,
              let author = message.author, let target = message.peers[attribute.peerId] else { return nil }
        func color(of peer: Peer) -> NSColor {
            authorColor(peer, interaction: interaction, presentation: presentation, incoming: isIncoming)
        }
        let suffix = L.chat.messageGuestChatForUser(target.compactDisplayTitle)
        guard let text = line([
            .init(author.displayTitle, link: ChatHistoryLink.peerInfo(link: "", peerId: author.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo)),
            .init(" " + suffix, color: color(of: target), font: .normal(ChatBubbleFonts.current.name),
                  link: ChatHistoryLink.peerInfo(link: "", peerId: target.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo))
        ], color: color(of: author), interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
        return Header(author: text, badge: nil, badgeBox: nil, verification: ChatAuthorVerification.peer(author: author, chatId: message.id.peerId, displaysAuthor: true))
    }

    public static func fillsName(_ itemType: ChatItemType) -> Bool {
        itemType.compactHeader.style == .normal
    }

    static func authorColor(_ peer: Peer, interaction: ChatInteraction, presentation: TelegramPresentationTheme, incoming: Bool,
                            bubbled: Bool = true, psa: Bool = false) -> NSColor {
        let bubble = presentation.chat.bubble(incoming, bubbled)
        if presentation.colors.parent.isMonochrome { return bubble.text }
        if psa { return presentation.colors.greenUI }
        return peer.namePeerColor.map { interaction.interactionContext.peerNameColors.get($0).main } ?? bubble.link
    }

    public static func authorHeader(_ peer: Peer, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, itemType: ChatItemType? = nil) -> Header? {
        let nameColor = authorColor(peer, interaction: interaction, presentation: presentation, incoming: isIncoming)
        let link = peer.id.id._internalGetInt64Value() == 0 ? nil
            : ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: peer.isChannel, postId: nil, callback: interaction.openInfo)
        guard let authorText = line([.init(peer.displayTitle, link: link)], color: nameColor, interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
        guard case let (value?, rankType, _, _)? = itemType?.compactHeader else { return Header(author: authorText, badge: nil, badgeBox: nil) }
        let color = rankColor(rankType, presentation: presentation, fallback: presentation.chat.bubble(isIncoming, true).grayText)
        guard let badge = rankBadge(value, color: color) else { return Header(author: authorText, badge: nil, badgeBox: nil) }
        return Header(author: authorText, badge: badge, badgeBox: rankType != .none ? color : nil)
    }

    public struct Boost {
        public let count: ChatHostSelectableText
        public let icon: CGImage?
        public let lead: CGFloat

        public static let iconSize = CGSize(width: 14, height: 14)
        public var width: CGFloat { lead + Boost.iconSize.width + count.layoutSize.width }
    }

    private static var boostIcons: [String: CGImage] = [:]
    private static let boostIconsLock = NSLock()

    public static func boostBadge(_ message: Message, color: NSColor) -> Boost?? {
        guard let attribute = message.boostAttribute else { return .some(nil) }
        let font: NSFont = .normal(.short)
        guard let count = line(ChatTextSpans("\(attribute.count)", color: color, font: font), interactions: TextViewInteractions()) else { return nil }
        let name = attribute.count > 1 ? "Icon_Boost_Indicator_Multiple" : "Icon_Boost_Indicator_Single"
        let key = "\(name)|\(color.argb)"
        boostIconsLock.lock()
        var icon = boostIcons[key]
        boostIconsLock.unlock()
        if icon == nil, let image = TelegramVectorIcons.named(name)?.precomposed(color) {
            boostIconsLock.lock()
            if boostIcons.count >= 16 { boostIcons.removeAll(keepingCapacity: true) }
            boostIcons[key] = image
            boostIconsLock.unlock()
            icon = image
        }
        let lead = ceil(LoomCoreTextBackend.Label(" ", font: font).size.width)
        return .some(Boost(count: count, icon: icon, lead: lead))
    }

    public static func isBookkeeping(_ attribute: MessageAttribute) -> Bool {
        attribute is OutgoingMessageInfoAttribute || attribute is NotificationInfoMessageAttribute || attribute is ChannelMessageStateVersionAttribute
            || attribute is PeerGroupMessageStateVersionAttribute || attribute is ConsumablePersonalMentionMessageAttribute || attribute is ConsumableContentMessageAttribute
            || attribute is NonPremiumMessageAttribute || attribute is DerivedDataMessageAttribute || attribute is ReportDeliveryMessageAttribute
            || attribute is SendAsMessageAttribute || attribute is ForwardOptionsMessageAttribute || attribute is ForwardSourceInfoAttribute
            || attribute is OutgoingContentInfoMessageAttribute || attribute is OutgoingChatContextResultMessageAttribute || attribute is EmojiSearchQueryMessageAttribute
            || attribute is ContentRequiresValidationMessageAttribute || attribute is ValidationMessageAttribute || attribute is EmbeddedMediaStickersMessageAttribute
            || attribute is AuthSessionInfoAttribute || attribute is PendingProcessingMessageAttribute || attribute is PublishedSuggestedPostMessageAttribute
            || attribute is SummarizationMessageAttribute || attribute is ReplyThreadMessageAttribute
    }

    public static func acceptsGroupHeader(_ attribute: MessageAttribute, chat: Chat) -> Bool {
        chat == .group && (attribute is ParticipantRankMessageAttribute || attribute is BoostCountMessageAttribute)
    }

    public static func placeBoost(_ boost: Boost, labelOrigin: CGPoint, iconFrame: CGRect?, marks: inout [ChatLoomTextBubble.Check],
                                  add: (ChatHostSelectableText, CGPoint) -> CGRect?) -> Bool {
        guard add(boost.count, labelOrigin) != nil else { return false }
        if let icon = boost.icon {
            guard let iconFrame, ChatLoomTextBubble.valid(iconFrame) else { return false }
            marks.append(ChatLoomTextBubble.Check(image: icon, frame: iconFrame))
        }
        return true
    }

    public static func authorStatus(_ peer: Peer, message: Message, color: NSColor) -> Header.Status? {
        guard PremiumStatusControl.hasControl(peer, left: false), let chat = message.peers[message.id.peerId], chat.isGroup || chat.isSupergroup || chat.isGigagroup,
              let size = PremiumStatusControl.controlSize(peer, false, left: false) else { return nil }
        if peer.emojiStatus != nil {
            return Header.Status(peer: peer, size: size, image: nil, color: color)
        }
        guard let image = ChatLoomDrawnRowChrome.statusImage(peer, color: color) else { return nil }
        return Header.Status(peer: peer, size: size, image: image, color: color)
    }

    public static func viaBot(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isList: Bool = false) -> [ChatTextSpans.Segment]? {
        guard message.hasInlineAttribute, message.forwardInfo?.psaType == nil, let bot = message.inlinePeer, let address = bot.username else { return nil }
        return [
            .init("\(L.chat.messageVia) ", color: isList ? presentation.colors.grayText : presentation.chat.bubble(isIncoming, true).grayText, font: ChatBubbleFonts.current.nameFont),
            .init("@" + address, color: presentation.chat.bubble(isIncoming, !isList).link, font: ChatBubbleFonts.current.nameFont,
                  link: LinkHooks.shared.callbackLink("@" + address, { [weak interaction] parameter in interaction?.updateInput(with: parameter + " ") }))
        ]
    }

    public static func line(_ source: ChatTextSpans, interactions: TextViewInteractions) -> ChatHostSelectableText? {
        guard let text = ChatHostSelectableText(source, width: 10_000, interactions: interactions), text.host.lines.count == 1 else { return nil }
        return text
    }

    public static func line(_ segments: [ChatTextSpans.Segment], color: NSColor? = nil, font: NSFont? = nil,
                            interactions: TextViewInteractions) -> ChatHostSelectableText? {
        guard let color = color ?? segments.first?.color else { return nil }
        return line(ChatTextSpans(segments: segments, color: color, font: font ?? ChatBubbleFonts.current.nameFont), interactions: interactions)
    }

    static func rankColor(_ type: AdminBadgeType, presentation: TelegramPresentationTheme, fallback: @autoclosure () -> NSColor) -> NSColor {
        switch type {
        case .owner: return premiumGradient[1]
        case .admin: return presentation.colors.greenUI
        case .none: return fallback()
        }
    }

    public static func rankBadge(_ rank: String, color: NSColor) -> ChatHostSelectableText? {
        guard let text = line(ChatTextSpans(" " + rank, color: color, font: .normal(ChatBubbleFonts.current.rank)), interactions: TextViewInteractions()),
              ChatLoomDrawnRecord.validRect(CGRect(origin: .zero, size: text.layoutSize)) else { return nil }
        return text
    }

    public struct HeaderInk {
        let header: Header
        let name: CGRect?
        public let verification: CGRect?
        public let status: CGRect?
        fileprivate let boostLabel: CGRect?
        fileprivate let boostIcon: CGRect?
        let badge: CGRect?
        fileprivate let outline: CGRect?
        fileprivate let radius: CGFloat?

        func addBoost(marks: inout [ChatLoomTextBubble.Check], add: (ChatHostSelectableText, CGPoint) -> CGRect?) -> Bool {
            guard let boost = header.boost, let boostLabel else { return true }
            guard add(boost.count, boostLabel.origin) != nil else { return false }
            if let icon = boost.icon, let boostIcon {
                guard ChatLoomTextBubble.valid(boostIcon) else { return false }
                marks.append(ChatLoomTextBubble.Check(image: icon, frame: boostIcon))
            }
            return true
        }

        func badgeBox(color: NSColor, validatingFrame: Bool = true) -> ChatLoomTextBubble.Box? {
            guard let outline, let radius, !validatingFrame || ChatLoomDrawnChrome.valid(outline) else { return nil }
            return ChatLoomTextBubble.Box(frame: outline, color: color.withAlphaComponent(0.2), radius: radius, bar: nil)
        }
    }

    private static let headerPresentation = ChatPresentationDocument("chat.history.author-header", bundle: .module)

    public static func headerInk(_ original: Header, frame: CGRect, content: CGRect, topOffset: CGFloat = ChatCompactRowGeometry.topOffset,
                                 verificationHeight: CGFloat? = nil, statusAuthorWidth: CGFloat? = nil) -> HeaderInk? {
        let available = frame.maxX - ChatCompactRowGeometry.bubbleInset - content.minX
        let header = available > 0 && frame.width > 0 ? original.measured(blockWidth: available) : original
        return loomHeaderInk(header, leading: content.minX, trailing: frame.maxX, topOffset: topOffset,
                             verificationHeight: verificationHeight, statusAuthorWidth: statusAuthorWidth)
    }

    static func loomHeaderInk(_ header: Header, leading: CGFloat, trailing: CGFloat, topOffset: CGFloat = ChatCompactRowGeometry.topOffset,
                              verificationHeight: CGFloat? = nil, statusAuthorWidth: CGFloat? = nil) -> HeaderInk? {
        let verification = header.verification.flatMap { PremiumStatusControl.controlSize($0, false, left: true) }
        guard let rects = headerInkFrames([
            "left": .double(leading), "right": .double(trailing), "authorTop": .double(topOffset),
            "author": ChatLoomDrawnRecord.rect(CGRect(origin: .zero, size: header.author.layoutSize)),
            "verificationAuthorHeight": .double(verificationHeight ?? header.height),
            "statusAuthorWidth": .double(statusAuthorWidth ?? header.author.layoutSize.width)
        ], list: false, verification: verification, status: header.status?.size, badge: header.badge?.layoutSize,
           badgeBackground: header.badgeBox != nil, boost: header.boost) else { return nil }
        return HeaderInk(header: header, name: rects.name, verification: rects.verification, status: rects.status,
                         boostLabel: rects.boostLabel, boostIcon: rects.boostIcon, badge: rects.badge,
                         outline: rects.outline, radius: rects.radius)
    }

    private typealias HeaderInkFrames = (name: CGRect?, verification: CGRect?, status: CGRect?, boostLabel: CGRect?,
                                        boostIcon: CGRect?, badge: CGRect?, outline: CGRect?, radius: CGFloat?)

    private static func headerInkFrames(_ input: LoomRecord, list: Bool, verification: CGSize?, status: CGSize?,
                                        badge: CGSize?, badgeBackground: Bool, boost: Boost?) -> HeaderInkFrames? {
        func size(_ size: CGSize?) -> Value {
            size.map { ["w": .double($0.width), "h": .double($0.height)] } ?? .null
        }
        var facts = input
        facts["verification"] = size(verification)
        facts["status"] = size(status)
        facts["badge"] = size(badge)
        facts["badgeBackground"] = .bool(badgeBackground)
        facts["boost"] = boost.map { boost in
            ["w": .double(boost.count.layoutSize.width), "h": .double(boost.count.layoutSize.height),
             "lead": .double(boost.lead), "hasIcon": .bool(boost.icon != nil)]
        } ?? .null
        let padding = ChatRowGeometry.adminBadgePadding
        let metrics = ChatHistoryMetrics.current
        let dimensions: Value = [
            "verificationGap": .double(ChatAuthorVerification.spacing), "boost": size(Boost.iconSize),
            "bubbleInset": .double(ChatCompactRowGeometry.bubbleInset),
            "trailingTop": .double(list ? ChatCompactRowGeometry.listTopOffset : ChatCompactRowGeometry.topOffset),
            "badgeGap": .double(metrics.plainAdminBadgeGap), "badgeStatusOverlap": .double(metrics.plainAdminBadgeStatusOverlap),
            "padding": .record(["top": .double(padding.top), "bottom": .double(padding.bottom),
                                "left": .double(padding.left), "right": .double(padding.right)])
        ]
        guard case let .record(ink)? = headerPresentation.value(list ? "placeList" : "place", [.record(facts), dimensions], slot: "ink") else { return nil }
        let keys = ["name", "verification", "status", "boostLabel", "boostIcon", "badge", "outline"]
        let frames = keys.map { ChatHistoryStatus.rect(ink[$0]) }
        guard zip(keys, frames).allSatisfy({ ink[$0] == .null || $1 != nil }) else { return nil }
        return (frames[0], frames[1], frames[2], frames[3], frames[4], frames[5], frames[6], ink["radius"]?.asFiniteDouble.map { CGFloat($0) })
    }

    public struct ListHeaderInk {
        public let name: CGRect
        public let verification: CGRect?
        public let status: CGRect?
        public let boostLabel: CGRect?
        public let boostIcon: CGRect?
        public let badge: CGRect?
        public let outline: CGRect?
        public let radius: CGFloat?
    }

    public static func listHeaderInk(author: CGRect, forwardInset: CGFloat = 0, verification: CGSize? = nil, status: CGSize?,
                                     badge: CGSize?, badgeBackground: Bool, boost: Boost? = nil) -> ListHeaderInk? {
        guard let rects = headerInkFrames(["author": ChatLoomDrawnRecord.rect(author), "forwardInset": .double(forwardInset)], list: true,
                                          verification: verification, status: status, badge: badge, badgeBackground: badgeBackground, boost: boost),
              let name = rects.name else { return nil }
        return ListHeaderInk(name: name, verification: rects.verification, status: rects.status, boostLabel: rects.boostLabel,
                             boostIcon: rects.boostIcon, badge: rects.badge, outline: rects.outline, radius: rects.radius)
    }

    public static func addHeader(_ original: Header, message: Message?, verificationColor: NSColor, topOffset: CGFloat = ChatCompactRowGeometry.topOffset, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let ink = headerInk(original, frame: chrome.frame, content: chrome.content, topOffset: topOffset) else { return false }
        let header = ink.header
        guard addHeader(ink, badgeRegion: false, families: &chrome.families, to: &chrome.extras) else { return false }
        if let peer = header.verification, let rect = ink.verification {
            guard ChatLoomDrawnChrome.valid(rect) else { return false }
            if chrome.rowChrome == nil { chrome.rowChrome = ChatLoomDrawnRowChrome(stamp: chrome.stamp) }
            chrome.rowChrome?.addVerification(peer, message: message, color: verificationColor, frame: rect)
            chrome.rowChrome?.regions.append((.verification, rect))
            chrome.extras.regions.append((.verification, rect))
            chrome.families.insert(.authorStatus)
        }
        if let status = header.status, let rect = ink.status {
            if chrome.rowChrome == nil { chrome.rowChrome = ChatLoomDrawnRowChrome(stamp: chrome.stamp) }
            guard var row = chrome.rowChrome, ChatCompactRowHelpers.addStatus(status, frame: rect, message: message, to: &row) else { return false }
            chrome.rowChrome = row
            chrome.extras.regions.append((.status, rect))
            chrome.families.insert(.authorStatus)
        }
        if let name = ink.name {
            chrome.heads.append(.init(frame: name, layout: header.author, role: .name, selectable: false))
        }
        if let badge = header.badge, let frame = ink.badge {
            chrome.heads.append(.init(frame: frame, layout: badge, role: .badge, selectable: false))
        }
        chrome.families.insert(.groups)
        return true
    }

    public static func listHeader(_ message: Message, peer: Peer, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                           isIncoming: Bool, psa: Bool = false) -> Header? {
        let hidden = peer.id.id._internalGetInt64Value() == 0
        guard !interaction.assistantLayout || interaction.mode.customChatContents?.showsAuthor(message) == true, !peer.displayTitle.isEmpty else { return nil }
        guard case let .Full(rank, rankType, _) = itemType else { return nil }
        let nameColor = authorColor(peer, interaction: interaction, presentation: presentation, incoming: isIncoming, bubbled: false, psa: psa)
        let cache = interaction.compactListHeaders
        let via = psa ? nil : viaBot(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: true)
        let author: ChatHostSelectableText
        if hidden || via != nil {
            let link = hidden ? nil : ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: peer.isChannel, postId: nil, callback: interaction.openInfo)
            let name = [ChatTextSpans.Segment(peer.displayTitle, link: link)] + (via.map { [ChatTextSpans.Segment(" ", font: .normal(.text))] + $0 } ?? [])
            guard let text = line(name, color: nameColor, font: .medium(.text), interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
            author = text
        } else {
            guard let authorLine = cache.line(.init(peerId: peer.id, text: peer.displayTitle, color: nameColor, font: .medium(.text), openChat: peer.isChannel), make: {
                let link = ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: peer.isChannel, postId: nil, callback: { [weak interaction] peerId, toChat, postId, action in
                    interaction?.openInfo(peerId, toChat, postId, action)
                })
                return ChatTextSpans(segments: [.init(peer.displayTitle, link: link)], color: nameColor, font: .medium(.text))
            }) else { return nil }
            author = ChatHostSelectableText(host: authorLine.host, value: authorLine.spans, interactions: LinkHooks.shared.globalLinkExecutor(), mayItems: false)
        }
        var badge: ChatHostSelectableText?
        var badgeBox: NSColor?
        if let rank {
            let color = rankColor(rankType, presentation: presentation, fallback: presentation.colors.grayText)
            if let rankLine = cache.line(.init(peerId: nil, text: " " + rank, color: color, font: .normal(.short), openChat: false), make: {
                ChatTextSpans(" " + rank, color: color, font: .normal(.short))
            }) {
                let text = ChatHostSelectableText(host: rankLine.host, value: rankLine.spans, interactions: TextViewInteractions(), mayItems: false)
                if ChatLoomDrawnRecord.validRect(CGRect(origin: .zero, size: text.layoutSize)) {
                    badge = text
                    badgeBox = rankType != .none ? color : nil
                }
            }
        }
        guard let boost = boostBadge(message, color: nameColor) else { return nil }
        return Header(author: author, badge: badge, badgeBox: badgeBox, verification: ChatAuthorVerification.peer(author: peer, chatId: message.id.peerId, displaysAuthor: true),
                      status: authorStatus(peer, message: message, color: nameColor), boost: boost)
    }

    public static func addHeader(_ ink: HeaderInk, badgeRegion: Bool, families: inout ChatLoomBubbleFamilies,
                                 to extras: inout ChatLoomTextBubble.Extras) -> Bool {
        let header = ink.header
        func add(_ suffix: String, _ text: ChatHostSelectableText, at origin: CGPoint) -> CGRect? {
            guard let used = ChatLoomTextBubble.textFamilies(text) else { return nil }
            let rect = CGRect(origin: origin, size: text.layoutSize)
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            families.formUnion(used)
            extras.parts.append(ChatLoomTextBubble.Part(suffix: suffix, text: ChatLoomTextBubble.Text(text, drawingSize: text.layoutSize, origin: origin)))
            return rect
        }
        if let name = ink.name {
            guard let nameFrame = add("n", header.author, at: name.origin) else { return false }
            extras.regions.append((.senderName, nameFrame))
        }
        var boostMarks: [ChatLoomTextBubble.Check] = []
        guard ink.addBoost(marks: &boostMarks, add: { add("bb", $0, at: $1) }) else { return false }
        extras.marks += boostMarks
        if let badge = header.badge, let frame = ink.badge {
            if let color = header.badgeBox {
                guard let box = ink.badgeBox(color: color) else { return false }
                extras.boxes.append(box)
            }
            guard let badgeFrame = add("b", badge, at: frame.origin) else { return false }
            if badgeRegion { extras.regions.append((.adminBadge, badgeFrame)) }
        }
        return true
    }
}

extension ChatHistoryStatus {
    public static func receipts(incoming: Bool, sending: Bool, failed: Bool, typing: Bool = false, log: Bool, read: Bool) -> (sent: Bool, read: Bool)? {
        guard let result = plan("bubbleLabels", ["incoming": .bool(incoming), "sending": .bool(sending), "failed": .bool(failed),
                                                 "typing": .bool(typing), "log": .bool(log), "read": .bool(read)]) else { return nil }
        return (result["sent"]?.isTruthy == true, result["read"]?.isTruthy == true)
    }

    public struct Surface {
        public let list: Bool
        public let incoming: Bool
        public let overlay: Bool
        public let media: Bool

        public init(list: Bool = false, incoming: Bool, overlay: Bool = false, media: Bool = false) {
            self.list = list
            self.incoming = incoming
            self.overlay = overlay
            self.media = media
        }

        public func facts(_ extra: [String: Value] = [:]) -> Value {
            var record = LoomRecord(["list": .bool(list), "incoming": .bool(incoming), "overlay": .bool(overlay), "media": .bool(media)])
            for (key, value) in extra { record[key] = value }
            return .record(record)
        }
    }

    public struct Look {
        public let plan: LoomRecord
        public let presentation: TelegramPresentationTheme
        public let font: NSFont
        public let ink: NSColor

        public init?(_ plan: LoomRecord, presentation: TelegramPresentationTheme) {
            guard let font = ChatHistoryStatus.font(plan["font"]), let ink = ChatHistoryStatus.ink(plan["ink"], presentation) else { return nil }
            self.plan = plan
            self.presentation = presentation
            self.font = font
            self.ink = ink
        }

        public func icon(_ part: String) -> CGImage? {
            ChatHistoryStatus.icon(plan[part], presentation)
        }

        public var clock: (face: CGImage, hour: CGImage, minute: CGImage)? {
            guard let face = icon("clockFace"), let hour = icon("clockHour"), let minute = icon("clockMinute") else { return nil }
            return (face, hour, minute)
        }

        public func font(_ part: String) -> NSFont? {
            ChatHistoryStatus.font(plan[part])
        }

        public func ink(_ part: String) -> NSColor? {
            ChatHistoryStatus.ink(plan[part], presentation)
        }
    }

    public static func look(_ surface: Surface, presentation: TelegramPresentationTheme) -> Look? {
        plan("look", surface.facts()).flatMap { Look($0, presentation: presentation) }
    }

    private static let iconKeys: [String: TelegramIconsTheme.Key] = Dictionary(uniqueKeysWithValues: TelegramIconsTheme.Key.allCases.map { ("\($0)", $0) })

    public static func font(_ role: Value?) -> NSFont? {
        switch role?.asString {
        case "short": return .normal(.short)
        case "small": return .normal(.small)
        case "meta": return .normal(ChatBubbleFonts.current.meta)
        case "commentsCount": return .normal(ChatBubbleFonts.current.commentsCount)
        default: return nil
        }
    }

    public static func ink(_ name: Value?, _ presentation: TelegramPresentationTheme) -> NSColor? {
        guard let name = name?.asString else { return nil }
        switch name {
        case "white": return .white
        case "serviceText": return presentation.chatServiceItemTextColor
        case "underSelectedColor": return presentation.colors.underSelectedColor
        default: return PaletteColor(stringValue: name).map { presentation.colors[$0] }
        }
    }

    public static func icon(_ name: Value?, _ presentation: TelegramPresentationTheme) -> CGImage? {
        guard let name = name?.asString else { return nil }
        switch name {
        case "chatChannelViewsOverlayServiceBubble": return presentation.chatChannelViewsOverlayServiceBubble
        case "chatDiceStakeOverlayServiceBubble": return presentation.chatDiceStakeOverlayServiceBubble
        case "chatReadMarkServiceOverlayBubble1": return presentation.chatReadMarkServiceOverlayBubble1
        case "chatReadMarkServiceOverlayBubble2": return presentation.chatReadMarkServiceOverlayBubble2
        case "chat_comments_overlay": return presentation.chat_comments_overlay
        case "chatSendingServiceOverlayFrame": return ChatServiceClockIcons.icons(presentation.chatServiceItemTextColor).face
        case "chatSendingServiceOverlayHour": return ChatServiceClockIcons.icons(presentation.chatServiceItemTextColor).hour
        case "chatSendingServiceOverlayMin": return ChatServiceClockIcons.icons(presentation.chatServiceItemTextColor).minute
        default: return iconKeys[name].map { presentation.icons[$0] }
        }
    }
}

extension ChatBubbleFonts {
    var nameFont: NSFont {
        nameWeight >= 700 ? .bold(name) : nameWeight >= 600 ? .semibold(name) : nameWeight >= 500 ? .medium(name) : .normal(name)
    }
}
