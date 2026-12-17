import Cocoa
import Localization
import MessageUtils
import ColorPalette
import TelegramTheme
import TGUIKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import PremiumStatusViews
import TelegramContext
import TelegramCore
import TelegramUtils

enum ChatCompactChrome {
    static func admitsLog(_ additional: MessageEntryAdditionalData, interaction: ChatInteraction) -> Bool {
        guard interaction.isLogInteraction else { return additional.eventLog == nil }
        return additional.highlightFoundText.map { $0.query.isEmpty } ?? true
    }

    enum Chat: Equatable {
        case user
        case group
        case channel
    }

    static func plainSaved(_ interaction: ChatInteraction) -> Bool {
        guard case .thread(.saved) = interaction.mode else { return false }
        return interaction.chatLocation.peerId == interaction.interactionContext.peerId && interaction.chatLocation.threadMessage?.isMonoforumPost != true
    }

    static func historyMode(_ interaction: ChatInteraction) -> Bool {
        switch interaction.mode {
        case .history, .thread, .preview, .pinned: return true
        default: return localConversation(interaction.mode)
        }
    }

    static func localConversation(_ mode: ChatMode) -> Bool {
        mode.customChatContents?.kind.isLocalConversation == true
    }

    static func localMessage(_ message: Message, mode: ChatMode) -> Bool {
        localConversation(mode) && message.id.namespace == Namespaces.Message.Local
    }

    static func admitsMediaMessage(_ message: Message, mode: ChatMode, delivery: Bool, allowsPrivateContent: Bool) -> Bool {
        let namespace = message.id.namespace
        if mode == .scheduled { return Namespaces.Message.allScheduled.contains(namespace) }
        if ChatCompactTextEntry.businessInput(mode) { return Namespaces.Message.allQuickReply.contains(namespace) }
        return namespace == Namespaces.Message.Cloud
            || ChatCompactTextEntry.secret(message)
            || (allowsPrivateContent && ChatCompactVisibilityBadge.hasPrivateNamespace(message))
            || localMessage(message, mode: mode)
            || (delivery && namespace == Namespaces.Message.Local && !message.flags.isDisjoint(with: [.Unsent, .Failed]))
    }

    static func showsSticker(_ file: TelegramMediaFile, in message: Message) -> Bool {
        if file.isAnimatedSticker {
            return !ChatCompactTextEntry.secret(message) || file.stickerReference != nil
        }
        return file.isChatStaticSticker || file.isVideoSticker
    }

    static func isViewOnceVoiceOrRound(_ message: Message) -> Bool {
        guard message.autoclearTimeout != nil, let file = message.media.first as? TelegramMediaFile else { return false }
        return file.isVoice || file.isInstantVideo
    }

    static func hidesSecretMediaTimer(_ message: Message) -> Bool {
        message.containsSecretMedia && message.autoclearTimeout != nil && !isViewOnceVoiceOrRound(message)
    }

    static func listAvatarColumn(_ interaction: ChatInteraction) -> Bool {
        !interaction.assistantLayout
    }

    static func hidesTimestamp(_ message: Message, mode: ChatMode, isIncoming: Bool, isList: Bool) -> Bool {
        guard isList, isIncoming, let contents = mode.customChatContents, contents.kind.isAIAssistant else { return false }
        return !ChatCompactTextEntry.typingDraft(message) && !contents.isStreaming(message)
    }

    static func historyPeer(_ message: Message, chatPeerId: PeerId, chatPeer: Peer?, mode: ChatMode) -> Peer? {
        guard chatPeerId == message.id.peerId else {
            if let group = message.peers[message.id.peerId] as? TelegramGroup, group.migrationReference?.peerId == chatPeerId {
                return group
            }
            return localConversation(mode) ? message.peers[message.id.peerId] : nil
        }
        return message.peers[message.id.peerId] ?? chatPeer.flatMap { $0.id == message.id.peerId ? $0 : nil }
    }

    static func fillsPhoto(_ interaction: ChatInteraction) -> Bool {
        interaction.isLogInteraction || interaction.mode.isSavedMode
    }

    struct FilledAvatar {
        let peer: Peer
        let message: Message?
        let frame: CGRect
    }

    static func hostsListAvatar(_ peer: Peer, hasStories: Bool) -> Bool {
        hasStories || (peer.isPremium && peer.hasVideo)
    }

