import Cocoa
import LocalAnimations
import Localization
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

struct ChatCompactGiftCodeCard {
    struct Source {
        let action: TelegramMediaAction
        let slug: String?
        let fromGiveaway: Bool
        let unclaimed: Bool
        let days: Int32
        let header: NSAttributedString
        let info: NSAttributedString
        let sticker: LocalAnimatedSticker
        let blur: Bool
        let background: NSColor
        let blurColor: NSColor
        let actionTitle: ChatHostSelectableText
        let actionColor: NSColor
    }

    static let maxWidth: CGFloat = 240

    let source: Source
    let width: CGFloat
    let header: ChatHostSelectableText
    let info: ChatHostSelectableText

    var contentSize: CGSize {
        CGSize(width: max(header.layoutSize.width, info.layoutSize.width),
               height: 100 + header.layoutSize.height + 10 + info.layoutSize.height + 10 + 40)
    }

    static func handles(_ message: Message) -> Bool {
        guard message.media.count == 1, let action = message.media.first as? TelegramMediaAction else { return false }
        switch action.action {
        case let .giftCode(_, _, _, boostPeerId, _, _, _, _, _, _, _):
            return boostPeerId.map { message.peers[$0] != nil } ?? true
        case let .prizeStars(_, _, boostPeerId, _, _):
            return boostPeerId.map { message.peers[$0] != nil } ?? true
        default:
            return false
        }
    }

    static func source(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool = true) -> Source? {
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
        let months = max(3, Int32(round(Float(days) / 30.0)))
        let textColor = fromGiveaway ? presentation.chat.textColor(isIncoming, isBubbled) : presentation.chatServiceItemTextColor
        let channelName = boostPeerId.flatMap { message.peers[$0] }?.displayTitle ?? ""
        let title: String
        if fromGiveaway {
            title = unclaimed ? L.chatGift.titleUnclaimed : L.chatGift.titleClaimed
        } else {
            title = L.chatGift.titleGift
        }
        let header = NSMutableAttributedString()
        _ = header.append(string: title, color: textColor, font: .normal(.text))
        header.detectBoldColorInString(with: .medium(.text))
        let infoText: String
        if fromGiveaway {
            if let stars {
                infoText = L.chatGift.infoGiveawayStars(stars, channelName, stars.prettyNumber)
            } else if unclaimed {
                infoText = L.chatGift.infoUnclaimed(channelName, "\(months)")
            } else {
                infoText = L.chatGift.infoFromGiveAway(channelName, "\(months)")
            }
        } else if isIncoming {
            infoText = L.chatGift.infoUnclaimedGiftYou("\(months)")
        } else {
            infoText = L.chatGift.infoUnclaimedGift("\(months)")
        }
        let info = NSMutableAttributedString()
        _ = info.append(string: infoText, color: textColor, font: .normal(.text))
        info.detectBoldColorInString(with: .medium(.text))
        let sticker: LocalAnimatedSticker
        switch months {
        case 12: sticker = .premium_gift_12
        case 6: sticker = .premium_gift_6
        default: sticker = .premium_gift_3
        }
        let blur = !fromGiveaway && !context.isLite(.blur) && presentation.shouldBlurService
        let activity = presentation.chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: isBubbled)
        let actionColor = blur ? textColor : activity.main
        let actionTitle: String
        if fromGiveaway {
            actionTitle = slug != nil ? L.chat.messageOpenGiftLink : L.chat.messageOpenGiftStars
        } else {
            actionTitle = L.chat.messageViewGiftLink
        }
        guard let action = text(.initialize(string: actionTitle, color: actionColor, font: .medium(.text)), maxWidth: 10_000), action.host.lines.count == 1 else { return nil }
        let background = presentation.colors.chatBackground == presentation.colors.background ? presentation.colors.listBackground : presentation.colors.background
        return Source(action: media, slug: slug, fromGiveaway: fromGiveaway, unclaimed: unclaimed, days: days, header: header, info: info, sticker: sticker,
                      blur: blur, background: background, blurColor: presentation.blurServiceColor, actionTitle: action, actionColor: actionColor)
    }

    private static func text(_ string: NSAttributedString, maxWidth: CGFloat) -> ChatHostSelectableText? {
        guard maxWidth > 0, let host = ChatCompactTextLayout.body(string, maxWidth: maxWidth, flush: 0.5) else { return nil }
        return ChatHostSelectableText(host: host, string: string, interactions: TextViewInteractions(), mayItems: false, alwaysStaticItems: true)
    }

    static func make(_ source: Source, blockWidth: CGFloat) -> Self? {
        guard blockWidth.isFinite, blockWidth > 0 else { return nil }
        let width = min(blockWidth, maxWidth)
        guard let header = text(source.header, maxWidth: width), let info = text(source.info, maxWidth: width) else { return nil }
        return Self(source: source, width: width, header: header, info: info)
    }
}

