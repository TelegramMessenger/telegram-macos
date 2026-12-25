import ChatModeTypes
import InlineStickerLayer
import Foundation; import FeatureNavigation
import InputDataUI
import LoomCore
import PlatformServices
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

public final class GiftOrder: LoomBoundLibrary, LoomGiftOrder {
    private let context: any AccountContextProtocol
    private let option: GiftCardAsset
    private let peer: EnginePeer
    private let myPeer: EnginePeer
    private let disallowedGifts: TelegramDisallowedGifts
    private let session = StarPurchaseSession()
    public let profile: ProfileGiftsContext
    public var auction: GiftAuctionContext?
    public var gift: StarGift.Gift? { option.nativeStarGift }
    public var recipient: PeerId { peer.id }
    public var starsOption: CachedPremiumGiftOption? {
        option.starProduct.map { CachedPremiumGiftOption(months: $0.months, currency: $0.giftOption.currency, amount: $0.giftOption.amount, botUrl: nil, storeProductId: $0.giftOption.storeProductId) }
    }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peer: EnginePeer = arguments.native("peer"),
              let option = arguments.native("option", as: GiftCardAsset.self) ?? arguments.native("gift", as: StarGift.Gift.self).map({ GiftCardAsset.initialize($0, preview: true) }),
              option.nativeStarGift != nil || option.payment != nil else { return nil }
        (self.context, self.option, self.peer, disallowedGifts) = (context, option, peer, arguments.native("restrictions") ?? [])
        profile = arguments.native("profile") ?? ProfileGiftsContext(account: context.account, peerId: peer.id)
        myPeer = context.myPeer.map(EnginePeer.init) ?? peer
        if let gift = option.nativeStarGift, gift.isAuction { auction = GiftAuctionContext(account: context.account, gift: .generic(gift)) }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars.update([myPeer._asPeer()])
        avatars.inlineEmoji = { [weak context] id, size, tint in
            context.flatMap { LoomAnimatedEmoji.make(id, size: size, tint: tint, context: $0) }
        }
        screen.state["recipientIsAccount"] = .bool(peer.id == context.peerId)
        screen.stickers = gift.map { [$0.file] } ?? []
        screen.layers = GiftStickerHost.layers(context) { [weak self] in $0 == "preview" ? self?.gift?.file : nil }
        screen.images = avatars
    }

    public func attach(_ screen: LoomScreenController) {
        guard let product = option.payment else { return }
        _ = screen.hostObject("premiumGift") { PremiumGiftOrder(context: context, recipient: peer.id, product: product) }
    }

    public var appearance: Signal<LoomRecord, NoError> {
        var revision = 0
        return appearanceSignal |> deliverOnMainQueue |> map { [self] _ in
            revision += 1
            return fields(revision)
        }
    }

    private func fields(_ rev: Int) -> LoomRecord {
        let presentation = theme.withUpdatedChatMode(true)
        var fields: LoomRecord = [
            "peerId": .string(String(peer.id.toInt64())),
            "myPeerId": .string(String(myPeer.id.toInt64())),
            "isChannel": .bool(peer._asPeer().isChannel),
            "peerTitle": .string(peer._asPeer().displayTitle),
            "peerCompactTitle": .string(peer._asPeer().compactDisplayTitle),
            "myName": .string(myPeer._asPeer().compactDisplayTitle),
            "liteAnimations": .bool(context.isLite(.animations)),
            "reduceMotion": .bool(Platform.current.accessibility.reduceMotion),
            "isDark": .bool(presentation.colors.isDark),
            "serviceTextColor": .string(StarGiftLoomFormat.hex(presentation.chatServiceItemTextColor)),
            "serviceBlurTint": .string(StarGiftLoomFormat.hex(presentation.blurServiceColor)),
            "barTrackColor": .string(StarGiftLoomFormat.hex(theme.colors.grayForeground)),
            "appearanceRev": .int(rev),
            "timeDifference": .int(Int(context.timestamp) - Int(Date().timeIntervalSince1970)),
        ]

        if option.nativeStarGift != nil {
            fields["preview"] = .bool(option.preview)
            fields["disallowsUnique"] = .bool(disallowedGifts.contains(.unique))
            fields["ribbonGlass"] = .bool(Platform.current.glass.enabled)
            fields["decimalSeparator"] = .string(SystemLanguage.formats.decimalSeparator ?? ".")
        } else if let premiumOption = option.payment {
            let starOption = option.starProduct
            fields["kind"] = .string("premium")
            fields["premiumMonths"] = .int(Int(premiumOption.months))
            let price = premiumOption.priceCurrencyAndAmount
            fields["premiumCurrency"] = .string(price.currency)
            fields["premiumAmount"] = .int(Int(price.amount))
            fields["premiumStarAmount"] = starOption.map { .int(Int($0.priceCurrencyAndAmount.amount)) } ?? .null
            fields["premiumStarOptionAmount"] = starOption.map { .int(Int($0.giftOption.amount)) } ?? .null
        }

        return fields
    }

    public func purchase(_ count: Int, make: @escaping () -> Signal<SendBotPaymentResult, BotPaymentFormRequestError>) -> Signal<SendBotPaymentResult, BotPaymentFormRequestError>? {
        starGiftPurchaseSignal(count: count, session: session, make: make)
    }

    public func failure(_ error: SendBotPaymentFormError) -> Value { .list(StarsPaymentFormFailure(error).previewArguments) }

    public func refresh() {
        context.starsContext.load(force: true)
        context.starsSubscriptionsContext.load(force: true)
    }

    public func showRecipient() {
        if peer._asPeer().isChannel { AppActions.perform(.featureOpenProfileGifts, context, (peer.id, profile)) }
        else { context.pushChat(peer.id, additional: true, reuse: .focus(.CenterEmpty)) }
    }

    public func marketplace(_ call: LoomCall) {
        guard let gift else { return }
        LoomScreens.present("stars.marketplace", context: context, native: ["gift": gift, "peerId": peer.id], window: call.window(in: context))
    }

    public func preview(_ traits: StarGiftUpgradePreview, _ call: LoomCall) {
        guard let gift, let modal = LoomScreens.modal("stars.gift.nft", context: context, native: ["gift": StarGift.generic(gift), "source": StarGiftNftSource.preview(peer, traits)]) else { return }
        LoomScreens.present(modal, for: call.window(in: context))
    }

    public func bid(_ hidden: Bool, _ text: String, _ entities: [MessageTextEntity], _ call: LoomCall) -> Bool {
        guard let gift, gift.isAuction, let auction,
              let request = GiftBidRequest(context: context, auction: auction, peerId: peer.id, hideName: hidden, text: text, entities: entities) else { return false }
        return LoomScreens.present("stars.auctionbid", context: context, native: ["request": request], window: call.window(in: context)) != nil
    }

    public func author(_ peer: EnginePeer, _ about: EnginePeerCachedInfoItem<String?>, _ anchor: String, _ call: LoomCall) {
        guard let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: anchor), let event = Platform.current.input.currentEvent else { return }
        let window = call.window(in: context)
        let avatar = AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer._asPeer()) ?? nil
        let items = giftAuthorMenuItems(title: peer._asPeer().displayTitle, username: peer.addressName, about: about, avatar: avatar) { [weak context] in
            guard let context else { return }
            LoomModals.closeAll(in: window)
            context.pushChat(peer.id)
        }
        LoomMenuHost.present(items, event: event, for: anchor)
    }
}
