import ChatModeTypes
import Colors
import Foundation
import InlineStickerLayer
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils; import PlatformServices

private final class PeerMediaGiftsChipImages {
    private weak var context: (any AccountContextProtocol)?
    private var files: [Int32: TelegramMediaFile] = [:]

    static let collectionPrefix = "giftColl."
    static let addPrefix = "giftCollAdd."

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func update(collections: [StarGiftCollection]) {
        files = Dictionary(collections.compactMap { item in
            item.icon.map { (item.id, $0) }
        }, uniquingKeysWith: { _, last in last })
    }

    func source(fallback: LoomImageSource?) -> LoomImageSource {
        let names: LoomChainedImageSource.Names = .matching {
            $0.hasPrefix("emoji:" + Self.collectionPrefix) || $0.hasPrefix("emoji:" + Self.addPrefix)
        }
        return LoomChainedImageSource(names, fallback: fallback, forwardsInlineMedia: false) { [self] name, size, _, _, update in
            loadChip(name, size: size, update: update)
        }
    }

    private func loadChip(_ name: String, size: CGSize, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("emoji:" + Self.collectionPrefix) {
            guard let context, let id = Int32(name.dropFirst(("emoji:" + Self.collectionPrefix).count)), let file = files[id] else {
                update(nil, false)
                return nil
            }
            let holder: InlineStickerItemLayer
            holder = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .framesCount(1), contentDidUpdate: { image in
                update(image, false)
            })
            return playingStickerRequest(holder)
        }
        if name.hasPrefix("emoji:" + Self.addPrefix) {
            guard let context, let tint = GiftCardsLoom.hexColor(name.dropFirst(("emoji:" + Self.addPrefix).count)) else {
                update(nil, false)
                return nil
            }
            let file = starsBundleStickerFile("menu_add")
            let holder: InlineStickerItemLayer
            holder = InlineStickerItemLayer(account: context.account, inlinePacksContext: nil, tintedEmoji: file, size: size, playPolicy: .framesCount(1), tint: tint, contentDidUpdate: { image in
                update(image, false)
            })
            return playingStickerRequest(holder)
        }
        return nil
    }
}

extension GiftAlbumAssets {
    public convenience init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer("peerId") else { return nil }
        self.init(context: context, peerId: peerId, profile: arguments.native("profile"), embedded: arguments.state["embedded"] == true)
    }
    public func bind(_ screen: inout LoomScreenConfiguration) { (screen.layers, screen.images) = (giftCards.layers, giftCards.images) }
    public func attach(_ screen: LoomScreenController) { screen.isEmbeddedPage = true }
}

public final class GiftAlbumAssets: LoomBoundLibrary, LoomPageBackend {
    typealias Gift = ProfileGiftsContext.State.StarGift
    let context: any AccountContextProtocol
    let peerId: EnginePeer.Id
    let profile: ProfileGiftsContext?
    let limit: Int32
    private let embedded: Bool
    private let chipImages: PeerMediaGiftsChipImages
    let giftCards: GiftCardsLoom
    private weak var presentedGiftModal: ModalPresentable?
    weak var view: LoomView?
    private var surface: LoomColor?
    private var label: LoomColor?
    private var menu: Value = .null
    private var session: GiftAlbums?
    var album: Int32 = -1
    func creator(_ peer: EnginePeer?) -> Bool { peer?._asPeer().groupAccess.isCreator == true }

    init(context: any AccountContextProtocol, peerId: EnginePeer.Id, profile: ProfileGiftsContext?, embedded: Bool) {
        (self.context, self.peerId, self.profile, self.embedded) = (context, peerId, profile, embedded)
        limit = context.appConfiguration.getGeneralValue("stargifts_collections_limit", orElse: 10)
        chipImages = PeerMediaGiftsChipImages(context: context)
        let fallback = chipImages.source(fallback: (context as? LoomUIContextProviding)?.loomImages)
        giftCards = GiftCardsLoom(context: context, fallback: fallback, profileGrid: true)
    }

    public func setAlbum(_ id: Int32) {
        album = id
        session?.select(id)
    }

    public func setProfileColors(_ card: LoomColor?, _ text: LoomColor?) {
        surface = card
        label = text
        session?.publish()
    }

    public func menuItems() -> [ContextMenuItem] {
        LoomMenuHost.items("stars.peer_gifts.menu", bundle: .module, data: menu) { [weak self] item in
            _ = self?.view?.handle("inventoryMenu", [item])
        }
    }

