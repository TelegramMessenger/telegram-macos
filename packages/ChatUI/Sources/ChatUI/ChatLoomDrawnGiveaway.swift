import Cocoa
import TelegramContext
import BoostUI
import ColorPalette
import LocalAnimations
import Localization
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

enum ChatLoomDrawnGiveaway {
    static let stickerSize = NSMakeSize(90, 90)
    static let channelAvatarSize = NSMakeSize(18, 18)
    static let learnMoreHeight: CGFloat = 30
    static let giftCornerRadius: CGFloat = 10
    static let giftActionAddition = NSMakeSize(20, 10)
    private static var badges: [String: CGImage] = [:]
    static let badgeLimit = 64

    static func centered(_ container: CGFloat, _ width: CGFloat) -> CGFloat {
        CGFloat(roundf(Float((container - width) / 2.0)))
    }

    static func centeredY(_ container: CGFloat, _ height: CGFloat) -> CGFloat {
        CGFloat(round((container - height) / 2.0))
    }

    static func badgeOrigin(stickerFrame: CGRect, badgeSize: NSSize, containerWidth: CGFloat, originX: CGFloat) -> CGPoint {
        CGPoint(x: originX + centered(containerWidth, badgeSize.width), y: stickerFrame.maxY - badgeSize.height + 5)
    }

    static func channelParts(_ chip: CGRect, textHeight: CGFloat) -> (avatar: CGRect, text: CGPoint) {
        let avatar = CGRect(x: chip.minX + 1, y: chip.minY + centeredY(chip.height, channelAvatarSize.height),
                            width: channelAvatarSize.width, height: channelAvatarSize.height)
        return (avatar, CGPoint(x: avatar.maxX + 5, y: chip.minY + centeredY(chip.height, textHeight)))
    }

    static func buttonTextOrigin(_ button: CGRect, textSize: NSSize) -> CGPoint {
        CGPoint(x: button.minX + round((button.width - textSize.width) / 2.0), y: button.minY + floor((button.height - textSize.height) / 2.0))
    }

    static func prizeLines(withFrame: CGRect) -> [CGRect] {
        [NSMakeRect(0, withFrame.midY, withFrame.minX - 5, .borderSize),
         NSMakeRect(withFrame.maxX + 5, withFrame.midY, withFrame.minX - 10, .borderSize)]
    }

    static func giftContainer(rowWidth: CGFloat, rowHeight: CGFloat, contentSize: NSSize) -> CGRect {
        let size = NSMakeSize(contentSize.width + 20, contentSize.height)
        return CGRect(x: CGFloat(round((rowWidth - size.width) / 2.0)), y: CGFloat(round((rowHeight - size.height) / 2.0)), width: size.width, height: size.height)
    }

    static func giftActionSize(_ textSize: NSSize) -> NSSize {
        NSMakeSize(textSize.width + giftActionAddition.width, textSize.height + giftActionAddition.height)
    }

    static func badgeText(premium: Bool, value: Int64) -> String {
        premium ? "X\(value)" : "\(value)"
    }

