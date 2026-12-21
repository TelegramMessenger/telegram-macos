import CoreGraphics
import Foundation
import InlineStickerLayer
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private final class PeerMediaGiftsChipImages {
    private weak var context: (any AccountContextProtocol)?
    private var files: [Int32: TelegramMediaFile] = [:]

    static let collectionPrefix = "giftColl."
    static let addPrefix = "giftCollAdd."

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func update(collections: [StarGiftCollection]) {
        var next: [Int32: TelegramMediaFile] = [:]
        for item in collections {
            if let icon = item.icon {
                next[item.id] = icon
            }
        }
        files = next
    }

    func source(fallback: LoomImageSource?) -> LoomImageSource {
        let names: LoomChainedImageSource.Names = .matching {
            $0.hasPrefix("emoji:" + Self.collectionPrefix) || $0.hasPrefix("emoji:" + Self.addPrefix)
        }
        return LoomChainedImageSource(names, fallback: fallback, forwardsInlineMedia: false) { [self] name, size, _, _, update in
            loadChip(name, size: size, update: update)
        }
    }

    private func loadChip(_ name: String, size: CGSize, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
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
            guard let context, let rgba = UInt32(name.dropFirst(("emoji:" + Self.addPrefix).count), radix: 16) else {
                update(nil, false)
                return nil
            }
            let tint = CGColor(srgbRed: CGFloat(rgba >> 24) / 255, green: CGFloat((rgba >> 16) & 0xff) / 255, blue: CGFloat((rgba >> 8) & 0xff) / 255, alpha: CGFloat(rgba & 0xff) / 255)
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

public final class GiftAlbumAssets {
    public typealias Gift = ProfileGiftsContext.State.StarGift
    private let context: any AccountContextProtocol
    public let peerId: PeerId
    public let profile: ProfileGiftsContext?
    public let limit: Int32
    private let embedded: Bool
    private let chipImages: PeerMediaGiftsChipImages
    let giftCards: GiftCardsLoom
    private weak var presentedGiftModal: ModalPresentable?
    weak var view: LoomView?
    public func bind(_ call: LoomCall) { view = call.origin as? LoomView }
    private var surface: CGColor?
    private var label: CGColor?
    private var menu: Value = .null
    public var refresh: (() -> Void)?
    public var select: ((Int32) -> Void)?
    public var album: Int32 = -1
    public var appearance: Signal<Void, NoError> { appearanceSignal |> map { _ in () } }
    public func creator(_ peer: EnginePeer?) -> Bool { peer?._asPeer().groupAccess.isCreator == true }

    init(context: any AccountContextProtocol, peerId: PeerId, profile: ProfileGiftsContext?, embedded: Bool) {
        (self.context, self.peerId, self.profile, self.embedded) = (context, peerId, profile, embedded)
        limit = context.appConfiguration.getGeneralValue("stargifts_collections_limit", orElse: 10)
        chipImages = PeerMediaGiftsChipImages(context: context)
        let fallback = chipImages.source(fallback: (context as? LoomUIContextProviding)?.loomImages)
        giftCards = GiftCardsLoom(context: context, fallback: fallback, profileGrid: true)
    }

    var external: PeerMediaGiftsExternalArguments {
        PeerMediaGiftsExternalArguments(setAlbum: { [weak self] album in
            self?.album = album
            self?.select?(album)
        }, setProfileColors: { [weak self] card, label in
            self?.surface = card
            self?.label = label
            self?.refresh?()
        }, menuItems: { [weak self] in
            guard let self else { return [] }
            return LoomMenuHost.items("stars.peer_gifts.menu", bundle: .module, data: menu) { [weak self] item in
                _ = self?.view?.handle("inventoryMenu", [item])
            }
        })
    }

    public func artwork(_ peer: EnginePeer?, _ items: [StarGiftCollection], _ keys: Set<String>, _ options: LoomRecord) -> LoomRecord {
        let model = peer?._asPeer()
        menu = .record(options.merging(["creator": .bool(creator(peer)), "channel": .bool(model?.isChannel == true),
                                       "canManageGifts": .bool(model?.groupAccess.canManageGifts == true)]))
        chipImages.update(collections: items)
        giftCards.keep(keys)
        return ["linkPrefix": .string(context.meUrlPrefix), "inProfile": .bool(embedded), "liquidGlass": .bool(System.liquidGlass),
                "profileCardColor": surface.map(LoomColorComponents.srgbaRecord) ?? .null,
                "profileLabelColor": label.map(LoomColorComponents.srgbaRecord) ?? .null,
                "accentColor": LoomColorComponents.srgbaRecord(theme.colors.accent.cgColor),
                "themeTextColor": LoomColorComponents.srgbaRecord(theme.colors.text.cgColor)]
    }

    private struct GiftCardInput: Equatable {
        let gift: ProfileGiftsContext.State.StarGift
        let surface: CGColor?
    }

    public func card(_ gift: Gift, _ key: String) -> Value {
        giftCards.record(key: key, input: GiftCardInput(gift: gift, surface: surface)) {
            giftCards.record(.initialize(gift, context: context, profileGrid: true), key: key, surface: surface)
        }
    }

    public func edit(_ id: Int32, _ apply: @escaping ([Gift], [Gift]) -> Void) {
        if let modal = SelectGiftsModalController(context: context, collectionId: id, peerId: peerId, callback: apply) {
            LoomScreens.present(modal, for: context.window)
        }
    }

    private var hasPresentedGiftModal: Bool {
        presentedGiftModal?.modal != nil
    }

    private func presentGiftModal(_ controller: ModalPresentable, source: LoomModalSource) {
        presentedGiftModal = controller
        LoomScreens.present(controller, for: context.window, source: source)
    }

    public func openGift(_ option: Gift, _ giftKey: String, _ toPeer: EnginePeer, _ folder: ProfileGiftsContext, _ call: LoomCall) {
        guard !hasPresentedGiftModal else { return }
        let hiddenChats = FeatureHiddenChatsHooks.context(for: context.account).current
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
            if let controller = LoomScreens.modal("stars.gift.nft", context: context, native: ["gift": option.gift, "source": StarGiftNftSource.quickLook(toPeer, gift), "transaction": transaction, "purpose": profileGiftPurpose(option, sender: fromPeer, refunded: false), "giftsContext": folder as Any, "pinnedInfo": option.reference.map { GiftPinnedInfo(pinnedInfo: option.pinnedToTop, reference: $0) } as Any]) {
                presentGiftModal(controller, source: source)
            }
        default:
            if let modal = LoomScreens.modal("stars.transaction", context: context, state: ["fromPeerId": .string(String(peerId.toInt64()))], native: ["peer": fromPeer as Any, "transaction": transaction, "purpose": profileGiftPurpose(option, sender: nil, refunded: option.isRefunded), "reference": option.reference as Any, "profileContext": folder as Any]) {
                presentGiftModal(modal, source: source)
            }
        }
    }

    public func wear(_ option: Gift, _ peer: EnginePeer) {
        guard let unique = option.gift.unique, let file = unique.file else { return }
        context.reactions.setStatus(file, peer: peer._asPeer(), timestamp: context.timestamp, timeout: nil, fromRect: nil, starGift: unique)
    }

    public func transfer(_ option: Gift, _ folder: ProfileGiftsContext, _ call: LoomCall, _ send: @escaping (Bool, PeerId) -> Signal<Never, TransferStarGiftError>?) {
        guard let reference = option.reference, let unique = option.gift.unique else { return }
        presentGiftTransfer(context: context, window: call.window(in: context), analyticsPeerId: peerId, inherited: call.ownerScreen?.analyticsContext,
            gift: unique, reference: reference, giftsContext: folder, canExportDate: option.canExportDate, transferStars: option.transferStars,
            transfer: send, transferred: {})
    }
}