    func artwork(_ peer: EnginePeer?, _ items: [StarGiftCollection], _ keys: Set<String>, _ options: LoomRecord) -> LoomRecord {
        let model = peer?._asPeer()
        menu = .record(options.merging(["creator": .bool(creator(peer)), "channel": .bool(model?.isChannel == true),
                                       "canManageGifts": .bool(model?.groupAccess.canManageGifts == true)]))
        chipImages.update(collections: items)
        giftCards.keep(keys)
        return ["linkPrefix": .string(context.meUrlPrefix), "boostLevel": .optionalInt((model as? TelegramChannel)?.approximateBoostLevel), "inProfile": .bool(embedded), "liquidGlass": .bool(Platform.current.glass.enabled),
                "profileCardColor": surface.map { LoomColorComponents.rgbaRecord(PlatformColor($0).sRGB) } ?? .null,
                "profileLabelColor": label.map { LoomColorComponents.rgbaRecord(PlatformColor($0).sRGB) } ?? .null,
                "cardInk": LoomColorComponents.rgbaRecord((surface.map { PlatformColor($0) } ?? theme.colors.accent).readableInk),
                "themeTextColor": LoomColorComponents.rgbaRecord(theme.colors.text.sRGB)]
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .inventory(peer) = read.fields else { return nil }
        guard Int64(peer) == peerId.toInt64() else { emit(LoomAppDataUpdate(.null)); return {} }
        view = call.origin as? LoomView
        let session = GiftAlbums(self, emit)
        self.session = session
        session.start()
        return { [weak self] in
            session.stop()
            if self?.session === session { self?.session = nil }
        }
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { session?.write(write, call) == true }
    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { session?.perform(action, call) == true }

    private struct GiftCardInput: Equatable {
        let gift: ProfileGiftsContext.State.StarGift
        let surface: LoomColor?
    }

    func card(_ gift: Gift, _ key: String) -> Value {
        giftCards.record(key: key, input: GiftCardInput(gift: gift, surface: surface)) {
            giftCards.record(.initialize(gift, context: context, profileGrid: true), key: key, surface: surface)
        }
    }

    func edit(_ id: Int32, _ apply: @escaping ([Gift], [Gift]) -> Void) {
        let cards = GiftCardsLoom(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        guard let modal = LoomScreens.modal("stars.select_gifts", context: context, state: ["peerId": .string(String(peerId.toInt64())), "collectionId": .int(Int(id))], native: ["layers": cards.layers, "images": cards.images], onResult: { result in
            guard let lists = result.asList, lists.count == 2, let added = lists[0].asList, let removed = lists[1].asList else { return }
            apply(added.compactMap { cards.profileGifts[$0.text] }, removed.compactMap { cards.profileGifts[$0.text] })
        }) else { return }
        _ = modal.screen.hostObject("page") { cards }
        LoomScreens.present(modal, for: context.hostWindow)
    }

    private func presentGiftModal(_ controller: ModalPresentable, source: LoomModalSource) {
        presentedGiftModal = controller
        LoomScreens.present(controller, for: context.hostWindow, source: source)
    }

    func openGift(_ option: Gift, _ giftKey: String, _ toPeer: EnginePeer, _ folder: ProfileGiftsContext, _ call: LoomCall) {
        guard presentedGiftModal?.modal == nil else { return }
        let hiddenChats = HiddenChatsContext.context(for: context.account).current
        let fromPeer = option.fromPeer.flatMap { hiddenChats.allowsActivity(from: $0.id) ? $0 : nil }
        let view = call.origin as? LoomView
        let elementId = "gift." + giftKey
        let source = view.map { LoomModalSource.element(elementId, in: $0) } ?? .automatic

        let transaction = StarsContext.State.Transaction(
            flags: [],
            id: "",
            count: .init(amount: .init(value: option.gift.generic?.price ?? 0, nanos: 0), currency: .stars),
            date: option.date,
            peer: .peer(toPeer),
            title: "",
            description: nil,
            photo: nil,
            transactionDate: nil,
            transactionUrl: nil,
            paidMessageId: nil,
            giveawayMessageId: nil,
            media: [],
            subscriptionPeriod: nil,
            starGift: option.gift,
            floodskipNumber: nil,
            starrefCommissionPermille: nil,
            starrefPeerId: nil,
            starrefAmount: nil,
            paidMessageCount: nil,
            premiumGiftMonths: nil,
            adsProceedsFromDate: nil,
            adsProceedsToDate: nil
        )

        switch option.gift {
        case let .unique(gift):
            if let controller = LoomScreens.modal("stars.gift.nft", context: context, native: ["gift": option.gift, "source": StarGiftNftSource.quickLook(toPeer, gift), "transaction": transaction, "purpose": profileGiftPurpose(option, sender: fromPeer, refunded: false), "giftsContext": folder as Any, "pinnedInfo": (album == -1 ? option.reference : nil).map { GiftPinnedInfo(pinnedInfo: option.pinnedToTop, reference: $0) } as Any]) {
                presentGiftModal(controller, source: source)
            }
        default:
            if let modal = LoomScreens.modal("stars.transaction", context: context, state: ["fromPeerId": .string(String(peerId.toInt64()))], native: ["peer": fromPeer as Any, "transaction": transaction, "purpose": profileGiftPurpose(option, sender: nil, refunded: option.isRefunded), "reference": option.reference as Any, "profileContext": folder as Any]) {
                presentGiftModal(modal, source: source)
            }
        }
    }

    func wear(_ option: Gift, _ peer: EnginePeer) {
        guard let unique = option.gift.unique, let file = unique.file else { return }
        context.sayIfRefused(context.reactions.setStatus(file, peer: peer._asPeer(), timestamp: context.timestamp, timeout: nil, fromRect: nil, starGift: unique))
    }

    func transfer(_ option: Gift, _ folder: ProfileGiftsContext, _ call: LoomCall, _ send: @escaping (Bool, EnginePeer.Id) -> Signal<Never, TransferStarGiftError>?) {
        guard let reference = option.reference, let unique = option.gift.unique else { return }
        presentGiftTransfer(context: context, window: call.window(in: context), analyticsPeerId: peerId, inherited: call.ownerScreen?.analyticsContext,
            gift: unique, reference: reference, giftsContext: folder, canExportDate: option.canExportDate, transferStars: option.transferStars,
            transfer: send, transferred: {})
    }
}
