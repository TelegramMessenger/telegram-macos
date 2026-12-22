import Foundation
import ChatCore
import ChatDrawnRows
import LocalAnimations
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import Colors; import FoundationUtils
import InputView
import InputTextView
import InlineStickerLayer
import LoomUI
import ChatModeTypes

public struct ChatCompactGiveawayCard {
    public enum Kind {
        case giveaway(TelegramMediaGiveaway)
        case results(TelegramMediaGiveawayResults)
    }

    public struct Source {
        public let kind: Kind
        public let sticker: LocalAnimatedSticker
        public let badge: ChatLoomDrawnGiveaway.Badge
        public let header: ChatTextSpans
        public let prizeDescription: ChatTextSpans?
        public let with: ChatTextSpans
        public let grayColor: PlatformColor
        public let prizesInfo: ChatTextSpans
        public let participants: ChatTextSpans?
        public let country: ChatTextSpans?
        public let winner: ChatTextSpans
        public let channels: [(peer: Peer, text: ChatTextSpans, color: PlatformColor)]
        public let activity: PlatformColor?
        public let scale: CGFloat
    }

    public static let maxWidth: CGFloat = 300

    public let source: Source
    public let width: CGFloat
    public let header: ChatHostSelectableText
    public let prizes: ChatLoomDrawnGiveaway.Prizes?
    public let prizesInfo: ChatHostSelectableText
    public let participants: ChatHostSelectableText?
    public let country: ChatHostSelectableText?
    public let winner: ChatHostSelectableText
    public let channels: [ChatLoomDrawnGiveaway.Channel]
    let plan: LoomRecord
    let action: TelegramTextLayout?
    public let contentSize: CGSize