    static func addFilledAvatar(_ avatar: FilledAvatar, to chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        guard ChatLoomTextBubble.valid(avatar.frame) else { return false }
        if avatar.peer.isPremium && avatar.peer.hasVideo {
            chrome.media.append(.init(kind: "avatar", frame: avatar.frame))
        } else {
            chrome.avatars.append(.init(peer: avatar.peer, message: avatar.message, name: ChatLoomDrawnChromeAvatars.name(avatar.peer, message: avatar.message),
                                        frame: avatar.frame, border: 0, borderColor: nil))
        }
        chrome.regions.append((.avatar, avatar.frame))
        chrome.families.insert(.avatars)
        return true
    }

    static func supportsHistory(_ message: Message, interaction: ChatInteraction, threadRoot: Bool = false) -> Bool {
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

    static func isThreadRoot(_ message: Message, interaction: ChatInteraction) -> Bool {
        guard interaction.mode.isThreadMode, let thread = interaction.chatLocation.threadMessage else { return false }
        let top = thread.effectiveTopId
        if top == message.id { return true }
        if top.peerId != thread.peerId, message.id.peerId == top.peerId, message.id.namespace == top.namespace { return true }
        return message.id.peerId == thread.peerId && message.id.namespace == Namespaces.Message.Cloud && Int64(message.id.id) == thread.threadId
    }

    static func threadRootPeer(_ message: Message, interaction: ChatInteraction) -> Peer? {
        isThreadRoot(message, interaction: interaction) ? message.peers[message.id.peerId] : nil
    }

    static func neighbors(_ message: Message, interaction: ChatInteraction, mergedAbove: Bool, mergedBelow: Bool, side: Bool) -> MessageBubbleImageNeighbors {
        isThreadRoot(message, interaction: interaction) ? .extracted : ChatHistoryMetrics.bubbleNeighbors(mergedAbove: mergedAbove, mergedBelow: mergedBelow, side: side)
    }

    static func hasTopicLink(_ message: Message, renderType: ChatItemRenderType, itemType: ChatItemType, interaction: ChatInteraction) -> Bool {
        guard message.associatedThreadInfo != nil,
              interaction.mode == .history || (interaction.mode == .preview && interaction.chatLocation.threadId == nil),
              let peer = message.peers[message.id.peerId], TelegramUtilsHooks.shared.peerIsForum(peer),
              !peer.displayForumAsTabs(splitState: interaction.interactionContext.layout) else { return false }
        switch (renderType, itemType) {
        case (.list, _):
            if case .Short = itemType { return false }
            return true
        case let (.bubble, .Full(_, _, header)), let (.bubble, .Short(_, _, header)):
            return header != .short
        }
    }

    static func chat(_ message: Message, interaction: ChatInteraction, isIncoming: Bool, allowBot: Bool = false, allowsForum: Bool = false, bubbledText: Bool = false, verified: Bool = false, status: Bool = false, listText: Bool = false) -> Chat? {
        guard let peer = historyPeer(message, chatPeerId: interaction.peerId, chatPeer: interaction.peer, mode: interaction.mode) ?? threadRootPeer(message, interaction: interaction) else { return nil }
        switch message.id.peerId.namespace {
        case Namespaces.Peer.CloudUser:
            guard let user = peer as? TelegramUser, bubbledText || listText || !isReviewsBot(user) else { return nil }
            return .user
        case Namespaces.Peer.SecretChat:
            guard peer is TelegramSecretChat else { return nil }
            return .user
        case Namespaces.Peer.CloudGroup:
            guard peer is TelegramGroup, groupAuthor(message, interaction: interaction, isIncoming: isIncoming, verified: bubbledText || verified, status: status) else { return nil }
            return .group
        case Namespaces.Peer.CloudChannel:
            if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
                return .channel
            }
            guard let channel = peer as? TelegramChannel, case .group = channel.info,
                  groupAuthor(message, interaction: interaction, isIncoming: isIncoming, verified: bubbledText || verified, status: status) else { return nil }
            return .group
        default:
            return nil
        }
    }

    static func authorChat(_ peerId: PeerId, accountPeerId: PeerId) -> Bool {
        peerId == accountPeerId || peerId == repliesPeerId || peerId == verifyCodePeerId
    }

