import ChatModeTypes
import Foundation; import FeatureNavigation
import UniqueGiftBackground
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramEngineBackend
import InlineStickerLayer
import TelegramUtils
import InputDataUI
import TelegramMedia
import SceneEffects
import AppAnalytics
import LoomCore
import LoomUI

extension Star_TransactionPurpose.GiftDetails: @retroactive LoomReceivedGift {}

public final class StarReceipt: LoomBoundLibrary, LoomStarReceipt {
    public func bind(_ screen: inout LoomScreenConfiguration) {
        let images = UniqueGiftLoomImages(context: context, fallback: avatars)
        backdropImages = images
        screen.images = images
        screen.layers = GiftStickerHost.layers(context) { [weak self] in $0 == "receipt" ? self?.currentGiftFile : nil }
        let analytics: AnalyticsScreen = switch purpose {
        case .starGift: .giftsGift
        case .unavailableGift: .giftsSoldOut
        default: .starsTransaction
        }
        screen.meta["analytics"] = .string(analytics.rawValue)
    }

    let context: any AccountContextProtocol
    public let fromPeerId: PeerId
    public let initialPeer: EnginePeer?
    let purpose: Star_TransactionPurpose
    public let reference: StarGiftReference?
    public weak var profileContext: ProfileGiftsContext?
    public let transactionUpdates: Signal<StarsContext.State.Transaction, NoError>?