    public static func handles(_ message: Message) -> Bool {
        guard message.media.count == 1 else { return false }
        return message.media.first is TelegramMediaGiveaway || message.media.first is TelegramMediaGiveawayResults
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

    private static func countryNames(_ codes: [String]) -> [Value] {
        let locale = appAppearance.locale
        return codes.map { id in
            .string(locale.localizedString(forRegionCode: id).map { "\(flagEmoji(countryCode: id))\($0)" } ?? id)
        }
    }

    public static func source(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool = true) -> Source? {
        guard handles(message) else { return nil }
        let context = interaction.interactionContext
        let chat = presentation.chat
        let text = chat.bubble(isIncoming, isBubbled).text
        let gray = chat.bubble(isIncoming, isBubbled).grayText
        let around = chat.bubble(isIncoming, isBubbled).bubbleBackground
        func badge(premium: Bool, string: String) -> ChatLoomDrawnGiveaway.Badge {
            let under = premium ? presentation.colors.underSelectedColor : PlatformColor.white
            let layout = LoomCoreTextBackend.LabelLayout(.init(string, font: .avatar(.small), color: under.cgColor), truncation: .middle)
            let size = NSMakeSize(layout.size.width + 16, layout.size.height + 7)
            return .init(text: string, size: NSMakeSize(max(size.height, size.width), size.height), fill: premium ? presentation.colors.accent : PlatformColor(0xFFAC04),
                         under: under, around: around)
        }
        func channels(_ ids: [PeerId]) -> [(peer: Peer, text: ChatTextSpans, color: PlatformColor)] {
            ids.compactMap { message.peers[$0] }.map { peer in
                let main = context.peerNameColors.get(peer.namePeerColor ?? .blue).main
                return (peer, ChatTextSpans(peer.displayTitle, color: isIncoming || !isBubbled ? main : presentation.colors.accentIconBubble_outgoing, font: .medium(.text)), main)
            }
        }
        let kind: Kind
        let prize: (months: Int32?, stars: Int64?)
        let quantity: Int32
        let peers: [PeerId]
        var facts: [String: Value] = [:]
        switch message.media.first {
        case let media as TelegramMediaGiveaway:
            kind = .giveaway(media)
            quantity = media.quantity
            peers = media.channelPeerIds
            switch media.prize {
            case let .premium(months): prize = (months, nil)
            case let .stars(stars): prize = (nil, stars)
            }
            facts["newSubscribers"] = .bool(media.flags.contains(.onlyNewSubscribers))
            facts["description"] = media.prizeDescription.map(Value.string) ?? .null
            facts["countries"] = .list(countryNames(media.countries))
        case let media as TelegramMediaGiveawayResults:
            kind = .results(media)
            quantity = media.winnersCount
            peers = media.winnersPeerIds
            switch media.prize {
            case let .premium(months): prize = (months, nil)
            case let .stars(stars): prize = (nil, stars)
            }
            facts["results"] = .bool(true)
        default:
            return nil
        }
        facts["months"] = prize.months.map { .int(Int($0)) } ?? .null
        facts["stars"] = prize.stars.map { .int(Int($0)) } ?? .null
        facts["quantity"] = .int(Int(quantity))
        guard let plan = ChatCompactGiveawayPresentation.record("present", [.record(facts)], slot: "plan"),
              let sticker = plan["sticker"]?.asString.flatMap(LocalAnimatedSticker.init(rawValue:)),
              let badgeText = plan["badge"]?.asString, let headerText = plan["header"]?.asString,
              let prizeText = plan["prize"]?.asString, let winnerText = plan["winner"]?.asString,
              let withText = plan["with"]?.asString else { return nil }
        func styled(_ string: String, font: LoomFont = .normal(.text)) -> ChatTextSpans {
            ChatTextSpans(boldMarked: string, color: text, font: font, bold: .medium(.text))
        }
        let with = ChatTextSpans(withText, color: gray, font: .normal(.text))
        let prizesInfo: ChatTextSpans
        let winner: ChatTextSpans
        let activity: PlatformColor?
        switch kind {
        case let .giveaway(media):
            prizesInfo = styled(prizeText)
            winner = styled("**" + winnerText + "**\n" + stringForFullDate(timestamp: media.untilDate))
            activity = chat.bubble(isIncoming, isBubbled).activity
        case .results:
            prizesInfo = ChatTextSpans(boldMarked: prizeText, color: text, font: .normal(.text), bold: .medium(.text),
                                       linkColor: chat.bubble(isIncoming, isBubbled).link) { [weak interaction] contents in
                LinkHooks.shared.callbackLink(contents, { _ in
                    if let interaction { ChatHistoryRowActions.openReplyMessage(message, interaction: interaction) }
                })
            }
            winner = styled(winnerText)
            activity = nil
        }
        return Source(kind: kind, sticker: sticker, badge: badge(premium: plan["premium"]?.isTruthy == true, string: badgeText),
                      header: styled(headerText, font: .medium(.text)), prizeDescription: plan["description"]?.asString.map { styled($0) },
                      with: with, grayColor: gray, prizesInfo: prizesInfo, participants: plan["participants"]?.asString.map { styled($0) },
                      country: plan["country"]?.asString.map { ChatTextSpans($0, color: text, font: .normal(.text)) }, winner: winner,
                      channels: channels(peers), activity: activity, scale: presentation.scaleFactor)
    }

    private static func text(_ string: ChatTextSpans, maxWidth: CGFloat, alignment: LoomTextAlignment = .center, maxLines: Int = 0,
                             interactions: TextViewInteractions = TextViewInteractions()) -> ChatHostSelectableText? {
        guard maxWidth > 0 else { return nil }
        return ChatHostSelectableText(string, width: maxWidth, lines: maxLines, alignment: alignment, interactions: interactions, alwaysStaticItems: true)
    }

    public static func make(_ source: Source, blockWidth: CGFloat) -> Self? {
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
        var prizes: ChatLoomDrawnGiveaway.Prizes?
        if let string = source.prizeDescription {
            guard let description = text(string, maxWidth: w), let with = text(source.with, maxWidth: 10_000), with.host.lines.count == 1 else { return nil }
            prizes = .init(description: description, with: with)
        }
        var texts: [ChatHostSelectableText] = []
        for channel in source.channels {
            guard let layout = text(channel.text, maxWidth: w - 46, alignment: .natural, maxLines: 1) else { return nil }
            texts.append(layout)
        }
        let action = source.activity.map { ChatLoomDrawnContact.actionLayout(L.chat.messageGiveawayLearnMore, color: $0) }
        let size = ChatHistoryStatus.size
        let sizes: Value = [
            "header": size(header.layoutSize), "prize": size(prizesInfo.layoutSize), "winner": size(winner.layoutSize),
            "description": size(prizes?.description.layoutSize), "separator": size(prizes?.with.layoutSize), "border": .double(CGFloat.borderSize),
            "participants": size(participants?.layoutSize), "country": size(country?.layoutSize),
            "title": size(action?.layoutSize), "badge": size(source.badge.size)
        ]
        guard let layout = ChatCompactGiveawayPresentation.record("measure", [
            .double(w), .double(System.backingScale), sizes, .list(texts.map { size($0.layoutSize) })
        ], slot: "measurement"), let frames = layout["channels"]?.asList, frames.count == texts.count else { return nil }
        var channels: [ChatLoomDrawnGiveaway.Channel] = []
        for (index, channel) in source.channels.enumerated() {
            guard case let .record(frame) = frames[index] else { return nil }
            channels.append(.init(peer: channel.peer, text: texts[index], plan: frame, color: channel.color))
        }
        return Self(source: source, width: width, header: header, prizes: prizes, prizesInfo: prizesInfo, participants: participants, country: country,
                    winner: winner, channels: channels, plan: layout, action: action, contentSize: CGSize(width: w, height: layout.dimension("height")))
    }
}

enum ChatCompactGiveawayPresentation {
    static let document = ChatPresentationDocument("chat.giveaway.bubble", bundle: .module)

    static func record(_ handler: String, _ args: [Value], slot: String) -> LoomRecord? {
        guard case let .record(plan)? = document.value(handler, args, slot: slot) else { return nil }
        return plan
    }
}
