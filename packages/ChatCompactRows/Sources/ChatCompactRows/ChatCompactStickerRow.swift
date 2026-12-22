import LoomUI
import Foundation
import ChatCore
import ChatDrawnRows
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
import LoomAppKit; import Colors; import FoundationUtils
import Quartz.ImageKit

enum ChatServiceClockIcons {
    private static let lock = NSLock()
    private static var cache: [UInt32: (face: CGImage, hour: CGImage, minute: CGImage)] = [:]

    static func icons(_ color: PlatformColor) -> (face: CGImage, hour: CGImage, minute: CGImage) {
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

public class ChatCompactStickerLocationRow: HostedRowItem, ChatCompactMediaChromeRow {
    public var listChrome: ChatCompactChrome.List? { nil }

    public struct Entry {
        public let message: Message
        public let read: Bool
        public let render: ChatItemRenderType
        public let type: ChatItemType
        public let showsAuthor: Bool
        public let showsAvatar: Bool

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

    public let chatInteraction: ChatInteraction
    public let entry: ChatHistoryEntry
    public let parent: Message
    public let presentation: TelegramPresentationTheme
    public let renderType: ChatItemRenderType
    public let itemType: ChatItemType
    public let isIncoming: Bool
    public let hasBubble: Bool
    public let isRead: Bool
    public let showsAvatar: Bool
    public private(set) var author: TelegramTextLayout?
    private var authorTitle: LoomCoreTextBackend.Label?
    private var authorWidth: CGFloat = .greatestFiniteMagnitude
    public var compactReply: ChatCompactReply? { nil }
    public let date: TelegramTextLayout
    public let stampParts: ChatCompactStickerStamp
    private let statusLook: ChatHistoryStatus.Look
    public let sending: Bool
    public let isFailed: Bool
    public let stake: TelegramTextLayout?
    public let edit: ChatCompactChrome.Edit?
    public let paid: ChatCompactChrome.Paid?
    public let overlay: Bool
    public let blurStamp: Bool
    public let mediaChrome: ChatCompactChrome.Layout?
    public let comments: ChatCompactChrome.Comments?
    public let listChannel: ChatCompactChrome.Channel?
    public var commentsOverlay: Bool { !hasBubble }
    public private(set) var mediaHeader: ChatCompactChrome.Header?
    public let headerForwardSource: ChatCompactForward.Source?
    public private(set) var headerForward: ChatCompactForward.Header?
    public var forwardHeader: ChatCompactForward.Header? { headerForward }
    public let peer: Peer?
    private let visibilityTitle: String?
    public private(set) var visibilityBadge: ChatCompactVisibilityBadge.Layout?
    public var geometry = ChatCompactStickerGeometry()
    public var leading: Bool { geometry.height > 0 ? geometry.leading : isIncoming }

    public init?(_ size: CGSize, entry: ChatHistoryEntry, data: Entry, interaction: ChatInteraction,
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
            name.linkValue = ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo)
            var spans = [name]
            if data.message.hasInlineAttribute, data.message.forwardInfo?.psaType == nil, let bot = data.message.inlinePeer, let address = bot.username {
                var via = LoomCoreTextBackend.Label.Span("@" + address, font: .medium(.text), color: presentation.chat.bubble(incoming, false).link.cgColor)
                via.linkValue = LinkHooks.shared.callbackLink("@" + address, { [weak interaction] parameter in
                    interaction?.updateInput(with: parameter + " ")
                })
                spans += [.init(" ", font: .normal(.text)), .init("\(L.chat.messageVia) ", font: .medium(.text), color: presentation.colors.grayText.cgColor), via]
            }
            let title = LoomCoreTextBackend.Label(spans: spans, color: nil)
            authorTitle = title
            self.author = TelegramTextLayout(title, width: authorWidth, lineLimit: 1).selectable(interactions: LinkHooks.shared.globalLinkExecutor(), mayItems: false)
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
        guard let edit = ChatCompactChrome.edit(data.message, interaction: interaction, look: look, lead: 0) else { return nil }
        self.edit = edit
        guard let paid = ChatCompactChrome.paid(data.message, presentation: presentation, isIncoming: incoming, lead: 0,
                                                overlay: overlay, interactiveMedia: interactiveMedia, isList: !bubbled) else { return nil }
        self.paid = paid
        let hidesDate = ChatCompactChrome.hidesTimestamp(data.message, mode: interaction.mode, isIncoming: incoming, isList: !bubbled)
        self.stampParts = ChatCompactStickerStamp(date: hidesDate ? nil : date.layoutSize, state: marked ? look.icon("stateIcon") : nil, read: marked && data.read ? look.icon("readIcon") : nil,
                                                  stateIsEnd: bubbled && !incoming, overlay: overlay,
                                                  hasEffect: entry.additionalData.messageEffect != nil, rightLead: mediaChrome?.channel?.rightLead ?? listChannel?.rightLead ?? 0,
                                                  stake: stake.flatMap { stake in look.icon("stakeIcon").map { ($0, stake.layoutSize) } }, edit: edit?.label?.layoutSize,
                                                  paid: paid.map { ($0.icon, $0.count.layoutSize) },
                                                  sending: state.sending, failed: state.failed ? look.icon("failedIcon")?.backingSize : nil)
        super.init(size, stableId: entry.stableId)
    }

    public var historyEffectContentSize: CGSize { geometry.content.size }
    public var chromeBubble: CGRect { geometry.bubble }
    public var chromeContent: CGRect { geometry.content }
    public var chromeStamp: CGRect { stamp }
    public override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != parent.id && !Namespaces.Message.allEphemeral.contains(parent.id.namespace) }
    public override var backdorColor: PlatformColor { .clear }
    public override var height: CGFloat { geometry.height + bubbleGapDelta }
    public var fullDate: String {
        ChatMessageFullDate(parent, timeDifference: context.timeDifference, untilOnline: .replacesText,
                            signature: mediaChrome?.channel?.signatureName, editDate: edit?.date, includesForward: false).text
    }

    public var contentTop: CGFloat { isBubbled ? (hasBubble ? ChatCompactRowGeometry.topOffset : 2) : 6 }
    public var forwardInset: CGFloat { !isBubbled && headerForwardSource != nil ? ChatCompactForward.contentInset : 0 }
    public var forwardHeight: CGFloat { headerForward?.height ?? 0 }
    public var contentLeft: CGFloat {
        let column = ChatCompactChrome.listAvatarColumn(chatInteraction) ? ChatCompactRowGeometry.listAvatarColumn : 0
        return leftInset + (isBubbled ? mediaChrome?.avatarInset ?? 0 : column) + forwardInset
    }

    public var authorHeaderHeight: CGFloat { author.map { $0.layoutSize.height + 2 } ?? mediaHeader.map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0 }
    public var visibilityBadgeInset: CGFloat { visibilityBadge?.size.height ?? 0 }

    public func blockWidth(_ width: CGFloat, bubbleInset: CGFloat) -> CGFloat {
        if isBubbled {
            let layout = ChatCompactRowGeometry.self
            return min(layout.minBlockWidth, width - contentLeft - bubbleInset * 2 - layout.additionInset - (20 + 10 + layout.additionInset) - 20 - (isSharable ? 35 : 0))
        }
        let statusWidth = showsAvatar ? date.layoutSize.width : stampParts.size.width
        return min(800, width) - contentLeft - 44 - statusWidth
    }

    public func measureAuthor(_ width: CGFloat) {
        mediaHeader = mediaChrome?.header?.measured(blockWidth: width)
        headerForward = ChatCompactForward.measure(headerForwardSource, blockWidth: width)
        guard let author else { return }
        let limit = max(1, width - stampParts.size.width)
        guard limit != authorWidth else { return }
        authorWidth = limit
        self.author = TelegramTextLayout(authorTitle ?? .empty, width: limit, lineLimit: 1).selectable(interactions: author.interactions, mayItems: author.mayItems, replacing: author)
    }

    public func measureVisibilityBadge(_ width: CGFloat) {
        visibilityBadge = visibilityTitle.map {
            ChatCompactVisibilityBadge.Layout(title: $0, incoming: isIncoming, maxWidth: width)
        }
    }

    public var stamp: CGRect {
        let selecting = !isBubbled && chatInteraction.presentation.selectionState != nil
        return geometry.stamp.offsetBy(dx: selecting ? -32 : 0, dy: 0)
    }

    public func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }
    public func toggleSelect() { historyRowActions.selectMessage(in: self) }

