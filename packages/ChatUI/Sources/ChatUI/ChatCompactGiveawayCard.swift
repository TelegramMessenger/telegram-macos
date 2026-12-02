import Cocoa
import DateUtils
import InAppSettings
import LocalAnimations
import Localization
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

struct ChatCompactGiveawayCard {
    enum Kind {
        case giveaway(TelegramMediaGiveaway)
        case results(TelegramMediaGiveawayResults)
    }

    struct Source {
        let kind: Kind
        let message: Message
        let isIncoming: Bool
        let sticker: LocalAnimatedSticker
        let badge: ChatLoomDrawnGiveaway.Badge
        let header: NSAttributedString
        let prizeDescription: NSAttributedString?
        let with: NSAttributedString
        let grayColor: NSColor
        let prizesInfo: NSAttributedString
        let participants: NSAttributedString?
        let country: NSAttributedString?
        let winner: NSAttributedString
        let channels: [(peer: Peer, text: NSAttributedString, color: NSColor)]
        let activity: NSColor?
        let scale: CGFloat
    }

    static let maxWidth: CGFloat = 300

    let source: Source
    let width: CGFloat
    let header: ChatHostSelectableText
    let prizes: ChatLoomDrawnGiveaway.Prizes?
    let prizesInfo: ChatHostSelectableText
    let participants: ChatHostSelectableText?
    let country: ChatHostSelectableText?
    let winner: ChatHostSelectableText
    let channels: [ChatLoomDrawnGiveaway.Channel]
    let channelsSize: NSSize
    let contentSize: CGSize

    static func handles(_ message: Message) -> Bool {
        guard message.media.count == 1 else { return false }
        return message.media.first is TelegramMediaGiveaway || message.media.first is TelegramMediaGiveawayResults
    }

    private static func sticker(months: Int32?, stars: Int64?) -> LocalAnimatedSticker {
        if let stars {
            if stars <= 1000 { return .premium_gift_3 }
            return stars < 2500 ? .premium_gift_6 : .premium_gift_12
        }
        switch months {
        case 12: return .premium_gift_12
        case 6: return .premium_gift_6
        default: return .premium_gift_3
        }
    }

    private static func flagEmoji(countryCode: String) -> String {
        let base: UInt32 = 127397
        var flagString = ""
        for v in countryCode.uppercased().unicodeScalars {
            guard let scalar = UnicodeScalar(base + v.value) else { continue }
            flagString.unicodeScalars.append(scalar)
        }
        return flagString
    }

    private static func countries(_ codes: [String]) -> String? {
        guard !codes.isEmpty else { return nil }
        let locale = appAppearance.locale
        let names: [String] = codes.map { id in
            locale.localizedString(forRegionCode: id).map { "\(flagEmoji(countryCode: id))\($0)" } ?? id
        }
        var countries = ""
        if names.count == 1, let country = names.first {
            countries = country
        } else {
            for i in 0 ..< names.count {
                countries.append(names[i])
                if i == names.count - 2 {
                    countries.append(L.chat.giveawayMessageCountriesLastDelimiter)
                } else if i < names.count - 2 {
                    countries.append(L.chat.giveawayMessageCountriesDelimiter)
                }
            }
        }
        let text = L.chat.giveawayMessageCountriesFrom(countries)
        return text.isEmpty ? nil : text
    }

