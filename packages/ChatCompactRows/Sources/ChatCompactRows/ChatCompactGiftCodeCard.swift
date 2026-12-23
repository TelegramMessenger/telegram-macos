import Foundation
import ChatCore
import ChatDrawnRows
import LocalAnimations
import LoomCore
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomUI; import PlatformServices; import FoundationUtils
import ChatModeTypes

public struct ChatCompactGiftCodeCard {
    public struct Source {
        public let action: TelegramMediaAction
        public let slug: String?
        public let fromGiveaway: Bool
        public let unclaimed: Bool
        public let days: Int32
        public let header: ChatTextSpans
        public let info: ChatTextSpans
        public let sticker: LocalAnimatedSticker
        public let blur: Bool
        public let background: PlatformColor
        public let blurColor: PlatformColor
        public let actionTitle: ChatHostSelectableText
        public let actionColor: PlatformColor
    }

    public static let maxWidth: CGFloat = 240

    public let source: Source
    public let width: CGFloat
    public let header: ChatHostSelectableText
    public let info: ChatHostSelectableText

    public let contentSize: CGSize
    fileprivate let stickerFrame: CGRect
    fileprivate let headerFrame: CGRect
    fileprivate let infoFrame: CGRect
    fileprivate let actionFrame: CGRect
    fileprivate let titleFrame: CGRect

    public static func handles(_ message: Message) -> Bool {
        guard message.media.count == 1, let action = message.media.first as? TelegramMediaAction else { return false }
        switch action.action {
        case let .giftCode(_, _, _, boostPeerId, _, _, _, _, _, _, _), let .prizeStars(_, _, boostPeerId, _, _):
            return boostPeerId.map { message.peers[$0] != nil } ?? true
        default:
            return false
        }
    }

    public static func source(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool = true) -> Source? {
        guard handles(message), let media = message.media.first as? TelegramMediaAction else { return nil }
        let context = interaction.interactionContext
        let slug: String?
        let stars: Int?
        let fromGiveaway: Bool
        let unclaimed: Bool
        let boostPeerId: PeerId?
        let days: Int32
        switch media.action {
        case let .giftCode(code, giveaway, isUnclaimed, peerId, value, _, _, _, _, _, _):
            slug = code
            stars = nil
            fromGiveaway = giveaway
            unclaimed = isUnclaimed
            boostPeerId = peerId
            days = value
        case let .prizeStars(amount, isUnclaimed, peerId, _, _):
            slug = nil
            stars = Int(amount)
            fromGiveaway = true
            unclaimed = isUnclaimed
            boostPeerId = peerId
            days = 0
        default:
            return nil
        }
        let channel = boostPeerId.flatMap { message.peers[$0] }?.displayTitle ?? ""
        guard let plan = ChatCompactGiveawayPresentation.record("presentGift", [.record([
            "days": .int(Int(days)), "stars": stars.map(Value.int) ?? .null, "channel": .string(channel),
            "formattedStars": stars.map { .string($0.prettyNumber) } ?? .null,
            "giveaway": .bool(fromGiveaway), "unclaimed": .bool(unclaimed), "link": .bool(slug != nil), "incoming": .bool(isIncoming),
            "blur": .bool(!context.isLite(.blur) && presentation.shouldBlurService)
        ])], slot: "plan"),
              let headerText = plan["header"]?.asString, let infoText = plan["description"]?.asString,
              let sticker = plan["sticker"]?.asString.flatMap(LocalAnimatedSticker.init(rawValue:)),
              let actionTitle = plan["action"]?.asString else { return nil }
        let textColor = fromGiveaway ? presentation.chat.bubble(isIncoming, isBubbled).text : presentation.chatServiceItemTextColor
        func styled(_ text: String) -> ChatTextSpans {
            ChatTextSpans(boldMarked: text, color: textColor, font: .normal(.text), bold: .medium(.text))
        }
        let blur = plan["blur"]?.isTruthy == true
        let activity = presentation.chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: isBubbled)
        let actionColor = blur ? textColor : activity.main
        guard let action = text(ChatTextSpans(actionTitle, color: actionColor, font: .medium(.text)), maxWidth: 10_000), action.host.lines.count == 1 else { return nil }
        let background = presentation.colors.chatBackground == presentation.colors.background ? presentation.colors.listBackground : presentation.colors.background
        return Source(action: media, slug: slug, fromGiveaway: fromGiveaway, unclaimed: unclaimed, days: days, header: styled(headerText), info: styled(infoText), sticker: sticker,
                      blur: blur, background: background, blurColor: presentation.blurServiceColor, actionTitle: action, actionColor: actionColor)
    }

    private static func text(_ string: ChatTextSpans, maxWidth: CGFloat) -> ChatHostSelectableText? {
        guard maxWidth > 0 else { return nil }
        return ChatHostSelectableText(string, width: maxWidth, alignment: .center, alwaysStaticItems: true)
    }

    public static func make(_ source: Source, blockWidth: CGFloat) -> Self? {
        guard blockWidth.isFinite, blockWidth > 0 else { return nil }
        let width = min(blockWidth, maxWidth)
        guard let header = text(source.header, maxWidth: width), let info = text(source.info, maxWidth: width) else { return nil }
        let size = ChatHistoryStatus.size
        guard let layout = ChatCompactGiveawayPresentation.record("measureGift", [
            size(header.layoutSize), size(info.layoutSize), size(source.actionTitle.layoutSize)
        ], slot: "measurement") else { return nil }
        return Self(source: source, width: width, header: header, info: info,
                    contentSize: CGSize(width: layout.dimension("width"), height: layout.dimension("height")),
                    stickerFrame: layout.frame("sticker"), headerFrame: layout.frame("header"), infoFrame: layout.frame("info"),
                    actionFrame: layout.frame("action"), titleFrame: layout.frame("title"))
    }
}