    static func badgeImage(text: String, fill: NSColor, under: NSColor, around: NSColor?, size: NSSize, scale: CGFloat) -> CGImage? {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite, scale > 0 else { return nil }
        let key = "\(text)|\(fill.argb)|\(under.argb)|\(around?.argb ?? 0)|\(around == nil)|\(size.width)x\(size.height)|\(scale)"
        if let cached = badges[key] { return cached }
        let attributed = NSAttributedString.initialize(string: text, color: under, font: .avatar(.small))
        let textLayout = TextNode.layoutText(maybeNode: nil, attributed, nil, 1, .middle, NSMakeSize(CGFloat.greatestFiniteMagnitude, CGFloat.greatestFiniteMagnitude), nil, false, .left)
        let image = generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            let rect = CGRect(origin: .zero, size: size)
            ctx.setFillColor(fill.cgColor)
            if let around {
                let outerPath = CGMutablePath()
                outerPath.addRoundedRect(in: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2)
                outerPath.closeSubpath()
                let innerRect = rect.insetBy(dx: 2, dy: 2)
                let innerPath = CGMutablePath()
                innerPath.addRoundedRect(in: innerRect, cornerWidth: innerRect.height / 2, cornerHeight: innerRect.height / 2)
                ctx.addPath(outerPath)
                ctx.closePath()
                ctx.setFillColor(around.cgColor)
                ctx.fillPath()
                ctx.addPath(innerPath)
                ctx.closePath()
                ctx.setFillColor(fill.cgColor)
                ctx.fillPath()
            } else {
                ctx.round(size, size.height / 2.0)
                ctx.fill(rect)
            }
            let textSize = textLayout.0.size
            let focus = NSMakeRect(round((size.width - textSize.width) / 2.0), round((size.height - textSize.height) / 2.0), textSize.width, textSize.height)
            textLayout.1.draw(focus, in: ctx, backingScaleFactor: scale, backgroundColor: .clear)
        }, scale: scale)
        guard let image else { return nil }
        if badges.count >= badgeLimit { badges.removeAll(keepingCapacity: true) }
        badges[key] = image
        return image
    }

    struct Channel {
        let peer: Peer
        let text: ChatDrawnSelectableText
        let rect: CGRect
        let color: NSColor
    }

    struct Prizes {
        let description: ChatDrawnSelectableText
        let with: ChatDrawnSelectableText
        let size: CGSize
        let grayColor: NSColor
    }

    struct Badge {
        let text: String
        let size: NSSize
        let fill: NSColor
        let under: NSColor
        let around: NSColor?
    }

    struct Card {
        let sticker: LocalAnimatedSticker
        let badge: Badge
        let width: CGFloat
        let header: ChatDrawnSelectableText
        let prizes: Prizes?
        let prizesInfo: ChatDrawnSelectableText
        let participants: ChatDrawnSelectableText?
        let channels: [Channel]
        let channelsSize: NSSize
        let country: ChatDrawnSelectableText?
        let winner: ChatDrawnSelectableText
        let learnMore: NSColor?
        let scale: CGFloat
    }

    static func channels(_ channels: [GiveawayChannel], context: any AccountContextProtocol) -> [Channel] {
        channels.map { Channel(peer: $0.peer, text: $0.text, rect: $0.rect, color: context.peerNameColors.get($0.peer.namePeerColor ?? .blue).main) }
    }

    private static func addChannels(_ channels: [Channel], top: CGFloat, originX: CGFloat, chrome: inout ChatLoomDrawnChrome) -> Bool {
        for (index, channel) in channels.enumerated() {
            let chip = channel.rect.offsetBy(dx: originX, dy: top)
            guard ChatLoomDrawnChrome.valid(chip) else { return false }
            guard chrome.element(.rect("gwChip\(index)", chip, color: channel.color.withAlphaComponent(0.2), radius: chip.height / 2)) else { return false }
            let parts = channelParts(chip, textHeight: channel.text.layoutSize.height)
            let photo = channel.peer.smallProfileImage?.resource.id.stringRepresentation ?? ""
            let avatar = ChatLoomDrawnRichImages.avatar(channel.peer, token: "gw_\(channel.peer.id.toInt64())_\(photo)", font: .avatar(7))
            guard chrome.element(.source("gwChipAvatar\(index)", avatar, parts.avatar, mode: "stretch")),
                  chrome.add("gwc\(index)", channel.text, at: parts.text) != nil else { return false }
            chrome.anchor("giveaway:peer:\(channel.peer.id.toInt64())", chip)
        }
        return true
    }

    private static func centeredText(_ suffix: String, _ layout: ChatDrawnSelectableText, width: CGFloat, originX: CGFloat, y: CGFloat, chrome: inout ChatLoomDrawnChrome) -> CGRect? {
        chrome.add(suffix, layout, at: CGPoint(x: originX + centered(width, layout.layoutSize.width), y: y))
    }

    static func draw(_ card: Card, origin: CGPoint, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let w = card.width
        let sticker = CGRect(x: origin.x + centered(w, stickerSize.width), y: origin.y, width: stickerSize.width, height: stickerSize.height)
        guard chrome.element(.media("gwSticker", kind: "gw", argument: card.sticker.rawValue, sticker)) else { return nil }
        let badge = card.badge
        guard let image = badgeImage(text: badge.text, fill: badge.fill, under: badge.under, around: badge.around, size: badge.size, scale: card.scale) else { return nil }
        let badgeOrigin = badgeOrigin(stickerFrame: sticker, badgeSize: badge.size, containerWidth: w, originX: origin.x)
        guard chrome.element(ChatLoomDrawnGeneratedImages.element("gwBadge", image, CGRect(origin: badgeOrigin, size: badge.size))) else { return nil }

        var y = sticker.maxY + 10
        guard let body = chrome.body(card.header, at: CGPoint(x: origin.x + centered(w, card.header.layoutSize.width), y: y)) else { return nil }
        y += card.header.layoutSize.height + 5

        if let prizes = card.prizes {
            let box = CGRect(x: origin.x + centered(w, prizes.size.width), y: y, width: prizes.size.width, height: prizes.size.height)
            let textY = box.minY
            guard chrome.add("gwpd", prizes.description, at: CGPoint(x: box.minX + centered(box.width, prizes.description.layoutSize.width), y: textY)) != nil else { return nil }
            let withLocal = CGRect(x: centered(box.width, prizes.with.layoutSize.width), y: prizes.description.layoutSize.height + 3,
                                   width: prizes.with.layoutSize.width, height: prizes.with.layoutSize.height)
            guard chrome.add("gwpw", prizes.with, at: CGPoint(x: box.minX + withLocal.minX, y: box.minY + withLocal.minY)) != nil else { return nil }
            for (index, line) in prizeLines(withFrame: withLocal).enumerated() where line.width != 0 {
                guard chrome.element(.rect("gwpl\(index)", line.standardized.offsetBy(dx: box.minX, dy: box.minY), color: prizes.grayColor.withAlphaComponent(0.5))) else { return nil }
            }
            y = box.maxY + 5
        }

        guard let prizesFrame = centeredText("gwpi", card.prizesInfo, width: w, originX: origin.x, y: y, chrome: &chrome) else { return nil }
        y = prizesFrame.maxY + 10
        if let participantsText = card.participants {
            guard let participants = centeredText("gwpa", participantsText, width: w, originX: origin.x, y: y, chrome: &chrome) else { return nil }
            y = participants.maxY + 5
        }
        let channelsX = origin.x + centered(w, card.channelsSize.width)
        guard addChannels(card.channels, top: y, originX: channelsX, chrome: &chrome) else { return nil }
        y += card.channelsSize.height + 10
        if let country = card.country {
            guard centeredText("gwco", country, width: w, originX: origin.x, y: y, chrome: &chrome) != nil else { return nil }
            y += country.layoutSize.height + 10
        }
        guard let winner = centeredText("gwwi", card.winner, width: w, originX: origin.x, y: y, chrome: &chrome) else { return nil }

        if let activity = card.learnMore {
            let button = CGRect(x: origin.x, y: winner.maxY + 10, width: w, height: learnMoreHeight)
            guard chrome.element(.rect("gwAction", button, color: activity.withAlphaComponent(0.1), radius: .cornerRadius)) else { return nil }
            let title = ChatLoomDrawnContact.actionLayout(L.chat.messageGiveawayLearnMore, color: activity)
            guard chrome.add("gwat", title, at: buttonTextOrigin(button, textSize: title.layoutSize)) != nil else { return nil }
            chrome.anchor("giveaway:action", button)
        }
        return chrome.bubble(body: body)
    }

    static func mediaControl(argument: String, item: ChatHistoryMessageRow, size: NSSize) -> LoomNativeControl? {
        guard let sticker = LocalAnimatedSticker(rawValue: argument) else { return nil }
        return ChatLoomGiveawayStickerControl(item: item, sticker: sticker, size: size)
    }

    #if DEBUG || LOOM_BENCH
    static func corpusMedia(_ i: Int32, chat: PeerId) -> [Media] {
        let channel = ChatLoomDrawnRichCorpus.channel.id
        let until: Int32 = 1_767_225_600 + i
        if ChatLoomDrawnRichCorpus.wideGiveaways {
            let channels = ChatLoomDrawnRichCorpus.giveawayChannels.map(\.id)
            let launch = MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: max(1, i - 2))
            switch i % 6 {
            case 0:
                return [TelegramMediaGiveaway(flags: [], channelPeerIds: [channel] + channels, countries: [], quantity: 25, prize: .premium(months: 12), untilDate: until, prizeDescription: nil)]
            case 1:
                return [TelegramMediaGiveaway(flags: [.onlyNewSubscribers], channelPeerIds: Array(channels.prefix(2)), countries: ["FR"], quantity: 3, prize: .premium(months: 6), untilDate: until, prizeDescription: "Lab hoodies in **every** size")]
            case 2:
                return [TelegramMediaGiveawayResults(flags: [], launchMessageId: launch, additionalChannelsCount: 0, winnersPeerIds: Array(channels.prefix(3)), winnersCount: 3, unclaimedCount: 0, prize: .premium(months: 3), untilDate: until, prizeDescription: nil)]
            case 3:
                return [TelegramMediaGiveawayResults(flags: [], launchMessageId: launch, additionalChannelsCount: 0, winnersPeerIds: [channel], winnersCount: 1, unclaimedCount: 0, prize: .stars(amount: 500), untilDate: until, prizeDescription: nil)]
            case 4:
                return [TelegramMediaGiveaway(flags: [], channelPeerIds: [channels[3]], countries: ["US", "DE", "JP"], quantity: 100, prize: .stars(amount: 1500), untilDate: until, prizeDescription: nil)]
            default:
                return [TelegramMediaGiveawayResults(flags: [], launchMessageId: launch, additionalChannelsCount: 0, winnersPeerIds: [], winnersCount: 12, unclaimedCount: 2, prize: .stars(amount: 5000), untilDate: until, prizeDescription: nil)]
            }
        }
        switch i % 4 {
        case 0:
            return [TelegramMediaGiveaway(flags: [], channelPeerIds: [channel], countries: [], quantity: 10, prize: .premium(months: 3), untilDate: until, prizeDescription: nil)]
        case 1:
            return [TelegramMediaGiveaway(flags: [.onlyNewSubscribers], channelPeerIds: [channel], countries: ["US", "DE"], quantity: 5, prize: .stars(amount: 2500), untilDate: until, prizeDescription: "Lab mugs")]
        case 2:
            return [TelegramMediaGiveawayResults(flags: [], launchMessageId: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: max(1, i - 2)), additionalChannelsCount: 0, winnersPeerIds: [], winnersCount: 3, unclaimedCount: 0, prize: .premium(months: 6), untilDate: until, prizeDescription: nil)]
        default:
            switch (i / 4) % 4 {
            case 1:
                return [TelegramMediaAction(action: .giftCode(slug: "lab\(i)", fromGiveaway: true, isUnclaimed: true, boostPeerId: channel, months: 6, currency: nil, amount: nil, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil))]
            case 2:
                return [TelegramMediaAction(action: .giftCode(slug: "lab\(i)", fromGiveaway: false, isUnclaimed: false, boostPeerId: nil, months: 3, currency: nil, amount: nil, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil))]
            case 3:
                return [TelegramMediaAction(action: .prizeStars(amount: 2500, isUnclaimed: false, boostPeerId: channel, transactionId: "lab\(i)", giveawayMessageId: nil))]
            default:
                return [TelegramMediaAction(action: .giftCode(slug: "lab\(i)", fromGiveaway: true, isUnclaimed: false, boostPeerId: channel, months: 12, currency: nil, amount: nil, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil))]
            }
        }
    }
    #endif
}

final class ChatLoomGiveawayStickerControl: LoomNativeControl {
    private weak var item: ChatHistoryMessageRow?
    private let sticker: LocalAnimatedSticker
    private let player: MediaAnimatedStickerView

    init(item: ChatHistoryMessageRow, sticker: LocalAnimatedSticker, size: NSSize) {
        self.item = item
        self.sticker = sticker
        let frame = NSRect(origin: .zero, size: size.width > 0 && size.height > 0 ? size : ChatLoomDrawnGiveaway.stickerSize)
        self.player = MediaAnimatedStickerView(frame: frame)
        player.update(with: sticker.file, size: frame.size, context: item.context, loomHistory: item.owner as? ChatLoomHistoryModel, parameters: sticker.parameters, animated: false)
    }

    var view: NSView { player }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let item, player.frame.size != element.frame.size, element.frame.width > 0, element.frame.height > 0 else { return }
        player.update(with: sticker.file, size: element.frame.size, context: item.context, loomHistory: item.owner as? ChatLoomHistoryModel, parameters: sticker.parameters, animated: animated)
    }
}
