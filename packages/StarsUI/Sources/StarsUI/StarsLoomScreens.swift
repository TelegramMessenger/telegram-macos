import TelegramMediaImages; import PlatformServices
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import SwiftSignalKit
import TelegramMedia
import UniqueGiftBackground

public enum StarsLoomScreens {
    public static func register() {
        FeaturePeerAvatars.peerDisplayTitleProvider = { $0.displayTitle }
        AppActions.register(.featureShowMultigift) { context, input in
            multigift(context: context, selected: input.0, morphSource: input.1)
        }
        AppActions.register(.featureShowStarsProlongSubscriptionTopup) { context, input in
            showStarsTopup(context: context, source: .prolongSubscription(input.1, input.2), for: input.0)
        }
    }
}

extension LoomCall {
    func window(in context: any AccountContextProtocol) -> PlatformWindow {
        hostWindow.flatMap { $0 is PlatformNamedWindow ? $0 : nil } ?? context.hostWindow
    }
}

public final class GiftModelBuilder: LoomBoundLibrary {
    private let context: any AccountContextProtocol, gift: StarGift, images: UniqueGiftLoomImages
    private let fetches = MetaDisposable(), models = LoomStickerFiles()

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let gift: StarGift = arguments.native("gift") else { return nil }
        (self.context, self.gift) = (context, gift)
        images = UniqueGiftLoomImages(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        var options: [String: Value] = ["title": .string(gift.title), "initialSection": screen.state["sectionName"] ?? .null,
                                        "onlyCraftedModels": screen.state["onlyCrafted"] ?? false, "seed": .int(Int.random(in: 1...0x3fffffff))]
        if case let .unique(unique) = gift {
            options["preset"] = .list(unique.attributes.map {
                ["kind": .string($0.tableHeading?.id ?? "originalInfo"), "name": .string($0.name)]
            })
        }
        screen.state.merge(["giftId": .int(Int(gift.giftId)), "options": .record(options)]) { $1 }
        screen.images = images
        screen.layers = { [account = context.account, models] element in
            let name = element.style.image
            guard name.hasPrefix("giftHeroSticker:"), let id = Int64(name.dropFirst("giftHeroSticker:".count)) else { return nil }
            return GiftStickerHost(account: account, reportsLoaded: true) { models.file(id: id) }
        }
    }

    public func attach(_ screen: LoomScreenController) {
        images.onHeaderReady = { [weak screen] name in _ = screen?.handle("backdropReady", [.string(name)]) }
        _ = screen.hostObject("giftUpgrade") {
            GiftUpgradePreview(id: gift.giftId) { [self, files = screen.stickerFiles] attributes in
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
    }

    public func close() { fetches.dispose() }
}

public final class GiftValue: LoomBoundLibrary {
    private let gift: StarGift.Gift, uniqueGift: StarGift.UniqueGift, valueInfo: StarGift.UniqueGift.ValueInfo

    public init?(_ arguments: LoomScreenArguments) {
        guard let gift: StarGift.Gift = arguments.native("gift"), let uniqueGift: StarGift.UniqueGift = arguments.native("uniqueGift"),
              let valueInfo: StarGift.UniqueGift.ValueInfo = arguments.native("valueInfo") else { return nil }
        (self.gift, self.uniqueGift, self.valueInfo) = (gift, uniqueGift, valueInfo)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["detailWidth"] = .int(LoomSkinHost.token("giftDetailWidth", screen: "stars.nft_value") ?? 0)
        screen.state["data"] = nftValueRecord(gift: gift, uniqueGift: uniqueGift, valueInfo: valueInfo)
        screen.stickers = [gift.file] + (uniqueGift.file.map { [$0] } ?? [])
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
