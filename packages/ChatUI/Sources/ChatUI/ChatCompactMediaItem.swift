import Cocoa
import ChatHistoryModel
import ChatModeTypes
import InputTextView
import LoomUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomAppKit; import FoundationUtils; import Colors
import InputView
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
    private let paidPresentation: ChatPaidMedia.Presentation?
    private let payment = ChatPaidMediaPurchase()
    private(set) var caption: ChatHostSelectableText?
    private(set) var forwardHeader: ChatCompactForward.Header?
    let compactReply: ChatCompactReply?
    private(set) var grid: ChatAlbumGrid?
    private let captionString: ChatCompactCaption.Text?
    private let captionDecorations: ChatCompactTextLayout.Decorations?
    private let captionRich: ChatCompactCaption.Rich?
    private(set) var captionLayout: ChatCompactCaption.Layout?
    private let captionInteractions: TextViewInteractions

    private final class TimecodeSink {
        var handler: ((Double?) -> Void)?
    }
    private struct MeasuredLayoutCache {
        var block: CGFloat
        var gridWidth: CGFloat
        var mediaSize: CGSize
        var chromeInsets: ChatCompactCardGeometry.Chrome
        var markupWidth: CGFloat?
        var markupScale: CGFloat
    }
    private let invertsCaption: Bool
    private var layoutWidth: CGFloat = 0
    private var measuredLayoutCache: MeasuredLayoutCache?
    let date: ChatHostSelectableText
    let listChrome: ChatCompactChrome.List?
    private(set) var listHeader: ChatCompactChrome.List.Header?
    private let isRead: Bool
    private let visibilityTitle: String?
    private var visibilityBadge: ChatCompactVisibilityBadge.Layout?
    let sending: Bool
    let isFailed: Bool
    private let stateIcon: CGImage?
    let statusLook: ChatHistoryStatus.Look
    private let readIcon: CGImage?
    private let neighbors: MessageBubbleImageNeighbors
    private(set) var geometry: ChatCompactMediaGeometry
    var leading: Bool { geometry.leading ?? isIncoming }
    private(set) var markup: ChatCompactChrome.Markup?
    let reactionsLayout: ChatReactionsLayout?
    let comments: ChatCompactChrome.Comments?
    private let markupSource: ChatCompactChrome.MarkupSource?
    var commentsBorder: Bool { captionMessage != nil }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    static let preparation = DispatchQueue(label: "ChatCompactMedia", qos: .userInitiated)

    var lastMessage: Message? { messages.last }
    var hasBubble: Bool { geometry.hasBubble }
    let mediaChrome: ChatCompactChrome.Layout?
    var chromeHeaderLeading: CGFloat { ChatCompactMediaGeometry.headerLeading(hasBubble: hasBubble) }
    var isSharable: Bool { listChrome.map { $0.share } ?? (mediaChrome?.channel?.share == true || mediaChrome?.forwardShare == true || mediaChrome?.botShare == true) }
    var chromeStampLeading: CGFloat { captionMessage == nil || (widgetContent != nil && Self.invertsMedia(captionMessage)) ? 4 : 0 }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != parent.id && !Namespaces.Message.allEphemeral.contains(parent.id.namespace) }
    override var height: CGFloat { geometry.height + bubbleGapDelta }
    override var backdorColor: NSColor { .clear }
    var fullDate: String {
        ChatMessageFullDate(parent, timeDifference: context.timeDifference, untilOnline: .replacesText,
                            signature: (listChrome?.channel ?? mediaChrome?.channel)?.signatureName,
                            editDate: (listChrome?.edit ?? mediaChrome?.edit)?.date).text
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

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactMediaItem? {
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
                  ChatCompactRowHelpers.mediaEligible(message, data: data, interaction: interaction, allowsPrivateContent: true) else { return nil }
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
        media.isInteractiveMedia && ChatLoomVisualBubble.supports(media) && ChatLayoutUtils.contentKind(for: media) == .interactive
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
        paidPresentation = paid.flatMap { ChatPaidMedia.presentation(parent, media: $0, preview: Self.isPreview($0)) }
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
                                                     chat: list?.chat ?? ChatCompactChrome.chat(parent, interaction: interaction)) else { return nil }
        self.comments = comments
        let overlay = captionMessage == nil || Self.invertsMedia(captionMessage)
        guard let look = ChatHistoryStatus.look(.init(incoming: incoming, overlay: overlay, media: true), presentation: presentation) else { return nil }
        self.statusLook = look
        self.markupSource = ChatCompactChrome.markupSource(parent, entry: first, presentation: presentation, isIncoming: incoming).source
        var chrome: ChatCompactChrome.Layout?
        if bubbled {
            guard var layout = ChatCompactChrome.layout(parent, itemType: type, interaction: interaction, presentation: presentation,
                                                        isIncoming: incoming, showsAuthor: false, overlay: overlay, interactiveMedia: true) else { return nil }
            layout.forward = ChatCompactForward.source(parent, entry: first, interaction: interaction, presentation: presentation, incoming: incoming)
                guard parent.forwardInfo == nil || layout.forward != nil else { return nil }
            layout.forwardShare = ChatCompactForward.canShare(parent, incoming: incoming, interaction: interaction)
            layout.forwardHasTrailingInset = ChatCompactForward.hasTrailingInset(first)
            layout.pin = ChatCompactRowHelpers.pin(messages, look: look)
            layout.botShare = layout.channel == nil && !layout.forwardShare && ChatCompactChrome.mediaShares(parent, interaction: interaction, isIncoming: incoming, single: messages.count == 1)
            layout.monoforumInset = ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: incoming, isList: false)
            layout.markup = self.markupSource
            chrome = layout
        }
        let processing = parent.pendingProcessingAttribute
        let time = Date(timeIntervalSince1970: TimeInterval(processing?.approximateCompletionTime ?? parent.timestamp) - context.timeDifference)
        guard chrome?.attachEdit(messages, interaction: interaction, look: look) != false else { return nil }
        if chrome != nil {
            guard let stars = ChatCompactChrome.paid(parent, presentation: presentation, isIncoming: incoming, lead: chrome?.insets.rightLead ?? 0,
                                                     count: messages.count, overlay: overlay, interactiveMedia: true) else { return nil }
            chrome?.paid = stars
        }
        self.mediaChrome = chrome
        let dateText = processing == nil ? ChatCompactChrome.stampTime(parent, group: messages, interaction: interaction, date: time) : DateSelectorUtil.chatDateFormatter.string(from: time)
        let string = ChatTextSpans(processing == nil ? dateText : L.chat.videoProccessingMessageTime(dateText), color: look.ink, font: look.font)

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
            guard let stamp = ChatHostSelectableText(string, width: .greatestFiniteMagnitude, alignment: .leading, mode: .singleLine, alwaysStaticItems: true) else { return nil }
            date = stamp
        }
        let stampMarks = ChatHistoryStatus.receipts(incoming: incoming, sending: delivery.sending, failed: delivery.failed,
                                                         log: interaction.isLogInteraction, read: self.isRead)
        let hasState = stampMarks?.sent == true
        let hasRead = stampMarks?.read == true
        let stateIcon = bubbled ? (hasState ? look.icon("stateIcon") : nil) : list?.state
        let readIcon = bubbled ? (hasRead ? look.icon("readIcon") : nil) : list?.read
        self.stateIcon = stateIcon
        self.readIcon = readIcon
        let failedSize = delivery.failed ? look.icon("failedIcon")?.backingSize : nil
        let merged = type.mergedSides
        neighbors = ChatCompactChrome.neighbors(parent, interaction: interaction, mergedAbove: merged.above, mergedBelow: merged.below, side: false)
        let timecodeSink = TimecodeSink()
        let captionString = captionMessage.map {
            ChatCompactCaption.text($0, entry: captionEntry, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: bubbled,
                                      video: messages.count == 1 ? media as? TelegramMediaFile : nil, timecode: { timecodeSink.handler?($0) })
        }
        self.captionString = captionString
        let captionInteractions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor()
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
                                                    canApply: { [weak interaction] in
            guard let interaction else { return false }
            return reactionsMessage.peers[reactionsMessage.id.peerId] != nil && !interaction.isPeerSavedMessages && reactionsMessage.adAttribute == nil && !ChatMessageEligibility.isUnsupported(reactionsMessage)
        })
        self.reactionsLayout = reactions
        let prepared = Self.measure(width: size.width, messages: messages, caption: captionString, decorations: captionDecorations, rich: captionRich, incoming: incoming, scale: presentation.scaleFactor,
                                    date: date.layoutSize, state: stateIcon?.backingSize, read: readIcon?.backingSize, sending: delivery.sending,
                                    failed: failedSize, reply: reply, chrome: chrome, list: list, reactions: reactions, paidGroup: paidGroup, comments: comments,
                                    listMarkup: list == nil ? 0 : self.markupSource.map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0,
                                    visibilityTitle: visibilityTitle, widget: widget)
        guard captionString == nil || prepared.caption != nil else { return nil }
        forwardHeader = prepared.forward
        geometry = prepared.geometry
        visibilityBadge = prepared.visibilityBadge
        listHeader = prepared.header
        grid = prepared.grid
        captionLayout = prepared.caption
        let mayItems = captionMessage.map { !$0.containsSecretMedia && !$0.isCopyProtected(cachedData: interaction.presentation.cachedData) } ?? false
        caption = prepared.caption?.selectable(interactions: captionInteractions, mayItems: mayItems,
                                               selectText: presentation.chat.bubble(incoming, bubbled).selectText)
        let initialScale = System.backingScale
        let initialMarkupWidth: CGFloat? = self.markupSource != nil ? (list == nil ? prepared.geometry.bubble.width - ChatCompactRowGeometry.additionInset : prepared.geometry.media.width) : nil
        self.invertsCaption = captionString != nil && messages.contains(where: { Self.invertsMedia($0) })
        self.markup = self.markupSource.flatMap { ChatCompactChrome.markup($0, width: initialMarkupWidth ?? 0, scale: initialScale) }
        if widget == nil {
            let initialBlock = max(1, list?.blockWidth(size.width) ?? ChatCompactCardGeometry.blockWidth(rowWidth: size.width, chrome: chrome?.insets ?? .none))
            let initialGridWidth = Self.albumLayout(block: initialBlock, count: messages.count, list: list != nil, caption: captionString != nil, forward: chrome?.forward != nil, comments: comments != nil)["width"]?.asFiniteDouble ?? 0
            let initialChromeInsets = chrome?.insets(forward: prepared.forward) ?? .none
            self.measuredLayoutCache = MeasuredLayoutCache(block: initialBlock, gridWidth: initialGridWidth, mediaSize: prepared.geometry.media.size, chromeInsets: initialChromeInsets, markupWidth: initialMarkupWidth, markupScale: initialScale)
        }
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
        captionInteractions.copyToClipboard = { Platform.current.pasteboard.copy($0) }
    }

    private static func albumLayout(block: CGFloat, count: Int, list: Bool, caption: Bool, forward: Bool, comments: Bool) -> LoomRecord {
        ChatHistoryStatus.plan("mediaGrid", [
            "m": ChatHistoryMetrics.current.mediaLayout, "block": .double(block), "count": .int(count), "list": .bool(list),
            "caption": .bool(caption), "forward": .bool(forward), "comments": .bool(comments)
        ]) ?? LoomRecord()
    }

    private static func measure(width: CGFloat, messages: [Message], caption: ChatCompactCaption.Text?, decorations: ChatCompactTextLayout.Decorations?, rich: ChatCompactCaption.Rich?, incoming: Bool, scale: CGFloat,
                                date: CGSize, state: CGSize?, read: CGSize?, sending: Bool, failed: CGSize?, reply: ChatCompactReply?, chrome: ChatCompactChrome.Layout?, list: ChatCompactChrome.List?, reactions: ChatReactionsLayout?, paidGroup: GroupedLayout?, comments: ChatCompactChrome.Comments?, listMarkup: CGFloat = 0,
                                visibilityTitle: String?, widget: ChatCompactWidgetContent?)
        -> (geometry: ChatCompactMediaGeometry, grid: ChatAlbumGrid?, caption: ChatCompactCaption.Layout?, forward: ChatCompactForward.Header?, header: ChatCompactChrome.List.Header?, visibilityBadge: ChatCompactVisibilityBadge.Layout?) {
        let invert = caption != nil && messages.contains(where: { Self.invertsMedia($0) })
        let block = max(1, list?.blockWidth(width) ?? ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome?.insets ?? .none))
        let album = albumLayout(block: block, count: messages.count, list: list != nil, caption: caption != nil, forward: chrome?.forward != nil, comments: comments != nil)
        let hasBubble = album["bubble"]?.isTruthy == true
        let spacing = album["spacing"]?.asFiniteDouble ?? 0
        let bounds = CGSize(width: album["width"]?.asFiniteDouble ?? 0, height: album["height"]?.asFiniteDouble ?? 0)
        let grid = messages.count > 1 ? ChatAlbumGrid(sizes: messages.map { ChatLayoutUtils.contentSize(for: visualMedia($0) ?? $0.media[0], with: 320) },
                                                      maxSize: bounds, spacing: spacing, scale: scale) : nil
        func content(_ captionWidth: CGFloat? = nil) -> CGSize {
            ChatLayoutUtils.contentSize(for: visualMedia(messages[0]) ?? messages[0].media[0], with: block, hasText: caption != nil, groupedLayout: paidGroup, spacing: spacing, bubble: hasBubble, captionWidth: captionWidth)
        }
        var size = widget?.size(availableWidth: block) ?? grid?.size ?? content()
        let widths = ChatHistoryStatus.plan("mediaWidths", [
            "m": ChatHistoryMetrics.current.mediaLayout, "block": .double(block), "width": .double(size.width),
            "list": .bool(list != nil), "grid": .bool(grid != nil), "caption": .bool(caption != nil)
        ])
        let forward = ChatCompactForward.measure(chrome?.forward, blockWidth: widths?["forward"]?.asFiniteDouble ?? 0)
        let text = caption.flatMap { ChatCompactCaption.layout($0, width: widths?["caption"]?.asFiniteDouble ?? 0, decorations: decorations, rich: rich, fallbackPlain: true) }
        let visibilityBadge = visibilityTitle.map { ChatCompactVisibilityBadge.Layout(title: $0, incoming: incoming, maxWidth: widths?["badge"]?.asFiniteDouble ?? 0) }
        reactions?.measure(for: widths?["reactions"]?.asFiniteDouble ?? 0)
        if let list {
            widget?.setTimestamp(.zero, overlays: false)
            let header = list.header(width: block)
            return (.init(list: list, width: width, size: size, header: header, captionSize: text?.size, commentsHeight: (comments == nil ? 0 : ChatCompactChrome.Comments.height) + listMarkup, invert: invert, visibilityBadge: visibilityBadge?.size, reactions: reactions?.size), grid, text, list.forwardHeader, header, visibilityBadge)
        }
        if let text, album["fitCaption"]?.isTruthy == true, paidGroup == nil, widget == nil, chrome?.header == nil, chrome?.markup == nil, visibilityBadge == nil {
            size = content(max(text.size.width, reactions?.size.width ?? 0))
        }
        let geometry = ChatCompactMediaGeometry(width: width, size: size, incoming: incoming, hasBubble: hasBubble, blockWidth: block,
                                                date: date, state: state, read: read, sending: sending, failed: failed, caption: text, reply: reply, chrome: chrome?.insets(forward: forward) ?? .none, reactions: reactions?.size, reactionsInside: caption != nil, invert: invert,
                                                comments: comments.map { CGSize(width: $0.width, height: ChatCompactChrome.Comments.height) }, visibilityBadge: visibilityBadge?.size,
                                                overlayOnLeft: widget?.rightToLeft == true)
        widget?.setTimestamp(geometry.stamp.size, overlays: geometry.overlaysTime)
        return (geometry, grid, text, forward, nil, visibilityBadge)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let widget = widgetContent
        let widgetHeightChanged = widget.map { abs($0.size(availableWidth: geometry.media.width).height - geometry.media.height) > 0.5 } ?? false
        if width != layoutWidth || widgetHeightChanged {
            if widget == nil, var cache = measuredLayoutCache {
                let block = max(1, listChrome?.blockWidth(width) ?? ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: mediaChrome?.insets ?? .none))
                let album = Self.albumLayout(block: block, count: messages.count, list: listChrome != nil, caption: captionString != nil, forward: mediaChrome?.forward != nil, comments: comments != nil)
                let gridWidth = album["width"]?.asFiniteDouble ?? 0
                if let list = listChrome {
                    if block == cache.block {
                        let listMarkup = markupSource.map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0
                        geometry = ChatCompactMediaGeometry(list: list, width: width, size: cache.mediaSize, header: listHeader, captionSize: captionLayout?.size,
                                                            commentsHeight: (comments == nil ? 0 : ChatCompactChrome.Comments.height) + listMarkup, invert: invertsCaption,
                                                            visibilityBadge: visibilityBadge?.size, reactions: reactionsLayout?.size)
                        refreshMarkup(width: geometry.media.width, cache: &cache)
                        measuredLayoutCache = cache
                        layoutWidth = width
                        return super.makeSize(width, oldWidth: oldWidth)
                    }
                } else {
                    let canReuseMedia: Bool
                    if messages.count > 1 {
                        canReuseMedia = gridWidth == cache.gridWidth
                    } else if paidGroup == nil {
                        if block == cache.block {
                            canReuseMedia = true
                        } else {
                            let newSize = ChatLayoutUtils.contentSize(for: Self.visualMedia(messages[0]) ?? messages[0].media[0], with: block, hasText: captionString != nil, groupedLayout: nil, spacing: album["spacing"]?.asFiniteDouble ?? 0, bubble: hasBubble)
                            canReuseMedia = newSize == cache.mediaSize
                        }
                    } else {
                        canReuseMedia = block == cache.block
                    }
                    if canReuseMedia {
                        geometry = ChatCompactMediaGeometry(width: width, size: cache.mediaSize, incoming: isIncoming, hasBubble: hasBubble, blockWidth: block,
                                                            date: date.layoutSize, state: stateIcon?.backingSize, read: readIcon?.backingSize, sending: sending,
                                                            failed: isFailed ? statusLook.icon("failedIcon")?.backingSize : nil, caption: captionLayout, reply: compactReply,
                                                            chrome: cache.chromeInsets, reactions: reactionsLayout?.size,
                                                            reactionsInside: captionString != nil, invert: invertsCaption,
                                                            comments: comments.map { CGSize(width: $0.width, height: ChatCompactChrome.Comments.height) },
                                                            visibilityBadge: visibilityBadge?.size, overlayOnLeft: false)
                        refreshMarkup(width: geometry.bubble.width - ChatCompactRowGeometry.additionInset, cache: &cache)
                        cache.block = block
                        cache.gridWidth = gridWidth
                        measuredLayoutCache = cache
                        layoutWidth = width
                        return super.makeSize(width, oldWidth: oldWidth)
                    }
                }
            }
            let prepared = Self.prepare {
                Self.measure(width: width, messages: self.messages, caption: self.captionString, decorations: self.captionDecorations, rich: self.captionRich, incoming: self.isIncoming, scale: self.presentation.scaleFactor,
                             date: self.date.layoutSize, state: self.stateIcon?.backingSize, read: self.readIcon?.backingSize,
                             sending: self.sending, failed: self.isFailed ? self.statusLook.icon("failedIcon")?.backingSize : nil,
                             reply: self.compactReply, chrome: self.mediaChrome, list: self.listChrome, reactions: self.reactionsLayout, paidGroup: self.paidGroup, comments: self.comments,
                             listMarkup: self.listChrome == nil ? 0 : self.markupSource.map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0,
                             visibilityTitle: self.visibilityTitle, widget: widget)
            }
            forwardHeader = prepared.forward
            geometry = prepared.geometry
            visibilityBadge = prepared.visibilityBadge
            listHeader = prepared.header
            grid = prepared.grid
            prepared.caption?.preserveFoldedSelection(from: captionLayout)
            captionLayout = prepared.caption
            let scale = System.backingScale
            let markupWidth: CGFloat? = markupSource != nil ? (listChrome == nil ? geometry.bubble.width - ChatCompactRowGeometry.additionInset : geometry.media.width) : nil
            markup = markupSource.flatMap { ChatCompactChrome.markup($0, width: markupWidth ?? 0, scale: scale) }
            let mayItems = captionMessage.map { !$0.containsSecretMedia && !$0.isCopyProtected(cachedData: chatInteraction.presentation.cachedData) } ?? false
            caption = prepared.caption?.selectable(interactions: captionInteractions, mayItems: mayItems,
                                                   selectText: presentation.chat.bubble(isIncoming, isBubbled).selectText, replacing: caption)
            if widget == nil {
                let block = max(1, listChrome?.blockWidth(width) ?? ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: mediaChrome?.insets ?? .none))
                let album = Self.albumLayout(block: block, count: messages.count, list: listChrome != nil, caption: captionString != nil, forward: mediaChrome?.forward != nil, comments: comments != nil)
                let gridWidth = album["width"]?.asFiniteDouble ?? 0
                let chromeInsets = mediaChrome?.insets(forward: forwardHeader) ?? .none
                measuredLayoutCache = MeasuredLayoutCache(block: block, gridWidth: gridWidth, mediaSize: geometry.media.size, chromeInsets: chromeInsets, markupWidth: markupWidth, markupScale: scale)
            } else {
                measuredLayoutCache = nil
            }
            layoutWidth = width
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    private func refreshMarkup(width: CGFloat, cache: inout MeasuredLayoutCache) {
        guard let markupSource else {
            markup = nil
            return
        }
        let scale = System.backingScale
        guard markup == nil || cache.markupWidth != width || cache.markupScale != scale else { return }
        markup = ChatCompactChrome.markup(markupSource, width: width, scale: scale)
        cache.markupWidth = width
        cache.markupScale = scale
    }

    var markupOrigin: CGPoint {
        if listChrome != nil {
            return CGPoint(x: geometry.media.minX, y: max(geometry.media.maxY, geometry.caption?.maxY ?? 0) + ChatHistoryMetrics.defaultContentInnerInset)
        }
        var bottom = geometry.bubble.maxY
        if let reactions = geometry.reactions, reactions.minY >= geometry.bubble.maxY - 1 { bottom = max(bottom, reactions.maxY) }
        return CGPoint(x: geometry.bubble.minX + (leading ? ChatCompactRowGeometry.additionInset : 0), y: bottom + ChatCompactChrome.markupInset)
    }

    func activate(_ anchor: String) -> Bool {
        ChatCompactChrome.activateMarkup(anchor, markup: markup, message: parent, interaction: chatInteraction) ?? false
    }

    var statusMarks: [ChatLoomTextBubble.Check] {
        [(stateIcon, geometry.state), (readIcon, geometry.read)].compactMap { icon, rect in
            guard let icon, let rect else { return nil }
            return ChatLoomTextBubble.Check(image: icon, frame: rect.offsetBy(dx: listStampShift, dy: 0))
        }
    }

    var bubbleMask: (CGImage, NSEdgeInsets) {
        messageBubbleMaskImage(incoming: leading, neighbors: neighbors)
    }

    var backdrop: ChatLoomBubbleBackdrop? {
        guard hasBubble else { return nil }
        let (mask, insets) = bubbleMask
        return ChatLoomBubbleBackdrop.make(mask: mask, insets: insets, frame: geometry.bubble, incoming: isIncoming, presentation: presentation)
    }

    var pill: ChatLoomVisualBubble.Pill? {
        guard geometry.overlaysTime else { return nil }
        return .init(frame: geometry.stamp, blur: !context.isLite(.blur))
    }

    var visualChrome: ChatLoomDrawnRowChrome {
        var chrome = listChrome?.drawing(row: self, header: listHeader, stamp: geometry.stamp.offsetBy(dx: listStampShift, dy: 0)) ?? drawnMediaChrome
        if let visibilityBadge, let frame = geometry.visibilityBadgeFrame { visibilityBadge.add(frame: frame, to: &chrome) }
        return chrome
    }

    var visualAuthor: ChatLoomDrawnTextSource? {
        listHeader.map { .init(frame: $0.frame, layout: $0.author, role: .name, selectable: false) }
    }

    var visualReactionsFrame: CGRect? { reactionsLayout == nil ? nil : reactionsFrame }

    func addVisualMarkup(to bubble: inout ChatLoomVisualBubble) {
        guard let markup else { return }
        _ = ChatCompactChrome.addMarkup(markup, origin: markupOrigin, outer: listChrome == nil ? 12 : .cornerRadius,
                                        families: &bubble.families, extras: &bubble.extras, pressable: true)
    }

    var paidLayout: ChatLoomVisualBubble.Paid? {
        guard paid != nil else { return nil }
        let previews = paidItems.compactMap { item -> ChatLoomVisualBubble.Paid.Preview? in
            guard case let .preview(preview) = item else { return nil }
            return (preview.image, preview.arguments, preview.rect)
        }
        return .init(previews: previews, overlay: paidPresentation?.overlay(in: geometry.media))
    }

    var paidItems: [ChatPaidMediaItem] {
        guard let paid else { return [] }
        let upside = forwardHeader != nil || compactReply != nil || visibilityBadge != nil
        let bubble = hasBubble ? messageBubbleCorners(incoming: leading, neighbors: neighbors, inset: ChatCompactMediaGeometry.cornerInset) : nil
        if let paidGroup {
            return (0 ..< min(paidGroup.count, paid.extendedMedia.count)).map { index in
                var position = paidGroup.position(at: index)
                if hasBubble {
                    if captionLayout != nil { position.subtract([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
                    if upside { position.subtract([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
                }
                return makePaidPreviewItem(media: paid.extendedMedia[index], rect: paidGroup.frame(at: index), position: position, bubble: bubble)
            }
        }
        var position: CACornerMask = []
        if captionLayout == nil { position.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
        if !upside { position.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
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

    var visualCells: [ChatLoomVisualBubble.SourceCell] {
        guard widgetContent == nil else { return [] }
        guard paid == nil else {
            let parameters = paidParameters
            return paidItems.enumerated().compactMap { index, item in
                guard case let .full(full) = item, parameters.indices.contains(index) else { return nil }
                return (message: parent, media: full.media, frame: full.rect.offsetBy(dx: geometry.media.minX, dy: geometry.media.minY),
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
                                 self.chatHistory, self.paidParameters[index])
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
                    messageBubbleCorners(incoming: self.leading, neighbors: neighbors, inset: ChatCompactMediaGeometry.cornerInset)
                }
            }
            return parameters
        }
    }()

    func visualCell(_ index: Int) -> ChatLoomVisualBubble.SourceCell {
        let message = messages[index]
        let cell = grid?.cells[index]
        return (message: message, media: Self.visualMedia(message) ?? message.media[0],
                     frame: cell?.layoutFrame.offsetBy(dx: geometry.media.minX, dy: geometry.media.minY) ?? geometry.media,
                     position: mediaPosition(cell?.positionFlags), parameters: cellParameters[index])
    }

    var widgetCorners: LoomImageOptions {
        let bubble = hasBubble ? messageBubbleCorners(incoming: leading, neighbors: neighbors, inset: ChatCompactMediaGeometry.cornerInset) : nil
        return .chatMedia(mediaPosition(nil), bubble: bubble, inner: .cornerRadius)
    }

    private func mediaPosition(_ cell: CACornerMask?) -> CACornerMask {
        let inverted = captionLayout != nil && Self.invertsMedia(captionMessage)
        let position = cell ?? (captionLayout == nil ? ChatCompactMediaGeometry.position : inverted ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        var flags = ChatLoomVisualBubble.cellFlags(position, isBubbled: true, hasBubble: hasBubble, hasCaption: captionLayout != nil,
                                                   hasComments: comments != nil, invertMedia: inverted, hasUpsideSomething: forwardHeader != nil || visibilityBadge != nil)
        if compactReply != nil { flags = captionLayout == nil ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [] }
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
                messageBubbleCorners(incoming: self.leading, neighbors: neighbors, inset: ChatCompactMediaGeometry.cornerInset)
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
        showChatGallery(context: context, message: message, chatHistory, cellParameters[index], type: type,
                        chatMode: chatInteraction.mode, chatLocation: location, contextHolder: chatInteraction.contextHolder(),
                        cachedPeerData: chatInteraction.presentation.cachedData, analyticsContext: chatInteraction.captureAnalyticsContext())
    }

    func toggleSelect() {
        select(at: nil, selected: nil)
    }

    func select(at point: CGPoint?, selected: Bool?) {
        let targets = point.flatMap(message(at:)).map { [$0] } ?? messages
        chatInteraction.toggleSelection(of: targets, selected: selected)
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

    func captionQuoteLayout(for messageId: MessageId?) -> ChatLoomQuoteLayout? {
        guard let owner = captionMessage, messageId == nil || owner.id == messageId else { return nil }
        return captionLayout?.quoteLayout(selectable: caption)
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
        return .init(kind: ChatMessageAccessibility.kind(for: parent), isIncoming: isIncoming, authorName: parent.author?.displayTitle,
                     announceAuthor: listChrome?.showsAvatar == true, caption: captionMessage?.text, timestamp: parent.timestamp,
                     untilOnline: parent.timestamp == scheduleWhenOnlineTimestamp, status: status, forward: ChatCompactForward.accessibility(parent, accountPeerId: context.peerId), isSelected: selected)
    }

    override var accessibilityLabel: String? { accessibility.spoken.label }
    override var accessibilityValue: String? {
        ([accessibility.spoken.value] + [visibilityTitle].compactMap { $0 }).joined(separator: "\n")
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
        if chatInteraction.presentation.canReplyInRestrictedMode, ChatMessageEligibility.allowsPrivateReply(parent, accountPeerId: context.peerId) {
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.messageContextReply) { [weak self] in
                self?.historyRowActions.reply() ?? false
            })
        }
        return actions
    }

}
