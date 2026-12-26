import LoomUI
import Foundation
import ChatCore
import ChatHistoryModel
import InlineStickerLayer
import InputTextView
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomCore; import PlatformServices; import Colors; import FoundationUtils

enum ChatServiceClockIcons {
    private static let cache = MemoryCache<UInt32, (face: LoomPixelImage, hour: LoomPixelImage, minute: LoomPixelImage)>(maximumCount: 16)

    static func icons(_ color: PlatformColor) -> (face: LoomPixelImage, hour: LoomPixelImage, minute: LoomPixelImage) {
        cache.value(color.argb) {
            let hand = generateClockMinImage(color)
            return (face: generateSendingFrame(color), hour: hand, minute: hand)
        }
    }
}

class ChatCompactStickerLocationRow: HostedRowItem, ChatCompactMediaChromeRow {
    var listChrome: ChatCompactChrome.List? { nil }

    struct Entry {
        let message: Message
        let read: Bool
        let render: ChatItemRenderType
        let type: ChatItemType
        let showsAuthor: Bool
        let showsAvatar: Bool

        init?(_ entry: ChatHistoryEntry, interaction: ChatInteraction, allowsPrivateContent: Bool = false) {
            guard case let .MessageEntry(message, _, read, render, type, _, data) = entry,
                  message.adAttribute == nil, ChatCompactForward.supports(message, psa: render == .bubble),
                  ChatCompactRowHelpers.admitsMedia(message, data: data, interaction: interaction, allowsPrivateContent: allowsPrivateContent) else { return nil }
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
    private(set) var author: TelegramTextLayout?
    private var authorTitle: LoomCoreTextBackend.Label?
    private var authorWidth: CGFloat = .greatestFiniteMagnitude
    var compactReply: ChatCompactReply? { nil }
    let date: TelegramTextLayout
    let stampParts: ChatCompactStickerStamp
    private let statusLook: ChatHistoryStatus.Look
    let sending: Bool
    let isFailed: Bool
    let stake: TelegramTextLayout?
    let marks: ChatCompactChrome.Stamp
    let overlay: Bool
    let blurStamp: Bool
    private(set) var mediaChrome: ChatCompactChrome.Layout?
    let comments: ChatCompactChrome.Comments?
    let listChannel: ChatCompactChrome.Channel?
    var commentsOverlay: Bool { !hasBubble }
    private(set) var mediaHeader: ChatCompactChrome.Header?
    let headerForwardSource: ChatCompactForward.Source?
    private(set) var headerForward: ChatCompactForward.Header?
    var forwardHeader: ChatCompactForward.Header? { headerForward }
    let peer: Peer?
    private let visibilityTitle: String?
    private(set) var visibilityBadge: ChatCompactVisibilityBadge.Layout?
    var geometry = ChatCompactStickerGeometry()
    var leading: Bool { geometry.height > 0 ? geometry.leading : isIncoming }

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
                                                        overlay: overlay, interactiveMedia: interactiveMedia) else { return nil }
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
        let chat = mediaChrome?.chat ?? ChatCompactChrome.chat(data.message, interaction: interaction)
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
            let color = ChatCompactChrome.authorColor(peer, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: false)
            var name = LoomCoreTextBackend.Label.Span(peer.displayTitle, font: .medium(.text), color: color.cgColor)
            name.linkValue = inAppLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo)
            var spans = [name]
            if data.message.hasInlineAttribute, data.message.forwardInfo?.psaType == nil, let bot = data.message.inlinePeer, let address = bot.username {
                var via = LoomCoreTextBackend.Label.Span("@" + address, font: .medium(.text), color: presentation.chat.bubble(incoming, false).link.cgColor)
                via.linkValue = inAppLink.callback("@" + address, { [weak interaction] parameter in
                    interaction?.updateInput(with: parameter + " ")
                })
                spans += [.init(" ", font: .normal(.text)), .init("\(L.chat.messageVia) ", font: .medium(.text), color: presentation.colors.grayText.cgColor), via]
            }
            let title = LoomCoreTextBackend.Label(spans: spans, color: nil)
            authorTitle = title
            self.author = TelegramTextLayout(title, width: authorWidth, lineLimit: 1).selectable(interactions: LinkHooks.globalLinkExecutor(), mayItems: false)
        } else {
            self.author = nil
        }
        guard let look = ChatHistoryStatus.look(.init(list: !bubbled, incoming: incoming, overlay: overlay, media: interactiveMedia), presentation: presentation) else { return nil }
        self.statusLook = look
        let time = Date(timeIntervalSince1970: TimeInterval(data.message.timestamp) - context.timeDifference)
        let dateString = ChatCompactChrome.stampTime(data.message, interaction: interaction, date: time, sticker: true)
        let date = TelegramTextLayout(LoomCoreTextBackend.Label(dateString, font: look.font, color: look.ink.cgColor), lineLimit: 1)
        self.date = date
        let state = ChatCompactChrome.Delivery.state([data.message], updating: false)
        self.sending = state.sending
        self.isFailed = state.failed
        let marked = !(incoming || interaction.isLogInteraction || state.sending || state.failed)
        if let dice = data.message.media.first as? TelegramMediaDice, let amount = dice.tonAmount, amount > 0 {
            self.stake = TelegramTextLayout(LoomCoreTextBackend.Label(String(format: "%.2f", Double(amount) / 1_000_000_000), font: look.font, color: look.ink.cgColor), lineLimit: 1)
        } else {
            self.stake = nil
        }
        let hasEffect = entry.additionalData.messageEffect != nil
        marks = .init([data.message], channel: mediaChrome?.channel ?? listChannel, interaction: interaction, look: look, pins: false, overlay: overlay, effect: hasEffect)
        mediaChrome?.marks = marks
        let hidesDate = ChatCompactChrome.hidesTimestamp(data.message, mode: interaction.mode, isIncoming: incoming, isList: !bubbled)
        self.stampParts = ChatCompactStickerStamp(date: hidesDate ? nil : date.layoutSize, state: marked ? look.icon("stateIcon") : nil, read: marked && data.read ? look.icon("readIcon") : nil,
                                                  stateIsEnd: bubbled && !incoming, overlay: overlay,
                                                  hasEffect: hasEffect, rightLead: marks.lead,
                                                  stake: stake.flatMap { stake in look.icon("stakeIcon").map { ($0, stake.layoutSize) } },
                                                  sending: state.sending, failed: state.failed ? look.icon("failedIcon")?.backingSize : nil)
        super.init(size, stableId: entry.stableId)
    }

    var historyEffectContentSize: CGSize { geometry.content.size }
    var chromeBubble: CGRect { geometry.bubble }
    var chromeContent: CGRect { geometry.content }
    var chromeStamp: CGRect { stamp }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != parent.id && !Namespaces.Message.allEphemeral.contains(parent.id.namespace) }
    override var backdorColor: PlatformColor { .clear }
    override var height: CGFloat { geometry.height + bubbleGapDelta }
    var fullDate: String {
        ChatMessageFullDate(parent, timeDifference: context.timeDifference, untilOnline: .replacesText,
                            signature: mediaChrome?.channel?.signatureName, editDate: marks.edit?.date, includesForward: false).text
    }

    var contentTop: CGFloat { isBubbled ? (hasBubble ? ChatCompactRowGeometry.topOffset : 2) : 6 }
    var forwardInset: CGFloat { !isBubbled && headerForwardSource != nil ? ChatCompactForward.contentInset : 0 }
    var forwardHeight: CGFloat { headerForward?.height ?? 0 }
    var contentLeft: CGFloat {
        let column = ChatCompactChrome.listAvatarColumn(chatInteraction) ? ChatCompactRowGeometry.listAvatarColumn : 0
        return leftInset + (isBubbled ? mediaChrome?.avatarInset ?? 0 : column) + forwardInset
    }

    var authorHeaderHeight: CGFloat { author.map { $0.layoutSize.height + 2 } ?? mediaHeader.map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0 }
    var visibilityBadgeInset: CGFloat { visibilityBadge?.size.height ?? 0 }

    func blockWidth(_ width: CGFloat, bubbleInset: CGFloat) -> CGFloat {
        let left = contentLeft - ChatCompactRowGeometry.leftInset
        return ChatCompactRowGeometry.block(width, list: !isBubbled, avatarColumn: false,
                                            chrome: .init(avatarInset: left, sideButtons: isSharable ? 1 : 0, forwardInset: isBubbled ? 0 : left),
                                            right: showsAvatar ? date.layoutSize.width : stampParts.size.width, padding: bubbleInset)
    }

    func measureAuthor(_ width: CGFloat) {
        mediaHeader = mediaChrome?.header?.measured(blockWidth: width)
        headerForward = ChatCompactForward.measure(headerForwardSource, blockWidth: width)
        guard let author else { return }
        let limit = max(1, width - stampParts.size.width)
        guard limit != authorWidth else { return }
        authorWidth = limit
        self.author = TelegramTextLayout(authorTitle ?? .empty, width: limit, lineLimit: 1).selectable(interactions: author.interactions, mayItems: author.mayItems, replacing: author)
    }

    func measureVisibilityBadge(_ width: CGFloat) {
        visibilityBadge = visibilityTitle.map {
            ChatCompactVisibilityBadge.Layout(title: $0, incoming: isIncoming, maxWidth: width)
        }
    }

    var stamp: CGRect {
        let selecting = !isBubbled && chatInteraction.presentation.selectionState != nil
        return geometry.stamp.offsetBy(dx: selecting ? -32 : 0, dy: 0)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }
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
                                               failed: stampParts.failed?.offsetBy(dx: stamp.minX, dy: stamp.minY), look: statusLook)
    }

    var menuText: ChatDrawnSelectableText? { nil }

    override func menuItems(in location: CGPoint) -> Signal<[ContextMenuItem], NoError> {
        ChatUI.chatMenuItems(for: parent, entry: entry, textLayout: (menuText, nil), chatInteraction: chatInteraction)
    }
    override var menuAdditionView: Signal<PlatformWindow?, NoError> { historyRowActions.menuAdditionView() }
    override var menuSideView: Signal<PlatformWindow?, NoError> { historyRowActions.menuSideView() }

    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + (mediaChrome?.monoforumInset ?? 0) }
    var nameHide: String? { nil }

    func openInfo() {
        guard let peer else { return }
        chatInteraction.openInfo(peer.id, false, nil, nil)
    }

    private var accessibility: ChatMessageAccessibility {
        let selected = chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(parent.id) }
        return .init(kind: ChatMessageAccessibility.kind(for: parent), isIncoming: isIncoming, authorName: peer?.displayTitle,
                     announceAuthor: author != nil || mediaChrome?.header != nil, caption: nil, timestamp: parent.timestamp,
                     untilOnline: parent.timestamp == scheduleWhenOnlineTimestamp,
                     status: isIncoming ? .none : isFailed ? .failed : sending ? .sending : .sent(read: isRead, played: nil),
                     forward: headerForwardSource == nil ? nil : ChatCompactForward.accessibility(parent, accountPeerId: context.peerId), isSelected: selected)
    }

    override var accessibilityLabel: String? { accessibility.spoken.label }
    override var accessibilityValue: String? {
        ([accessibility.spoken.value] + [visibilityTitle].compactMap { $0 }).joined(separator: "\n")
    }
    override var accessibilityIsSelected: Bool { isSelectedMessage }
    override func accessibilityPerformPress() -> Bool {
        if chatInteraction.presentation.selectionState != nil {
            toggleSelect()
            return isSelectable
        }
        return activateMedia()
    }
    override var accessibilityCustomActions: [PlatformAccessibilityAction]? { menuAndReplyActions }
}
