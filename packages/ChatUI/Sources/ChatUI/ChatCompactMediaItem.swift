import Cocoa
import ChatHistoryModel
import ChatModeTypes
import InAppSettings
import Localization
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit
import Quartz.ImageKit

class ChatCompactMediaItem: HostedRowItem, ChatCompactMediaHostedRow, ChatCompactMediaChromeRow, ChatReactionsRow, ChatCompactListRow {
    let chatInteraction: ChatInteraction
    let entry: ChatHistoryEntry
    let presentation: TelegramPresentationTheme
    let isIncoming: Bool
    let itemType: ChatItemType
    let media: Media
    let parent: Message
    let messages: [Message]
    let captionMessage: Message?
    var widgetContent: ChatCompactWidgetContent? { nil }
    let paid: TelegramMediaPaidContent?
    private let paidGroup: GroupedLayout?
    private let paidUnlock: TextViewLayout?
    private let paidBadge: TextViewLayout?
    private let payment = ChatPaidMediaPurchase()
    private(set) var caption: ChatHostSelectableText?
    private(set) var forwardHeader: ChatCompactForward.Header?
    let compactReply: ChatCompactReply?
    private(set) var grid: ChatAlbumGrid?
    private let captionString: NSAttributedString?
    private let captionDecorations: ChatCompactTextLayout.Decorations?
    private let captionRich: ChatCompactCaption.Rich?
    private var captionLayout: ChatCompactCaption.Layout?
    private let captionInteractions: TextViewInteractions
    private let timecodeSink: TimecodeSink

    private final class TimecodeSink {
        var handler: ((Double?) -> Void)?
    }
    private var layoutWidth: CGFloat = 0
    let date: ChatHostSelectableText
    let listChrome: ChatCompactChrome.List?
    private(set) var listHeader: ChatCompactChrome.List.Header?
    private let isRead: Bool
    private let visibilityTitle: String?
    private var visibilityBadge: ChatCompactVisibilityBadge.Layout?
    let sending: Bool
    let isFailed: Bool
    private let stateIcon: CGImage?
    private let readIcon: CGImage?
    private let neighbors: MessageBubbleImageNeighbors
    private(set) var geometry: ChatCompactMediaGeometry
    private(set) var markup: ChatCompactChrome.Markup?
    let reactionsLayout: ChatReactionsLayout?
    let comments: ChatCompactChrome.Comments?
    private let markupSource: ChatCompactChrome.MarkupSource?
    var compactComments: ChatCompactChrome.Comments? { comments }
    var commentsBorder: Bool { captionMessage != nil }
    var reactionsFrame: CGRect? { geometry.reactions }
    var draftLiftAnchor: HostedRowResizeAnchor?

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    static let preparation = DispatchQueue(label: "ChatCompactMedia", qos: .userInitiated)