    public override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    public func activateMedia() -> Bool { false }

    public var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions.compactMessage(self, message: parent, sending: sending, isFailed: isFailed)
    }

    public var delivery: ChatCompactChrome.Delivery? {
        let stamp = self.stamp
        return ChatCompactChrome.Delivery.make(sending: stampParts.sending?.offsetBy(dx: stamp.minX, dy: stamp.minY),
                                               failed: stampParts.failed?.offsetBy(dx: stamp.minX, dy: stamp.minY), look: statusLook)
    }

    public var menuText: ChatDrawnSelectableText? { nil }

    public override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        ChatCompactRowsHooks.shared.chatMenuItems(parent, entry, (menuText, nil), chatInteraction)
    }
    public override var menuAdditionView: Signal<Window?, NoError> { historyRowActions.menuAdditionView() }
    public override var menuSideView: Signal<Window?, NoError> { historyRowActions.menuSideView() }

    public var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + (mediaChrome?.monoforumInset ?? 0) }
    public var nameHide: String? { nil }

    public func openInfo() {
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

    public override var accessibilityLabel: String? { accessibility.spoken.label }
    public override var accessibilityValue: String? {
        ([accessibility.spoken.value] + [visibilityTitle].compactMap { $0 }).joined(separator: "\n")
    }
    public override var accessibilityIsSelected: Bool { isSelectedMessage }
    public override func accessibilityPerformPress() -> Bool {
        if chatInteraction.presentation.selectionState != nil {
            toggleSelect()
            return isSelectable
        }
        return activateMedia()
    }
    public override var accessibilityCustomActions: [PlatformAccessibilityAction]? {
        guard chatInteraction.presentation.selectionState == nil else { return nil }
        var actions = [PlatformAccessibilityAction(L.voiceOver.messageContextOpenMessageMenu) { [weak self] in
            self?.view?.accessibilityPerformShowMenu() ?? false
        }]
        if chatInteraction.presentation.canReplyInRestrictedMode, ChatMessageEligibility.allowsPrivateReply(parent, accountPeerId: context.peerId) {
            actions.append(PlatformAccessibilityAction(L.voiceOver.messageContextReply) { [weak self] in
                self?.historyRowActions.reply() ?? false
            })
        }
        return actions
    }
}
