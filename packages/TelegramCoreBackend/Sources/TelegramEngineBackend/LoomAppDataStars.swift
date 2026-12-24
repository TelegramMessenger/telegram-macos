import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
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
