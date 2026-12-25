import PlatformServices
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import Foundation; import InputDataUI; import InputTextView
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import LoomUI; import FoundationUtils; import Colors
import ChatModeTypes

public final class ChatCompactLocationItem: ChatCompactStickerLocationRow, ChatReactionsRow {
    public struct Live {
        public let title: ChatResizableSpans
        public let updated: ChatResizableSpans
        public let timeout: Int32
        public let start: Double
        public let color: PlatformColor
    }

    public let map: TelegramMediaMap
    public let parameters: ChatMediaMapLayoutParameters
    public let live: Live?
    private let reply: ChatCompactReply?
    public override var compactReply: ChatCompactReply? { reply }
    private let neighbors: MessageBubbleImageNeighbors
    private let cornerInset: CGFloat = 1

    public static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction,
                     presentation: TelegramPresentationTheme) -> ChatCompactLocationItem? {
        guard let message = entry.message, message.media.count == 1, message.text.isEmpty,
              let map = message.media.first as? TelegramMediaMap, map.venue == nil || map.liveBroadcastingTimeout == nil,
              map.latitude.isFinite, map.longitude.isFinite,
              let data = Entry(entry, interaction: interaction) else { return nil }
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
        neighbors = ChatCompactChrome.neighbors(message, interaction: interaction, itemType: data.type)
        super.init(size, entry: entry, data: data, interaction: interaction, presentation: presentation, hasBubble: data.render == .bubble,
                   overlay: data.render == .bubble && map.venue == nil && live == nil, interactiveMedia: map.venue == nil, forwardsHeader: true)
        parameters.bubbleCorners = { [weak self] in
            guard let self else { return nil }
            return messageBubbleCorners(incoming: leading, neighbors: neighbors, inset: cornerInset)
        }
    }

    private static func live(_ map: TelegramMediaMap, message: Message, context: any AccountContextProtocol,
                             presentation: TelegramPresentationTheme, isIncoming: Bool, bubbled: Bool) -> Live? {
        guard let timeout = map.liveBroadcastingTimeout else { return nil }
        let edit = message.attributes.last { $0 is EditedMessageAttribute } as? EditedMessageAttribute
        let facts: Value = ["timeout": .int(Int(timeout)), "timestamp": .int(Int(message.timestamp)), "updated": .int(Int(edit?.date ?? message.timestamp)),
                            "now": .double(Date().timeIntervalSince1970), "offset": .double(context.timeDifference)]
        guard case let .record(plan)? = ChatCompactStickerGeometry.document.value("live", [facts], slot: "plan"),
              let title = plan["title"]?.asString, let updated = plan["updated"]?.asString, let start = plan["start"]?.asFiniteDouble else { return nil }
        let bubble = presentation.chat.bubble(isIncoming, bubbled)
        return Live(title: ChatResizableSpans(ChatTextSpans(title, color: bubble.text, font: .bold(.text)), lines: 1),
                    updated: ChatResizableSpans(ChatTextSpans(updated, color: bubble.grayText, font: .normal(.text)), lines: 1),
                    timeout: timeout, start: start, color: bubble.text)
    }

    public var fullFilled: Bool { isBubbled && map.venue == nil }

    public private(set) lazy var reactionsLayout: ChatReactionsLayout? = {
        guard live == nil else { return nil }
        return ChatCompactReactions.layout(parent, entry: entry, interaction: chatInteraction, presentation: presentation, isIncoming: isIncoming, isList: !isBubbled,
                                           isOutOfBounds: fullFilled, canApply: { [weak self] in self != nil })
    }()

    public var reactionsFrame: CGRect? { geometry.reactions }
    public var elementsInset: CGFloat { fullFilled ? ChatCompactRowGeometry.bubbleInset : 0 }
    public var liveTitleFrame: CGRect? { geometry.title }
    public var liveUpdatedFrame: CGRect? { geometry.updated }
    public var liveTimerFrame: CGRect? { geometry.timer }

    public var positionFlags: PlatformCorners? {
        guard fullFilled else { return nil }
        return headerForward == nil && reply == nil ? .all : .bottom
    }

    public override var forwardHeight: CGFloat {
        guard let header = headerForward else { return 0 }
        guard isBubbled, authorHeaderHeight == 0 else { return header.height }
        return header.height + ChatHistoryMetrics.defaultContentInnerInset + (fullFilled ? 2 : 0)
    }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if width != self.oldWidth || geometry.height == 0 {
            let layout = ChatCompactRowGeometry.self
            let available = max(1, blockWidth(width, bubbleInset: layout.bubbleInset))
            let imageSize: CGSize
            let size: CGSize
            parameters.measureVenue(width: max(1, available - ChatLoomVisualBubble.venueTextInset))
            if let venue = parameters.venueText {
                imageSize = parameters.defaultImageSize
                size = CGSize(width: imageSize.width + 10 + venue.layoutSize.width, height: imageSize.height)
            } else {
                let original = parameters.defaultImageSize
                imageSize = original.aspectFitted(CGSize(width: min(available, original.width), height: original.height))
                size = imageSize
                parameters.arguments = TransformImageArguments(corners: LoomImageOptions(radius: .cornerRadius), imageSize: imageSize,
                                                               boundingSize: imageSize)
            }
            if !isBubbled {
                let arguments = parameters.arguments
                parameters.arguments = TransformImageArguments(corners: arguments.corners, imageSize: arguments.imageSize,
                                                               boundingSize: arguments.boundingSize,
                                                               emptyColor: .color(.clear), scale: arguments.scale)
            }
            measureAuthor(available)
            if let live {
                let labelWidth = size.width - elementsInset * 2
                live.title.measure(width: labelWidth)
                live.updated.measure(width: labelWidth)
            }
            let forwardWidth = headerForward.map { $0.text.layoutSize.width + ($0.source.psa ? ChatCompactForward.psaInset : 0) } ?? 0
            geometry = ChatCompactStickerGeometry(self, width: width, size: size, inset: layout.bubbleInset, block: available,
                author: authorHeaderHeight + forwardHeight + visibilityBadgeInset, reactions: reactionsLayout,
                details: ["map": true, "full": .bool(fullFilled), "venue": .bool(parameters.isVenue), "corner": .double(cornerInset),
                          "name": .double(Double(mediaHeader?.nameWidth ?? 0)), "forward": .double(forwardWidth), "live": .bool(live != nil),
                          "title": ChatHistoryStatus.size(live?.title.size), "updated": ChatHistoryStatus.size(live?.updated.size),
                          "timer": .double(ChatLoomVisualBubble.liveTimerSize)])
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    public var bubbleMask: (LoomPixelImage, PlatformEdgeInsets) {
        messageBubbleMaskImage(incoming: leading, neighbors: neighbors)
    }

    public var backdrop: ChatLoomBubbleBackdrop? {
        guard isBubbled else { return nil }
        let (mask, insets) = bubbleMask
        return ChatLoomBubbleBackdrop.make(mask: mask, insets: insets, frame: geometry.bubble, incoming: isIncoming, presentation: presentation)
    }

    public override func activateMedia() -> Bool {
        parameters.execute()
        return true
    }
}

public func openLocationPreview(context: any AccountContextProtocol, map: TelegramMediaMap, peer: Peer?, messageId: MessageId) {
    var native: [String: Any] = [:]
    if let peer {
        native["peer"] = peer
    }
    LoomScreens.open(
        "location.livepreview",
        context: context,
        state: [
            "coordinate": .record(["latitude": .double(map.latitude), "longitude": .double(map.longitude)]),
            "message": .string("\(messageId.peerId.toInt64())_\(messageId.namespace)_\(messageId.id)"),
        ],
        native: native,
        presentation: .modal
    )
}
