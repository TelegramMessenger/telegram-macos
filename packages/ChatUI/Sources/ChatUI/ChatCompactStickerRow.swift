import Cocoa
import ChatHistoryModel
import ChatModeTypes
import Localization
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit
import Quartz.ImageKit

enum ChatServiceClockIcons {
    private static let lock = NSLock()
    private static var cache: [UInt32: (face: CGImage, hour: CGImage, minute: CGImage)] = [:]

    static func icons(_ color: NSColor) -> (face: CGImage, hour: CGImage, minute: CGImage) {
        let key = color.argb
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[key] { return cached }
        let hand = generateClockMinImage(color)
        let icons = (face: generateSendingFrame(color), hour: hand, minute: hand)
        if cache.count > 16 { cache.removeAll() }
        cache[key] = icons
        return icons
    }
}

class ChatCompactStickerLocationRow: HostedRowItem, ChatCompactMediaChromeRow {
    #if LOOM_BENCH
    static let usesLegacyModelInBenchmark = ProcessInfo.processInfo.environment["SCREENLAB_LEGACY_STICKER_ROWS"] != nil
    #endif

    struct Entry {
        let message: Message
        let read: Bool
        let render: ChatItemRenderType
        let type: ChatItemType
        let showsAuthor: Bool
        let showsAvatar: Bool

        init?(_ entry: ChatHistoryEntry, interaction: ChatInteraction, allowsReply: Bool = false, allowsReactions: Bool = false, allowsVia: Bool = false, allowsPrivateContent: Bool = false) {
            guard !interaction.isMemberTagPreview,
                  case let .MessageEntry(message, _, read, render, type, forwardType, data) = entry, forwardType == nil || allowsVia,
                  ChatCompactChrome.admitsMediaMessage(message, mode: interaction.mode, delivery: true, allowsPrivateContent: allowsPrivateContent),
                  let chat = ChatCompactChrome.chat(message, interaction: interaction,
                                                      isIncoming: message.isIncoming(interaction.interactionContext.account, render == .bubble),
                                                      verified: render == .bubble, status: render == .bubble),
                  message.adAttribute == nil,
                  message.autoclearTimeout == nil,
                  allowsPrivateContent || message.activeEphemeralReplacementMessage == nil,
                  !ChatCompactChrome.hidesSecretMediaTimer(message),
                  !data.isFakeMessage else { return nil }
            if message.forwardInfo != nil {
                guard allowsVia,
                      render == .list ? ChatCompactForward.supports(message) : (ChatCompactForward.supportsHiddenName(message) || ChatCompactForward.supports(message, psa: true)) else { return nil }
            }
            let additional = data.additionData
            
            guard ChatCompactChrome.admitsLog(additional, interaction: interaction),
                  message.restrictedText(interaction.interactionContext.contentSettings) == nil else { return nil }
            for attribute in message.attributes {
                switch attribute {
                case _ where chat == .channel && (ChatCompactChrome.isChannelMetadata(attribute) || attribute is ReplyThreadMessageAttribute):
                    break
                case _ where ChatCompactChrome.acceptsGroupHeader(attribute, chat: chat) || ChatCompactChrome.isBookkeeping(attribute):
                    break
                case _ where allowsReply && ChatHistoryReply.acceptsCompact(attribute):
                    break
                case let entities as TextEntitiesMessageAttribute where entities.entities.isEmpty:
                    break
                case is TextEntitiesMessageAttribute where (message.media.first as? TelegramMediaFile).map { $0.isChatStaticSticker || $0.isAnimatedSticker || $0.isVideoSticker } == true:
                    break
                case is InlineBotMessageAttribute where allowsVia && message.replyAttribute == nil:
                    break
                case let reactions as ReactionsMessageAttribute where reactions.reactions.isEmpty && reactions.topPeers.isEmpty:
                    break
                case is ReactionsMessageAttribute where allowsReactions, is PendingReactionsMessageAttribute where allowsReactions,
                     is PendingStarsReactionsMessageAttribute where allowsReactions:
                    break
                case let edited as EditedMessageAttribute where edited.isHidden && message.media.first is TelegramMediaMap:
                    break
                case is EditedMessageAttribute where (message.media.first as? TelegramMediaMap)?.liveBroadcastingTimeout == nil
                                                     && ChatCompactChrome.supportsEdit(message, interaction: interaction):
                    break
                case is OutgoingMessageInfoAttribute, is NotificationInfoMessageAttribute, is ChannelMessageStateVersionAttribute,
                     is ConsumablePersonalMentionMessageAttribute, is ConsumableContentMessageAttribute, is NonPremiumMessageAttribute,
                     is DerivedDataMessageAttribute, is EffectMessageAttribute:
                    break
                default:
                    break
                }
            }
            let showsAuthor: Bool
            let showsAvatar: Bool
            switch type {
            case let .Full(_, _, header):
                showsAuthor = render == .list && header == .normal && (!interaction.assistantLayout || interaction.mode.customChatContents?.showsAuthor(message) == true)
                showsAvatar = render == .list && !interaction.assistantLayout
            case .Short:
                showsAuthor = false
                showsAvatar = false
            }
            self.message = message
            self.read = read && !message.isScheduledMessage
            self.render = render
            self.type = type
            self.showsAuthor = showsAuthor
            self.showsAvatar = showsAvatar
        }
    }