    #if LOOM_BENCH
    static let usesLegacyModelInBenchmark = ProcessInfo.processInfo.environment["SCREENLAB_LEGACY_MEDIA"] != nil
    #endif

    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var message: Message? { parent }
    var firstMessage: Message? { parent }
    var lastMessage: Message? { messages.last }
    var renderType: ChatItemRenderType { entry.renderType }
    var isBubbled: Bool { renderType == .bubble }
    var hasBubble: Bool { isBubbled && (messages.count == 1 || captionMessage != nil || mediaChrome?.forward != nil || comments != nil) }
    let mediaChrome: ChatCompactChrome.Layout?
    var chromeBubble: CGRect { geometry.bubble }
    var chromeContent: CGRect { geometry.media }
    var chromeHeaderLeading: CGFloat { ChatCompactMediaGeometry.headerLeading(hasBubble: hasBubble) }
    var chromeStamp: CGRect { geometry.stamp }
    var isSharable: Bool { listChrome.map { $0.share } ?? (mediaChrome?.channel?.share == true || mediaChrome?.forwardShare == true || mediaChrome?.botShare == true) }
    var canHasFloatingPhoto: Bool { !chatInteraction.mode.isSavedMode && (listChrome.map { isIncoming && $0.showsAvatar } ?? ((mediaChrome?.avatarInset ?? 0) > 0)) }
    var peer: Peer? { listChrome?.peer ?? mediaChrome?.peer }
    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + (mediaChrome?.monoforumInset ?? 0) }
    var nameHide: String? { nil }

    func openInfo() {
        guard let peer, let message = firstMessage else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }
    var chromeStampLeading: CGFloat { captionMessage == nil || (widgetContent != nil && Self.invertsMedia(captionMessage)) ? 4 : 0 }
    var historyChannelCommentButton: Bool? { nil }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != parent.id && !Namespaces.Message.allEphemeral.contains(parent.id.namespace) }
    override var height: CGFloat { geometry.height }
    override var backdorColor: NSColor { .clear }
    var fullDate: String {
        if parent.timestamp == scheduleWhenOnlineTimestamp { return L.chat.dateScheduledUntilOnline }
        let prefix: String = (listChrome?.channel ?? mediaChrome?.channel)?.fullDatePrefix ?? ""
        let date = Date(timeIntervalSince1970: TimeInterval(parent.timestamp) - context.timeDifference)
        let suffix: String = (listChrome?.edit ?? mediaChrome?.edit)?.fullDateSuffix ?? ""
        return prefix + DateSelectorUtil.chatFullDateFormatter.string(from: date) + suffix + ChatCompactForward.dateSuffix(parent)
    }

    static func eligible(_ message: Message, data: ChatHistoryEntryData, interaction: ChatInteraction, isList: Bool = false, delivery: Bool = false, richCaptions: Bool = false, allowsPrivateContent: Bool = false, allowsViewOnce: Bool = false) -> Bool {
        let context = interaction.interactionContext
        let incoming = message.isIncoming(context.account, !isList)
        guard let chat = ChatCompactChrome.chat(message, interaction: interaction, isIncoming: incoming, allowsForum: true, verified: true, status: true),
              !interaction.isMemberTagPreview,
              ChatCompactChrome.admitsMediaMessage(message, mode: interaction.mode, delivery: delivery, allowsPrivateContent: allowsPrivateContent),
              message.media.count == 1, ChatCompactForward.supports(message),
              message.autoclearTimeout == nil || allowsViewOnce,
              allowsPrivateContent || message.activeEphemeralReplacementMessage == nil,
              !ChatCompactChrome.hidesSecretMediaTimer(message),
              !data.isFakeMessage else { return false }
        let additional = data.additionData
        guard ChatCompactChrome.admitsLog(additional, interaction: interaction),
              delivery || additional.updatingMedia == nil,
              message.restrictedText(context.contentSettings) == nil else { return false }
        for attribute in message.attributes {
            switch attribute {
            case _ where chat == .channel && ChatCompactChrome.isChannelMetadata(attribute):
                break
            case _ where ChatCompactChrome.acceptsGroupHeader(attribute, chat: chat) || ChatCompactChrome.isBookkeeping(attribute):
                break
            case _ where ChatHistoryReply.acceptsCompact(attribute):
                break
            case let entities as TextEntitiesMessageAttribute where ChatCompactCaption.supports(entities, rich: richCaptions):
                break
            case is ReactionsMessageAttribute, is PendingReactionsMessageAttribute, is PendingStarsReactionsMessageAttribute:
                break
            case let attribute where chat == .channel && (ChatCompactChrome.isChannelMetadata(attribute) || attribute is ReplyThreadMessageAttribute):
                break
            case is OutgoingMessageInfoAttribute, is NotificationInfoMessageAttribute, is ChannelMessageStateVersionAttribute,
                 is ConsumablePersonalMentionMessageAttribute, is ConsumableContentMessageAttribute, is NonPremiumMessageAttribute,
                 is DerivedDataMessageAttribute,
                 is MediaSpoilerMessageAttribute, is PendingProcessingMessageAttribute, is InlineBotMessageAttribute:
                break
            case is EditedMessageAttribute where ChatCompactChrome.supportsEdit(message, interaction: interaction):
                break
            default:
                break
            }
        }
        return true
    }

    static func invertsMedia(_ message: Message?) -> Bool {
        message?.attributes.contains(where: { $0 is InvertMediaMessageAttribute }) == true
    }

    static func hasReactions(_ message: Message) -> Bool {
        message.attributes.contains {
            switch $0 {
            case let reactions as ReactionsMessageAttribute: return !reactions.reactions.isEmpty || !reactions.topPeers.isEmpty
            case is PendingReactionsMessageAttribute, is PendingStarsReactionsMessageAttribute: return true
            default: return false
            }
        }
    }

    static func pin(_ messages: [Message], overlay: Bool, incoming: Bool, presentation: TelegramPresentationTheme) -> (icon: CGImage, frame: CGRect)? {
        guard messages.contains(where: { $0.tags.contains(.pinned) }) else { return nil }
        let icon = overlay ? presentation.icons.chat_pinned_message_overlay_bubble
            : incoming ? presentation.icons.chat_pinned_message_bubble_incoming : presentation.icons.chat_pinned_message_bubble_outgoing
        var rect = NSMakeSize(.greatestFiniteMagnitude, ChatCompactRowGeometry.rightHeight).bounds.focus(icon.backingSize)
        rect.origin.x = 2
        return (icon, rect)
    }

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactMediaItem? {
        #if LOOM_BENCH
        guard !usesLegacyModelInBenchmark, entry.renderType != .list || !ChatCompactListBench.legacy else { return nil }
        #endif
        let entries: [ChatHistoryEntry]
        if case let .groupedPhotos(group, _) = entry {
            guard (2...10).contains(group.count) else { return nil }
            entries = group
        } else {
            entries = [entry]
        }
        guard case let .MessageEntry(parent, _, read, render, type, _, _) = entries[0] else { return nil }
        guard !ChatCompactChrome.hasTopicLink(parent, renderType: render, itemType: type, interaction: interaction) else { return nil }
        var messages: [Message] = []
        for entry in entries {
            guard case let .MessageEntry(message, _, _, cellRender, _, _, data) = entry, cellRender == render,
                  let media = visualMedia(message), supportsVisual(media) || (entries.count == 1 && supportsPaid(media)),
                  eligible(message, data: data, interaction: interaction, isList: render == .list, delivery: true, richCaptions: true, allowsPrivateContent: true) else { return nil }
            guard message.isIncoming(interaction.interactionContext.account, render == .bubble) == parent.isIncoming(interaction.interactionContext.account, render == .bubble) else { return nil }
            messages.append(message)
        }
        let captionMessage = messages.lazy.map(storyCaption).first { !$0.text.isEmpty }
        let captionEntry = captionMessage.flatMap { caption in
            entries.first { $0.message?.id == caption.id }
        } ?? entry
        return prepare {
            ChatCompactMediaItem(size, entry: entry, interaction: interaction, presentation: presentation, messages: messages,
                                 captionMessage: captionMessage, captionEntry: captionEntry, read: read, type: type, first: entries[0])
        }
    }

    static func isMediaEntry(_ entry: ChatHistoryEntry) -> Bool {
        switch entry {
        case .groupedPhotos:
            return true
        case let .MessageEntry(message, _, _, _, _, _, _):
            guard message.media.count == 1, let media = visualMedia(message) else { return false }
            return supportsVisual(media) || supportsPaid(media)
        default:
            return false
        }
    }

    static func storyItem(_ message: Message) -> Stories.Item? {
        guard let story = message.media.first as? TelegramMediaStory, !story.isMention,
              case let .item(item)? = message.associatedStories[story.storyId]?.get(Stories.StoredItem.self) else { return nil }
        return item
    }

    static func visualMedia(_ message: Message) -> Media? {
        if message.media.first is TelegramMediaStory {
            return storyItem(message)?.media
        }
        return message.media.first
    }

    static func storyCaption(_ message: Message) -> Message {
        guard let item = storyItem(message) else { return message }
        var attributes = message.attributes.filter { !($0 is TextEntitiesMessageAttribute) }
        if !item.entities.isEmpty {
            attributes.append(TextEntitiesMessageAttribute(entities: item.entities))
        }
        return message.withUpdatedText(item.text).withUpdatedAttributes(attributes)
    }

    static func supportsVisual(_ media: Media) -> Bool {
        media.isInteractiveMedia && ChatLoomVisualBubble.supports(media) && ChatLayoutUtils.contentNode(for: media) == ChatInteractiveContentView.self
    }

    static func isPreview(_ paid: TelegramMediaPaidContent) -> Bool {
        if case .preview? = paid.extendedMedia.first { return true }
        return false
    }

    static func supportsPaid(_ media: Media) -> Bool {
        guard let paid = media as? TelegramMediaPaidContent, !paid.extendedMedia.isEmpty else { return false }
        let preview = isPreview(paid)
        return paid.extendedMedia.allSatisfy {
            switch $0 {
            case .preview: return preview
            case let .full(media): return !preview && supportsVisual(media)
            }
        }
    }

    static func prepare<T>(_ body: @escaping () -> T) -> T {
        guard Thread.isMainThread else { return body() }
        #if DEBUG || LOOM_BENCH
        ChatHistoryUpdateProbe.add(.compactMainWaits)
        #endif
        var result: T?
        let work = DispatchWorkItem { result = body() }
        preparation.async(execute: work)
        work.wait()
        return result!
    }

    init?(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
          messages: [Message], captionMessage: Message?, captionEntry: ChatHistoryEntry, read: Bool, type: ChatItemType, first: ChatHistoryEntry,
          widget: ChatCompactWidgetContent? = nil) {
        let parent = messages[0]
        let media = Self.visualMedia(parent) ?? parent.media[0]
        let context = interaction.interactionContext
        let bubbled = entry.renderType == .bubble
        let paid = media as? TelegramMediaPaidContent
        self.paid = paid
        if let paid, paid.extendedMedia.count > 1 {
            let maxSize = NSMakeSize(320, 320)
            let items: [Message] = paid.extendedMedia.enumerated().map { index, value in
                let media: Media
                switch value {
                case let .preview(dimensions, immediateThumbnailData, _):
                    media = TelegramMediaImage(dimension: dimensions ?? .init(maxSize), immediateThumbnailData: immediateThumbnailData)
                case let .full(full):
                    media = full
                }
                return .init(media, stableId: 0, messageId: .init(peerId: context.peerId, namespace: 0, id: MessageId.Id(index)))
            }
            paidGroup = GroupedLayout(items, type: .photoOrVideo)
        } else {
            paidGroup = nil
        }
        paidUnlock = paid.flatMap { Self.isPreview($0) ? ChatPaidMedia.unlockLayout($0) : nil }
        paidBadge = paid.flatMap { Self.isPreview($0) ? nil : ChatPaidMedia.badgeLayout(parent, media: $0) }
        let incoming = parent.isIncoming(context.account, bubbled)
        let visibilityTitle = ChatCompactVisibilityBadge.title(parent, incoming: incoming)
        self.visibilityTitle = visibilityTitle
        let delivery = ChatCompactChrome.Delivery.state(messages, updating: entry.additionalData.updatingMedia != nil)
        self.sending = delivery.sending
        self.isFailed = delivery.failed
        var list = bubbled ? nil : ChatCompactChrome.List(parent, itemType: type, interaction: interaction, presentation: presentation,
                                                         incoming: incoming, read: read, storyAvatar: entry.additionalData.authorStoryStats != nil, delivery: delivery,
                                                         group: messages)
        guard bubbled || list?.attach(parent, entry: first, interaction: interaction, presentation: presentation) == true else { return nil }
        listChrome = list
        guard let comments = ChatCompactChrome.media(parent, entry: first, interaction: interaction, presentation: presentation,
                                                     chat: list?.chat ?? ChatCompactChrome.chat(parent, interaction: interaction, isIncoming: incoming, allowsForum: true, verified: true, status: true)) else { return nil }
        self.comments = comments
        let overlay = captionMessage == nil || Self.invertsMedia(captionMessage)
        self.markupSource = ChatCompactChrome.markupSource(parent, entry: first, presentation: presentation, isIncoming: incoming).source
        var chrome: ChatCompactChrome.Layout?
        if bubbled {
            guard var layout = ChatCompactChrome.layout(parent, itemType: type, interaction: interaction, presentation: presentation,
                                                        isIncoming: incoming, showsAuthor: false, overlay: overlay, interactiveMedia: true,
                                                        chatKind: ChatCompactChrome.chat(parent, interaction: interaction, isIncoming: incoming, allowsForum: true, verified: true, status: true)) else { return nil }
            layout.forward = ChatCompactForward.source(parent, entry: first, interaction: interaction, presentation: presentation, incoming: incoming)
                guard parent.forwardInfo == nil || layout.forward != nil else { return nil }
            layout.forwardShare = ChatCompactForward.canShare(parent, incoming: incoming, interaction: interaction)
            layout.forwardHasTrailingInset = ChatCompactForward.hasTrailingInset(first)
            layout.pin = Self.pin(messages, overlay: overlay, incoming: incoming, presentation: presentation)
            layout.botShare = layout.channel == nil && !layout.forwardShare && ChatCompactChrome.mediaShares(parent, interaction: interaction, isIncoming: incoming, single: messages.count == 1)
            layout.monoforumInset = ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: incoming, isList: false)
            layout.markup = self.markupSource
            chrome = layout
        }
        let processing = parent.pendingProcessingAttribute
        let time = Date(timeIntervalSince1970: TimeInterval(processing?.approximateCompletionTime ?? parent.timestamp) - context.timeDifference)
        let dateColor = overlay ? NSColor(0xffffff) : presentation.chat.grayText(incoming, true)
        guard chrome?.attachEdit(messages, interaction: interaction, presentation: presentation, isIncoming: incoming, color: dateColor) != false else { return nil }
        if chrome != nil {
            guard let stars = ChatCompactChrome.paid(parent, presentation: presentation, isIncoming: incoming, lead: chrome?.insets.rightLead ?? 0,
                                                     count: messages.count, overlayColor: overlay ? dateColor : nil) else { return nil }
            chrome?.paid = stars
        }
        self.mediaChrome = chrome
        let dateText = processing == nil ? ChatCompactChrome.stampTime(parent, group: messages, interaction: interaction, date: time) : DateSelectorUtil.chatDateFormatter.string(from: time)
        let string = NSAttributedString.initialize(string: processing == nil ? dateText : L.chat.videoProccessingMessageTime(dateText), color: dateColor, font: .normal(.small))

        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.isIncoming = incoming
        self.itemType = type
        if parent.isScheduledMessage {
            self.isRead = false
        } else if let peer = coreMessageMainPeer(parent) as? TelegramUser, peer.botInfo != nil || peer.id == context.peerId, !peer.flags.contains(.isSupport) {
            self.isRead = true
        } else {
            self.isRead = read
        }
        self.media = media
        self.parent = parent
        self.messages = messages
        self.captionMessage = captionMessage
        let reply = list != nil ? list?.reply : ChatCompactReply(parent, entry: entry, interaction: interaction, presentation: presentation,
                                     incoming: incoming, bubbled: true, hasBubble: messages.count == 1 || captionMessage != nil)
        self.compactReply = reply
        if let list {
            date = list.date
        } else {
            guard let host = TextSystem.prepareSingleLine(string, maxWidth: .greatestFiniteMagnitude, centered: false) else { return nil }
            date = ChatHostSelectableText(host: host, string: string, interactions: TextViewInteractions(), mayItems: false, alwaysStaticItems: true)
        }
        let stateIcon = bubbled ? (incoming || interaction.isLogInteraction || delivery.sending || delivery.failed ? nil : overlay ? presentation.icons.chatReadMarkOverlayBubble1 : presentation.icons.chatReadMarkInBubble1_outgoing) : list?.state
        let readIcon = bubbled ? (incoming || interaction.isLogInteraction || !self.isRead || delivery.sending || delivery.failed ? nil : overlay ? presentation.icons.chatReadMarkOverlayBubble2 : presentation.icons.chatReadMarkInBubble2_outgoing) : list?.read
        self.stateIcon = stateIcon
        self.readIcon = readIcon
        switch type {
        case let .Short(_, _, header):
            neighbors = ChatCompactChrome.neighbors(parent, interaction: interaction, mergedAbove: header == .short, mergedBelow: true, side: false)
        case let .Full(_, _, header):
            neighbors = ChatCompactChrome.neighbors(parent, interaction: interaction, mergedAbove: header == .short, mergedBelow: false, side: false)
        }
        let timecodeSink = TimecodeSink()
        self.timecodeSink = timecodeSink
        let captionString = captionMessage.map {
            ChatCompactCaption.string($0, entry: captionEntry, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: bubbled,
                                      video: messages.count == 1 ? media as? TelegramMediaFile : nil, timecode: { timecodeSink.handler?($0) })
        }
        self.captionString = captionString
        let captionInteractions = TextViewInteractions()
        self.captionInteractions = captionInteractions
        let captionDecorations = ChatCompactCaption.decorations(captionString, presentation: presentation, incoming: incoming, bubbled: bubbled, interactions: captionInteractions,
                                                                  searchQuery: captionEntry.additionalData.highlightFoundText?.query)
        self.captionDecorations = captionDecorations
        let captionRich = captionMessage.flatMap {
            ChatCompactCaption.Rich.make(captionString, message: $0, entry: captionEntry, interaction: interaction, presentation: presentation,
                                         incoming: incoming, bubbled: bubbled, interactions: captionInteractions)
        }
        self.captionRich = captionRich
        let reactionsMessage = messages.first(where: Self.hasReactions) ?? parent
        let overlaysReactions = bubbled && captionMessage == nil
        let reactions = ChatCompactReactions.layout(reactionsMessage, entry: entry, interaction: interaction, presentation: presentation, isIncoming: incoming, isList: !bubbled,
                                                    isOutOfBounds: overlaysReactions,
                                                    stateOverlayTextColor: bubbled ? (overlaysReactions ? NSColor(0xffffff) : presentation.chat.grayText(incoming, bubbled)) : nil,
                                                    canApply: { [weak interaction] in
            guard let interaction else { return false }
            return reactionsMessage.peers[reactionsMessage.id.peerId] != nil && !interaction.isPeerSavedMessages && reactionsMessage.adAttribute == nil && !ChatMessageEligibility.isUnsupported(reactionsMessage)
        })
        self.reactionsLayout = reactions
        let prepared = Self.measure(width: size.width, messages: messages, caption: captionString, decorations: captionDecorations, rich: captionRich, incoming: incoming, scale: presentation.scaleFactor,
                                    date: date.layoutSize, state: stateIcon?.backingSize, read: readIcon?.backingSize, sending: delivery.sending,
                                    failed: delivery.failed ? presentation.icons.sentFailed.backingSize : nil, reply: reply, chrome: chrome, list: list, reactions: reactions, paidGroup: paidGroup, comments: comments,
                                    listMarkup: list == nil ? 0 : self.markupSource.map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0,
                                    visibilityTitle: visibilityTitle, visibilityColor: presentation.colors.greenUI, widget: widget)
        guard captionString == nil || prepared.caption != nil else { return nil }
        forwardHeader = prepared.forward
        geometry = prepared.geometry
        visibilityBadge = prepared.visibilityBadge
        listHeader = prepared.header
        grid = prepared.grid
        captionLayout = prepared.caption
        caption = prepared.caption?.host.flatMap { host in captionString.map { ChatHostSelectableText(host: host, string: $0, interactions: captionInteractions, alwaysStaticItems: true, selectText: presentation.chat.selectText(incoming, bubbled)) } }
        self.markup = self.markupSource.flatMap { ChatCompactChrome.markup($0, width: list == nil ? prepared.geometry.bubble.width - ChatCompactRowGeometry.additionInset : prepared.geometry.media.width,
                                                                           scale: System.backingScale) }
        self.layoutWidth = size.width
        super.init(size, stableId: entry.stableId)
        captionInteractions.menuItems = { [weak self] type in
            guard let self, let message = self.captionMessage else { return .single([]) }
            return chatMenuItems(for: message, entry: self.entry, textLayout: (self.captionMenuText, type), chatInteraction: self.chatInteraction)
        }
        timecodeSink.handler = { [weak self] timecode in
            guard let self, !self.cellParameters.isEmpty else { return }
            self.cellParameters[0].set_timeCodeInitializer(timecode)
            self.openMedia(at: 0)
        }
        captionInteractions.topWindow = { [weak self] in self?.menuAdditionView ?? .single(nil) }
        captionInteractions.processURL = { [weak self] link in
            guard let self else { return }
            self.chatInteraction.processMessageLink(link, messageId: (self.captionMessage ?? self.parent).id)
        }
        captionInteractions.copyToClipboard = { text in
            copyToClipboard(text)
        }
    }

    private static func measure(width: CGFloat, messages: [Message], caption: NSAttributedString?, decorations: ChatCompactTextLayout.Decorations?, rich: ChatCompactCaption.Rich?, incoming: Bool, scale: CGFloat,
                                date: CGSize, state: CGSize?, read: CGSize?, sending: Bool, failed: CGSize?, reply: ChatCompactReply?, chrome: ChatCompactChrome.Layout?, list: ChatCompactChrome.List?, reactions: ChatReactionsLayout?, paidGroup: GroupedLayout?, comments: ChatCompactChrome.Comments?, listMarkup: CGFloat = 0,
                                visibilityTitle: String?, visibilityColor: NSColor, widget: ChatCompactWidgetContent?)
        -> (geometry: ChatCompactMediaGeometry, grid: ChatAlbumGrid?, caption: ChatCompactCaption.Layout?, forward: ChatCompactForward.Header?, header: ChatCompactChrome.List.Header?, visibilityBadge: ChatCompactVisibilityBadge.Layout?) {
        let hasBubble = list == nil && (messages.count == 1 || caption != nil || chrome?.forward != nil || comments != nil)
        let invert = caption != nil && messages.contains(where: { Self.invertsMedia($0) })
        let block = max(1, list?.blockWidth(width) ?? ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome?.insets ?? .none))
        let gridWidth = min(max(block, 100), 360)
        let grid = messages.count > 1 ? ChatAlbumGrid(sizes: messages.map { ChatLayoutUtils.contentSize(for: visualMedia($0) ?? $0.media[0], with: 320) },
                                                      maxSize: CGSize(width: gridWidth, height: min(gridWidth, 320)),
                                                      spacing: hasBubble ? 2 : 4, scale: scale) : nil
        let size = widget?.size(availableWidth: block) ?? grid?.size ?? ChatLayoutUtils.contentSize(for: visualMedia(messages[0]) ?? messages[0].media[0], with: block, hasText: caption != nil, groupedLayout: paidGroup, spacing: hasBubble ? 2 : 4)
        let forward = ChatCompactForward.measure(chrome?.forward, blockWidth: size.width - ChatCompactRowGeometry.innerInset)
        let captionWidth = list == nil ? size.width - ChatCompactRowGeometry.innerInset - (grid == nil ? ChatHistoryMetrics.defaultContentInnerInset : 0)
            : size.width - (grid == nil ? ChatHistoryMetrics.defaultContentInnerInset : 0)
        let text = caption.flatMap { ChatCompactCaption.layout($0, width: max(1, captionWidth), decorations: decorations, rich: rich, fallbackPlain: true) }
        let visibilityBadge = visibilityTitle.map {
            ChatCompactVisibilityBadge.Layout(title: $0, color: visibilityColor, maxWidth: list == nil ? size.width - ChatCompactRowGeometry.bubbleInset * 2 : block, scale: scale)
        }
        if let list {
            reactions?.measure(for: block)
            widget?.setTimestamp(.zero, overlays: false)
            let header = list.header(width: block)
            return (.init(list: list, width: width, size: size, header: header, captionSize: text?.size, commentsHeight: (comments == nil ? 0 : ChatCompactChrome.Comments.height) + listMarkup, invert: invert, visibilityBadge: visibilityBadge?.size, reactions: reactions?.size), grid, text, list.forwardHeader, header, visibilityBadge)
        }
        reactions?.measure(for: caption != nil ? max(1, captionWidth) : size.width + 40)
        let geometry = ChatCompactMediaGeometry(width: width, size: size, incoming: incoming, hasBubble: hasBubble, blockWidth: block,
                                                date: date, state: state, read: read, sending: sending, failed: failed, caption: text, reply: reply, chrome: chrome?.insets(forward: forward) ?? .none, reactions: reactions?.size, reactionsInside: caption != nil, invert: invert,
                                                comments: comments.map { CGSize(width: $0.width, height: ChatCompactChrome.Comments.height) }, visibilityBadge: visibilityBadge?.size,
                                                overlayOnLeft: widget?.rightToLeft == true)
        widget?.setTimestamp(geometry.stamp.size, overlays: text == nil || invert)
        return (geometry, grid, text, forward, nil, visibilityBadge)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let widget = widgetContent
        let widgetHeightChanged = widget.map { abs($0.size(availableWidth: geometry.media.width).height - geometry.media.height) > 0.5 } ?? false
        if width != layoutWidth || widgetHeightChanged {
            let prepared = Self.prepare {
                Self.measure(width: width, messages: self.messages, caption: self.captionString, decorations: self.captionDecorations, rich: self.captionRich, incoming: self.isIncoming, scale: self.presentation.scaleFactor,
                             date: self.date.layoutSize, state: self.stateIcon?.backingSize, read: self.readIcon?.backingSize,
                             sending: self.sending, failed: self.isFailed ? self.presentation.icons.sentFailed.backingSize : nil, reply: self.compactReply, chrome: self.mediaChrome, list: self.listChrome, reactions: self.reactionsLayout, paidGroup: self.paidGroup, comments: self.comments,
                             listMarkup: self.listChrome == nil ? 0 : self.markupSource.map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0,
                             visibilityTitle: self.visibilityTitle, visibilityColor: self.presentation.colors.greenUI, widget: widget)
            }
            let selected = caption?.selectedRange
            forwardHeader = prepared.forward
            geometry = prepared.geometry
            visibilityBadge = prepared.visibilityBadge
            listHeader = prepared.header
            grid = prepared.grid
            captionLayout = prepared.caption
            markup = markupSource.flatMap { ChatCompactChrome.markup($0, width: listChrome == nil ? geometry.bubble.width - ChatCompactRowGeometry.additionInset : geometry.media.width,
                                                                       scale: System.backingScale) }
            if let text = prepared.caption?.host, let captionString {
                caption = ChatHostSelectableText(host: text, string: captionString, interactions: captionInteractions, alwaysStaticItems: true, selectText: presentation.chat.selectText(isIncoming, isBubbled))
                if let selected { caption?.selectedRange = selected }
            }
            layoutWidth = width
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }

    var markupOrigin: CGPoint {
        if listChrome != nil {
            return CGPoint(x: geometry.media.minX, y: max(geometry.media.maxY, geometry.caption?.maxY ?? 0) + ChatHistoryMetrics.defaultContentInnerInset)
        }
        var bottom = geometry.bubble.maxY
        if let reactions = geometry.reactions, reactions.minY >= geometry.bubble.maxY - 1 { bottom = max(bottom, reactions.maxY) }
        return CGPoint(x: geometry.bubble.minX + (isIncoming ? ChatCompactRowGeometry.additionInset : 0), y: bottom + ChatCompactChrome.markupInset)
    }

    func activate(_ anchor: String) -> Bool {
        ChatCompactChrome.activateMarkup(anchor, markup: markup, message: parent, interaction: chatInteraction) ?? false
    }

    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? { nil }

    var statusMarks: [ChatLoomTextBubble.Check] {
        [(stateIcon, geometry.state), (readIcon, geometry.read)].compactMap { icon, rect in
            guard let icon, let rect else { return nil }
            return ChatLoomTextBubble.Check(image: icon, frame: rect.offsetBy(dx: listStampShift, dy: 0))
        }
    }

    var delivery: ChatCompactChrome.Delivery? {
        guard isBubbled else { return nil }
        let clock = captionLayout == nil ? (presentation.icons.chatSendingOverlayFrame, presentation.icons.chatSendingOverlayHour, presentation.icons.chatSendingOverlayMin)
            : ChatLoomDrawnRowChrome.clockIcons(presentation, bubbled: true, incoming: isIncoming)
        return ChatCompactChrome.Delivery.make(sending: geometry.sending, failed: geometry.failed, clock: clock, presentation: presentation)
    }

    var bubbleMask: (CGImage, NSEdgeInsets) {
        messageBubbleMaskImage(incoming: isIncoming, neighbors: neighbors)
    }

    var backdrop: ChatLoomBubbleBackdrop? {
        guard hasBubble else { return nil }
        let (mask, insets) = bubbleMask
        return ChatLoomBubbleBackdrop.make(mask: mask, insets: insets, frame: geometry.bubble, incoming: isIncoming, presentation: presentation)
    }

    var pill: ChatLoomVisualBubble.Pill? {
        guard isBubbled, captionLayout == nil || (widgetContent != nil && Self.invertsMedia(captionMessage)) else { return nil }
        let blur = !context.isLite(.blur)
        return .init(frame: geometry.stamp, blur: blur, color: blur ? presentation.blurServiceColor : presentation.chatServiceItemColor)
    }

    var visualLayout: ChatHistoryVisualLayout? {
        var layout = ChatHistoryVisualLayout(cells: visualCells, geometry: geometry, backdrop: backdrop, date: date,
                                             marks: statusMarks, pill: pill, caption: caption, captionMessageId: captionMessage?.id,
                                             chrome: listChrome?.drawing(row: self, header: listHeader, stamp: geometry.stamp.offsetBy(dx: listStampShift, dy: 0)),
                                             author: listHeader)
        layout.paid = paidLayout
        layout.captionLayout = captionLayout
        if let visibilityBadge, let frame = geometry.visibilityBadgeFrame {
            var chrome = layout.chrome ?? drawnMediaChrome
            visibilityBadge.add(frame: frame, to: &chrome)
            layout.chrome = chrome
        }
        return layout
    }

    var paidLayout: ChatHistoryVisualLayout.Paid? {
        guard paid != nil else { return nil }
        let previews = paidItems.compactMap { item -> ChatPaidMediaItem.Preview? in
            if case let .preview(preview) = item { return preview }
            return nil
        }
        return .init(previews: previews, unlock: paidUnlock, badge: paidBadge)
    }

    var paidItems: [ChatPaidMediaItem] {
        guard let paid else { return [] }
        let upside = forwardHeader != nil || compactReply != nil || visibilityBadge != nil
        let bubble = hasBubble ? messageBubbleCorners(incoming: isIncoming, neighbors: neighbors, inset: ChatCompactMediaGeometry.cornerInset) : nil
        if let paidGroup {
            return (0 ..< min(paidGroup.count, paid.extendedMedia.count)).map { index in
                var position = paidGroup.position(at: index)
                if hasBubble {
                    if captionLayout != nil { position.remove(.bottom) }
                    if upside { position.remove(.top) }
                }
                return makePaidPreviewItem(media: paid.extendedMedia[index], rect: paidGroup.frame(at: index), position: position, bubble: bubble)
            }
        }
        var position: LayoutPositionFlags = []
        if captionLayout == nil { position.formUnion([.bottom, .left, .right]) }
        if !upside { position.formUnion([.top, .left, .right]) }
        return [makePaidPreviewItem(media: paid.extendedMedia[0], rect: geometry.media.size.bounds, position: position, bubble: bubble)]
    }

    var paidPreviewImage: TelegramMediaImage? {
        if case let .preview(preview)? = paidItems.first { return preview.image }
        return nil
    }

    func buyPaid(image: TelegramMediaImage) {
        guard let paid else { return }
        ChatPaidMedia.buy(paid, messageId: parent.id, image: image, payment: payment, interaction: chatInteraction)
    }

    var visualCells: [ChatHistoryVisualLayout.Cell] {
        guard widgetContent == nil else { return [] }
        guard paid == nil else {
            let parameters = paidParameters
            return paidItems.enumerated().compactMap { index, item in
                guard case let .full(full) = item, parameters.indices.contains(index) else { return nil }
                return .init(message: parent, media: full.media, frame: full.rect.offsetBy(dx: geometry.media.minX, dy: geometry.media.minY),
                             position: full.position, parameters: parameters[index])
            }
        }
        return messages.indices.map(visualCell)
    }

    private(set) lazy var paidParameters: [ChatMediaGalleryParameters] = {
        guard let paid, !Self.isPreview(paid) else { return [] }
        let context = self.context
        let interaction = chatInteraction
        let message = parent
        let medias = paid.extendedMedia.compactMap { value -> Media? in
            if case let .full(media) = value { return media }
            return nil
        }
        let automaticDownload = entry.additionalData.automaticDownload.settings
        return paid.extendedMedia.indices.map { index in
            let parameters = ChatMediaGalleryParameters(showMedia: { [weak self] message in
                guard let self else { return }
                showGalleryMedia(context: context, medias: medias, parent: message, firstIndex: index, firstStableId: ChatHistoryEntryId.mediaId(index, message),
                                 self.interactionDelegate, self.paidParameters[index])
            }, showMessage: { [weak interaction] message in
                interaction?.focusMessageId(nil, .init(messageId: message.id, string: nil), .CenterEmpty)
            }, isWebpage: false, presentation: .make(for: message, account: context.account, renderType: renderType, theme: presentation),
               media: message.anyMedia!, automaticDownload: automaticDownload.isDownloable(message), autoplayMedia: entry.autoplayMedia, isRevealed: entry.isRevealed)
            parameters.automaticDownloadFunc = { message in
                automaticDownload.isDownloable(message, index: index)
            }
            parameters.isProtected = true
            parameters.revealMedia = { [weak interaction] message in interaction?.revealMedia(message) }
            parameters.cancelOperation = { message, media in
                if let media = media as? TelegramMediaFile {
                    messageMediaFileCancelInteractiveFetch(context: context, messageId: message.id, file: media)
                } else if let media = media as? TelegramMediaImage {
                    chatMessagePhotoCancelInteractiveFetch(account: context.account, photo: media)
                }
            }
            parameters.chatLocationInput = interaction.chatLocationInput
            parameters.chatMode = interaction.mode
            if hasBubble {
                parameters.bubbleCorners = { [neighbors, isIncoming] in
                    messageBubbleCorners(incoming: isIncoming, neighbors: neighbors, inset: ChatCompactMediaGeometry.cornerInset)
                }
            }
            return parameters
        }
    }()

    func visualCell(_ index: Int) -> ChatHistoryVisualLayout.Cell {
        let message = messages[index]
        let cell = grid?.cells[index]
        return .init(message: message, media: Self.visualMedia(message) ?? message.media[0],
                     frame: cell?.layoutFrame.offsetBy(dx: geometry.media.minX, dy: geometry.media.minY) ?? geometry.media,
                     position: mediaPosition(cell?.positionFlags), parameters: cellParameters[index])
    }

    var widgetCorners: ImageCorners {
        let bubble = hasBubble ? messageBubbleCorners(incoming: isIncoming, neighbors: neighbors, inset: ChatCompactMediaGeometry.cornerInset) : nil
        return .chatMedia(mediaPosition(nil), bubble: bubble, inner: .cornerRadius)
    }

    private func mediaPosition(_ cell: LayoutPositionFlags?) -> LayoutPositionFlags {
        let inverted = captionLayout != nil && Self.invertsMedia(captionMessage)
        let position = cell ?? (captionLayout == nil ? ChatCompactMediaGeometry.position : inverted ? [.bottom, .left, .right] : [.top, .left, .right])
        var flags = ChatLoomVisualBubble.cellFlags(position, isBubbled: true, hasBubble: hasBubble, hasCaption: captionLayout != nil,
                                                   hasComments: comments != nil, invertMedia: inverted, hasUpsideSomething: forwardHeader != nil || visibilityBadge != nil)
        if compactReply != nil { flags = captionLayout == nil ? [.bottom, .left, .right] : [] }
        return isBubbled ? flags : []
    }

    private(set) lazy var cellParameters: [ChatMediaGalleryParameters] = messages.enumerated().map { index, message in
        let media = ChatCompactMediaItem.visualMedia(message) ?? message.media[0]
        let parameters = ChatMediaGalleryParameters(showMedia: { [weak self] _ in
            self?.openMedia(at: index)
        }, showMessage: { [weak chatInteraction] message in
            chatInteraction?.focusMessageId(nil, .init(messageId: message.id, string: nil), .CenterEmpty)
        }, isWebpage: false, presentation: .make(for: message, account: context.account, renderType: renderType, theme: presentation),
           media: media, automaticDownload: entry.additionalData.automaticDownload.settings.isDownloable(message),
           autoplayMedia: entry.autoplayMedia, isRevealed: entry.isRevealed)
        parameters.feedInteraction = chatInteraction
        parameters.chatLocationInput = chatInteraction.chatLocationInput
        parameters.chatMode = chatInteraction.mode
        parameters.isProtected = message.containsSecretMedia || message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData)
        if hasBubble {
            parameters.bubbleCorners = { [neighbors, isIncoming] in
                messageBubbleCorners(incoming: isIncoming, neighbors: neighbors, inset: ChatCompactMediaGeometry.cornerInset)
            }
        }
        parameters.getUpdatingMediaProgress = { [weak self] _ in
            if let updating = self?.entry.additionalData.updatingMedia, case .update = updating.media {
                return .single(updating.progress)
            }
            return .single(nil)
        }
        parameters.cancelOperation = { [weak self] message, media in
            guard let self else { return }
            if self.entry.additionalData.updatingMedia != nil {
                context.account.pendingUpdateMessageManager.cancel(messageId: message.id)
            } else if let image = media as? TelegramMediaImage {
                chatMessagePhotoCancelInteractiveFetch(account: context.account, photo: image)
            } else if let file = media as? TelegramMediaFile {
                messageMediaFileCancelInteractiveFetch(context: context, messageId: message.id, file: file)
            }
        }
        parameters.revealMedia = { [weak chatInteraction] message in chatInteraction?.revealMedia(message) }
        let playbackTime = message.attributes.compactMap {
            ($0 as? DerivedDataMessageAttribute)?.data["mps"]?.get(MediaPlaybackStoredState.self)?.timestamp
        }.last
        parameters.set_timeCodeInitializer(playbackTime.map { Double(Int32($0)) })
        return parameters
    }

    func openMedia(at index: Int = 0) {
        let message = messages[index]
        if let story = message.media.first as? TelegramMediaStory {
            chatInteraction.openStory(message.id, story.storyId)
            return
        }
        let location = chatInteraction.chatLocation
        let threadPeerId = messages.count == 1 ? location.peerId : location.threadMsgId?.peerId
        let type: ChatGalleryAppearType = chatInteraction.mode.isThreadMode && threadPeerId == message.id.peerId ? .messages(messages) : message.containsSecretMedia ? .secret : .history
        showChatGallery(context: context, message: message, interactionDelegate, cellParameters[index], type: type,
                        chatMode: chatInteraction.mode, chatLocation: location, contextHolder: chatInteraction.contextHolder(),
                        cachedPeerData: chatInteraction.presentation.cachedData, analyticsContext: chatInteraction.captureAnalyticsContext())
    }

    func toggleSelect() {
        select(at: nil, selected: nil)
    }

    func select(at point: CGPoint?, selected: Bool?) {
        let targets = point.flatMap(message(at:)).map { [$0] } ?? messages
        chatInteraction.withToggledSelectedMessage { current in
            let selected = selected ?? !targets.allSatisfy { current.isSelectedMessageId($0.id) }
            return targets.reduce(current) { current, message in
                current.isSelectedMessageId(message.id) == selected ? current : current.withToggledSelectedMessage(message.id)
            }
        }
    }

    func message(at point: CGPoint) -> Message? {
        visualCells.first { $0.frame.contains(point) }?.message
    }

    static func albumMenuTarget(at point: CGPoint, tileFrames: [CGRect], captionIndex: Int?) -> (index: Int, useGroupIfNeeded: Bool) {
        if let index = tileFrames.firstIndex(where: { NSPointInRect(point, $0.insetBy(dx: -20, dy: 0)) }) {
            return (index, false)
        }
        return (captionIndex ?? 0, true)
    }

    private var captionMenuText: ChatDrawnSelectableText? { caption as ChatDrawnSelectableText? ?? captionLayout?.menuText }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        let target: (message: Message, useGroupIfNeeded: Bool)
        if let grid {
            let point = CGPoint(x: location.x - geometry.media.minX, y: location.y - geometry.media.minY)
            let captionIndex = captionMessage.flatMap { caption in messages.firstIndex(where: { $0.id == caption.id }) }
            let selection = Self.albumMenuTarget(at: point, tileFrames: grid.cells.map(\.layoutFrame), captionIndex: captionIndex)
            target = (messages[selection.index], selection.useGroupIfNeeded)
        } else {
            let message = geometry.caption?.contains(location) == true ? captionMessage : message(at: location)
            target = (message ?? parent, message == nil)
        }
        let text = target.message.id == captionMessage?.id ? captionMenuText : nil
        return chatMenuItems(for: target.message, entry: entry, textLayout: (text, nil), chatInteraction: chatInteraction, useGroupIfNeeded: target.useGroupIfNeeded)
    }

    override var menuAdditionView: Signal<Window?, NoError> { historyRowActions.menuAdditionView() }
    override var menuSideView: Signal<Window?, NoError> { historyRowActions.menuSideView() }

    private var accessibility: ChatMessageAccessibility {
        let status: ChatMessageAccessibility.Status
        if isIncoming {
            status = .none
        } else if isFailed {
            status = .failed
        } else if sending {
            status = .sending
        } else {
            let played = parent.attributes.compactMap { ($0 as? ConsumableContentMessageAttribute)?.consumed }.first
            let kind = ChatMessageAccessibility.kind(for: parent)
            status = .sent(read: isRead, played: ChatMessageAccessibility.isConsumable(kind) ? (played ?? false) : nil)
        }
        let selected = chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(parent.id) }
        let date = parent.timestamp == scheduleWhenOnlineTimestamp ? L.chat.dateScheduledUntilOnline
            : ChatMessageAccessibility.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(parent.timestamp)))
        return .init(kind: ChatMessageAccessibility.kind(for: parent), isIncoming: isIncoming, authorName: parent.author?.displayTitle,
                     announceAuthor: listChrome?.showsAvatar == true, caption: captionMessage?.text, date: date, status: status, forward: ChatCompactForward.accessibility(parent, accountPeerId: context.peerId), isSelected: selected)
    }

    override var accessibilityLabel: String? { accessibility.label }
    override var accessibilityValue: String? {
        ([accessibility.value] + [visibilityTitle].compactMap { $0 }).joined(separator: "\n")
    }

    var isSelectedMessage: Bool { messages.allSatisfy { chatInteraction.presentation.isSelectedMessageId($0.id) } }

    override var accessibilityIsSelected: Bool { isSelectedMessage }

    override func accessibilityPerformPress() -> Bool {
        if chatInteraction.presentation.selectionState != nil {
            guard isSelectable else { return false }
            toggleSelect()
            return true
        }
        return super.accessibilityPerformPress()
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
