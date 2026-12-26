import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public enum LoomPasswordCheckError: Error {
    case wrong, generic, custom(String)
}

extension LoomAppDataAccountBackend {
    public static func bindPaidMedia(_ tx: StarsContext.State.Transaction, _ id: String, _ images: inout [String: ImageMediaReference], _ files: inout [String: FileMediaReference]) -> Bool {
        guard let media = tx.media.first, let message = tx.paidMessageId else { return false }
        let ref = StarsTransactionReference(peerId: message.peerId, ton: tx.count.currency == .ton, id: tx.id, isRefund: tx.flags.contains(.isRefund))
        if let image = media as? TelegramMediaImage { images[id] = .starsTransaction(transaction: ref, media: image) }
        else if let file = media as? TelegramMediaFile { files[id] = .starsTransaction(transaction: ref, media: file) }
        else { return false }
        return true
    }

    public static func monetizationSource(_ peer: StarsContext.State.Transaction.Peer) -> (String, EnginePeer?) {
        switch peer {
        case let .peer(value): ("peer", value) case .appStore: ("appStore", nil) case .fragment: ("fragment", nil)
        case .playMarket: ("playMarket", nil) case .premiumBot: ("premiumBot", nil) case .unsupported: ("unknown", nil)
        case .ads: ("ads", nil) case .apiLimitExtension: ("apiLimitExtension", nil)
        }
    }

    public static func monetizationGift(_ native: StarsContext.State.Transaction) -> TelegramMediaFile? {
        guard !native.flags.contains(.isStarGiftAuctionBid), let gift = native.starGift else { return nil }
        switch gift {
        case let .generic(value): return value.file
        case let .unique(value): return value.attributes.compactMap { if case let .model(_, file, _, _) = $0 { return file }; return nil }.first
        }
    }


    func starsSubscription(_ id: String, _ records: LoomAppDataRecords) -> AppDataSignal {
        guard let context = hooks.context?.starsSubscriptionsContext else { return .single(.emptyUpdate) }
        return context.state |> map { $0.subscriptions.first { $0.id == id } } |> distinctUntilChanged |> map { [weak clockContext = hooks.context] subscription -> LoomAppDataUpdate in
            guard let subscription else { return .emptyUpdate }
            let photo = "subscription:" + subscription.id, now = Int32(Date().timeIntervalSince1970 + (clockContext?.timeDifference ?? 0))
            let cancelled = subscription.flags.contains(.isCancelled)
            let status = subscription.untilDate < now && !cancelled ? "expired" : (cancelled ? "cancelled" : "active")
            let value = LoomAppData.starsSubscription(id: subscription.id, peer: records.peer(subscription.peer, presence: nil),
                title: subscription.title, photo: subscription.photo == nil ? nil : "media:" + photo,
                amount: subscription.pricing.amount.value, amountNanos: subscription.pricing.amount.nanos,
                date: subscription.untilDate - subscription.pricing.period, renewDate: subscription.untilDate,
                status: status, refulfil: status != "expired" && subscription.flags.contains(.canRefulfill), inviteHash: subscription.inviteHash)
            let images = LoomAppDataImages([:], webFiles: subscription.photo.map { [photo: $0] } ?? [:])
            return LoomAppDataUpdate(value, native: LoomAppDataNatives(items: [[subscription.peer._asPeer()], images]))
        }
    }
}