    let chatInteraction: ChatInteraction
    let entry: ChatHistoryEntry
    let parent: Message
    let presentation: TelegramPresentationTheme
    let renderType: ChatItemRenderType
    let itemType: ChatItemType
    let isIncoming: Bool
    let hasBubble: Bool
    let isRead: Bool
    let showsAvatar: Bool
    let author: TextViewLayout?
    var compactReply: ChatCompactReply? { nil }
    let date: TextViewLayout
    let stampParts: ChatCompactStickerStamp
    let sending: Bool
    let isFailed: Bool
    let stake: TextViewLayout?
    let edit: ChatCompactChrome.Edit?
    let paid: ChatCompactChrome.Paid?
    let overlay: Bool
    let interactiveMedia: Bool
    let blurStamp: Bool
    let mediaChrome: ChatCompactChrome.Layout?
    let comments: ChatCompactChrome.Comments?
    let listChannel: ChatCompactChrome.Channel?
    var compactComments: ChatCompactChrome.Comments? { comments }
    var commentsOverlay: Bool { !hasBubble }
    private(set) var mediaHeader: ChatCompactChrome.Header?
    let headerForwardSource: ChatCompactForward.Source?
    private(set) var headerForward: ChatCompactForward.Header?
    var forwardHeader: ChatCompactForward.Header? { headerForward }
    let peer: Peer?
    private let visibilityTitle: String?
    private(set) var visibilityBadge: ChatCompactVisibilityBadge.Layout?
    var draftLiftAnchor: HostedRowResizeAnchor?
    var geometry = ChatCompactStickerGeometry()