    static func showsForward(_ message: Message, accountPeerId: PeerId) -> Bool? {
        guard let info = message.forwardInfo else { return false }
        let peerId = message.id.peerId
        guard authorChat(peerId, accountPeerId: accountPeerId) else { return true }
        guard peerId == repliesPeerId else { return false }
        guard message.attributes.contains(where: { $0 is SourceReferenceMessageAttribute }) else { return true }
        if info.source is TelegramChannel, info.author?.id != message.chatPeer(accountPeerId)?.id { return nil }
        return false
    }

    static func isReviewsBot(_ peer: Peer) -> Bool {
        peer.addressName == "reviews_bot" || peer.addressName == "ReviewInsightsBot"
    }

    static func reviewsShare(_ message: Message, peer: Peer?, interaction: ChatInteraction) -> Bool {
        guard !interaction.assistantLayout, !message.isCopyProtected(cachedData: interaction.presentation.cachedData) else { return false }
        let peers: [Peer?] = [peer, message.author, message.forwardInfo?.author, message.forwardInfo?.source]
        for case let peer? in peers {
            if isReviewsBot(peer) { return true }
            if peer is TelegramChannel { return false }
            if let user = peer as? TelegramUser, user.botInfo != nil { return false }
        }
        return false
    }

    static func families(_ chat: Chat) -> ChatLoomBubbleFamilies {
        switch chat {
        case .user: return []
        case .group: return .groups
        case .channel: return .groups
        }
    }

    static func badgeInteraction(_ item: ChatHistoryMessageRow, morphSource: (() -> NSView?)?) -> Bool {
        guard case let .MessageEntry(message, _, _, _, itemType, _, _) = item.entry, let channel = item.chatInteraction.peer as? TelegramChannel,
              let authorId = message.author?.id else { return false }
        let rank: String?
        let rankType: AdminBadgeType
        switch itemType {
        case let .Full(r, t, _):
            rank = r
            rankType = t
        case let .Short(r, t, _):
            rank = r
            rankType = t
        }
        guard let rank else { return false }
        let context = item.chatInteraction.interactionContext
        let canEdit = item.chatInteraction.mode != .preview
            && ((authorId == context.peerId && channel.hasPermission(.editRank)) || channel.hasPermission(.manageRanks))
        ChatHistoryRowActions.adminBadgeInteraction(morphSource: morphSource, context: item.context, chatInteraction: item.chatInteraction, message: message, authorId: authorId,
                                          canEdit: canEdit, tag: rank.trimmingCharacters(in: .whitespaces), rankType: rankType)
        return true
    }

    private static func groupAuthor(_ message: Message, interaction: ChatInteraction, isIncoming: Bool, verified: Bool, status: Bool) -> Bool {
        true
    }
}

extension ChatCompactChrome {
    struct Header {
        var author: ChatHostSelectableText
        let badge: ChatHostSelectableText?
        let badgeBox: NSColor?
        var verification: Peer? = nil
        var status: Status? = nil
        var boost: Boost? = nil

        struct Status {
            let peer: Peer
            let size: CGSize
            let image: CGImage?
            let color: NSColor
        }

        var height: CGFloat { author.layoutSize.height }
        var verificationInset: CGFloat { ChatAuthorVerification.inset(for: verification) }
        var statusWidth: CGFloat { status?.size.width ?? 0 }
        var boostWidth: CGFloat { boost?.width ?? 0 }
        var nameWidth: CGFloat { author.layoutSize.width + 8 + verificationInset + statusWidth + (badge?.layoutSize.width ?? 0) + boostWidth }

        func statusFrame(nameOrigin: CGPoint, author: ChatHostSelectableText) -> CGRect? {
            guard let status else { return nil }
            return CGRect(origin: CGPoint(x: nameOrigin.x + author.layoutSize.width + 1, y: nameOrigin.y), size: status.size)
        }

        func fits(blockWidth: CGFloat) -> Bool {
            author.layoutSize.width <= nameLimit(blockWidth: blockWidth)
        }

        func nameLimit(blockWidth: CGFloat) -> CGFloat {
            max(1, blockWidth - (badge?.layoutSize.width ?? 0) - boostWidth - verificationInset - statusWidth - (status == nil ? 0 : 1))
        }

        func verificationFrame(content: CGRect) -> CGRect? {
            guard let verification, let size = PremiumStatusControl.controlSize(verification, false, left: true) else { return nil }
            return ChatAuthorVerification.frame(nameOrigin: CGPoint(x: content.minX + verificationInset, y: ChatCompactRowGeometry.topOffset - 1), nameHeight: height, size: size)
        }

