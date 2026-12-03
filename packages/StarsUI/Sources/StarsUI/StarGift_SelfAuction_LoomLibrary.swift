import AppKit
import FoundationUtils
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import UniqueGiftBackground

enum StarGift_SelfAuction_LoomLibrary {
    struct Attributes: Equatable {
        let model: StarGift.UniqueGift.Attribute?
        let backdrop: StarGift.UniqueGift.Attribute?
        let pattern: StarGift.UniqueGift.Attribute?

        func upgradedGift(for gift: StarGift) -> StarGift.UniqueGift {
            .init(id: 0, giftId: gift.giftId, title: gift.title, number: 0, slug: "", owner: .name(""),
                  attributes: [model, backdrop, pattern].compactMap { $0 },
                  availability: .init(issued: 0, total: 0), giftAddress: nil, resellAmounts: nil,
                  resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil,
                  valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil,
                  minOfferStars: nil, craftChancePermille: nil)
        }

        var headerBackdrop: UniqueGiftBackgroundContent? {
            guard case let .backdrop(_, _, inner, outer, patternColor, _, _) = backdrop else { return nil }
            return .init(colors: .init(center: inner, edge: outer, pattern: patternColor), pattern: pattern?.file.map { .file($0) })
        }
    }

    static func auctionRecord(dropSize: Int32?, status: GiftAuctionContext.State.AuctionState?) -> Value {
        guard let status else { return .null }
        if case let .ongoing(_, _, endDate, _, _, _, _, giftsLeft, _, dropsTotal, _, _) = status {
            return .record([
                "endDate": .int(Int(endDate)),
                "dropSize": dropSize.map { .int(Int($0)) } ?? .null,
                "giftsLeft": .int(Int(giftsLeft)),
                "dropsTotal": .int(Int(dropsTotal)),
            ])
        }
        return .record(["dropSize": dropSize.map { .int(Int($0)) } ?? .null])
    }

    static func make(
        context: any AccountContextProtocol,
        gift: StarGift,
        attributes: [StarGift.UniqueGift.Attribute],
        giftAuctionContext: GiftAuctionContext? = nil,
        fixture: (attributes: Attributes, auction: GiftAuctionContext.State.AuctionState?)? = nil
    ) -> (libraries: LoomLibraries, layers: LoomHostedLayerFactory, images: LoomImageSource) {
        let preview = Preview(context: context, gift: gift)
        let models = attributes.filter { $0.attributeType == .model }
        let backdrops = attributes.filter { $0.attributeType == .backdrop }
        let patterns = attributes.filter { $0.attributeType == .pattern }
        let genericGift = gift.generic
        let libraries = LoomLibraries([LoomTelegramLibraries.starGiftSelfAuction, LoomTelegramLibraries.calls])

        libraries.implement("calls.countdown") { args in
            .string(args.first?.asInt.map { timerText($0) } ?? "")
        }
        libraries.implementSource("selfAuction.preview") { [weak context] _, _, update in
            guard let context else { return {} }
            let selection = fixture?.attributes ?? Attributes(model: models.randomElement(), backdrop: backdrops.randomElement(), pattern: patterns.randomElement())
            update(preview.record(selection, timeDifference: context.timeDifference))
            return {}
        }
        libraries.implementSource("selfAuction.auction") { [weak context] _, _, update in
            if let fixture {
                update(auctionRecord(dropSize: genericGift?.auctionGiftsPerRound, status: fixture.auction))
                return {}
            }
            guard let context, let giftAuctionContext else { return {} }
            let disposable = DisposableSet()
            for file in models.compactMap(\.file) {
                disposable.add(freeMediaFileInteractiveFetched(context: context, fileReference: .standalone(media: file)).start())
            }
            disposable.add((giftAuctionContext.state |> deliverOnMainQueue).start(next: { state in
                update(auctionRecord(dropSize: genericGift?.auctionGiftsPerRound, status: state?.auctionState))
            }))
            return { disposable.dispose() }
        }
        libraries.implementAction("selfAuction.openBid") { [weak context] _, call in
            guard let context, let genericGift, let giftAuctionContext, let modal = Star_AuctionBidController(context: context, peerId: context.peerId, gift: genericGift, auctionContext: giftAuctionContext) else { return }
            let window = (call.origin as? NSView)?.window as? Window ?? context.window
            showModal(with: modal, for: window)
        }
        libraries.implementAction("selfAuction.openAuctionInfo") { [weak context] _, call in
            guard let context, let genericGift, let modal = Star_AuctionInfoController(context: context, gift: genericGift) else { return }
            let window = (call.origin as? NSView)?.window as? Window ?? context.window
            showModal(with: modal, for: window)
        }
        libraries.implementAction("selfAuction.openGiftGuide") { [weak context] args, call in
            guard let context, let modal = StarGift_LearnAboutGifts(context: context) else { return }
            let view = call.origin as? LoomView
            let window = view?.window as? Window ?? context.window
            let anchorId = args.first?.asString
            showModal(with: modal, for: window, morphSource: { [weak view] in
                anchorId.flatMap { view?.interactionView(id: $0) }
            })
        }
        return (libraries, preview.layers, preview.images)
    }