    public private(set) var transaction: StarsContext.State.Transaction
    private var peer: EnginePeer?
    private let currency: CurrencyAmount.Currency
    let mediaImages: LoomMediaImages
    let avatars: any LoomPeerAvatarSource
    var currentGiftFile: TelegramMediaFile?
    var currentUniqueContent: UniqueGiftBackgroundContent?
    weak var backdropImages: UniqueGiftLoomImages?
    static let backdropStyle: UniqueGiftBackgroundStyle = .header(patternCenterY: 91)

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let fromPeerId = arguments.peer("fromPeerId"),
              let transaction: StarsContext.State.Transaction = arguments.native("transaction") else { return nil }
        (self.context, self.fromPeerId, self.transaction) = (context, fromPeerId, transaction)
        purpose = arguments.native("purpose") ?? .payment
        reference = arguments.native("reference")
        profileContext = arguments.native("profileContext")
        transactionUpdates = arguments.native("transactionUpdates")
        currency = arguments.native("currency") ?? .stars
        initialPeer = arguments.native("peer")
        peer = initialPeer
        self.mediaImages = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: mediaImages, placeholderFont: { $0.width >= 50 ? .avatar(20) : .avatar(6) })
        avatars.inlineEmoji = { [weak context] id, size, tint in
            context.flatMap { LoomAnimatedEmoji.make(id, size: size, tint: tint, context: $0) }
        }
    }

    public var saved: Bool? { purpose.giftDetails?.savedToProfile }
    public var appearance: Signal<Void, NoError> { appearanceSignal |> map { _ in () } }
    public func bind(_ tx: StarsContext.State.Transaction, _ peer: EnginePeer?, _ peers: [Peer]) -> String {
        transaction = tx
        self.peer = peer
        avatars.replacePeers(peers)
        if case let .unique(unique) = tx.starGift {
            currentUniqueContent = UniqueGiftBackgroundContent(gift: unique)
        } else {
            currentUniqueContent = nil
        }
        currentGiftFile = giftFile()

        var items: [String: LoomMediaImages.Item] = [:]
        items["paid"] = starsTransactionMediaItem(account: context.account, transaction: tx, side: 80)
        items["webPhoto"] = tx.photo.map { starsWebPhotoItem(account: context.account, photo: $0, side: 80) }
        if !items.isEmpty { mediaImages.update(items) }
        return currentUniqueContent.flatMap { backdropImages?.backdrop($0, style: Self.backdropStyle) } ?? ""
    }

    private func giftFile() -> TelegramMediaFile {
        let amount = abs(transaction.count.amount.value)
        switch purpose {
        case let .starGift(details):
            return details.gift.generic?.file ?? details.gift.unique?.file ?? starsBestGiftStickerFile(starsAmount: amount)
        case .unavailableGift: return transaction.starGift?.generic?.file ?? starsBestGiftStickerFile(starsAmount: amount)
        case .tonGift: return starsBestGiftStickerFile(tonAmount: amount)
        default:
            if currency == .ton { return starsBestGiftStickerFile(tonAmount: amount) }
            return transaction.starGift?.generic?.file ?? transaction.starGift?.unique?.file ?? starsBestGiftStickerFile(starsAmount: amount)
        }
    }

    public func openLink(_ url: String, call: LoomCall, lookup: @escaping (MessageId) -> Signal<Bool, GetMessagesError>) {
        guard !url.isEmpty else { return }
        let win = call.window(in: self.context)
        let context = self.context
        context.openLink(url) { _, _, messageId, _ in
            if let messageId {
                _ = pendingToast(lookup(messageId), for: win).startStandalone(next: { found in
                    if found {
                        context.pushChat(messageId.peerId, focus: .init(messageId: messageId))
                        LoomModals.closeAll()
                    } else {
                        call.send("messageNotExist", [])
                    }
                })
            }
        }
    }

    public func previewMedia(call: LoomCall) {
        let medias = transaction.media
        let amount = transaction.count.amount
        guard !medias.isEmpty, let peer = self.peer?._asPeer() else { return }
        let message = Message(TelegramMediaPaidContent(amount: amount.value, extendedMedia: medias.map { .full(media: $0) }), stableId: 0, messageId: .init(peerId: peer.id, namespace: 0, id: 0))
        let supplyment = call.ownerScreen?.interactionContent { _ in "mediaPreview" }
        context.openGallery(.media(medias, parent: message), from: supplyment)
    }

    public func celebrate(_ call: LoomCall) { PlayConfetti(for: call.window(in: context), stars: true) }

    public func openAffiliate() {
        LoomScreens.open("affiliate.programs", context: context, state: ["peerId": .string(String(fromPeerId.toInt64()))], presentation: .push)
    }

    public func upgrade(prepaidHash: String?, call: LoomCall) -> ((StarGiftUpgradePreview) -> Void)? {
        let tx = transaction
        guard let gift = tx.starGift, gift.generic != nil else { return nil }
        let source: (StarGiftUpgradePreview) -> StarGiftNftSource
        let purpose: Star_TransactionPurpose?
        if let prepaidHash {
            guard case let .peer(peer) = tx.peer else { return nil }
            source = { .giftUpgrade(peer, $0, prepaidUpgradeHash: prepaidHash) }
            purpose = nil
        } else {
            guard let peer = initialPeer, let reference else { return nil }
            source = { .upgrade(peer, $0, reference) }
            purpose = self.purpose
        }
        let win = call.window(in: self.context)
        let context = self.context
        let profileContext = self.profileContext
        return { attributes in
            if let controller = LoomScreens.modal("stars.gift.nft", context: context, native: ["gift": gift, "source": source(attributes), "transaction": tx, "purpose": purpose, "giftsContext": profileContext as Any]) {
                LoomScreens.present(controller, for: win)
            }
        }
    }

    public func transferUnique(event: String, call: LoomCall, transfer: @escaping (Bool, PeerId) -> Signal<Never, TransferStarGiftError>?) {
        guard case let .unique(gift) = transaction.starGift,
              let reference,
              let details = purpose.giftDetails else {
            return
        }
        let context = self.context
        presentGiftTransfer(
            context: context, window: call.window(in: context), analyticsPeerId: context.peerId, inherited: call.ownerScreen?.analyticsContext,
            gift: gift, reference: reference,
            giftsContext: profileContext ?? ProfileGiftsContext(account: context.account, peerId: context.peerId),
            canExportDate: details.canExportDate, transferStars: details.transferStars,
            transfer: transfer,
            transferred: { call.send(event, []) }
        )
    }

    public func changeFee() {
        let context = self.context
        let privacySignal = context.privacy |> take(1) |> deliverOnMainQueue
        _ = (privacySignal |> deliverOnMainQueue).startStandalone(next: { info in
            if let info {
                let updated: (SelectivePrivacySettings, GlobalPrivacySettings) -> Void = { noPaidMessages, globalSettings in
                    context.privacyStore?.updatePrivacySettings { ($0.noPaidMessages, $0.globalSettings) = (noPaidMessages, globalSettings) }
                }
                LoomScreens.open("settings.privacy.messages", context: context, native: [
                    "noPaidMessages": info.noPaidMessages,
                    "globalSettings": info.globalSettings,
                    "updated": updated,
                ])
            }
        })
    }

    public func author(_ peer: EnginePeer, _ about: EnginePeerCachedInfoItem<String?>, _ event: String, _ call: LoomCall) {
        guard let view = call.origin as? LoomView else { return }
        let avatar = AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer._asPeer()) ?? nil
        let items = giftAuthorMenuItems(title: peer._asPeer().displayTitle, username: peer.addressName, about: about, avatar: avatar) {
            call.send(event, [.string(String(peer.id.toInt64()))])
        }
        view.showMenu(items)
    }

    public var receiptContext: (String, String, PeerId, Bool) {
        let kind: String = switch purpose {
        case .payment: "payment"
        case .gift: "gift"
        case .tonGift: "tonGift"
        case .unavailableGift: "unavailableGift"
        case .starGift: "starGift"
        }
        return (kind, context.meUrlDisplayPrefix, servicePeerId, currency == .ton)
    }
    public var giftInput: Star_TransactionPurpose.GiftDetails? { purpose.giftDetails }
    public func peerFacts(_ peer: EnginePeer) -> (String, Bool, Bool, Bool, Bool) {
        let model = peer._asPeer(), access = model.groupAccess
        return (model.compactDisplayTitle, model.isUser, model.isChannel, access.isCreator, access.canManageGifts)
    }
}