        func measured(blockWidth: CGFloat) -> Header {
            guard !fits(blockWidth: blockWidth) else { return self }
            let layout = TextViewLayout(author.attributedString, maximumNumberOfLines: 1, truncationType: .end)
            layout.measure(width: nameLimit(blockWidth: blockWidth))
            guard let host = ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 0, families: [.links, .entities, .richText])
                    ?? ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 0, families: [], links: []) else { return self }
            let name = ChatHostSelectableText(host: host, string: author.attributedString, interactions: author.interactions, mayItems: false)
            return Header(author: name, badge: badge, badgeBox: badgeBox, verification: verification, status: status)
        }

        func truncatedAuthor(blockWidth: CGFloat) -> ChatHostSelectableText? {
            guard !fits(blockWidth: blockWidth) else { return nil }
            let layout = TextViewLayout(author.attributedString, maximumNumberOfLines: 1, truncationType: .end, alignment: .left)
            layout.measure(width: nameLimit(blockWidth: blockWidth))
            guard let host = ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 0, families: [.links, .entities, .richText]) else { return nil }
            return ChatHostSelectableText(host: host, string: author.attributedString, interactions: author.interactions, mayItems: false)
        }
    }

    struct Layout {
        let chat: Chat
        let peer: Peer?
        let header: Header?
        var avatarInset: CGFloat
        var channel: Channel? = nil
        var markup: MarkupSource? = nil
        var forward: ChatCompactForward.Source? = nil
        var forwardShare = false
        var forwardHasTrailingInset = false
        var comments: Comments? = nil
        var reviewsShare = false
        var source: MessageId? = nil
        var pin: (icon: CGImage, frame: CGRect)? = nil
        var botShare = false
        var markupInset = ChatCompactChrome.markupInset
        var edit: Edit? = nil
        var paid: Paid? = nil
        var monoforumInset: CGFloat = 0
        var centeredThread = false

        var insets: ChatCompactCardGeometry.Chrome {
            ChatCompactCardGeometry.Chrome(avatarInset: avatarInset + monoforumInset, headerHeight: header?.height ?? 0, nameWidth: header?.nameWidth ?? 0,
                                           sideButtons: channel?.share == true || forwardShare || reviewsShare || source != nil || botShare ? 1 : 0, rightLead: paid?.lead ?? edit?.lead ?? ((channel?.rightLead ?? 0) + (pin?.frame.maxX ?? 0)),
                                           forwardInset: forward == nil ? 0 : ChatCompactForward.contentInset, forwardTrailingInset: forwardHasTrailingInset ? ChatCompactForward.contentInset : 0,
                                           bottomHeight: markup.map { $0.height + markupInset } ?? 0,
                                           commentsWidth: comments?.width ?? 0, commentsHeight: comments == nil ? 0 : Comments.height, centeredThread: centeredThread)
        }

        mutating func attachEdit(_ messages: [Message], interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, color: NSColor? = nil) -> Bool {
            guard let message = messages.first else { return true }
            guard let edit = ChatCompactChrome.edit(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming,
                                                    lead: insets.rightLead, color: color, group: messages) else { return false }
            self.edit = edit
            return true
        }

        func insets(forward header: ChatCompactForward.Header?) -> ChatCompactCardGeometry.Chrome {
            var result = insets
            result.headerHeight += header?.height ?? 0
            result.forwardWidth = header.map { $0.text.layoutSize.width + ($0.source.psa ? ChatCompactForward.psaInset : 0) } ?? 0
            return result
        }
    }

    static let avatarInset: CGFloat = 36

    static func mediaShares(_ message: Message, interaction: ChatInteraction, isIncoming: Bool, single: Bool) -> Bool {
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

    static func layout(_ message: Message, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                       isIncoming: Bool, showsAuthor: Bool = true, overlay: Bool = false, interactiveMedia: Bool = false, chatKind: Chat? = nil, allowsForum: Bool = false, bubbledText: Bool = false, status: Bool = false, lead: CGFloat = 0) -> Layout? {
        guard var layout = historyLayout(message, itemType: itemType, interaction: interaction, presentation: presentation, isIncoming: isIncoming, showsAuthor: showsAuthor,
                                         overlay: overlay, interactiveMedia: interactiveMedia, chatKind: chatKind, allowsForum: allowsForum, bubbledText: bubbledText,
                                         status: status, lead: lead) else { return nil }
        if isThreadRoot(message, interaction: interaction) {
            layout.avatarInset = 0
            layout.centeredThread = true
        }
        return layout
    }

    private static func historyLayout(_ message: Message, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                                      isIncoming: Bool, showsAuthor: Bool, overlay: Bool, interactiveMedia: Bool, chatKind: Chat?, allowsForum: Bool, bubbledText: Bool, status: Bool, lead: CGFloat) -> Layout? {
        guard let chat = chatKind ?? chat(message, interaction: interaction, isIncoming: isIncoming, allowsForum: allowsForum, bubbledText: bubbledText, verified: status, status: status) else { return nil }
        let context = interaction.interactionContext
        let peer = message.chatPeer(context.peerId)
        if chat != .channel, showsAuthor, fillsName(itemType), let header = guestChatHeader(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming) {
            return Layout(chat: chat, peer: peer, header: header, avatarInset: chat == .group && isIncoming ? avatarInset : 0)
        }
        if chat == .channel {
            let profiles = (message.peers[message.id.peerId] as? TelegramChannel).map { if case let .broadcast(info) = $0.info { return info.flags.contains(.messagesShouldHaveProfiles) } else { return false } } ?? false
            let channel = channel(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, overlay: overlay, interactiveMedia: interactiveMedia, profiles: profiles, lead: lead)
            if channel == nil, message.attributes.contains(where: { $0 is ViewCountMessageAttribute }) { return nil }
            if let author = message.author, author.id != message.id.peerId, let main = message.peers[message.id.peerId] as? TelegramChannel, case let .broadcast(info) = main.info,
               info.flags.contains(.messagesShouldHaveProfiles) {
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
        let fillName: Bool
        let rank: String?
        let rankType: AdminBadgeType
        switch itemType {
        case let .Full(r, t, header):
            rank = r
            rankType = t
            fillName = header == .normal
        case let .Short(r, t, header):
            rank = r
            rankType = t
            fillName = header == .normal
        }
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
        let chatTheme = presentation.chat
        let nameColor: NSColor
        if presentation.colors.parent.isMonochrome {
            nameColor = chatTheme.textColor(isIncoming, true)
        } else if let custom = author.namePeerColor {
            nameColor = context.peerNameColors.get(custom).main
        } else {
            nameColor = chatTheme.linkColor(isIncoming, true)
        }
        let name = NSMutableAttributedString()
        let range = name.append(string: author.displayTitle, color: nameColor, font: .medium(.text))
        name.addAttribute(.link, value: ChatHistoryLink.peerInfo(link: "", peerId: author.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo),
                          range: range)
        if let via {
            _ = name.append(string: " ")
            name.append(via)
        }
        guard let authorText = line(name, interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
        var badge: ChatHostSelectableText?
        var badgeBox: NSColor?
        if let rank {
            let color: NSColor
            switch rankType {
            case .owner: color = premiumGradient[1]
            case .admin: color = presentation.colors.greenUI
            case .none: color = chatTheme.grayText(isIncoming, true)
            }
            guard let text = line(.initialize(string: " " + rank, color: color, font: .normal(.short)), interactions: TextViewInteractions()) else { return nil }
            badge = text
            badgeBox = rankType != .none ? color : nil
        }
        let verification = ChatAuthorVerification.peer(author: author, chatId: message.id.peerId, displaysAuthor: true)
        guard let boost = boostBadge(message, color: nameColor) else { return nil }
        return Layout(chat: chat, peer: peer, header: Header(author: authorText, badge: badge, badgeBox: badgeBox, verification: verification,
                                                             status: authorStatus(author, message: message, color: nameColor), boost: boost), avatarInset: avatarInset)
    }

    static func savedPeer(_ message: Message, context: any AccountContextProtocol) -> Peer? {
        guard let info = message.forwardInfo, info.author == nil, let signature = info.authorSignature else { return message.chatPeer(context.peerId) }
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(0)), accessHash: nil, firstName: signature, lastName: nil,
                            username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func savedSource(_ message: Message, interaction: ChatInteraction) -> MessageId? {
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

    static func guestChatHeader(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool) -> Header? {
        guard let attribute = message.attributes.first(where: { $0 is GuestChatMessageAttribute }) as? GuestChatMessageAttribute,
              let author = message.author, let target = message.peers[attribute.peerId] else { return nil }
        let context = interaction.interactionContext
        let chatTheme = presentation.chat
        func color(of peer: Peer) -> NSColor {
            if presentation.colors.parent.isMonochrome {
                return chatTheme.textColor(isIncoming, true)
            }
            if let custom = peer.namePeerColor {
                return context.peerNameColors.get(custom).main
            }
            return chatTheme.linkColor(isIncoming, true)
        }
        let name = NSMutableAttributedString()
        let authorRange = name.append(string: author.displayTitle, color: color(of: author), font: .medium(.text))
        name.addAttribute(.link, value: ChatHistoryLink.peerInfo(link: "", peerId: author.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo),
                          range: authorRange)
        let suffix = L.chat.messageGuestChatForUser(target.compactDisplayTitle)
        let targetRange = name.append(string: " " + suffix, color: color(of: target), font: .normal(.text))
        name.addAttribute(.link, value: ChatHistoryLink.peerInfo(link: "", peerId: target.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo),
                          range: targetRange)
        guard let text = line(name, interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
        return Header(author: text, badge: nil, badgeBox: nil, verification: ChatAuthorVerification.peer(author: author, chatId: message.id.peerId, displaysAuthor: true))
    }

    static func fillsName(_ itemType: ChatItemType) -> Bool {
        switch itemType {
        case let .Full(_, _, header): return header == .normal
        case let .Short(_, _, header): return header == .normal
        }
    }

    static func authorHeader(_ peer: Peer, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, itemType: ChatItemType? = nil) -> Header? {
        let context = interaction.interactionContext
        let nameColor: NSColor
        if presentation.colors.parent.isMonochrome {
            nameColor = presentation.chat.textColor(isIncoming, true)
        } else if let custom = peer.namePeerColor {
            nameColor = context.peerNameColors.get(custom).main
        } else {
            nameColor = presentation.chat.linkColor(isIncoming, true)
        }
        let name = NSMutableAttributedString()
        let range = name.append(string: peer.displayTitle, color: nameColor, font: .medium(.text))
        if peer.id.id._internalGetInt64Value() != 0 {
            name.addAttribute(.link, value: ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: peer.isChannel, postId: nil, callback: interaction.openInfo),
                              range: range)
        }
        guard let authorText = line(name, interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
        let rank: (String, AdminBadgeType)?
        switch itemType {
        case let .Full(r, t, _)?: rank = r.map { ($0, t) }
        case let .Short(r, t, _)?: rank = r.map { ($0, t) }
        case nil: rank = nil
        }
        guard let (value, rankType) = rank else { return Header(author: authorText, badge: nil, badgeBox: nil) }
        let color: NSColor
        switch rankType {
        case .owner: color = premiumGradient[1]
        case .admin: color = presentation.colors.greenUI
        case .none: color = presentation.chat.grayText(isIncoming, true)
        }
        guard let badge = line(.initialize(string: " " + value, color: color, font: .normal(.short)), interactions: TextViewInteractions()) else { return nil }
        return Header(author: authorText, badge: badge, badgeBox: rankType != .none ? color : nil)
    }

    struct Boost {
        let count: ChatHostSelectableText
        let icon: CGImage?
        let lead: CGFloat

        static let iconSize = CGSize(width: 14, height: 14)
        var width: CGFloat { lead + Boost.iconSize.width + count.layoutSize.width }

        func iconFrame(at origin: CGPoint) -> CGRect {
            CGRect(origin: CGPoint(x: origin.x + lead, y: origin.y + floor((count.layoutSize.height - Boost.iconSize.height) / 2)), size: Boost.iconSize)
        }

        func countOrigin(at origin: CGPoint) -> CGPoint {
            CGPoint(x: origin.x + lead + Boost.iconSize.width, y: origin.y)
        }
    }

    private static var boostIcons: [String: CGImage] = [:]
    private static let boostIconsLock = NSLock()

    static func boostBadge(_ message: Message, color: NSColor) -> Boost?? {
        guard let attribute = message.boostAttribute else { return .some(nil) }
        let font: NSFont = .normal(.short)
        guard let count = line(.initialize(string: "\(attribute.count)", color: color, font: font), interactions: TextViewInteractions()) else { return nil }
        let name = attribute.count > 1 ? "Icon_Boost_Indicator_Multiple" : "Icon_Boost_Indicator_Single"
        let key = "\(name)|\(color.argb)"
        boostIconsLock.lock()
        var icon = boostIcons[key]
        boostIconsLock.unlock()
        if icon == nil, let image = NSImage(named: name)?.precomposed(color) {
            boostIconsLock.lock()
            if boostIcons.count >= 16 { boostIcons.removeAll(keepingCapacity: true) }
            boostIcons[key] = image
            boostIconsLock.unlock()
            icon = image
        }
        let lead = ceil(NSAttributedString(string: " ", attributes: [.font: font]).size().width)
        return .some(Boost(count: count, icon: icon, lead: lead))
    }

    static func isBookkeeping(_ attribute: MessageAttribute) -> Bool {
        attribute is OutgoingMessageInfoAttribute || attribute is NotificationInfoMessageAttribute || attribute is ChannelMessageStateVersionAttribute
            || attribute is PeerGroupMessageStateVersionAttribute || attribute is ConsumablePersonalMentionMessageAttribute || attribute is ConsumableContentMessageAttribute
            || attribute is NonPremiumMessageAttribute || attribute is DerivedDataMessageAttribute || attribute is ReportDeliveryMessageAttribute
            || attribute is SendAsMessageAttribute || attribute is ForwardOptionsMessageAttribute || attribute is ForwardSourceInfoAttribute
            || attribute is OutgoingContentInfoMessageAttribute || attribute is OutgoingChatContextResultMessageAttribute || attribute is EmojiSearchQueryMessageAttribute
            || attribute is ContentRequiresValidationMessageAttribute || attribute is ValidationMessageAttribute || attribute is EmbeddedMediaStickersMessageAttribute
            || attribute is AuthSessionInfoAttribute || attribute is PendingProcessingMessageAttribute || attribute is PublishedSuggestedPostMessageAttribute
            || attribute is SummarizationMessageAttribute || attribute is ReplyThreadMessageAttribute
    }

    static func acceptsGroupHeader(_ attribute: MessageAttribute, chat: Chat) -> Bool {
        chat == .group && (attribute is ParticipantRankMessageAttribute || attribute is BoostCountMessageAttribute)
    }

    static func addBoost(_ header: Header, right: CGFloat, y: CGFloat, marks: inout [ChatLoomTextBubble.Check], add: (ChatHostSelectableText, CGPoint) -> CGRect?) -> CGFloat? {
        guard let boost = header.boost else { return 0 }
        guard placeBoost(boost, at: CGPoint(x: right - boost.width, y: y), marks: &marks, add: add) else { return nil }
        return boost.width
    }

    static func placeBoost(_ boost: Boost, at origin: CGPoint, marks: inout [ChatLoomTextBubble.Check], add: (ChatHostSelectableText, CGPoint) -> CGRect?) -> Bool {
        guard add(boost.count, boost.countOrigin(at: origin)) != nil else { return false }
        if let icon = boost.icon {
            let frame = boost.iconFrame(at: origin)
            guard ChatLoomTextBubble.valid(frame) else { return false }
            marks.append(ChatLoomTextBubble.Check(image: icon, frame: frame))
        }
        return true
    }

    static func authorStatus(_ peer: Peer, message: Message, color: NSColor) -> Header.Status? {
        guard PremiumStatusControl.hasControl(peer, left: false), let chat = message.peers[message.id.peerId], chat.isGroup || chat.isSupergroup || chat.isGigagroup,
              let size = PremiumStatusControl.controlSize(peer, false, left: false) else { return nil }
        if peer.emojiStatus != nil {
            return Header.Status(peer: peer, size: size, image: nil, color: color)
        }
        guard let image = ChatLoomDrawnRowChrome.statusImage(peer, color: color) else { return nil }
        return Header.Status(peer: peer, size: size, image: image, color: color)
    }

    static func viaBot(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isList: Bool = false) -> NSAttributedString? {
        guard message.hasInlineAttribute, message.forwardInfo?.psaType == nil, let bot = message.inlinePeer, let address = bot.username else { return nil }
        let text = NSMutableAttributedString()
        _ = text.append(string: "\(L.chat.messageVia) ", color: isList ? presentation.colors.grayText : presentation.chat.grayText(isIncoming, true), font: .medium(.text))
        let range = text.append(string: "@" + address, color: presentation.chat.linkColor(isIncoming, !isList), font: .medium(.text))
        text.addAttribute(.link, value: LinkHooks.shared.callbackLink("@" + address, { [weak interaction] parameter in
            interaction?.updateInput(with: parameter + " ")
        }), range: range)
        return text
    }

    static func line(_ string: NSAttributedString, interactions: TextViewInteractions) -> ChatHostSelectableText? {
        guard let host = ChatCompactTextLayout.singleLine(string) else { return nil }
        return ChatHostSelectableText(host: host, string: string, interactions: interactions, mayItems: false)
    }

    static func addHeader(_ header: Header, message: Message?, verificationColor: NSColor, topOffset: CGFloat = ChatCompactRowGeometry.topOffset, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let available = chrome.frame.maxX - ChatCompactRowGeometry.bubbleInset - chrome.content.minX
        let header = available > 0 && chrome.frame.width > 0 ? header.measured(blockWidth: available) : header
        let authorOrigin = CGPoint(x: chrome.content.minX + header.verificationInset, y: topOffset - 1)
        var nameFrame: CGRect?
        if header.author.layoutSize.width > 0 {
            guard let frame = chrome.add("n", header.author, at: authorOrigin) else { return false }
            chrome.extras.regions.append((.senderName, frame))
            nameFrame = frame
        }
        if let peer = header.verification, let size = PremiumStatusControl.controlSize(peer, false, left: true) {
            let rect = ChatAuthorVerification.frame(nameOrigin: authorOrigin, nameHeight: header.height, size: size)
            guard ChatLoomDrawnChrome.valid(rect) else { return false }
            if chrome.rowChrome == nil {
                var empty = ChatLoomDrawnRowChrome()
                empty.stamp = chrome.stamp
                chrome.rowChrome = empty
            }
            chrome.rowChrome?.addVerification(peer, message: message, color: verificationColor, frame: rect)
            chrome.rowChrome?.regions.append((.verification, rect))
            chrome.extras.regions.append((.verification, rect))
            chrome.families.insert(.authorStatus)
        }
        if let status = header.status, let rect = header.statusFrame(nameOrigin: authorOrigin, author: header.author) {
            if chrome.rowChrome == nil {
                var empty = ChatLoomDrawnRowChrome()
                empty.stamp = chrome.stamp
                chrome.rowChrome = empty
            }
            guard var row = chrome.rowChrome, ChatCompactTextItem.addStatus(status, frame: rect, message: message, to: &row) else { return false }
            chrome.rowChrome = row
            chrome.extras.regions.append((.status, rect))
            chrome.families.insert(.authorStatus)
        }
        if let nameFrame {
            chrome.heads.append(ChatLoomDrawnTextSource(frame: nameFrame, layout: header.author, role: .name, selectable: false))
        }
        var boostMarks: [ChatLoomTextBubble.Check] = []
        guard let boostWidth = addBoost(header, right: chrome.frame.maxX - ChatCompactRowGeometry.bubbleInset, y: ChatCompactRowGeometry.topOffset - 1, marks: &boostMarks, add: { chrome.add("bb", $0, at: $1) }) else { return false }
        chrome.extras.marks += boostMarks
        if let badge = header.badge {
            let origin = CGPoint(x: chrome.frame.maxX - ChatCompactRowGeometry.bubbleInset - badge.layoutSize.width - boostWidth, y: ChatCompactRowGeometry.topOffset - 1)
            if let color = header.badgeBox {
                let padding = ChatRowGeometry.adminBadgePadding
                let rect = CGRect(x: origin.x - padding.left, y: origin.y - padding.top, width: badge.layoutSize.width + padding.left + padding.right,
                                  height: badge.layoutSize.height + padding.top + padding.bottom)
                guard ChatLoomDrawnChrome.valid(rect) else { return false }
                chrome.extras.boxes.append(ChatLoomTextBubble.Box(frame: rect, color: color.withAlphaComponent(0.2), radius: rect.height / 2, bar: nil))
            }
            guard let badgeFrame = chrome.add("b", badge, at: origin) else { return false }
            chrome.heads.append(ChatLoomDrawnTextSource(frame: badgeFrame, layout: badge, role: .badge, selectable: false))
        }
        chrome.families.insert(.groups)
        return true
    }
}
