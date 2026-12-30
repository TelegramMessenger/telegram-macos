import Foundation
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import InputTextView
import InputView
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

class ChatHistoryMessageItem: HostedRowItem {
    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let isIncoming: Bool

    init(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, incoming: Bool) {
        self.entry = entry
        chatInteraction = interaction
        self.presentation = presentation
        isIncoming = incoming
        super.init(size, stableId: entry.stableId)
    }

    final override var backdorColor: PlatformColor { .clear }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        (self as? ChatHistoryMessageRow)?.historyResizeAnchor(previous: previous)
    }

    override var isSelectable: Bool {
        guard let row = self as? ChatHistoryMessageRow else { return false }
        return chatInteraction.chatLocation.threadMsgId != row.firstMessage?.id
    }

    override var accessibilityIsSelected: Bool {
        (self as? ChatHistoryMessageRow)?.isSelectedMessage ?? false
    }

    var spokenRow: ChatMessageAccessibility? { nil }
    override var accessibilityLabel: String? { spokenRow?.spoken.label }
    override var accessibilityValue: String? { spokenRow?.spoken.value }

    func spokenMessage(_ message: EngineRawMessage, incoming: Bool? = nil, author: EngineRawPeer?? = nil, announceAuthor: Bool = false, captioned: EngineRawMessage? = nil,
                       forwarded: Bool = true, untilOnline: Bool = false, delivery: (failed: Bool, sending: Bool, read: Bool),
                       consumable: (ChatMessageAccessibility.Kind) -> Bool = { _ in false }, fullDate: ChatMessageFullDate? = nil) -> ChatMessageAccessibility {
        let incoming = incoming ?? isIncoming, revealed = (self as? ChatHistoryMessageRow)?.hiddenSpoiler == nil
        let kind = ChatMessageAccessibility.kind(for: message, revealed: revealed)
        let status: ChatMessageAccessibility.Status = incoming ? .none : delivery.failed ? .failed : delivery.sending ? .sending
            : .sent(read: delivery.read, played: consumable(kind) ? (message.consumableContent?.consumed ?? false) : nil)
        return .init(kind: kind, isIncoming: incoming, authorName: (author ?? (message.isImported ? message.forwardSender : nil) ?? message.author)?.displayTitle, announceAuthor: announceAuthor,
                     caption: captioned.flatMap { ChatMessageAccessibility.caption(for: $0, kind: kind, revealed: revealed) }, timestamp: message.timestamp,
                     untilOnline: untilOnline, status: status,
                     forward: forwarded ? ChatCompactForward.accessibility(message, accountPeerId: chatInteraction.interactionContext.peerId) : nil,
                     isSelected: chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(message.id) }, fullDate: fullDate)
    }

    override func accessibilityPerformPress() -> Bool {
        (self as? ChatHistoryMessageRow)?.performSelectionPress() ?? super.accessibilityPerformPress()
    }

    override var menuAdditionView: Signal<PlatformWindow?, NoError> {
        (self as? ChatCompactMediaChromeRow)?.historyRowActions.menuAdditionView() ?? super.menuAdditionView
    }

    override var menuSideView: Signal<PlatformWindow?, NoError> {
        (self as? ChatCompactMediaChromeRow)?.historyRowActions.menuSideView() ?? super.menuSideView
    }

    override func menuItems(in location: CGPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let row = self as? ChatHistoryMessageRow, let message = row.message, !row.context.isFrozen else { return .single([]) }
        return ChatUI.chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
    }
}

class ChatCompactBubbleItem: ChatHistoryMessageItem {
    let itemType: ChatItemType
    let statusLook: ChatHistoryStatus.Look
    let sending: Bool
    let isFailed: Bool
    let compactReply: ChatCompactReply?
    let neighbors: MessageBubbleImageNeighbors
    var richStatusSubscriptions: [MetaDisposable] = []