    static func source(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool = true) -> Source? {
        guard handles(message) else { return nil }
        let context = interaction.interactionContext
        let chat = presentation.chat
        let text = chat.textColor(isIncoming, isBubbled)
        let gray = chat.grayText(isIncoming, isBubbled)
        let around = chat.bubbleBackgroundColor(isIncoming, isBubbled)
        func badge(premium: Bool, value: Int64) -> ChatLoomDrawnGiveaway.Badge {
            let string = ChatLoomDrawnGiveaway.badgeText(premium: premium, value: value)
            let under = premium ? presentation.colors.underSelectedColor : NSColor.white
            let layout = TextNode.layoutText(maybeNode: nil, NSAttributedString.initialize(string: string, color: under, font: .avatar(.small)), nil, 1, .middle,
                                             NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
            let size = NSMakeSize(layout.0.size.width + 16, layout.0.size.height + 7)
            return .init(text: string, size: NSMakeSize(max(size.height, size.width), size.height), fill: premium ? presentation.colors.accent : NSColor(0xFFAC04),
                         under: under, around: around)
        }
        func channels(_ ids: [PeerId]) -> [(peer: Peer, text: NSAttributedString, color: NSColor)] {
            ids.compactMap { message.peers[$0] }.map { peer in
                let main = context.peerNameColors.get(peer.namePeerColor ?? .blue).main
                return (peer, NSAttributedString.initialize(string: peer.displayTitle, color: isIncoming || !isBubbled ? main : presentation.colors.accentIconBubble_outgoing, font: .medium(.text)), main)
            }
        }
        func bold(_ attr: NSMutableAttributedString) -> NSAttributedString {
            attr.detectBoldColorInString(with: .medium(.text))
            return attr
        }
        let with = NSAttributedString.initialize(string: L.giveaway.with, color: gray, font: .normal(.text))
        switch message.media.first {
        case let media as TelegramMediaGiveaway:
            var months: Int32 = 0
            var stars: Int64?
            let badgeValue: Int64
            switch media.prize {
            case let .premium(value):
                months = value
                badgeValue = Int64(media.quantity)
            case let .stars(amount):
                stars = amount
                badgeValue = amount
            }
            let header = NSMutableAttributedString()
            _ = header.append(string: L.chat.giveawayMessagePrizeTitle, color: text, font: .medium(.text))
            let prizes = NSMutableAttributedString()
            if stars == nil {
                _ = prizes.append(string: L.chat.giveawayMessageSubscriptions(Int(media.quantity)), color: text, font: .normal(.text))
                _ = prizes.append(string: "\n", color: text, font: .normal(.text))
                _ = prizes.append(string: L.chat.giveawayMessageMonths(Int(months)), color: text, font: .normal(.text))
            } else if let stars {
                let starsString = L.chat.giveawayMessageStars(Int(stars))
                let winners = L.chat.giveawayMessageStarWinners(Int(media.quantity))
                _ = prizes.append(string: L.chat.giveawayMessageStarsPrizeText(starsString, winners), color: text, font: .normal(.text))
            }
            let participants = NSMutableAttributedString()
            _ = participants.append(string: media.flags.contains(.onlyNewSubscribers) ? L.chat.giveawayMessageParticipantsNew : L.chat.giveawayMessageParticipants,
                                    color: text, font: .normal(.text))
            let winner = NSMutableAttributedString()
            _ = winner.append(string: L.chat.giveawayMessageDateTitle, color: text, font: .medium(.text))
            _ = winner.append(string: "\n", color: text, font: .normal(.text))
            _ = winner.append(string: "\(stringForFullDate(timestamp: media.untilDate))", color: text, font: .normal(.text))
            let description = media.prizeDescription.map { prize -> NSAttributedString in
                let attr = NSMutableAttributedString()
                attr.append(string: "**\(media.quantity)** \(prize)", color: text, font: .normal(.text))
                return bold(attr)
            }
            let country = countries(media.countries).map { NSAttributedString.initialize(string: $0, color: text, font: .normal(.text)) }
            return Source(kind: .giveaway(media), message: message, isIncoming: isIncoming, sticker: sticker(months: months, stars: stars),
                          badge: badge(premium: stars == nil, value: badgeValue), header: bold(header), prizeDescription: description, with: with,
                          grayColor: gray, prizesInfo: bold(prizes), participants: bold(participants), country: country, winner: winner,
                          channels: channels(media.channelPeerIds), activity: chat.activityColor(isIncoming, isBubbled), scale: presentation.scaleFactor)
        case let media as TelegramMediaGiveawayResults:
            var months: Int32?
            var stars: Int64?
            let winnerString: String
            switch media.prize {
            case let .premium(value):
                months = value
                winnerString = L.chat.giveawayMessageWinnersInfo(Int(media.winnersCount))
            case let .stars(amount):
                stars = amount
                winnerString = L.chat.giveawayMessageWinnersInfoStar(Int(media.winnersCount), L.chat.giveawayMessageStars(Int(amount)))
            }
            let header = NSMutableAttributedString()
            _ = header.append(string: L.chat.giveawayMessageWinnersSelectedTitle(Int(media.winnersCount)), color: text, font: .medium(.text))
            let link = chat.linkColor(isIncoming, isBubbled)
            let prizes = NSMutableAttributedString()
            prizes.append(parseMarkdownIntoAttributedString(L.chat.giveawayMessageWinnersSelectedText(Int(media.winnersCount)),
                                                            attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: text),
                                                                                           bold: MarkdownAttributeSet(font: .bold(.text), textColor: text),
                                                                                           link: MarkdownAttributeSet(font: .normal(.text), textColor: link),
                                                                                           linkAttribute: { [weak interaction] contents in
                (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink(contents, { _ in
                    if let interaction { ChatHistoryRowActions.openReplyMessage(message, interaction: interaction) }
                }))
            })))
            let winner = NSMutableAttributedString()
            _ = winner.append(string: winnerString, color: text, font: .normal(.text))
            return Source(kind: .results(media), message: message, isIncoming: isIncoming, sticker: sticker(months: months, stars: stars),
                          badge: badge(premium: stars == nil, value: stars ?? Int64(media.winnersCount)), header: bold(header), prizeDescription: nil, with: with,
                          grayColor: gray, prizesInfo: bold(prizes), participants: nil, country: nil, winner: bold(winner),
                          channels: channels(media.winnersPeerIds), activity: nil, scale: presentation.scaleFactor)
        default:
            return nil
        }
    }

    private static func text(_ string: NSAttributedString, maxWidth: CGFloat, flush: CGFloat = 0.5, maxLines: Int? = nil,
                             interactions: TextViewInteractions = TextViewInteractions()) -> ChatHostSelectableText? {
        guard maxWidth > 0 else { return nil }
        var drawn = string
        var decorations: ChatCompactTextLayout.Decorations?
        if !ChatCompactTextItem.plain(string) {
            let found = ChatCompactTextLayout.Decorations(strokeLinks: false, isDomainLink: interactions.isDomainLink,
                                                          vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]), highlight: nil)
            decorations = found
            drawn = ChatCompactTextLayout.plainValues(string, keeping: found.vouchedKeys)
        }
        guard let host = ChatCompactTextLayout.body(drawn, maxWidth: maxWidth, flush: flush, decorations: decorations, maxLines: maxLines) else { return nil }
        return ChatHostSelectableText(host: host, string: drawn, interactions: interactions, mayItems: false, alwaysStaticItems: true)
    }

    static func make(_ source: Source, blockWidth: CGFloat) -> Self? {
        guard blockWidth.isFinite, blockWidth > 0 else { return nil }
        let width = min(blockWidth, maxWidth)
        let links: TextViewInteractions
        if case .results = source.kind {
            links = LinkHooks.shared.globalLinkExecutor()
        } else {
            links = TextViewInteractions()
        }
        guard let header = text(source.header, maxWidth: width), let prizesInfo = text(source.prizesInfo, maxWidth: width, interactions: links),
              let winner = text(source.winner, maxWidth: width) else { return nil }
        var participants: ChatHostSelectableText?
        if let string = source.participants {
            guard let layout = text(string, maxWidth: width) else { return nil }
            participants = layout
        }
        let w = max(header.layoutSize.width, prizesInfo.layoutSize.width, participants?.layoutSize.width ?? 0, winner.layoutSize.width)
        var country: ChatHostSelectableText?
        if let string = source.country {
            guard let layout = text(string, maxWidth: w) else { return nil }
            country = layout
        }
        var height: CGFloat = 100 + header.layoutSize.height + 5
        var prizes: ChatLoomDrawnGiveaway.Prizes?
        if let string = source.prizeDescription {
            guard let description = text(string, maxWidth: w), let with = text(source.with, maxWidth: 10_000), with.host.lines.count == 1 else { return nil }
            let size = NSMakeSize(w, with.layoutSize.height + description.layoutSize.height + 3)
            prizes = .init(description: description, with: with, size: size, grayColor: source.grayColor)
            height += size.height + 5
        }
        height += prizesInfo.layoutSize.height + 10
        if let participants {
            height += participants.layoutSize.height + 5
        }
        var texts: [ChatHostSelectableText] = []
        for channel in source.channels {
            guard let layout = text(channel.text, maxWidth: w - 46, flush: 0, maxLines: 1) else { return nil }
            texts.append(layout)
        }
        var rects: [CGRect] = []
        var point = CGPoint.zero
        var index = 0
        for layout in texts {
            let size = NSMakeSize(1 + 18 + 5 + layout.layoutSize.width + 5, 20)
            if point.x + size.width > w || index == 2, point.x != 0 {
                point.x = 0
                point.y += size.height + 5
                index = 0
            }
            rects.append(CGRect(origin: point, size: size))
            point.x = size.width + 5
            index += 1
        }
        var start = 0
        while start < rects.count {
            var end = start
            while end + 1 < rects.count, rects[end + 1].minY == rects[start].minY { end += 1 }
            let lineWidth = rects[end].maxX
            let startX = floorToScreenPixels(System.backingScale, (w - lineWidth) / 2)
            for i in start ... end {
                rects[i].origin.x = i == start ? startX : rects[i - 1].maxX + 5
            }
            start = end + 1
        }
        if let last = rects.last {
            height += last.maxY + 10
        }
        if let country {
            height += country.layoutSize.height + 10
        }
        height += winner.layoutSize.height
        if source.activity != nil {
            height += 10 + ChatLoomDrawnGiveaway.learnMoreHeight
        }
        let channels = zip(source.channels, zip(texts, rects)).map { channel, placed in
            ChatLoomDrawnGiveaway.Channel(peer: channel.peer, text: placed.0, rect: placed.1, color: channel.color)
        }
        let channelsSize = rects.last.map { NSMakeSize(w, $0.maxY) } ?? .zero
        return Self(source: source, width: width, header: header, prizes: prizes, prizesInfo: prizesInfo, participants: participants, country: country,
                    winner: winner, channels: channels, channelsSize: channelsSize, contentSize: CGSize(width: w, height: height))
    }

    func drawn() -> ChatLoomDrawnGiveaway.Card {
        ChatLoomDrawnGiveaway.Card(sticker: source.sticker, badge: source.badge, width: contentSize.width, header: header, prizes: prizes,
                                   prizesInfo: prizesInfo, participants: participants, channels: channels, channelsSize: channelsSize,
                                   country: country, winner: winner, learnMore: source.activity, scale: source.scale)
    }
}
