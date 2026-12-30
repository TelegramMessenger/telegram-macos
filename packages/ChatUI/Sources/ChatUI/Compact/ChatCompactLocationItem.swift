import PlatformServices
import ChatCore
import ChatHistoryModel
import Foundation; import InputDataUI; import InputTextView
import LoomCore
import LoomTelegram
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import LoomUI; import FoundationUtils; import Colors
import ChatModeTypes

final class ChatCompactLocationItem: ChatCompactStickerLocationRow, ChatReactionsRow {
    struct Live {
        let title: ChatResizableSpans
        let updated: ChatResizableSpans
        let timer: Value
        var refresh: TimeInterval?
        let color: PlatformColor
    }

    let parameters: ChatMediaMapLayoutParameters
    private(set) var live: Live?
    private let reply: ChatCompactReply?
    override var compactReply: ChatCompactReply? { reply }
    private let neighbors: MessageBubbleImageNeighbors
    private let cornerInset: CGFloat = 1

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction,
                     presentation: TelegramPresentationTheme) -> ChatCompactLocationItem? {
        guard let message = entry.message, message.media.count == 1, message.text.isEmpty,
              let map = message.media.first as? TelegramMediaMap, map.venue == nil || map.liveBroadcastingTimeout == nil,
              map.latitude.isFinite, map.longitude.isFinite,
              let data = Entry(entry, interaction: interaction) else { return nil }
        return ChatCompactLocationItem(size, entry: entry, data: data, interaction: interaction, presentation: presentation, map: map)
    }

    private init?(_ size: CGSize, entry: ChatHistoryEntry, data: Entry, interaction: ChatInteraction,
                 presentation: TelegramPresentationTheme, map: TelegramMediaMap) {
        let context = interaction.interactionContext
        let message = data.message
        let live = Self.live(map, message: message, context: context, presentation: presentation, isIncoming: message.isIncoming(context.account, data.render == .bubble),
                             bubbled: data.render == .bubble)
        self.live = live
        let resource = MapSnapshotMediaResource(map: map, width: 640, height: 240, zoom: 15)
        parameters = ChatMediaMapLayoutParameters(map: map, resource: resource,
            presentation: .make(for: message, account: context.account, renderType: data.render, theme: presentation),
            automaticDownload: entry.additionalData.automaticDownload.settings.isDownloable(message), execute: {
                openLocationPreview(context: context, map: map, message: message)
            })
        let bubbled = data.render == .bubble
        reply = ChatCompactReply(EngineMessage(message), entry: entry, interaction: interaction, presentation: presentation,
                                 incoming: message.isIncoming(context.account, bubbled), bubbled: bubbled, hasBubble: bubbled)
        neighbors = ChatCompactChrome.neighbors(message, interaction: interaction, itemType: data.type)
        super.init(size, entry: entry, data: data, interaction: interaction, presentation: presentation, hasBubble: data.render == .bubble,
                   overlay: data.render == .bubble && map.venue == nil && live == nil, interactiveMedia: map.venue == nil, forwardsHeader: true)
        parameters.bubbleCorners = { [weak self] in
            guard let self else { return nil }
            return messageBubbleCorners(incoming: leading, neighbors: neighbors, inset: cornerInset)
        }
    }

    private static func live(_ map: TelegramMediaMap, message: EngineRawMessage, context: any AccountContextProtocol,
                             presentation: TelegramPresentationTheme, isIncoming: Bool, bubbled: Bool) -> Live? {
        guard let timeout = map.liveBroadcastingTimeout else { return nil }
        let edit = message.attributes.last { $0 is EditedMessageAttribute } as? EditedMessageAttribute
        let facts: Value = ["timeout": .int(Int(timeout)), "timestamp": .int(Int(message.timestamp)), "updated": .int(Int(edit?.date ?? message.timestamp)),
                            "now": .double(Date().timeIntervalSince1970), "offset": .double(context.timeDifference)]
        guard case let .record(plan)? = ChatCompactStickerGeometry.document.value("live", [facts], slot: "plan"),
              let title = plan["title"]?.asString, let updated = plan["updated"]?.asString else { return nil }
        let bubble = presentation.chat.bubble(isIncoming, bubbled)
        return Live(title: ChatResizableSpans(ChatTextSpans(title, color: bubble.text, font: .bold(.text)), lines: 1),
                    updated: ChatResizableSpans(ChatTextSpans(updated, color: bubble.grayText, font: .normal(.text)), lines: 1),
                    timer: plan["timer"] ?? .null, refresh: plan["refresh"]?.asFiniteDouble, color: bubble.text)
    }

    func refreshLiveLocation(at time: TimeInterval? = nil) {
        live?.refresh = nil
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(0, (time ?? 0) - Date().timeIntervalSince1970)) { [weak self] in
            guard let self, let history = owner as? ChatLoomHistoryModel, history.optionalItem(at: index) === self else { return }
            live?.refresh = time
            guard time == nil || history.surface?.surfaceIsRealized(self) == true,
                  let row = Self.make(history.frame.size, entry: entry, interaction: chatInteraction, presentation: presentation) else { return }
            _ = row.makeSize(history.rowOwnerWidth, oldWidth: 0)
            history.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(index, row)], state: .saveVisible(.upper, false)))
        }
    }

    var fullFilled: Bool { isBubbled && !parameters.isVenue }

    private(set) lazy var reactionsLayout: ChatReactionsLayout? = {
        guard live == nil else { return nil }
        return ChatCompactReactions.layout(EngineMessage(parent), entry: entry, interaction: chatInteraction, presentation: presentation, isIncoming: isIncoming, isList: !isBubbled,
                                           isOutOfBounds: fullFilled, canApply: { [weak self] in self != nil })
    }()

    var reactionsFrame: CGRect? { geometry.reactions }
    var elementsInset: CGFloat { fullFilled ? ChatCompactRowGeometry.bubbleInset : 0 }

    var positionFlags: PlatformCorners? {
        guard fullFilled else { return nil }
        return headerForward == nil && reply == nil ? .all : .bottom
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
                details: ["map": true, "full": .bool(fullFilled), "venue": ChatHistoryStatus.size(parameters.venueText.map { CGSize(width: ($0.drawnOrigins.last?.x ?? 0) + ($0.lines.last?.frame.width ?? 0), height: $0.layoutSize.height) }), "corner": .double(cornerInset),
                          "name": .double(Double(mediaHeader?.nameWidth ?? 0)), "forward": .double(forwardWidth), "live": .bool(live != nil),
                          "title": ChatHistoryStatus.size(live?.title.size), "updated": ChatHistoryStatus.size(live?.updated.size),
                          "timer": .double(ChatLoomVisualBubble.liveTimerSize)])
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    var bubbleMask: (LoomPixelImage, PlatformEdgeInsets) {
        messageBubbleMaskImage(incoming: leading, neighbors: neighbors)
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

func openLocationPreview(context: any AccountContextProtocol, map: TelegramMediaMap, message: EngineRawMessage) {
    let venue: Value = ["latitude": .double(map.latitude), "longitude": .double(map.longitude),
                        "title": (map.venue?.title).loomValue, "address": (map.venue?.address).loomValue]
    var state = ["venue": venue]
    if let timeout = map.liveBroadcastingTimeout, message.media.first is TelegramMediaMap, message.id.namespace == Namespaces.Message.Cloud {
        state["message"] = ["peerId": message.id.peerId.loomValue, "id": message.id.id.loomValue, "timeout": timeout.loomValue,
                            "timestamp": message.timestamp.loomValue, "offset": .double(context.timeDifference)]
    }
    LoomScreens.open("location.preview", context: context, state: state, native: ["peer": message.effectiveAuthor.map(EnginePeer.init) as Any])
}
