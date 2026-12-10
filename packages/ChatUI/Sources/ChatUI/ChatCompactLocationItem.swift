import Cocoa
import ChatHistoryModel
import Localization
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TGUIKit

final class ChatCompactLocationItem: ChatCompactStickerLocationRow, ChatReactionsRow {
    struct Live {
        let title: TextViewLayout
        let updated: TextViewLayout
        let timeout: Int32
        let start: Double
        let color: NSColor
    }

    let map: TelegramMediaMap
    let parameters: ChatMediaMapLayoutParameters
    let live: Live?
    private let reply: ChatCompactReply?
    override var compactReply: ChatCompactReply? { reply }
    private let neighbors: MessageBubbleImageNeighbors
    private let cornerInset: CGFloat = 1

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction,
                     presentation: TelegramPresentationTheme) -> ChatCompactLocationItem? {
        #if LOOM_BENCH
        guard !usesLegacyModelInBenchmark else { return nil }
        #endif
        guard let message = entry.message, message.media.count == 1, message.text.isEmpty,
              let map = message.media.first as? TelegramMediaMap, map.venue == nil || map.liveBroadcastingTimeout == nil,
              map.latitude.isFinite, map.longitude.isFinite,
              let data = Entry(entry, interaction: interaction, allowsReply: true, allowsVia: true) else { return nil }
        return ChatCompactLocationItem(size, entry: entry, data: data, interaction: interaction, presentation: presentation, map: map)
    }

    private init?(_ size: CGSize, entry: ChatHistoryEntry, data: Entry, interaction: ChatInteraction,
                 presentation: TelegramPresentationTheme, map: TelegramMediaMap) {
        self.map = map
        let context = interaction.interactionContext
        let message = data.message
        let live = Self.live(map, message: message, context: context, presentation: presentation, isIncoming: message.isIncoming(context.account, data.render == .bubble),
                             bubbled: data.render == .bubble)
        self.live = live
        let resource = MapSnapshotMediaResource(latitude: map.latitude, longitude: map.longitude, width: 640, height: 240, zoom: 15)
        parameters = ChatMediaMapLayoutParameters(map: map, resource: resource,
            presentation: .make(for: message, account: context.account, renderType: data.render, theme: presentation),
            automaticDownload: entry.additionalData.automaticDownload.settings.isDownloable(message), execute: {
                openLocationPreview(context: context, map: map, peer: message.effectiveAuthor, messageId: message.id)
            })
        let bubbled = data.render == .bubble
        reply = ChatCompactReply(message, entry: entry, interaction: interaction, presentation: presentation,
                                 incoming: message.isIncoming(context.account, bubbled), bubbled: bubbled, hasBubble: bubbled)
        switch data.type {
        case let .Short(_, _, header):
            neighbors = ChatCompactChrome.neighbors(message, interaction: interaction, mergedAbove: header == .short, mergedBelow: true, side: false)
        case let .Full(_, _, header):
            neighbors = ChatCompactChrome.neighbors(message, interaction: interaction, mergedAbove: header == .short, mergedBelow: false, side: false)
        }
        super.init(size, entry: entry, data: data, interaction: interaction, presentation: presentation, hasBubble: data.render == .bubble,
                   overlay: data.render == .bubble && map.venue == nil && live == nil, interactiveMedia: map.venue == nil, forwardsHeader: true)
        parameters.bubbleCorners = { [weak self] in
            guard let self else { return nil }
            return messageBubbleCorners(incoming: isIncoming, neighbors: neighbors, inset: cornerInset)
        }
    }

    private static func live(_ map: TelegramMediaMap, message: Message, context: any AccountContextProtocol,
                             presentation: TelegramPresentationTheme, isIncoming: Bool, bubbled: Bool) -> Live? {
        guard let timeout = map.liveBroadcastingTimeout else { return nil }
        let now = Date().timeIntervalSince1970
        if timeout != .max, Int(now - context.timeDifference) >= Int(message.timestamp) + Int(timeout) { return nil }
        var edited = message.timestamp
        for attribute in message.attributes {
            if let attribute = attribute as? EditedMessageAttribute { edited = attribute.date }
        }
        let elapsed = Int32(now + context.timeDifference) - edited
        let chat = presentation.chat
        let title = TextViewLayout(.initialize(string: L.chat.liveLocation, color: chat.textColor(isIncoming, bubbled), font: .bold(.text)),
                                   maximumNumberOfLines: 1, truncationType: .end)
        let updated = TextViewLayout(.initialize(string: elapsed < 60 ? L.chat.liveLocationUpdatedNow : L.chat.liveLocationUpdated(Int(elapsed / 60)),
                                                 color: chat.grayText(isIncoming, bubbled), font: .normal(.text)), maximumNumberOfLines: 1)
        let start = 100.0 - ((now - context.timeDifference) - Double(message.timestamp)) / Double(timeout) * 100.0
        return Live(title: title, updated: updated, timeout: timeout, start: start, color: chat.textColor(isIncoming, bubbled))
    }

    var fullFilled: Bool { isBubbled && map.venue == nil }

    private(set) lazy var reactionsLayout: ChatReactionsLayout? = {
        guard live == nil else { return nil }
        let color: NSColor = fullFilled ? presentation.chatServiceItemTextColor : (isBubbled ? presentation.chat.grayText(isIncoming, true) : presentation.colors.grayText)
        return ChatCompactReactions.layout(parent, entry: entry, interaction: chatInteraction, presentation: presentation, isIncoming: isIncoming, isList: !isBubbled,
                                           isOutOfBounds: fullFilled, stateOverlayTextColor: color, canApply: { [weak self] in self != nil })
    }()

    private var reactionsInset: CGFloat { fullFilled ? 4 : ChatCompactRowGeometry.reactionsInset }

    var reactionsFrame: CGRect? {
        guard let reactions = reactionsLayout else { return nil }
        let content = geometry.content
        var frame = CGRect(x: content.minX, y: content.maxY + reactionsInset, width: reactions.size.width, height: reactions.size.height)
        if fullFilled {
            frame.origin.y = geometry.bubble.maxY + reactionsInset
            if !isIncoming { frame.origin.x = content.maxX - reactions.size.width }
        }
        return frame
    }

    var elementsInset: CGFloat { fullFilled ? ChatCompactRowGeometry.bubbleInset : 0 }

    var liveTitleFrame: CGRect? {
        guard let live else { return nil }
        let content = geometry.content
        return CGRect(origin: CGPoint(x: content.minX + elementsInset, y: content.maxY + ChatHistoryMetrics.defaultContentInnerInset), size: live.title.layoutSize)
    }

    var liveUpdatedFrame: CGRect? {
        guard let live, let title = liveTitleFrame else { return nil }
        return CGRect(origin: CGPoint(x: title.minX, y: title.maxY), size: live.updated.layoutSize)
    }

    var liveTimerFrame: CGRect? {
        guard live != nil else { return nil }
        let content = geometry.content
        let size = ChatLoomVisualBubble.liveTimerSize
        return CGRect(x: content.maxX - size - (isBubbled ? ChatHistoryMetrics.defaultContentInnerInset : 0) - 3,
                      y: content.maxY + ChatHistoryMetrics.defaultContentInnerInset + 5, width: size, height: size)
    }

    override var replyBlockHeight: CGFloat {
        guard isBubbled, let reply else { return 0 }
        return reply.contentInset + ChatHistoryMetrics.defaultContentInnerInset
    }

    var positionFlags: LayoutPositionFlags? {
        guard fullFilled else { return nil }
        return headerForward == nil && reply == nil ? [.top, .bottom, .left, .right] : [.bottom, .left, .right]
    }

    override var forwardHeight: CGFloat {
        guard let header = headerForward else { return 0 }
        guard isBubbled, authorHeaderHeight == 0 else { return header.height }
        return header.height + ChatHistoryMetrics.defaultContentInnerInset + (fullFilled ? 2 : 0)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if width != self.oldWidth || geometry.height == 0 {
            let layout = ChatCompactRowGeometry.self
            let available = max(1, blockWidth(width, bubbleInset: layout.bubbleInset))
            let imageSize: CGSize
            let size: CGSize
            if let venue = parameters.venueText {
                venue.measure(width: max(1, available - ChatLoomVisualBubble.venueTextInset))
                imageSize = parameters.defaultImageSize
                size = CGSize(width: imageSize.width + 10 + venue.layoutSize.width, height: imageSize.height)
            } else {
                let original = parameters.defaultImageSize
                imageSize = original.aspectFitted(CGSize(width: min(available, original.width), height: original.height))
                size = imageSize
                parameters.arguments = TransformImageArguments(corners: ImageCorners(radius: .cornerRadius), imageSize: imageSize,
                                                               boundingSize: imageSize, intrinsicInsets: NSEdgeInsets())
            }
            if !isBubbled {
                let arguments = parameters.arguments
                parameters.arguments = TransformImageArguments(corners: arguments.corners, imageSize: arguments.imageSize,
                                                               boundingSize: arguments.boundingSize, intrinsicInsets: arguments.intrinsicInsets,
                                                               emptyColor: .color(.clear), scale: arguments.scale)
            }
            measureAuthor(available)
            var extraHeight = isBubbled && parameters.isVenue && stampParts.size.width > size.width - 70 ? stampParts.size.height : 0
            if let live {
                live.title.measure(width: size.width - elementsInset * 2)
                live.updated.measure(width: size.width - elementsInset * 2)
                extraHeight = isBubbled ? 46 : 40
            }
            let forwardWidth = headerForward.map { $0.text.layoutSize.width + ($0.source.psa ? ChatCompactForward.psaInset : 0) } ?? 0
            var reactionsHeight: CGFloat = 0
            var reactionsWidth: CGFloat = 0
            if let reactions = reactionsLayout {
                reactions.measure(for: isBubbled ? min(320, available) : max(size.width, available - stampParts.size.width))
                reactionsHeight = reactionsInset + reactions.size.height
                reactionsWidth = reactions.size.width
            }
            var replyWidth: CGFloat = 0
            if isBubbled, !fullFilled, let reply {
                reply.measureBubble(blockWidth: available)
                replyWidth = reply.model.size.width
            }
            let bubbleWidth = (fullFilled ? size.width : max(size.width, mediaHeader?.nameWidth ?? 0, isBubbled ? forwardWidth : 0, isBubbled ? reactionsWidth : 0, replyWidth)) + (fullFilled ? layout.additionInset + 2 * cornerInset : layout.innerInset)
            geometry = ChatCompactStickerGeometry(chrome: geometryChrome, width: width, size: size, bubbleInset: layout.bubbleInset,
                                                   bubbleWidth: bubbleWidth, cornerInset: cornerInset,
                                                   extraHeight: extraHeight, fullBleed: fullFilled,
                                                   adjustsMediaInset: fullFilled, reply: reply, replyBlockWidth: available,
                                                   authorHeight: authorHeaderHeight + forwardHeight + visibilityBadgeInset,
                                                   reactionsHeight: reactionsHeight, reactionsOutOfBounds: fullFilled)
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    var bubbleMask: (CGImage, NSEdgeInsets) {
        messageBubbleMaskImage(incoming: isIncoming, neighbors: neighbors)
    }

    var backdrop: ChatLoomBubbleBackdrop? {
        guard isBubbled else { return nil }
        let (mask, insets) = bubbleMask
        return ChatLoomBubbleBackdrop.make(mask: mask, insets: insets, frame: geometry.bubble, incoming: isIncoming, presentation: presentation)
    }

    override func activateMedia() -> Bool {
        parameters.execute()
        return true
    }
}