extension ChatCompactCardGeometry {
    static func gift(_ card: ChatCompactGiftCodeCard, rowWidth: CGFloat, isIncoming: Bool) -> Self {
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
    static func drawGift(_ card: ChatCompactGiftCodeCard, geometry: ChatCompactCardGeometry, row: ChatHistoryMessageRow, width: CGFloat) -> ChatLoomTextBubble? {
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
            background.clip = true
        } else {
            background.color = source.background
        }
        guard background.valid else { return nil }
        extras.rich.append(background)
        let sticker = CGRect(x: container.minX + centered(container.width, stickerSize.width), y: container.minY, width: stickerSize.width, height: stickerSize.height)
        let media = ChatLoomDrawnElement.media("gwSticker", kind: "gw", argument: source.sticker.rawValue, sticker)
        guard media.valid else { return nil }
        extras.rich.append(media)
        guard let headerFamilies = ChatLoomTextBubble.textFamilies(card.header), let infoFamilies = ChatLoomTextBubble.textFamilies(card.info),
              let titleFamilies = ChatLoomTextBubble.textFamilies(source.actionTitle) else { return nil }
        families.formUnion(headerFamilies)
        families.formUnion(infoFamilies)
        families.formUnion(titleFamilies)
        let header = CGRect(x: container.minX + centered(container.width, card.header.layoutSize.width), y: sticker.maxY + 10,
                            width: card.header.layoutSize.width, height: card.header.layoutSize.height)
        let info = CGRect(x: container.minX + centered(container.width, card.info.layoutSize.width), y: header.maxY + 10,
                          width: card.info.layoutSize.width, height: card.info.layoutSize.height)
        guard ChatLoomDrawnChrome.valid(header), ChatLoomDrawnChrome.valid(info) else { return nil }
        let title = source.actionTitle
        let actionSize = giftActionSize(title.layoutSize)
        let action = CGRect(x: container.minX + centered(container.width, actionSize.width), y: info.maxY + 10, width: actionSize.width, height: actionSize.height)
        var border = ChatLoomDrawnElement.rect("gwGiftAction", action, color: .clear, radius: action.height / 2)
        border.borderColor = source.actionColor
        border.borderWidth = System.pixel
        guard border.valid, ChatLoomDrawnChrome.valid(action) else { return nil }
        extras.rich.append(border)
        let titleOrigin = CGPoint(x: action.minX + round((action.width - title.layoutSize.width) / 2.0), y: action.minY + floor((action.height - title.layoutSize.height) / 2.0))
        extras.parts.append(ChatLoomTextBubble.Part(suffix: "gwga", text: ChatLoomTextBubble.Text(title, drawingSize: title.layoutSize, origin: titleOrigin)))
        extras.anchors.append(("giveaway:gift", container))
        extras.anchors.append(("giveaway:action", action))
        let fill = row.presentation.icons.chatGradientBubble_incoming
        let backdrop = ChatLoomBubbleBackdrop(frame: CGRect(origin: container.origin, size: .zero), fill: fill, mask: fill, slice: "slice 0 0 0 0", assetScale: 1)
        return ChatLoomTextBubble(backdrop: backdrop, body: ChatLoomTextBubble.Text(card.header, drawingSize: card.header.layoutSize, origin: header.origin),
                                  time: ChatLoomTextBubble.Text(card.info, drawingSize: card.info.layoutSize, origin: info.origin),
                                  edit: nil, state: nil, read: nil, fillMode: ChatLoomTextBubble.stretchFill, extras: extras, families: families)
    }
}