    init?(_ size: CGSize, entry: ChatHistoryEntry, data: Entry, interaction: ChatInteraction,
         presentation: TelegramPresentationTheme, hasBubble: Bool, overlay: Bool, interactiveMedia: Bool, forwardsHeader: Bool = false) {
        self.entry = entry
        self.chatInteraction = interaction
        self.parent = data.message
        self.presentation = presentation
        self.renderType = data.render
        self.itemType = data.type
        self.hasBubble = hasBubble
        self.overlay = overlay
        self.interactiveMedia = interactiveMedia
        self.isRead = data.read
        self.showsAvatar = data.showsAvatar
        let context = interaction.interactionContext
        let bubbled = data.render == .bubble
        let incoming = data.message.isIncoming(context.account, bubbled)
        self.isIncoming = incoming
        self.visibilityTitle = ChatCompactVisibilityBadge.title(data.message, incoming: incoming)
        if bubbled {
            guard var chrome = ChatCompactChrome.layout(data.message, itemType: data.type, interaction: interaction, presentation: presentation,
                                                        isIncoming: incoming, showsAuthor: hasBubble && !interactiveMedia,
                                                        overlay: overlay, interactiveMedia: interactiveMedia,
                                                        chatKind: hasBubble && !interactiveMedia ? nil : ChatCompactChrome.chat(data.message, interaction: interaction, isIncoming: incoming, verified: true, status: true)) else { return nil }
            chrome.monoforumInset = ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: incoming, isList: false)
            if forwardsHeader {
                chrome.forwardShare = ChatCompactForward.canShare(data.message, incoming: incoming, interaction: interaction)
            }
            self.mediaChrome = chrome
        } else {
            self.mediaChrome = nil
        }
        if forwardsHeader, data.message.forwardInfo != nil {
            guard let source = ChatCompactForward.source(data.message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming) else { return nil }
            self.headerForwardSource = source
        } else {
            self.headerForwardSource = nil
        }
        let chat = mediaChrome?.chat ?? ChatCompactChrome.chat(data.message, interaction: interaction, isIncoming: incoming)
        guard let comments = ChatCompactChrome.media(data.message, entry: entry, interaction: interaction, presentation: presentation,
                                                     chat: chat) else { return nil }
        self.comments = comments
        if !bubbled, chat == .channel, data.message.attributes.contains(where: { $0 is ViewCountMessageAttribute }) {
            guard let channel = ChatCompactChrome.channel(data.message, interaction: interaction, presentation: presentation, isIncoming: incoming, isList: true) else { return nil }
            self.listChannel = channel
        } else {
            self.listChannel = nil
        }
        blurStamp = overlay && !context.isLite(.blur) && (presentation.shouldBlurService || interactiveMedia)
        let peer = data.message.chatPeer(context.peerId)
        self.peer = peer
        if data.showsAuthor, let peer {
            let chat = presentation.chat
            let color = presentation.colors.parent.isMonochrome ? chat.textColor(incoming, false) :
                peer.namePeerColor.map { context.peerNameColors.get($0).main } ?? chat.linkColor(incoming, false)
            let title = NSMutableAttributedString()
            let range = title.append(string: peer.displayTitle, color: color, font: .medium(.text))
            title.addAttribute(.link, value: ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: false,
                                                                     postId: nil, callback: interaction.openInfo), range: range)
            if data.message.hasInlineAttribute, data.message.forwardInfo?.psaType == nil, let bot = data.message.inlinePeer, let address = bot.username {
                _ = title.append(string: " ")
                _ = title.append(string: "\(L.chat.messageVia) ", color: presentation.colors.grayText, font: .medium(.text))
                let botRange = title.append(string: "@" + address, color: presentation.chat.linkColor(incoming, false), font: .medium(.text))
                title.addAttribute(.link, value: LinkHooks.shared.callbackLink("@" + address, { [weak interaction] parameter in
                    interaction?.updateInput(with: parameter + " ")
                }), range: botRange)
            }
            let layout = TextViewLayout(title, maximumNumberOfLines: 1, truncationType: .end, alignment: .left)
            layout.mayItems = false
            layout.interactions = LinkHooks.shared.globalLinkExecutor()
            layout.measure(width: .greatestFiniteMagnitude)
            self.author = layout
        } else {
            self.author = nil
        }
        let dateColor: NSColor = overlay ? (interactiveMedia ? .white : presentation.chatServiceItemTextColor) :
            (hasBubble ? presentation.chat.grayText(incoming, bubbled) : presentation.colors.grayText)
        let time = Date(timeIntervalSince1970: TimeInterval(data.message.timestamp) - context.timeDifference)
        var dateString = ChatCompactChrome.stampTime(data.message, interaction: interaction, date: time)
        if let attribute = data.message.inlineBotAttribute, let botId = attribute.peerId, let bot = data.message.peers[botId] {
            dateString = "\(attribute.title ?? bot.displayTitle), " + dateString
        }
        let date = TextViewLayout(.initialize(string: dateString, color: dateColor,
                                               font: bubbled ? .normal(.small) : .normal(.short)), maximumNumberOfLines: 1)
        date.measure(width: .greatestFiniteMagnitude)
        self.date = date
        let state = ChatCompactChrome.Delivery.state([data.message], updating: false)
        self.sending = state.sending
        self.isFailed = state.failed
        let icons = ChatCompactStickerStamp.icons(presentation, incoming: incoming || interaction.isLogInteraction || state.sending || state.failed, read: data.read, hasBubble: hasBubble,
                                                 overlay: overlay, interactiveMedia: interactiveMedia)
        if let dice = data.message.media.first as? TelegramMediaDice, let amount = dice.tonAmount, amount > 0 {
            let stake = TextViewLayout(.initialize(string: String(format: "%.2f", Double(amount) / 1_000_000_000), color: dateColor,
                                                   font: bubbled ? .normal(.small) : .normal(.short)), maximumNumberOfLines: 1)
            stake.measure(width: .greatestFiniteMagnitude)
            self.stake = stake
        } else {
            self.stake = nil
        }
        guard let edit = ChatCompactChrome.edit(data.message, interaction: interaction, presentation: presentation, isIncoming: incoming, lead: 0,
                                                isList: !bubbled, color: overlay && interactiveMedia ? NSColor(0xffffff) : dateColor) else { return nil }
        self.edit = edit
        guard let paid = ChatCompactChrome.paid(data.message, presentation: presentation, isIncoming: incoming, lead: 0,
                                                overlayColor: overlay ? dateColor : nil, isList: !bubbled) else { return nil }
        self.paid = paid
        let stakeIcon: CGImage = overlay ? (interactiveMedia ? presentation.icons.chatDiceStakeOverlayBubble : presentation.chatDiceStakeOverlayServiceBubble) :
            (hasBubble ? (incoming ? presentation.icons.chatDiceStakeInBubble_incoming : presentation.icons.chatDiceStakeInBubble_outgoing) : presentation.icons.chatDiceStakeOutBubble)
        let hidesDate = ChatCompactChrome.hidesTimestamp(data.message, mode: interaction.mode, isIncoming: incoming, isList: !bubbled)
        self.stampParts = ChatCompactStickerStamp(date: hidesDate ? nil : date.layoutSize, state: icons.state, read: icons.read,
                                                  stateIsEnd: bubbled && !incoming, overlay: overlay,
                                                  hasEffect: entry.additionalData.messageEffect != nil, rightLead: mediaChrome?.channel?.rightLead ?? listChannel?.rightLead ?? 0,
                                                  stake: stake.map { (stakeIcon, $0.layoutSize) }, edit: edit?.label?.layoutSize,
                                                  paid: paid.map { ($0.icon, $0.count.layoutSize) },
                                                  sending: state.sending, failed: state.failed ? presentation.icons.sentFailed.backingSize : nil)
        super.init(size, stableId: entry.stableId)
    }

    var historyEffectContentSize: CGSize { geometry.content.size }
    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var message: Message? { parent }
    var messages: [Message] { [parent] }
    var firstMessage: Message? { parent }
    var lastMessage: Message? { parent }
    var isBubbled: Bool { renderType == .bubble }
    var chromeBubble: CGRect { geometry.bubble }
    var chromeContent: CGRect { geometry.content }
    var chromeStamp: CGRect { stamp }
    var historyChannelCommentButton: Bool? { nil }
    var isSelectedMessage: Bool { chatInteraction.presentation.isSelectedMessageId(parent.id) }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != parent.id && !Namespaces.Message.allEphemeral.contains(parent.id.namespace) }
    override var backdorColor: NSColor { .clear }
    override var height: CGFloat { geometry.height }
    var fullDate: String {
        if parent.timestamp == scheduleWhenOnlineTimestamp { return L.chat.dateScheduledUntilOnline }
        return (mediaChrome?.channel?.fullDatePrefix ?? "") + DateSelectorUtil.chatFullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(parent.timestamp) - context.timeDifference)) + (edit?.fullDateSuffix ?? "")
    }

    var contentTop: CGFloat { isBubbled ? (hasBubble ? ChatCompactRowGeometry.topOffset : 2) : 6 }
    var forwardInset: CGFloat { !isBubbled && headerForwardSource != nil ? ChatCompactForward.contentInset : 0 }
    var forwardHeight: CGFloat { headerForward?.height ?? 0 }
    var replyBlockHeight: CGFloat { 0 }
    var contentLeft: CGFloat {
        let column = ChatCompactChrome.listAvatarColumn(chatInteraction) ? ChatCompactRowGeometry.listAvatarColumn : 0
        return leftInset + (isBubbled ? mediaChrome?.avatarInset ?? 0 : column) + forwardInset
    }

    var authorHeaderHeight: CGFloat { author.map { $0.layoutSize.height + 2 } ?? mediaHeader.map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0 }
    var visibilityBadgeInset: CGFloat { visibilityBadge?.size.height ?? 0 }

    var geometryChrome: ChatCompactStickerGeometry.Chrome {
        .init(contentLeft: contentLeft, contentTop: contentTop, headerHeight: authorHeaderHeight + forwardHeight + visibilityBadgeInset + replyBlockHeight,
              stampSize: stampParts.size, isBubbled: isBubbled, isIncoming: isIncoming, hasBubble: hasBubble, overlay: overlay,
              sideAction: mediaChrome?.channel?.share == true, bubbleShift: forwardInset,
              commentsHeight: (hasBubble || !isBubbled) && comments != nil ? ChatCompactChrome.Comments.height : 0,
              centeredThread: isBubbled && mediaChrome?.centeredThread == true)
    }

    func blockWidth(_ width: CGFloat, bubbleInset: CGFloat) -> CGFloat {
        if isBubbled {
            let layout = ChatCompactRowGeometry.self
            return min(layout.minBlockWidth, width - contentLeft - bubbleInset * 2 - layout.additionInset - (20 + 10 + layout.additionInset) - 20 - (isSharable ? 35 : 0))
        }
        let statusWidth = showsAvatar ? date.layoutSize.width : stampParts.size.width
        return min(800, width) - contentLeft - 44 - statusWidth
    }

    func measureAuthor(_ width: CGFloat) {
        mediaHeader = mediaChrome?.header?.measured(blockWidth: width)
        headerForward = ChatCompactForward.measure(headerForwardSource, blockWidth: width)
        guard let author else { return }
        let limit = max(1, width - stampParts.size.width)
        if limit != author.constrainedWidth { author.measure(width: limit) }
    }

    func measureVisibilityBadge(_ width: CGFloat) {
        visibilityBadge = visibilityTitle.map {
            ChatCompactVisibilityBadge.Layout(title: $0, color: presentation.colors.greenUI, maxWidth: width, scale: presentation.scaleFactor)
        }
    }

    var stamp: CGRect {
        let selecting = !isBubbled && chatInteraction.presentation.selectionState != nil
        return geometry.stamp.offsetBy(dx: selecting ? -32 : 0, dy: 0)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }
    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? { nil }
    func toggleSelect() { historyRowActions.selectMessage(in: self) }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    func activateMedia() -> Bool { false }

    var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions.compactMessage(self, message: parent, sending: sending, isFailed: isFailed)
    }

    var delivery: ChatCompactChrome.Delivery? {
        let stamp = self.stamp
        return ChatCompactChrome.Delivery.make(sending: stampParts.sending?.offsetBy(dx: stamp.minX, dy: stamp.minY),
                                               failed: stampParts.failed?.offsetBy(dx: stamp.minX, dy: stamp.minY),
                                               clock: clockIcons, presentation: presentation)
    }

    private var clockIcons: (face: CGImage, hour: CGImage, minute: CGImage) {
        guard overlay else { return ChatLoomDrawnRowChrome.clockIcons(presentation, bubbled: hasBubble, incoming: isIncoming) }
        if interactiveMedia {
            return (presentation.icons.chatSendingOverlayFrame, presentation.icons.chatSendingOverlayHour, presentation.icons.chatSendingOverlayMin)
        }
        return ChatServiceClockIcons.icons(presentation.chatServiceItemTextColor)
    }

    var menuText: TextViewLayout? { nil }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        chatMenuItems(for: parent, entry: entry, textLayout: (menuText, nil), chatInteraction: chatInteraction)
    }
    override var menuAdditionView: Signal<Window?, NoError> { historyRowActions.menuAdditionView() }
    override var menuSideView: Signal<Window?, NoError> { historyRowActions.menuSideView() }

    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + (mediaChrome?.monoforumInset ?? 0) }
    var nameHide: String? { nil }

    func openInfo() {
        guard let peer else { return }
        chatInteraction.openInfo(peer.id, false, nil, nil)
    }

    private var accessibility: ChatMessageAccessibility {
        let selected = chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(parent.id) }
        let date = parent.timestamp == scheduleWhenOnlineTimestamp ? L.chat.dateScheduledUntilOnline
            : ChatMessageAccessibility.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(parent.timestamp)))
        return .init(kind: ChatMessageAccessibility.kind(for: parent), isIncoming: isIncoming, authorName: peer?.displayTitle,
                     announceAuthor: author != nil || mediaChrome?.header != nil, caption: nil, date: date,
                     status: isIncoming ? .none : isFailed ? .failed : sending ? .sending : .sent(read: isRead, played: nil),
                     forward: headerForwardSource == nil ? nil : ChatCompactForward.accessibility(parent, accountPeerId: context.peerId), isSelected: selected)
    }

    override var accessibilityLabel: String? { accessibility.label }
    override var accessibilityValue: String? {
        ([accessibility.value] + [visibilityTitle].compactMap { $0 }).joined(separator: "\n")
    }
    override var accessibilityIsSelected: Bool { isSelectedMessage }
    override func accessibilityPerformPress() -> Bool {
        if chatInteraction.presentation.selectionState != nil {
            toggleSelect()
            return isSelectable
        }
        return activateMedia()
    }
    override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        guard chatInteraction.presentation.selectionState == nil else { return nil }
        var actions = [NSAccessibilityCustomAction(name: L.voiceOver.messageContextOpenMessageMenu) { [weak self] in
            self?.view?.accessibilityPerformShowMenu() ?? false
        }]
        if chatInteraction.presentation.canReplyInRestrictedMode, ChatCompactVisibilityBadge.allowsReply(parent, accountPeerId: context.peerId) {
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.messageContextReply) { [weak self] in
                self?.historyRowActions.reply() ?? false
            })
        }
        return actions
    }
}