    private final class Preview {
        private weak var context: (any AccountContextProtocol)?
        private let gift: StarGift
        private let cards: GiftCardsLoom
        private let avatars: LoomPeerAvatars
        let images: UniqueGiftLoomImages
        private var backdrop = ""
        private var artwork: Attributes?
        private var generation = 0
        private var limited: Value = .null
        private var upgraded: Value = .null
        private var modelKey = ""

        init(context: any AccountContextProtocol, gift: StarGift) {
            self.context = context
            self.gift = gift
            let cards = GiftCardsLoom(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
            self.cards = cards
            self.avatars = LoomPeerAvatars(account: context.account, fallback: cards.images, placeholderFont: { _ in .avatar(36) })
            self.images = UniqueGiftLoomImages(context: context, fallback: avatars)
        }

        func record(_ selection: Attributes, timeDifference: TimeInterval) -> Value {
            let peer = context?.myPeer
            if let peer { avatars.update([peer]) }
            if artwork != selection {
                artwork = selection
                generation += 1
                cards.reset()
                if let generic = gift.generic {
                    let option = PeerStarGift(media: generic.file, stars: 0, limited: true, native: gift)
                    limited = cards.record(.initialize(option, preview: true, customText: L.starGift.selfAuctionLimited), key: "self-auction-limited")
                }
                let collectible = selection.upgradedGift(for: gift)
                if let model = collectible.file {
                    let option = PeerStarGift(media: model, stars: 0, limited: true, native: .unique(collectible))
                    let key = "self-auction-upgraded-\(generation)"
                    upgraded = cards.record(.initialize(option, preview: true, customText: L.starGift.selfAuctionUpgraded), key: key, backdropCenter: 62)
                } else {
                    upgraded = .null
                }
                backdrop = selection.headerBackdrop.map { images.backdrop($0, style: .header(patternCenterY: 96), fades: generation > 1) } ?? ""
                modelKey = selection.model?.file.map { "selfAuctionModel:\($0.fileId.id)" } ?? ""
            }
            return .record([
                "ready": .bool(true),
                "name": .string(peer?.displayTitle ?? ""),
                "avatar": .string(peer.map { LoomPeerAvatars.name($0.id) } ?? ""),
                "startDate": gift.generic?.auctionStartDate.map { .int(Int($0)) } ?? .null,
                "timeDifference": .double(timeDifference),
                "backdrop": .string(backdrop),
                "artworkRevision": .int(generation),
                "model": .string(modelKey),
                "limited": limited,
                "upgraded": upgraded,
            ])
        }

        var layers: LoomHostedLayerFactory {
            { [weak self] element in
                guard let self, let context = self.context else { return nil }
                let key = element.style.image
                if key == self.modelKey, let model = self.artwork?.model?.file {
                    return GiftStickerHost(account: context.account, file: model, playPolicy: .loop)
                }
                return self.cards.layers(element)
            }
        }
    }
}
