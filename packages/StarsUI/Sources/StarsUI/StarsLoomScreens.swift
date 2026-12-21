import AppKit
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import LoomAppKit; import TelegramTheme
import SwiftSignalKit
import TelegramMedia
import UniqueGiftBackground

public enum StarsLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("stars.gift.nft", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context else { return nil }
            if let profile: ProfileGiftsContext.State.StarGift = args.native("profileGift"), let unique = profile.gift.unique, let peer: EnginePeer = args.native("peer") {
                return GiftPresentation.make(context: context, gift: profile.gift, source: .quickLook(peer, unique),
                    purpose: profileGiftPurpose(profile, sender: profile.fromPeer, refunded: profile.isRefunded), giftsContext: args.native("giftsContext"),
                    pinnedInfo: profile.reference.map { .init(pinnedInfo: profile.pinnedToTop, reference: $0) })
            }
            guard let gift: StarGift = args.native("gift"), let source: StarGiftNftSource = args.native("source") else { return nil }
            return GiftPresentation.make(context: context, gift: gift, source: source, transaction: args.native("transaction"), purpose: args.native("purpose"),
                giftsContext: args.native("giftsContext"), resaleContext: args.native("resaleContext"), pinnedInfo: args.native("pinnedInfo"),
                toPeerId: args.state["toPeerId"]?.asString.flatMap(Int64.init).map { PeerId($0) }, acceptsOnchainGift: args.state["acceptsOnchainGift"]?.isTruthy == true, onPurchase: args.native("onPurchase"))
        }
        LoomScreenRegistry.registerScreen("stars.transaction", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let id = args.state["fromPeerId"]?.asString.flatMap(Int64.init), let transaction: StarsContext.State.Transaction = args.native("transaction") else { return nil }
            return StarReceipt.make(context: context, fromPeerId: PeerId(id), peer: args.native("peer"), transaction: transaction,
                purpose: args.native("purpose") ?? .payment, reference: args.native("reference"), profileContext: args.native("profileContext"),
                currency: args.native("currency") ?? .stars, transactionUpdates: args.native("transactionUpdates"))
        }
        LoomScreenRegistry.registerScreen("stars.list", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context else { return nil }
            let source: Star_ListScreenSource = args.native("source") ?? .buy(suffix: args.state["suffix"]?.asString, amount: args.state["amount"]?.asInt.map { Int64($0) })
            return StarsScreenContext(context: context, currency: args.native("currency") ?? .stars, source: source, analyticsContext: args.native("analyticsContext"), onPurchased: args.native("onPurchased")).configuration
        }
        LoomScreenRegistry.registerScreen("stars.gift.sell", bundle: .module, requiresAccount: true, make: sale)
        LoomScreenRegistry.registerScreen("stars.gift.add_message", bundle: .module, requiresAccount: true, make: message)
        LoomScreenRegistry.registerScreen("stars.purchase", bundle: .module, requiresAccount: true, make: purchase)
        LoomScreenRegistry.registerScreen("stars.reaction", bundle: .module, requiresAccount: true, make: reaction)
        LoomScreenRegistry.register("stars.auction.info", bundle: .module)
        LoomScreenRegistry.register("stars.gift.craft.info", bundle: .module)
        LoomScreenRegistry.registerScreen("stars.marketplace", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return GiftResaleAssets(context: context, peerId: arguments.native("peerId") ?? context.peerId,
                gift: arguments.native("gift"), craftGiftsContext: arguments.native("craftContext"),
                excludedReferences: arguments.native("excluded") ?? [], craftPickerMode: arguments.native("mode") ?? "",
                validateGift: arguments.native("validate"), selectGift: arguments.native("select")).configuration(marketLink: arguments.native("marketLink") ?? [:])
        }
        LoomScreenRegistry.register("stars.gifting.confirm", bundle: .module)
        LoomScreenRegistry.registerScreen("stars.gifting", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let peerId = arguments.native("peerId", as: PeerId.self) ?? arguments.state["recipient"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else { return nil }
            let assets = GiftCatalogAssets(context: context, peerId: peerId, profile: arguments.native("profile"))
            return LoomScreenConfiguration(state: ["selfGift": .bool(peerId == context.peerId), "birthday": .bool(arguments.native("birthday") ?? false)],
                media: StarsSceneView.media, layers: assets.cards.layers, images: assets.cards.images, configure: { controller in
                    guard let screen = (controller as? LoomScreenModal)?.screen else { return }
                    assets.stickers = screen.stickerFiles
                    _ = screen.hostObject("giftCatalog") { assets }
                    _ = screen.hostObject("giftUpgrade") { assets.preview }
                })
        }
        LoomScreenRegistry.registerScreen("stars.gift.preview", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let peer = arguments.native("peer", as: EnginePeer.self),
                  let option = arguments.native("option", as: GiftCardAsset.self) ?? arguments.native("gift", as: StarGift.Gift.self).map({ GiftCardAsset.initialize($0, preview: true) }),
                  option.nativeStarGift != nil || option.payment != nil else { return nil }
            return GiftOrder(context: context, option: option, peer: peer,
                disallowedGifts: arguments.native("restrictions") ?? [], profile: arguments.native("profile")).configuration
        }
        LoomScreenRegistry.registerScreen("stars.gift_model_builder", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let gift = arguments.native("gift", as: StarGift.self) else { return nil }
            let images = UniqueGiftLoomImages(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
            let fetches = MetaDisposable()
            let models = LoomStickerFiles()
            let layers: LoomHostedLayerFactory = { element in
                let name = element.style.image
                guard name.hasPrefix("giftHeroSticker:"), let id = Int64(name.dropFirst("giftHeroSticker:".count)) else { return nil }
                return GiftStickerHost(account: context.account, reportsLoaded: true) { models.file(id: id) }
            }
            var options: [String: Value] = ["title": .string(gift.title), "initialSection": arguments.state["sectionName"] ?? .null,
                                  "onlyCraftedModels": arguments.state["onlyCrafted"] ?? false, "seed": .int(Int.random(in: 1...0x3fffffff))]
            if case let .unique(unique) = gift {
                options["preset"] = .list(unique.attributes.map {
                    ["kind": .string($0.tableHeading?.id ?? "originalInfo"), "name": .string($0.name)]
                })
            }
            return LoomScreenConfiguration(state: ["giftId": .int(Int(gift.giftId)), "options": .record(options)], layers: layers, images: images, onClose: fetches.dispose, configure: { controller in
                guard let screen = (controller as? LoomScreenModal)?.screen else { return }
                images.onHeaderReady = { [weak screen] name in _ = screen?.handle("backdropReady", [.string(name)]) }
                _ = screen.hostObject("giftUpgrade") {
                    GiftUpgradePreview(id: gift.giftId) { [files = screen.stickerFiles] attributes in
                        let jobs = DisposableSet()
                        fetches.set(jobs)
                        for attribute in attributes {
                            guard let file = attribute.file else { continue }
                            files.register(file)
                            if case .model = attribute { models.register(file) }
                            if case .pattern = attribute { images.registerPattern(.file(file)) }
                            jobs.add(freeMediaFileInteractiveFetched(context: context, fileReference: .standalone(media: file)).startStandalone())
                        }
                        return true
                    }
                }
            })
        }
        LoomScreenRegistry.register("stars.auction.acquired", bundle: .module)
        LoomScreenRegistry.register("stars.giftsabout", bundle: .module)
        LoomScreenRegistry.registerScreen("stars.promo", bundle: .module, requiresAccount: true) { _, _ in
            LoomScreenConfiguration(media: StarsSceneView.media)
        }
        LoomScreenRegistry.register("stars.app_examples", bundle: .module)
        LoomScreenRegistry.register("stars.ton_withdrawal_destination", bundle: .module)
        LoomScreenRegistry.registerScreen("stars.gift_offer", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.account as? any AccountContextProtocol,
                  let peer = arguments.native("peer", as: EnginePeer.self),
                  let gift = arguments.native("gift", as: StarGift.UniqueGift.self) else {
                return nil
            }
            return LoomScreenConfiguration(state: ["details": [
                "giftTitle": .string(gift.title), "giftNumber": .int(Int(gift.number)),
                "peerTitle": .string(peer._asPeer().displayTitle), "compactPeerTitle": .string(peer._asPeer().compactDisplayTitle),
                "peerId": .string(String(peer.id.toInt64())), "slug": .string(gift.slug),
                "minOfferStars": gift.minOfferStars.map { .int(Int($0)) } ?? .null, "debug": .bool(context.debug),
            ]])
        }
        LoomScreenRegistry.register("stars.fragment_price", bundle: .module)
        LoomScreenRegistry.register("stars.onchain_offer", bundle: .module)
        LoomScreenRegistry.registerScreen("stars.auction.list", bundle: .module, requiresAccount: true) { _, _ in LoomScreenConfiguration() }
        LoomScreenRegistry.registerScreen("stars.nft_value", bundle: .module, requiresAccount: true) { _, arguments in
            guard let gift = arguments.native("gift", as: StarGift.Gift.self),
                  let uniqueGift = arguments.native("uniqueGift", as: StarGift.UniqueGift.self),
                  let valueInfo = arguments.native("valueInfo", as: StarGift.UniqueGift.ValueInfo.self) else {
                return nil
            }
            return LoomScreenConfiguration(state: ["detailWidth": .int(LoomSkinHost.token("giftDetailWidth", screen: "stars.nft_value") ?? 0), "data": nftValueRecord(gift: gift, uniqueGift: uniqueGift, valueInfo: valueInfo)], stickers: [gift.file] + (uniqueGift.file.map { [$0] } ?? []))
        }
        AppActions.register(.featureShowMultigift) { context, input in
            multigift(context: context, selected: input.0, morphSource: input.1)
        }
        AppActions.register(.featureShowStarsProlongSubscriptionTopup) { context, input in
            showStarsTopup(context: context, source: .prolongSubscription(input.1, input.2), for: input.0)
        }
    }
}