    init(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                incoming: Bool, itemType: ChatItemType, look: ChatHistoryStatus.Look, delivery: (sending: Bool, failed: Bool),
                reply: ChatCompactReply?, neighbors: MessageBubbleImageNeighbors) {
        self.itemType = itemType
        statusLook = look
        sending = delivery.sending
        isFailed = delivery.failed
        compactReply = reply
        self.neighbors = neighbors
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming)
    }

    override func ownerDidUpdate() {
        super.ownerDidUpdate()
        (self as? ChatLoomWebpageHost)?.webpageLayout?.historyModel = owner as? ChatLoomHistoryModel
    }

    deinit {
        guard !richStatusSubscriptions.isEmpty else { return }
        Queue.mainQueue().async { [richStatusSubscriptions] in richStatusSubscriptions.forEach { $0.dispose() } }
    }

    var failedIconSize: CGSize? {
        isFailed ? statusLook.icon("failedIcon")?.backingSize : nil
    }

    static func statusIcons(bubbled: Bool, incoming: Bool, read: Bool, log: Bool, delivery: (sending: Bool, failed: Bool),
                                   look: ChatHistoryStatus.Look, list: ChatCompactChrome.List?) -> (state: LoomPixelImage?, read: LoomPixelImage?) {
        guard bubbled else { return (list?.state, list?.read) }
        guard !incoming, !log, !delivery.sending, !delivery.failed else { return (nil, nil) }
        return (look.icon("stateIcon"), read ? look.icon("readIcon") : nil)
    }

    static func makeListChrome(_ message: EngineRawMessage, entry: ChatHistoryEntry, first: ChatHistoryEntry? = nil, group: [EngineRawMessage] = [],
                               itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                               incoming: Bool, read: Bool, delivery: (sending: Bool, failed: Bool), showsForward: Bool = true) -> ChatCompactChrome.List? {
        guard var list = ChatCompactChrome.List(message, itemType: itemType, interaction: interaction, presentation: presentation,
                                                entry: entry, incoming: incoming, read: read, delivery: delivery, group: group),
              list.attach(message, entry: first ?? entry, interaction: interaction, presentation: presentation, showsForward: showsForward) else { return nil }
        return list
    }

    static func monoforumInset(_ entry: ChatHistoryEntry, incoming: Bool) -> CGFloat {
        ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: incoming, isList: false)
    }

    static func makeStampText(_ message: EngineRawMessage, group: [EngineRawMessage] = [], text: String? = nil, interaction: ChatInteraction,
                              look: ChatHistoryStatus.Look, width: CGFloat = .greatestFiniteMagnitude,
                              alwaysStaticItems: Bool = true) -> ChatHostSelectableText? {
        let time = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - interaction.interactionContext.timeDifference)
        let value = text ?? ChatCompactChrome.stampTime(message, group: group, interaction: interaction, date: time)
        let spans = ChatTextSpans(value, color: look.ink, font: look.font)
        return ChatHostSelectableText(spans, width: width, alignment: .leading, mode: .singleLine, alwaysStaticItems: alwaysStaticItems)
    }

    static func cancelMediaFetch(_ media: EngineRawMedia, messageId: EngineMessage.Id, context: any AccountContextProtocol) {
        if let file = media as? TelegramMediaFile {
            messageMediaFileCancelInteractiveFetch(context: context, messageId: messageId, file: file)
        } else if let image = media as? TelegramMediaImage {
            chatMessagePhotoCancelInteractiveFetch(account: context.account, photo: image)
        }
    }

    static func configureMediaParameters(_ parameters: ChatMediaLayoutParameters, interaction: ChatInteraction,
                                         isProtected: Bool, updatingMedia: ChatUpdatingMessageMedia? = nil,
                                         includeUpdating: Bool = false) {
        parameters.chatLocationInput = interaction.chatLocationInput
        parameters.chatMode = interaction.mode
        parameters.feedInteraction = interaction
        parameters.isProtected = isProtected
        if includeUpdating {
            parameters.getUpdatingMediaProgress = { _ in
                if let updatingMedia, case .update = updatingMedia.media {
                    return .single(updatingMedia.progress)
                }
                return .single(nil)
            }
        }
        parameters.cancelOperation = { [weak interaction] message, media in
            guard let interaction else { return }
            if includeUpdating, updatingMedia != nil {
                interaction.interactionContext.account.pendingUpdateMessageManager.cancel(messageId: message.id)
            } else {
                Self.cancelMediaFetch(media, messageId: message.id, context: interaction.interactionContext)
            }
        }
    }

    func connectCaption(_ caption: ChatCompactCaption.State?, message: EngineRawMessage) {
        caption?.interactions.connect(self, menu: { [weak caption] row, type in
            caption.map { ChatUI.chatMenuItems(for: message, entry: row.entry, textLayout: ($0.menuText, type), chatInteraction: row.chatInteraction) } ?? .single([])
        }, open: { $0.chatInteraction.processMessageLink($1, messageId: message.id) })
    }

    func performChrome(_ region: ChatLoomTextBubble.Region, message: EngineRawMessage?, isSharable: Bool, chrome: ChatCompactChrome.Layout) -> Bool {
        switch region {
        case .share:
            guard isSharable, let message else { return false }
            ChatHistoryRowActions.share(message, interaction: chatInteraction)
            return true
        case .comments:
            return ChatCompactChrome.openComments(chrome.comments, interaction: chatInteraction)
        default:
            return false
        }
    }

    func openMessageGallery(_ message: EngineRawMessage, parameters: ChatMediaLayoutParameters?) {
        chatInteraction.openGallery(message, type: message.containsSecretMedia ? .secret : .history, from: chatHistory, interactions: parameters)
    }

    func makeStatusMarks(_ state: (LoomPixelImage?, CGRect?), _ read: (LoomPixelImage?, CGRect?), offset: CGPoint = .zero) -> [ChatLoomTextBubble.Check] {
        [state, read].compactMap { icon, rect in
            guard let icon, let rect else { return nil }
            return .init(image: icon, frame: rect.offsetBy(dx: offset.x, dy: offset.y))
        }
    }

    func makeBackdrop(frame: CGRect, leading: Bool) -> ChatLoomBubbleBackdrop? {
        let (mask, insets) = messageBubbleMaskImage(incoming: leading, neighbors: neighbors)
        return ChatLoomBubbleBackdrop.make(mask: mask, insets: insets, frame: frame, incoming: isIncoming, presentation: presentation)
    }
}

