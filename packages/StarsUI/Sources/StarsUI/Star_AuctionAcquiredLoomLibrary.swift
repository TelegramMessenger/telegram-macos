import AppKit
import InlineStickerLayer
import HiddenChatHooks
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Localization
import Postbox
import ShortPeerRow
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum Star_AuctionAcquiredLoomLibrary {
    struct Item {
        let peer: EnginePeer
        let date: Int32
        let bidAmount: Int64
        let round: Int32
        let position: Int32
    }

    static func make(context: any AccountContextProtocol, gift: StarGift.Gift, gifts: [GiftAuctionAcquiredGift]) -> (state: [String: Value], libraries: LoomLibraries, images: LoomImageSource) {
        make(context: context, gift: gift, items: gifts.map { Item(peer: $0.peer, date: $0.date, bidAmount: $0.bidAmount, round: $0.round, position: $0.position) })
    }

    static func make(context: any AccountContextProtocol, gift: StarGift.Gift, items gifts: [Item]) -> (state: [String: Value], libraries: LoomLibraries, images: LoomImageSource) {
        let hiddenChats = FeatureHiddenChatsHooks.context(for: context.account).current
        let visible = gifts.filter { hiddenChats.allowsActivity(from: $0.peer.id) }

        let libraries = LoomLibraries([LoomTelegramLibraries.auctionAcquired])
        let allowed = Set(visible.map(\.peer.id))
        libraries.implementAction("auctionAcquired.openPeer") { args, _ in
            guard let packed = Int64(args.first?.text ?? "") else { return }
            let peerId = PeerId(packed)
            guard allowed.contains(peerId) else { return }
            AppActions.perform(.starsOpenPeerInfo, context, peerId)
        }

        let artwork = LoomImagePipeline()
        let account = context.account
        artwork.register("emoji:auctionAcquiredGift") { _, size, _, update in
            let sticker = InlineStickerItemLayer(account: account, file: gift.file, size: size, playPolicy: .loop, contentDidUpdate: { update($0, false) })
            sticker.isPlayable = true
            return { sticker.isPlayable = false }
        }
        artwork.register("auctionAcquiredStar") { _, _, _, update in
            update(TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(), true)
            return nil
        }
        let images = LoomPeerAvatars(account: account, fallback: artwork, placeholderFont: { _ in .avatar(6) })
        images.update(visible.map { $0.peer._asPeer() })

        let title = gift.title ?? ""
        let perRound = gift.auctionGiftsPerRound ?? 0
        let items: [Value] = visible.map { item in
            .record([
                "id": .string("\(item.round)"),
                "title": .string(title),
                "number": .string("\(item.position * item.round * perRound)"),
                "round": .string("\(item.round)"),
                "peerId": .string(String(item.peer.id.toInt64())),
                "peerTitle": .string(item.peer._asPeer().compactDisplayTitle),
                "avatar": .string(LoomPeerAvatars.name(item.peer.id)),
                "date": .string(stringForFullDate(timestamp: item.date)),
                "amount": .string(item.bidAmount.formattedWithSeparator),
                "place": .int(Int(item.position)),
            ])
        }

        var leftWidth: CGFloat = 0
        for label in [L.star.auctionAcquiredRecipient, L.star.transactionDate, L.star.auctionAcquiredAcceptedBid] {
            let text = NSAttributedString.initialize(string: label, color: theme.colors.text, font: .normal(.text))
            let width = TextSystem.shapeAttributedText(text, maxWidth: 340 / 1.5 - 40, alignment: .natural)?.size.width ?? 0
            leftWidth = max(leftWidth, 10 + ceil(width) + 10)
        }

        return (["items": .list(items), "total": .int(gifts.count), "leftWidth": .double(Double(leftWidth))], libraries, images)
    }
}