extension ChatCompactCardGeometry {
    public static func gift(_ card: ChatCompactGiftCodeCard, rowWidth: CGFloat, isIncoming: Bool) -> Self {
        let content = card.contentSize
        let height = content.height + 5
        let layout = CGRect(x: Row.leftInset, y: 2, width: content.width + Row.innerInset, height: height - 4)
        let bubble = ChatRowGeometry.bubbleFrame(.init(rowWidth: rowWidth, layoutFrame: layout, leftInset: isIncoming ? 0 : Row.leftInset,
                                                      isIncoming: isIncoming, isCenteredThread: false))
        let container = ChatLoomDrawnGiveaway.giftContainer(rowWidth: rowWidth, rowHeight: height, contentSize: content)
        return Self(rowWidth: rowWidth, blockWidth: blockWidth(rowWidth: rowWidth), contentSize: content, rightFrames: nil, rightSize: .zero, height: height,
                    bubbleFrame: bubble, contentFrame: container, stampFrame: .zero, drawable: true)
    }
}

extension ChatLoomDrawnGiveaway {
    public static func drawGift(_ card: ChatCompactGiftCodeCard, geometry: ChatCompactCardGeometry, row: ChatHistoryMessageRow, width: CGFloat) -> ChatLoomTextBubble? {
        let interaction = row.chatInteraction
        guard width.isFinite, width > 0, !interaction.isMemberTagPreview else { return nil }
        let source = card.source
        let container = geometry.contentFrame
        guard ChatLoomDrawnChrome.valid(container) else { return nil }
        var families: ChatLoomBubbleFamilies = [.giveaway]
        var extras = ChatLoomTextBubble.Extras()
        var background = ChatLoomDrawnElement.rect("gwGift", container, color: .clear, radius: giftCornerRadius)
        if source.blur {
            background.material = source.blurColor
        } else {
            background.color = source.background
        }
        guard background.valid else { return nil }
        extras.rich.append(background)
        let sticker = card.stickerFrame.offsetBy(dx: container.minX, dy: container.minY)
        let media = ChatLoomDrawnElement.media("gwSticker", kind: "gw", argument: source.sticker.rawValue, sticker)
        guard media.valid else { return nil }
        extras.rich.append(media)
        guard let headerFamilies = ChatLoomTextBubble.textFamilies(card.header), let infoFamilies = ChatLoomTextBubble.textFamilies(card.info),
              let titleFamilies = ChatLoomTextBubble.textFamilies(source.actionTitle) else { return nil }
        families.formUnion(headerFamilies)
        families.formUnion(infoFamilies)
        families.formUnion(titleFamilies)
        let header = card.headerFrame.offsetBy(dx: container.minX, dy: container.minY)
        let info = card.infoFrame.offsetBy(dx: container.minX, dy: container.minY)
        guard ChatLoomDrawnChrome.valid(header), ChatLoomDrawnChrome.valid(info) else { return nil }
        let title = source.actionTitle
        let action = card.actionFrame.offsetBy(dx: container.minX, dy: container.minY)
        var border = ChatLoomDrawnElement.rect("gwGiftAction", action, color: .clear, radius: action.height / 2)
        border.borderColor = source.actionColor
        border.borderWidth = System.pixel
        guard border.valid, ChatLoomDrawnChrome.valid(action) else { return nil }
        extras.rich.append(border)
        let titleOrigin = card.titleFrame.offsetBy(dx: container.minX, dy: container.minY).origin
        extras.parts.append(ChatLoomTextBubble.Part(suffix: "gwga", text: ChatLoomTextBubble.Text(title, drawingSize: title.layoutSize, origin: titleOrigin)))
        extras.anchors.append(("giveaway:gift", container))
        extras.anchors.append(("giveaway:action", action))
        let fill = row.presentation.icons[.chatGradientBubble_incoming]
        let backdrop = ChatLoomBubbleBackdrop(frame: CGRect(origin: container.origin, size: .zero), fill: fill, mask: fill, slice: "slice 0 0 0 0", assetScale: 1)
        return ChatLoomTextBubble(backdrop: backdrop, body: ChatLoomTextBubble.Text(card.header, drawingSize: card.header.layoutSize, origin: header.origin),
                                  time: ChatLoomTextBubble.Text(card.info, drawingSize: card.info.layoutSize, origin: info.origin),
                                  edit: nil, state: nil, read: nil, fillMode: ChatLoomTextBubble.stretchFill, extras: extras, families: families)
    }
}
