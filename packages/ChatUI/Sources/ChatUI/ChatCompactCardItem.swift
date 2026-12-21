import Cocoa
import ChatHistoryModel
import DocumentXPC
import LoomUI
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomAppKit; import FoundationUtils; import Colors
import Quartz.ImageKit
import InputDataUI

final class ChatCompactCardItem: HostedRowItem, ChatHistoryMessageRow, ChatCompactListRow, ChatReactionsRow, ChatCompactVerifiedRow {
    var compactVerification: Peer? { chrome.header?.verification }

    enum Card {
        case contact(ChatCompactContactCard)
        case todo(ChatCompactTodoCard)
        case poll(ChatCompactPollCard)
        case invoice(ChatCompactInvoiceCard)
        case giveaway(ChatCompactGiveawayCard)
        case ad(ChatCompactAdCard)
        case adPreview(ChatCompactAdPreview)
        case gift(ChatCompactGiftCodeCard)
        case call(ChatCompactCallCard)
    }

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let firstMessage: Message?
    let historyChannelCommentButton: Bool?
    let isIncoming: Bool
    let itemType: ChatItemType
    private(set) var card: Card
    let date: ChatHostSelectableText?
    private let fullDateFacts: ChatMessageFullDate?
    var fullDate: String? { fullDateFacts?.text }
    var isSharable: Bool { listChrome?.share ?? chrome.channel?.share ?? false }
    var hasBubble: Bool { isBubbled }
    let compactReply: ChatCompactReply?
    let listChrome: ChatCompactChrome.List?
    private(set) var listHeader: ChatCompactChrome.List.Header?
    let chrome: ChatCompactChrome.Layout
    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + chrome.monoforumInset + (listChrome?.leadingInset ?? 0) }
    let nameHide: String? = nil

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    private struct MeasuredLayoutCache {
        let baseBlockWidth: CGFloat
        let cardBlockWidth: CGFloat
        let backingScale: CGFloat
        let insets: ChatCompactCardGeometry.Chrome
        let replyElementsInset: CGFloat
    }

    private let isRead: Bool
    private let statusLook: ChatHistoryStatus.Look
    let sending: Bool
    let isFailed: Bool
    private let neighbors: MessageBubbleImageNeighbors
    private(set) var geometry: ChatCompactCardGeometry?
    private(set) var markup: ChatCompactChrome.Markup?
    private var compactForward: ChatCompactForward.Header?
    private var fittedHeader: ChatCompactChrome.Header?
    private var measuredCache: MeasuredLayoutCache?
    private var contactPreview: DocumentContactPreview?

    var isBubbled: Bool { renderType == .bubble }
    var peer: Peer? { listChrome?.peer ?? chrome.peer }
    var canHasFloatingPhoto: Bool { !chatInteraction.mode.isSavedMode && (listChrome.map { isIncoming && $0.showsAvatar } ?? (isIncoming && chrome.avatarInset > 0 || chrome.showsWideAvatar(rowWidth: width))) }

    override var backdorColor: NSColor { .clear }
    override var height: CGFloat { geometry.map { $0.height + bubbleGapDelta } ?? 0 }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != firstMessage?.id && firstMessage?.adAttribute == nil }
    override var accessibilityIsSelected: Bool {
        firstMessage.map { chatInteraction.presentation.isSelectedMessageId($0.id) } ?? false
    }

    static func eligibleAd(_ entry: ChatHistoryEntry, interaction: ChatInteraction) -> Bool {
        guard case let .MessageEntry(message, _, _, _, _, _, data) = entry, message.adAttribute != nil,
              ChatCompactChrome.historyMode(interaction), !interaction.isLogInteraction, !interaction.isGlobalSearchMessage,
              !interaction.isMemberTagPreview, !interaction.assistantLayout, interaction.mode.customChatContents == nil,
              interaction.chatLocation.threadMsgId == nil, interaction.peerId == message.id.peerId,
              message.peers[message.id.peerId] != nil,
              message.isIncoming(interaction.interactionContext.account, true) else { return false }
        let additional = data.additionData
        return additional.highlightFoundText == nil
            && additional.eventLog == nil
            && !data.isFakeMessage
    }

    static func eligible(_ entry: ChatHistoryEntry, interaction: ChatInteraction) -> Bool {
        if eligibleAd(entry, interaction: interaction) { return true }
        guard case let .MessageEntry(message, _, _, renderType, _, _, data) = entry else { return false }
        let context = interaction.interactionContext
        let isContact = ChatCompactContactCard.handles(message)
        let scheduledContact = isContact && interaction.mode == .scheduled && interaction.chatLocation.threadMsgId == nil
            && Namespaces.Message.allScheduled.contains(message.id.namespace)
        let secretContact = isContact && ChatCompactTextEntry.secret(message)
        guard ChatCompactChrome.historyMode(interaction) || scheduledContact, !interaction.isGlobalSearchMessage,
              !interaction.isMemberTagPreview, interaction.mode.customChatContents == nil || ChatCompactChrome.localConversation(interaction.mode),
              message.id.namespace == Namespaces.Message.Cloud || scheduledContact || secretContact || ChatCompactChrome.localMessage(message, mode: interaction.mode) || (message.id.namespace == Namespaces.Message.Local && !message.flags.isDisjoint(with: [.Unsent, .Failed])),
              ChatCompactChrome.chat(message, interaction: interaction) != nil else { return false }
        let showsForward = ChatCompactChrome.showsForward(message, accountPeerId: context.peerId)
        guard message.text.isEmpty || message.media.first is TelegramMediaPoll, renderType == .list ? ChatCompactForward.supports(message) : showsForward == false || ChatCompactForward.supportsHiddenName(message) || ChatCompactForward.supports(message), message.adAttribute == nil, !message.isImported,
              
              message.timestamp != scheduleWhenOnlineTimestamp || scheduledContact, message.media.count == 1,
              message.groupingKey == nil, message.activeEphemeralReplacementMessage == nil, message.scheduleRepeatPeriod == nil || scheduledContact,
              message.pendingProcessingAttribute == nil, message.htmlBubbleState == nil else { return false }
        let additional = data.additionData
        guard additional.highlightFoundText == nil || isContact || interaction.isLogInteraction,
              additional.eventLog == nil || interaction.isLogInteraction,
              data.isFakeMessage == false,
              message.restrictedText(context.contentSettings) == nil else { return false }
        return ChatCompactContactCard.handles(message) || ChatCompactCallCard.handles(message) || ChatCompactTodoCard.handles(message, context: context)
            || ChatCompactPollCard.handles(message) || ChatCompactInvoiceCard.handles(message)
            || ChatCompactGiveawayCard.handles(message) || ChatCompactGiftCodeCard.handles(message)
    }

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                     channelCommentButton: Bool? = nil) -> ChatCompactCardItem? {
        guard eligible(entry, interaction: interaction),
              case let .MessageEntry(message, _, entryIsRead, _, itemType, _, _) = entry else { return nil }
        let context = interaction.interactionContext
        var isRead = entryIsRead
        if let user = coreMessageMainPeer(message) as? TelegramUser, user.botInfo != nil, !user.flags.contains(.isSupport) {
            isRead = true
        }
        if eligibleAd(entry, interaction: interaction) {
            return makeAd(size, entry: entry, message: message, isRead: isRead, itemType: itemType, interaction: interaction, presentation: presentation,
                          channelCommentButton: channelCommentButton)
        }
        let bubbled = entry.renderType == .bubble
        let isIncoming = message.isIncoming(context.account, bubbled)
        var list = bubbled ? nil : ChatCompactChrome.List(message, itemType: itemType, interaction: interaction, presentation: presentation,
                                                         incoming: isIncoming, read: isRead,
                                                         storyAvatar: entry.additionalData.authorStoryStats != nil,
                                                         delivery: ChatCompactChrome.Delivery.state([message], updating: entry.additionalData.updatingMedia != nil))
        let baseChrome = list.map { list in
            ChatCompactChrome.Layout(chat: list.chat, peer: list.peer, header: nil, avatarInset: 0)
        } ?? ChatCompactChrome.layout(message, itemType: itemType, interaction: interaction, presentation: presentation, isIncoming: isIncoming)
        guard var chrome = baseChrome, bubbled || list?.attach(message, entry: entry, interaction: interaction, presentation: presentation) == true else { return nil }
        if bubbled {
            chrome.monoforumInset = ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: isIncoming, isList: false)
        }
        let markupSource = ChatCompactChrome.markupSource(message, entry: entry, presentation: presentation, isIncoming: isIncoming)
        guard markupSource.supported else { return nil }
        chrome.markup = markupSource.source
        chrome.forward = bubbled && ChatCompactChrome.showsForward(message, accountPeerId: context.peerId) == true ? ChatCompactForward.source(message, entry: entry, interaction: interaction, presentation: presentation, incoming: isIncoming) : nil
        chrome.forwardHasTrailingInset = ChatCompactForward.hasTrailingInset(entry)
        guard let statusLook = ChatHistoryStatus.look(.init(incoming: isIncoming), presentation: presentation) else { return nil }
        if bubbled, !chrome.attachEdit([message], interaction: interaction, look: statusLook) { return nil }
        if chrome.chat == .channel, ChatCompactChrome.hasComments(message, interaction: interaction, button: channelCommentButton) {
            guard let comments = ChatCompactChrome.comments(message, isLoading: entry.additionalData.isThreadLoading, presentation: presentation) else { return nil }
            chrome.comments = comments
        }
        let merged = itemType.mergedSides
        let neighbors = ChatCompactChrome.neighbors(message, interaction: interaction, mergedAbove: merged.above, mergedBelow: merged.below || message.isHasInlineKeyboard,
                                                    side: message.isHasInlineKeyboard)
        let blockWidth = list?.blockWidth(size.width) ?? ChatCompactCardGeometry.blockWidth(rowWidth: size.width, chrome: chrome.insets)
        let card: Card
        if let call = ChatCompactCallCard.make(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isBubbled: bubbled) {
            card = .call(call)
        } else if let contact = ChatCompactContactCard.make(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isBubbled: bubbled) {
            card = .contact(contact)
        } else if let source = ChatCompactTodoCard.source(message, context: context, presentation: presentation, isIncoming: isIncoming, isBubbled: bubbled),
                  let todo = ChatCompactTodoCard.make(source, blockWidth: blockWidth) {
            card = .todo(todo)
        } else if let source = ChatCompactPollCard.source(message, entry: entry, context: context, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isBubbled: bubbled),
                  let poll = ChatCompactPollCard.make(source, blockWidth: blockWidth) {
            card = .poll(poll)
        } else if !bubbled, let source = ChatCompactInvoiceCard.source(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: true),
                  let invoice = ChatCompactInvoiceCard.makeList(source, blockWidth: blockWidth) {
            card = .invoice(invoice)
        } else if bubbled, let source = ChatCompactInvoiceCard.source(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming),
                  let invoice = ChatCompactInvoiceCard.make(source, blockWidth: blockWidth,
                                                            corners: ChatCompactInvoiceCard.corners(isIncoming: isIncoming, neighbors: neighbors,
                                                                                                    hasHeader: chrome.header != nil || ChatHistoryReply.hasReference(message))) {
            card = .invoice(invoice)
        } else if let source = ChatCompactGiveawayCard.source(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isBubbled: bubbled),
                  let giveaway = ChatCompactGiveawayCard.make(source, blockWidth: blockWidth) {
            card = .giveaway(giveaway)
        } else if bubbled || message.forwardInfo == nil, chrome.markup == nil, chrome.forward == nil,
                  let source = ChatCompactGiftCodeCard.source(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isBubbled: bubbled),
                  let gift = ChatCompactGiftCodeCard.make(source, blockWidth: blockWidth) {
            card = .gift(gift)
        } else {
            return nil
        }
        let time = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - context.timeDifference)
        let dateString = ChatTextSpans(ChatCompactChrome.stampTime(message, interaction: interaction, date: time),
                                                       color: statusLook.ink, font: statusLook.font)
        let date: ChatHostSelectableText?
        if let list {
            date = list.right.date == nil ? nil : list.date
        } else {
            guard let stamp = ChatHostSelectableText(dateString, width: 10_000), stamp.host.lines.count == 1 else { return nil }
            date = stamp
        }
        let fullDate = ChatMessageFullDate(message, timeDifference: context.timeDifference, untilOnline: .replacesTime,
                                           signature: (list?.channel ?? chrome.channel)?.signatureName, editDate: (list?.edit ?? chrome.edit)?.date)
        let item = ChatCompactCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, isRead: isRead,
                                       isIncoming: isIncoming, statusLook: statusLook, itemType: itemType, chrome: chrome, card: card, date: date, fullDate: fullDate, neighbors: neighbors,
                                       channelCommentButton: channelCommentButton, list: list)
        guard item.measure(size.width) else { return nil }
        if case let .contact(contact) = card, contact.contact.peerId == nil, let vCard = contact.contact.vCardData {
            item.contactPreview = DocumentClient.fast.prefetchContact(message: "\(context.account.peerId):\(message.id)", vCard: vCard)
        }
        return item
    }

    private static func makeAd(_ size: NSSize, entry: ChatHistoryEntry, message: Message, isRead: Bool, itemType: ChatItemType, interaction: ChatInteraction,
                               presentation: TelegramPresentationTheme, channelCommentButton: Bool?) -> ChatCompactCardItem? {
        let bubbled = entry.renderType == .bubble
        let blockWidth = bubbled ? ChatCompactCardGeometry.blockWidth(rowWidth: size.width) : ChatCompactCardGeometry.listAdBlockWidth(rowWidth: size.width)
        let card: Card
        guard let attribute = message.adAttribute else { return nil }
        if let source = ChatCompactAdCard.source(message, interaction: interaction, presentation: presentation, isBubbled: bubbled),
           let ad = ChatCompactAdCard.make(source, blockWidth: blockWidth, selectText: presentation.chat.bubble(true, bubbled).selectText) {
            card = .ad(ad)
        } else {
            let layout = ChatCompactAdPreview.layout(message, ad: attribute, entry: entry, interaction: interaction, presentation: presentation, isBubbled: bubbled)
            guard let preview = ChatCompactAdPreview.make(layout, ad: attribute, blockWidth: blockWidth) else { return nil }
            card = .adPreview(preview)
        }
        let merged = itemType.mergedSides
        let chrome = ChatCompactChrome.Layout(chat: .channel, peer: nil, header: nil, avatarInset: 0)
        guard let statusLook = ChatHistoryStatus.look(.init(incoming: true), presentation: presentation) else { return nil }
        let item = ChatCompactCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, isRead: isRead,
                                       isIncoming: true, statusLook: statusLook, itemType: itemType, chrome: chrome, card: card, date: nil, fullDate: nil,
                                       neighbors: ChatHistoryMetrics.bubbleNeighbors(mergedAbove: merged.above, mergedBelow: merged.below, side: false),
                                       channelCommentButton: channelCommentButton, list: nil)
        guard item.measure(size.width) else { return nil }
        (item.webpageLayout as? WPMediaLayout)?.parameters?.showMedia = { [weak item] message in item?.openAdMedia(message) }
        return item
    }

    override func ownerDidUpdate() {
        super.ownerDidUpdate()
        webpageLayout?.historyModel = owner as? ChatLoomHistoryModel
    }

    private let callRequest = MetaDisposable()

    deinit {
        contactPreview?.cancel()
        callRequest.dispose()
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
                 isRead: Bool, isIncoming: Bool, statusLook: ChatHistoryStatus.Look, itemType: ChatItemType, chrome: ChatCompactChrome.Layout, card: Card, date: ChatHostSelectableText?, fullDate: ChatMessageFullDate?,
                 neighbors: MessageBubbleImageNeighbors, channelCommentButton: Bool?, list: ChatCompactChrome.List?) {
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.firstMessage = message
        self.compactReply = list != nil ? list?.reply : ChatCompactReply(message, entry: entry, interaction: interaction, presentation: presentation,
                                             incoming: isIncoming, bubbled: true, hasBubble: true)
        self.isRead = isRead
        self.statusLook = statusLook
        let delivery = ChatCompactChrome.Delivery.state([message], updating: entry.additionalData.updatingMedia != nil)
        self.sending = delivery.sending
        self.isFailed = delivery.failed
        self.isIncoming = isIncoming
        self.itemType = itemType
        self.chrome = chrome
        listChrome = list
        self.card = card
        self.date = date
        self.fullDateFacts = fullDate
        self.neighbors = neighbors
        self.historyChannelCommentButton = channelCommentButton
        super.init(size, stableId: entry.stableId)
        if case let .poll(poll) = card {
            for layout in poll.source.mediaLayouts {
                layout.parameters?.showMedia = { [weak self] _ in
                    guard let self, case let .poll(poll) = self.card else { return }
                    poll.openLayoutMedia(interaction: self.chatInteraction)
                }
            }
        }
    }

    var delivery: ChatCompactChrome.Delivery? { geometry.flatMap(bubbleDelivery) }

    var countdownText: String? {
        guard let message = firstMessage else { return nil }
        return fullDateFacts?.autoDeleteTooltip(message, now: chatInteraction.interactionContext.timestamp)
    }

    private func bubbleDelivery(_ geometry: ChatCompactCardGeometry) -> ChatCompactChrome.Delivery? {
        guard isBubbled, let frames = geometry.rightFrames else { return nil }
        let stamp = geometry.stampFrame
        return ChatCompactChrome.Delivery.make(sending: frames.sending?.offsetBy(dx: stamp.minX, dy: stamp.minY),
                                               failed: frames.failed?.offsetBy(dx: stamp.minX, dy: stamp.minY), look: statusLook)
    }

    var pin: (icon: CGImage, frame: CGRect)? {
        guard firstMessage?.tags.contains(.pinned) == true, let icon = statusLook.icon("pinIcon") else { return nil }
        var rect = NSMakeSize(.greatestFiniteMagnitude, ChatCompactRowGeometry.rightHeight).bounds.focus(icon.backingSize)
        rect.origin.x = 2
        return (icon, rect)
    }

    private var right: ChatCompactRowGeometry.Right {
        let state = isIncoming || sending || isFailed ? nil : statusLook.icon("stateIcon")?.backingSize
        let read = !isIncoming && isRead && state != nil ? statusLook.icon("readIcon")?.backingSize : nil
        return ChatCompactRowGeometry.Right(date: date?.layoutSize ?? .zero, state: state, read: read, sending: sending && !isFailed,
                                            failed: isFailed ? statusLook.icon("failedIcon")?.backingSize : nil)
    }

    private func measure(_ width: CGFloat) -> Bool {
        guard width.isFinite, width > 0 else { return false }
        let scale: CGFloat = chrome.markup == nil ? 0 : System.backingScale
        if let geometry, geometry.drawable, let cache = measuredCache, cache.backingScale == scale {
            if geometry.rowWidth == width {
                return true
            }
            let isGift: Bool
            if case .gift = card { isGift = true } else { isGift = false }
            if let listChrome, !isGift {
                let blockWidth = listChrome.blockWidth(width)
                if blockWidth == cache.baseBlockWidth {
                    self.geometry = geometry.placed(rowWidth: width, blockWidth: blockWidth, bubbleFrame: .zero, stampFrame: listChrome.stamp(width: width))
                    return true
                }
            } else {
                switch card {
                case .ad, .adPreview:
                    let blockWidth = isBubbled ? ChatCompactCardGeometry.blockWidth(rowWidth: width) : ChatCompactCardGeometry.listAdBlockWidth(rowWidth: width)
                    if blockWidth == cache.baseBlockWidth {
                        let stampFrame = isBubbled ? geometry.stampFrame
                            : CGRect(x: width - ChatCompactRowGeometry.rightInset, y: geometry.stampFrame.minY, width: geometry.stampFrame.width, height: geometry.stampFrame.height)
                        self.geometry = geometry.placed(rowWidth: width, blockWidth: blockWidth, stampFrame: stampFrame)
                        return true
                    }
                case let .gift(gift):
                    let baseBlock = ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome.insets)
                    if baseBlock == cache.baseBlockWidth, ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: cache.insets) == cache.cardBlockWidth {
                        self.geometry = ChatCompactCardGeometry.gift(gift, rowWidth: width, isIncoming: isIncoming)
                        return true
                    }
                default:
                    let baseBlock = ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome.insets)
                    let cardBlock = ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: cache.insets)
                    let metrics = ChatHistoryMetrics.current
                    if baseBlock == cache.baseBlockWidth, cardBlock == cache.cardBlockWidth, metrics.isWide(rowWidth: width) == metrics.isWide(rowWidth: geometry.rowWidth) {
                        let bubbleX: CGFloat
                        if cache.insets.centeredThread {
                            bubbleX = round((width - (geometry.bubbleFrame.width + metrics.centeredThreadTailInset)) / 2)
                        } else if !geometry.leading {
                            bubbleX = width - geometry.bubbleFrame.width - ChatCompactRowGeometry.leftInset
                        } else {
                            bubbleX = geometry.bubbleFrame.minX
                        }
                        let dx = bubbleX - geometry.bubbleFrame.minX
                        let bubbleFrame = dx == 0 ? geometry.bubbleFrame : geometry.bubbleFrame.offsetBy(dx: dx, dy: 0)
                        let contentFrame = dx == 0 ? geometry.contentFrame : geometry.contentFrame.offsetBy(dx: dx, dy: 0)
                        let stampFrame = dx == 0 ? geometry.stampFrame : geometry.stampFrame.offsetBy(dx: dx, dy: 0)
                        if dx != 0, let compactReply {
                            compactReply.place(content: contentFrame, incoming: geometry.leading, bubbled: true, headerHeight: cache.insets.headerHeight,
                                               top: ChatCompactRowGeometry.topOffset, elementsInset: cache.replyElementsInset)
                        }
                        self.geometry = geometry.placed(rowWidth: width, blockWidth: cardBlock, bubbleFrame: bubbleFrame, contentFrame: contentFrame, stampFrame: stampFrame)
                        return true
                    }
                }
            }
        }
        guard let measured = layout(rowWidth: width, backingScale: scale) else {
            geometry = nil
            measuredCache = nil
            return false
        }
        card = measured.card
        geometry = measured.geometry
        markup = measured.markup
        compactForward = measured.forward
        fittedHeader = measured.author
        listHeader = measured.header
        measuredCache = measured.cache
        return true
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let previous = height
        if !measure(width) {
            geometry = ChatCompactCardGeometry.fallback(rowWidth: width, height: previous)
            measuredCache = nil
        }
        return true
    }

    private(set) lazy var reactionsLayout: ChatReactionsLayout? = {
        if case .invoice = card { return nil }
        guard let message = firstMessage else { return nil }
        return ChatCompactReactions.layout(message, entry: entry, interaction: chatInteraction, presentation: presentation, isIncoming: isIncoming,
                                           isList: false, canApply: { [weak self] in self != nil })
    }()

    func reactionsFrame(_ geometry: ChatCompactCardGeometry) -> CGRect? {
        guard let reactions = reactionsLayout else { return nil }
        let content = geometry.contentFrame
        var y = content.maxY + ChatCompactRowGeometry.reactionsInset
        if case .contact = card { y += ChatCompactCardGeometry.emptyCaptionHeight }
        return CGRect(x: content.minX, y: y, width: reactions.size.width, height: reactions.size.height)
    }

    var bubbleMask: (CGImage, NSEdgeInsets) {
        messageBubbleMaskImage(incoming: geometry?.leading ?? isIncoming, neighbors: neighbors)
    }

    var headerTopOffset: CGFloat {
        if case let .invoice(invoice) = card { return invoice.topOffset }
        return ChatCompactRowGeometry.topOffset
    }

    private var filledAvatar: ChatCompactChrome.FilledAvatar? {
        guard ChatCompactChrome.fillsPhoto(chatInteraction), isBubbled, isIncoming, chrome.avatarInset > 0, let peer = chrome.peer else { return nil }
        return .init(peer: peer, message: firstMessage, frame: ChatRowGeometry.avatarFrame(leftInset: leftInset, rowHeight: height - bubbleGapDelta, isBubbled: true))
    }

    func drawnBubble(width: CGFloat, textOffset: CGFloat, backingScale: CGFloat) -> ChatLoomTextBubble? {
        guard let geometry, geometry.drawable, geometry.rowWidth == width, oldWidth == width else { return nil }
        if case let .gift(gift) = card {
            return ChatLoomDrawnGiveaway.drawGift(gift, geometry: geometry, row: self, width: width)
        }
        guard var chrome = ChatLoomDrawnChrome.compact(row: self, textOffset: textOffset, mask: isBubbled ? bubbleMask : nil, geometry: geometry, date: date,
                                                       state: isBubbled ? (isIncoming || sending || isFailed ? nil : statusLook.icon("stateIcon")) : listChrome?.state,
                                                       read: isBubbled ? (!isIncoming && isRead && !sending && !isFailed ? statusLook.icon("readIcon") : nil) : listChrome?.read,
                                                       family: family, share: isBubbled ? share(geometry) : nil,
                                                       comments: self.chrome.comments?.drawn(bubbleMode: isBubbled), listCommentsWidth: self.chrome.comments?.width ?? 0,
                                                       header: listHeader, avatar: filledAvatar, delivery: bubbleDelivery(geometry)) else { return nil }
        if let header = fittedHeader ?? self.chrome.header {
            let color = ChatAuthorVerification.color(incoming: isIncoming, bubbled: isBubbled, presentation: presentation)
            guard ChatCompactChrome.addHeader(header, message: message, verificationColor: color, topOffset: headerTopOffset, to: &chrome) else { return nil }
        }
        let pin = self.pin
        if let pin {
            guard chrome.mark(pin.icon, frame: pin.frame.offsetBy(dx: geometry.stampFrame.minX, dy: geometry.stampFrame.minY)) else { return nil }
            chrome.families.insert(.status)
        }
        if let channel = self.chrome.channel, !ChatCompactChrome.addChannel(channel, stamp: geometry.stampFrame.offsetBy(dx: pin?.frame.maxX ?? 0, dy: 0), to: &chrome) { return nil }
        if isBubbled, let edit = self.chrome.edit, let label = edit.label, let frame = edit.frame {
            let origin = frame.offsetBy(dx: geometry.stampFrame.minX + (pin?.frame.maxX ?? 0), dy: geometry.stampFrame.minY).origin
            guard chrome.add("le", label, at: origin) != nil else { return nil }
            chrome.families.insert(.status)
        }
        if let compactForward {
            chrome.addForward(compactForward, message: firstMessage, account: context.account, author: fittedHeader ?? self.chrome.header,
                              bubble: geometry.bubbleFrame, incoming: isIncoming, suffix: "f")
        }
        if self.chrome.markup != nil {
            guard let markup else { return nil }
            if isBubbled {
                guard ChatCompactChrome.addMarkup(markup, isIncoming: isIncoming, to: &chrome) else { return nil }
            } else {
                let origin = CGPoint(x: geometry.contentFrame.minX, y: geometry.contentFrame.maxY + ChatHistoryMetrics.defaultContentInnerInset + emptyCaptionHeight)
                guard ChatCompactChrome.addMarkup(markup, origin: origin, outer: .cornerRadius, families: &chrome.families,
                                                 extras: &chrome.extras, pressable: true) else { return nil }
            }
        }
        if let reactions = reactionsFrame(geometry) {
            guard ChatLoomTextBubble.valid(reactions) else { return nil }
            chrome.extras.regions.append((.reactions, reactions))
            chrome.families.insert(.reactions)
        }
        switch card {
        case let .contact(contact):
            return ChatLoomDrawnContact.draw(contact.drawn(context: context, scale: presentation.scaleFactor), size: geometry.contentSize, chrome: &chrome)
        case let .call(call):
            return ChatLoomDrawnCall.draw(call, size: geometry.contentSize, chrome: &chrome)
        case let .todo(todo):
            return todo.draw(presentation: presentation, chrome: &chrome)
        case let .poll(poll):
            return ChatLoomDrawnPoll.draw(poll.drawn(presentation: presentation), chrome: &chrome, listScale: isBubbled ? nil : backingScale)
        case let .invoice(invoice):
            return invoice.draw(chrome: &chrome)
        case let .giveaway(giveaway):
            let content = chrome.content
            let shift = isBubbled ? floorToScreenPixels(System.backingScale, (chrome.frame.width - ChatCompactRowGeometry.bubbleInset * 2 - ChatCompactRowGeometry.additionInset - content.width) / 2) : 0
            return ChatLoomDrawnGiveaway.draw(giveaway, origin: CGPoint(x: content.minX + shift, y: content.minY), chrome: &chrome)
        case let .ad(ad):
            if !isBubbled { chrome.families.insert(.listMode) }
            return ChatLoomDrawnWebpage.drawAd(ad, isBubbled: isBubbled, presentation: presentation, chrome: &chrome)
        case let .adPreview(ad):
            guard let message = firstMessage else { return nil }
            if !isBubbled { chrome.families.insert(.listMode) }
            return ad.draw(message: message, host: self, isBubbled: isBubbled, scale: presentation.scaleFactor, chrome: &chrome)
        case .gift:
            return nil
        }
    }

    func activate(_ anchor: String, morph: (() -> ModalMorphRegion?)? = nil) -> Bool {
        guard chatInteraction.mode != .preview else { return false }
        if let handled = ChatCompactChrome.activateMarkup(anchor, markup: markup, message: firstMessage, interaction: chatInteraction) {
            return handled
        }
        switch card {
        case .invoice:
            return false
        case let .gift(card):
            guard anchor == "giveaway:gift" || anchor == "giveaway:action", let message = firstMessage else { return false }
            let source = card.source
            ChatGiveawayGiftLink.open(message: message, action: source.action, slug: source.slug, fromGiveaway: source.fromGiveaway, days: source.days,
                                      unclaimed: source.unclaimed, context: context)
            return true
        case let .ad(card):
            guard let message = firstMessage else { return false }
            return ChatLoomDrawnWebpage.activateAd(anchor, ad: card.source.ad, message: message, interaction: chatInteraction, morph: morph)
        case let .adPreview(card):
            guard let message = firstMessage else { return false }
            return card.activate(anchor, message: message, interaction: chatInteraction, morph: morph)
        case let .call(card):
            guard anchor == "call", card.canCall else { return false }
            callRequest.set(card.call(context: context, progress: LoomSpinnerBinding.current ?? chatInteraction.messageProgress(card.message.id)))
            return true
        case let .contact(card):
            guard anchor == "contact" || anchor == "contact:action" else { return false }
            ChatContactActions.openContact(card.contact, interaction: chatInteraction, cached: contactPreview?.value)
            return true
        case let .todo(card):
            let parts = anchor.split(separator: ":")
            guard parts.count == 3, parts[0] == "todo", parts[1] == "item", let index = Int(parts[2]), card.options.indices.contains(index),
                  let message else { return false }
            guard !chatInteraction.isLogInteraction else { return true }
            ChatTodoActions.markCompleted(card.options[index].item, todo: card.source.todo, message: message, canFinish: card.source.canFinish,
                                          interaction: chatInteraction)
            return true
        case let .poll(card):
            let parts = anchor.split(separator: ":").map(String.init)
            if parts.first == "webpage" { return card.activateWebpage(anchor, morph: morph) }
            guard parts.count >= 2, parts[0] == "poll" else { return false }
            let state = card.source.voteState
            switch parts[1] {
            case "option":
                guard parts.count >= 3, let identifier = Data(base64Encoded: parts[2]),
                      let option = card.options.first(where: { $0.source.option.opaqueIdentifier == identifier }) else { return false }
                if parts.count == 3 {
                    ChatPollActions.vote(option.source.option, state: state, interaction: chatInteraction)
                    return true
                }
                if parts.count == 4, parts[3] == "media" { return card.openOptionMedia(option.source.option.opaqueIdentifier, interaction: chatInteraction) }
                return parts.count == 4 && parts[3] == "voters"
            case "action", "voters":
                if let action = card.source.actionText, card.source.actionEnabled,
                   parts[1] == "action" || action != L.chat.pollSubmitVote {
                    ChatPollActions.invokeAction(state, interaction: chatInteraction)
                }
                return true
            default:
                return card.activateSolution(parts, interaction: chatInteraction)
            }
        case let .giveaway(card):
            let parts = anchor.split(separator: ":").map(String.init)
            if parts.count == 3, parts[0] == "giveaway", parts[1] == "peer", let raw = Int64(parts[2]) {
                chatInteraction.openInfo(PeerId(raw), true, nil, nil)
                return true
            }
            guard anchor == "giveaway:action", case let .giveaway(media) = card.source.kind, let message else { return false }
            ChatGiveawayActions.learnMore(message: message, giveaway: media, context: context, chatInteraction: chatInteraction)
            return true
        }
    }

    private func share(_ geometry: ChatCompactCardGeometry) -> ChatLoomDrawnRowChrome.Button? {
        guard isSharable || chatInteraction.showsPinnedMessageSource else { return nil }
        return ChatCompactChrome.shareButton(bubble: geometry.bubbleFrame, stamp: geometry.stampFrame, presentation: presentation,
                                             scale: presentation.scaleFactor, source: chatInteraction.showsPinnedMessageSource, leading: !isIncoming && chatInteraction.showsPinnedMessageSource)
    }

    func perform(_ region: ChatLoomTextBubble.Region) -> Bool {
        switch region {
        case .share:
            guard isSharable, let message = firstMessage else { return false }
            ChatHistoryRowActions.share(message, interaction: chatInteraction)
            return true
        case .comments:
            guard let comments = chrome.comments else { return false }
            ChatCompactChrome.openComments(comments, interaction: chatInteraction)
            return true
        case .verification:
            return openVerification()
        default:
            return false
        }
    }

    func openInfo() {
        guard let peer = chrome.peer, let message = firstMessage else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }

    private var family: ChatLoomBubbleFamilies {
        ChatCompactChrome.families(chrome.chat).union(cardFamily)
    }

    private var cardFamily: ChatLoomBubbleFamilies {
        switch card {
        case .contact, .call: return .contact
        case .todo: return .todo
        case .poll: return .poll
        case .invoice: return .invoice
        case .giveaway: return .giveaway
        case .ad, .adPreview: return .webpage
        case .gift: return .giveaway
        }
    }

    private var emptyCaptionHeight: CGFloat {
        if case .contact = card { return ChatCompactCardGeometry.emptyCaptionHeight }
        return 0
    }

    private func layout(rowWidth: CGFloat, backingScale: CGFloat = System.backingScale) -> (card: Card, geometry: ChatCompactCardGeometry, markup: ChatCompactChrome.Markup?, forward: ChatCompactForward.Header?, header: ChatCompactChrome.List.Header?, author: ChatCompactChrome.Header?, cache: MeasuredLayoutCache)? {
        let measured: (card: Card, geometry: ChatCompactCardGeometry, author: ChatCompactChrome.Header?)
        let header: ChatCompactChrome.List.Header?
        var forward: ChatCompactForward.Header?
        let cache: MeasuredLayoutCache
        let isGift: Bool
        if case .gift = card { isGift = true } else { isGift = false }
        if let listChrome, !isGift {
            let blockWidth = listChrome.blockWidth(rowWidth)
            guard let value = listCard(blockWidth: blockWidth) else { return nil }
            header = listChrome.header(width: blockWidth)
            let markupHeight = (chrome.markup.map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0) + (chrome.comments == nil ? 0 : ChatCompactChrome.Comments.height)
            measured = (value.card, .list(rowWidth: rowWidth, chrome: listChrome, header: header, contentSize: value.size,
                                          captionHeight: emptyCaptionHeight, markupHeight: markupHeight), nil)
            cache = MeasuredLayoutCache(baseBlockWidth: blockWidth, cardBlockWidth: blockWidth, backingScale: chrome.markup == nil ? 0 : backingScale, insets: .none, replyElementsInset: 0)
        } else {
            let blockWidth = ChatCompactCardGeometry.blockWidth(rowWidth: rowWidth, chrome: chrome.insets)
            forward = ChatCompactForward.measure(chrome.forward, blockWidth: blockWidth)
            var insets = chrome.insets(forward: forward)
            insets.rightLead += pin?.frame.maxX ?? 0
            guard let value = layoutCard(rowWidth: rowWidth, insets: insets) else { return nil }
            measured = value
            header = nil
            let isAd: Bool
            switch measured.card {
            case .ad, .adPreview: isAd = true
            default: isAd = false
            }
            let replyElementsInset: CGFloat
            if case let .invoice(invoice) = measured.card, invoice.arguments != nil {
                replyElementsInset = ChatCompactRowGeometry.bubbleInset
            } else {
                replyElementsInset = 0
            }
            if isAd {
                let adBlockWidth = isBubbled ? ChatCompactCardGeometry.blockWidth(rowWidth: rowWidth) : ChatCompactCardGeometry.listAdBlockWidth(rowWidth: rowWidth)
                cache = MeasuredLayoutCache(baseBlockWidth: adBlockWidth, cardBlockWidth: adBlockWidth, backingScale: chrome.markup == nil ? 0 : backingScale, insets: .none, replyElementsInset: 0)
            } else {
                cache = MeasuredLayoutCache(baseBlockWidth: blockWidth, cardBlockWidth: ChatCompactCardGeometry.blockWidth(rowWidth: rowWidth, chrome: insets),
                                            backingScale: chrome.markup == nil ? 0 : backingScale, insets: insets, replyElementsInset: replyElementsInset)
            }
        }
        guard let source = chrome.markup else { return (measured.card, measured.geometry, nil, forward, header, measured.author, cache) }
        let width = isBubbled ? measured.geometry.bubbleFrame.width - ChatCompactRowGeometry.additionInset : measured.geometry.contentSize.width
        guard let markup = ChatCompactChrome.markup(source, width: width, scale: backingScale) else { return nil }
        return (measured.card, measured.geometry, markup, forward, header, measured.author, cache)
    }

    private func listCard(blockWidth: CGFloat) -> (card: Card, size: CGSize)? {
        switch card {
        case let .contact(contact):
            return contact.fitted(blockWidth: blockWidth).map { (.contact($0), $0.contentSize) }
        case let .call(call):
            return call.contentSize(blockWidth: blockWidth).map { (card, $0) }
        case let .todo(todo):
            let measured = min(blockWidth, ChatCompactTodoCard.maxWidth) == todo.width ? todo : ChatCompactTodoCard.make(todo.source, blockWidth: blockWidth)
            return measured.map { (.todo($0), $0.contentSize) }
        case let .poll(poll):
            let measured = min(blockWidth, ChatCompactPollCard.maxWidth) == poll.width ? poll : ChatCompactPollCard.make(poll.source, blockWidth: blockWidth)
            return measured.map { (.poll($0), $0.contentSize) }
        case let .invoice(invoice):
            let measured = blockWidth == invoice.width ? invoice : ChatCompactInvoiceCard.makeList(invoice.source, blockWidth: blockWidth)
            return measured.map { (.invoice($0), $0.contentSize) }
        case let .giveaway(giveaway):
            let measured = min(blockWidth, ChatCompactGiveawayCard.maxWidth) == giveaway.width ? giveaway : ChatCompactGiveawayCard.make(giveaway.source, blockWidth: blockWidth)
            return measured.map { (.giveaway($0), $0.contentSize) }
        case .ad, .adPreview, .gift:
            return nil
        }
    }

    private func layoutCard(rowWidth: CGFloat, insets: ChatCompactCardGeometry.Chrome) -> (card: Card, geometry: ChatCompactCardGeometry, author: ChatCompactChrome.Header?)? {
        var insets = insets
        let author = chrome.header?.measured(blockWidth: ChatCompactCardGeometry.blockWidth(rowWidth: rowWidth, chrome: insets))
        if let author { insets.nameWidth = author.nameWidth }
        let blockWidth = ChatCompactCardGeometry.blockWidth(rowWidth: rowWidth, chrome: insets)
        switch card {
        case let .contact(contact):
            guard let fitted = contact.fitted(blockWidth: blockWidth) else { return nil }
            return ChatCompactCardGeometry.contact(fitted, rowWidth: rowWidth, isIncoming: isIncoming, chrome: insets, right: right, reply: compactReply, reactions: reactionsLayout).map { (.contact(fitted), $0, author) }
        case let .call(call):
            return ChatCompactCardGeometry.call(call, rowWidth: rowWidth, isIncoming: isIncoming, chrome: insets, right: right, reply: compactReply, reactions: reactionsLayout).map { (card, $0, author) }
        case let .todo(todo):
            let width = min(blockWidth, ChatCompactTodoCard.maxWidth)
            guard let measured = width == todo.width ? todo : ChatCompactTodoCard.make(todo.source, blockWidth: blockWidth) else { return nil }
            return ChatCompactCardGeometry.todo(measured, rowWidth: rowWidth, isIncoming: isIncoming, chrome: insets, right: right, reply: compactReply, reactions: reactionsLayout).map { (.todo(measured), $0, author) }
        case let .poll(poll):
            let width = min(blockWidth, ChatCompactPollCard.maxWidth)
            guard let measured = width == poll.width ? poll : ChatCompactPollCard.make(poll.source, blockWidth: blockWidth) else { return nil }
            return ChatCompactCardGeometry.poll(measured, rowWidth: rowWidth, isIncoming: isIncoming, chrome: insets, right: right, reply: compactReply, reactions: reactionsLayout).map { (.poll(measured), $0, author) }
        case let .invoice(invoice):
            guard let measured = blockWidth == invoice.width ? invoice : ChatCompactInvoiceCard.make(invoice.source, blockWidth: blockWidth, corners: invoice.corners) else {
                return nil
            }
            return ChatCompactCardGeometry.invoice(measured, rowWidth: rowWidth, isIncoming: isIncoming, chrome: insets, right: right, reply: compactReply).map { (.invoice(measured), $0, author) }
        case let .giveaway(giveaway):
            let width = min(blockWidth, ChatCompactGiveawayCard.maxWidth)
            guard let measured = width == giveaway.width ? giveaway : ChatCompactGiveawayCard.make(giveaway.source, blockWidth: blockWidth) else { return nil }
            let fitted = author?.measured(blockWidth: measured.contentSize.width - ChatCompactRowGeometry.bubbleInset * 2 - ChatCompactRowGeometry.additionInset)
            return ChatCompactCardGeometry.giveaway(measured, rowWidth: rowWidth, isIncoming: isIncoming, chrome: insets, right: right, reply: compactReply, reactions: reactionsLayout).map { (.giveaway(measured), $0, fitted) }
        case let .ad(ad):
            let blockWidth = isBubbled ? ChatCompactCardGeometry.blockWidth(rowWidth: rowWidth) : ChatCompactCardGeometry.listAdBlockWidth(rowWidth: rowWidth)
            let width = min(blockWidth - ChatCompactAdCard.insets.left - ChatCompactAdCard.insets.right, 300)
            guard let measured = width == ad.maxWidth ? ad : ChatCompactAdCard.make(ad.source, blockWidth: blockWidth, selectText: presentation.chat.bubble(true, isBubbled).selectText, truncating: true) else { return nil }
            guard isBubbled else {
                let isFull: Bool
                if case .Full = itemType { isFull = true } else { isFull = false }
                return (.ad(measured), ChatCompactCardGeometry.listAd(measured, rowWidth: rowWidth, isFull: isFull), nil)
            }
            return (.ad(measured), ChatCompactCardGeometry.ad(measured, rowWidth: rowWidth), nil)
        case let .adPreview(ad):
            let blockWidth = isBubbled ? ChatCompactCardGeometry.blockWidth(rowWidth: rowWidth) : ChatCompactCardGeometry.listAdBlockWidth(rowWidth: rowWidth)
            guard let measured = ChatCompactAdPreview.width(blockWidth: blockWidth) == ad.width ? ad : ChatCompactAdPreview.make(ad.layout, ad: ad.ad, blockWidth: blockWidth) else { return nil }
            guard isBubbled else {
                let isFull: Bool
                if case .Full = itemType { isFull = true } else { isFull = false }
                return (.adPreview(measured), ChatCompactCardGeometry.listAd(contentSize: measured.contentSize, rowWidth: rowWidth, isFull: isFull), nil)
            }
            return (.adPreview(measured), ChatCompactCardGeometry.ad(contentSize: measured.contentSize, rowWidth: rowWidth), nil)
        case let .gift(gift):
            guard let measured = min(blockWidth, ChatCompactGiftCodeCard.maxWidth) == gift.width ? gift : ChatCompactGiftCodeCard.make(gift.source, blockWidth: blockWidth) else { return nil }
            return (.gift(measured), ChatCompactCardGeometry.gift(measured, rowWidth: rowWidth, isIncoming: isIncoming), author)
        }
    }

    private func geometry(rowWidth: CGFloat) -> ChatCompactCardGeometry? {
        layout(rowWidth: rowWidth)?.geometry
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect {
        if let geometry, geometry.rowWidth == rowWidth, geometry.drawable { return geometry.bubbleFrame }
        return geometry(rowWidth: rowWidth)?.bubbleFrame ?? .zero
    }

    override var menuAdditionView: Signal<Window?, NoError> {
        guard let message else { return .single(nil) }
        return ChatHistoryRowActions.reactionMenu(for: message, entry: entry, interaction: chatInteraction)
    }

    override var menuSideView: Signal<Window?, NoError> {
        guard let message, message.adAttribute == nil else { return .single(nil) }
        return ChatHistoryRowActions.shortcutsMenu(for: message, interaction: chatInteraction)
    }

    private func replyAction() -> Bool {
        guard let message, message.adAttribute == nil, chatInteraction.presentation.canReplyInRestrictedMode, chatInteraction.chatLocation.threadMsgId != message.id else { return false }
        chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
        return true
    }

    private func editAction() -> Bool {
        let state = chatInteraction.presentation.state
        guard state == .normal || state == .editing, let message, message.adAttribute == nil, chatInteraction.chatLocation.threadMsgId != message.id,
              canEditMessage(message, chatInteraction: chatInteraction, context: context) else { return false }
        chatInteraction.beginEditingMessage(message)
        return true
    }

    private func forwardAction() -> Bool {
        guard chatInteraction.presentation.state != .selecting, let message, message.adAttribute == nil, canForwardMessage(message, chatInteraction: chatInteraction) else { return false }
        chatInteraction.forwardMessagesObserved([message], analyticsContext: chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId), entry: .rowAction)
        return true
    }

    private func reactAction() -> Bool {
        guard let message else { return false }
        return ChatHistoryRowActions.performQuickReaction(for: message, entry: entry, interaction: chatInteraction)
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let message, !context.isFrozen else { return .single([]) }
        if case let .todo(todo) = card, let index = todo.optionIndex(at: location) {
            return chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction, source: .todo(taskId: todo.options[index].item.id))
        }
        if case let .poll(poll) = card, let index = poll.optionIndex(at: location) {
            return chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction,
                                 source: .pollOption(opaqueIdentifier: poll.options[index].source.option.opaqueIdentifier))
        }
        return chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
    }

    var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions(stableId: stableId, timeDifference: context.timeDifference, isSelectable: isSelectable, sending: sending, isFailed: isFailed,
                              resendFailed: ChatHistoryRowActions.resend(chatInteraction),
                              reply: { [weak self] in self?.replyAction() ?? false },
                              edit: { [weak self] in self?.editAction() ?? false },
                              forward: { [weak self] in self?.forwardAction() ?? false },
                              react: { [weak self] in self?.reactAction() ?? false },
                              menuItems: { [weak self] width, point in
                                  guard let self else { return .single([]) }
                                  let content = (self.geometry.flatMap { $0.rowWidth == width && $0.drawable ? $0 : nil } ?? self.geometry(rowWidth: width))?.contentFrame ?? .zero
                                  let optionInset = self.isBubbled ? 0 : ChatCompactRowGeometry.bubbleInset
                                  return self.menuItems(in: NSPoint(x: point.x - content.minX + optionInset, y: point.y - content.minY))
                              },
                              menuAdditionView: { [weak self] in self?.menuAdditionView ?? .single(nil) },
                              menuSideView: { [weak self] in self?.menuSideView ?? .single(nil) },
                              menuPresentation: menuPresentation)
    }

}

extension ChatCompactCardItem: ChatLoomWebpageHost {
    var webpageLayout: WPLayout? {
        if case let .adPreview(ad) = card { return ad.layout }
        if case let .poll(poll) = card { return poll.mediaLayout }
        return nil
    }

    func openAdMedia(_ message: Message) {
        guard let layout = webpageLayout as? WPMediaLayout else { return }
        showChatGallery(context: context, message: message, chatHistory, layout.parameters, type: .alone,
                        chatMode: chatInteraction.mode, chatLocation: chatInteraction.chatLocation, cachedPeerData: chatInteraction.presentation.cachedData,
                        analyticsContext: chatInteraction.captureAnalyticsContext())
    }
}