extension LoomCall {
    func window(in context: any AccountContextProtocol) -> Window {
        (origin as? NSView)?.window as? Window ?? context.window
    }
}

private func nftValueRecord(gift: StarGift.Gift, uniqueGift: StarGift.UniqueGift, valueInfo: StarGift.UniqueGift.ValueInfo) -> Value {
    let amount: (Int64) -> Value = { .int(Int($0)) }
    return .record([
        "ready": .bool(true),
        "giftId": .string(String(gift.id)),
        "title": .string(uniqueGift.title),
        "number": .int(Int(uniqueGift.number)),
        "valueIsAverage": .bool(valueInfo.valueIsAverage),
        "isLastSaleOnFragment": .bool(valueInfo.isLastSaleOnFragment),
        "value": amount(valueInfo.value),
        "currency": .string(valueInfo.currency),
        "initialSaleDate": .int(Int(valueInfo.initialSaleDate)),
        "initialSaleStars": amount(valueInfo.initialSaleStars),
        "initialSalePrice": amount(valueInfo.initialSalePrice),
        "lastSaleDate": valueInfo.lastSaleDate.map { .int(Int($0)) } ?? .null,
        "lastSalePrice": valueInfo.lastSalePrice.map(amount) ?? .null,
        "averagePrice": valueInfo.averagePrice.map(amount) ?? .null,
        "floorPrice": valueInfo.floorPrice.map(amount) ?? .null,
        "listedCount": valueInfo.listedCount.map { .int(Int($0)) } ?? .null,
        "restrictGiftResaleToStars": .bool(StarsHooks.shared.restrictGiftResaleToStars),
        "fragmentListedCount": valueInfo.fragmentListedCount.map { .int(Int($0)) } ?? .null,
        "fragmentListedUrl": valueInfo.fragmentListedUrl.map(Value.string) ?? .null,
        "baseSticker": .string(LoomStickerFiles.name(gift.file)),
        "modelSticker": uniqueGift.file.map { .string(LoomStickerFiles.name($0)) } ?? .null,
    ])
}