class ChatCompactMediaHostedItem: ChatCompactBubbleItem, ChatReactionsRow {
    let parent: EngineRawMessage
    let date: ChatHostSelectableText
    let listChrome: ChatCompactChrome.List?
    var listHeader: ChatCompactChrome.List.Header?
    let mediaChrome: ChatCompactChrome.Layout?
    var forwardHeader: ChatCompactForward.Header?
    let stateIcon: LoomPixelImage?
    let readIcon: LoomPixelImage?
    let reactionsLayout: ChatReactionsLayout?
    let comments: ChatCompactChrome.Comments?
    var geometry: ChatCompactMediaGeometry
    var layoutWidth: CGFloat

    var hasBubble: Bool { listChrome == nil }
    var leading: Bool { geometry.leading ?? isIncoming }

    init(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
         parent: EngineRawMessage, incoming: Bool, itemType: ChatItemType, look: ChatHistoryStatus.Look, delivery: (sending: Bool, failed: Bool),
         reply: ChatCompactReply?, date: ChatHostSelectableText, listChrome: ChatCompactChrome.List?, mediaChrome: ChatCompactChrome.Layout?,
         stateIcon: LoomPixelImage?, readIcon: LoomPixelImage?, reactionsLayout: ChatReactionsLayout?,
         comments: ChatCompactChrome.Comments?, geometry: ChatCompactMediaGeometry, layoutWidth: CGFloat) {
        self.parent = parent
        self.date = date
        self.listChrome = listChrome
        self.mediaChrome = mediaChrome
        self.stateIcon = stateIcon
        self.readIcon = readIcon
        self.reactionsLayout = reactionsLayout
        self.comments = comments
        self.geometry = geometry
        self.layoutWidth = layoutWidth
        let neighbors = ChatCompactChrome.neighbors(parent, interaction: interaction, itemType: itemType)
        super.init(size, entry: entry, interaction: interaction, presentation: presentation,
                   incoming: incoming, itemType: itemType, look: look, delivery: delivery, reply: reply, neighbors: neighbors)
    }

    var rightGeometry: ChatCompactRowGeometry.Right {
        .init(date: date.layoutSize, state: stateIcon?.backingSize, read: readIcon?.backingSize, sending: sending, failed: failedIconSize)
    }
}

protocol ChatCompactMediaHostedRow: ChatCompactMediaChromeRow, ChatCompactListRow {
    var stateIcon: LoomPixelImage? { get }
    var readIcon: LoomPixelImage? { get }
    var fullDate: String { get }
    var geometry: ChatCompactMediaGeometry { get }
    var statusLook: ChatHistoryStatus.Look { get }
    var reactionsFrame: CGRect? { get }
}

extension ChatCompactMediaHostedRow {
    var chromeBubble: CGRect { geometry.bubble }
    var chromeContent: CGRect { geometry.media }
    var chromeStamp: CGRect { geometry.stamp }
    var reactionsFrame: CGRect? { geometry.reactions }
    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }
    var delivery: ChatCompactChrome.Delivery? {
        guard isBubbled else { return nil }
        return ChatCompactChrome.Delivery.make(sending: geometry.sending, failed: geometry.failed, look: statusLook)
    }
}

extension ChatCompactMediaHostedRow where Self: ChatCompactBubbleItem {
    var historyRowActions: ChatHistoryRowActions {
        .compactMedia(self, message: parent, sending: sending, isFailed: isFailed)
    }

    var backdrop: ChatLoomBubbleBackdrop? {
        guard hasBubble else { return nil }
        return makeBackdrop(frame: geometry.bubble, leading: geometry.leading ?? isIncoming)
    }

    var statusMarks: [ChatLoomTextBubble.Check] {
        makeStatusMarks((stateIcon, geometry.state), (readIcon, geometry.read), offset: CGPoint(x: listStampShift, y: 0))
    }
}

extension ChatDrawnMediaGroup where Self: ChatCompactBubbleItem {
    var lastMessage: EngineRawMessage? { messages.last }

    func toggleSelect() {
        select(at: nil, selected: nil)
    }

    func select(at point: CGPoint?, selected: Bool?) {
        let targets = point.flatMap(message(at:)).map { [$0] } ?? messages
        chatInteraction.toggleSelection(of: targets, selected: selected)
    }
}

extension ChatCompactMediaChromeRow {
    var fullDate: String {
        ChatMessageFullDate(EngineMessage(parent), timeDifference: context.timeDifference, untilOnline: .replacesText,
                            signature: (listChrome?.channel ?? mediaChrome?.channel)?.signatureName,
                            editDate: (listChrome?.marks ?? mediaChrome?.marks)?.edit?.date).text
    }
}
