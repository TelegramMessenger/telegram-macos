import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramEngineBackend

final class StarSubscriptionPage: LoomPageBackend {
    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .starsSubscription(id) = read.fields else { return nil }
        guard let context = backend.hooks.context?.starsSubscriptionsContext else {
            emit(.emptyUpdate)
            return {}
        }
        return (context.state |> map { $0.subscriptions.first { $0.id == id } } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak clockContext = backend.hooks.context] subscription in
            guard let subscription else { return emit(.emptyUpdate) }
            let photo = "subscription:" + subscription.id
            let now = Int32(Date().timeIntervalSince1970 + (clockContext?.timeDifference ?? 0))
            let cancelled = subscription.flags.contains(.isCancelled)
            let status = subscription.untilDate < now && !cancelled ? "expired" : (cancelled ? "cancelled" : "active")
            let value = LoomAppData.starsSubscription(id: subscription.id, peer: backend.peerRecord(subscription.peer),
                title: subscription.title, photo: subscription.photo == nil ? nil : "media:" + photo,
                amount: subscription.pricing.amount.value, amountNanos: subscription.pricing.amount.nanos,
                date: subscription.untilDate - subscription.pricing.period, renewDate: subscription.untilDate,
                status: status, refulfil: status != "expired" && subscription.flags.contains(.canRefulfill), inviteHash: subscription.inviteHash)
            let images = LoomAppDataImages([:], webFiles: subscription.photo.map { [photo: $0] } ?? [:])
            emit(LoomAppDataUpdate(value, native: LoomAppDataNatives(items: [[subscription.peer._asPeer()], images])))
        }).dispose
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .cancelStarsSubscription(id, cancelled) = action.fields else { return false }
        backend.hooks.context?.starsSubscriptionsContext.updateSubscription(id: id, cancel: cancelled)
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .fulfilStarsSubscription(id) = write.fields else { return false }
        call.complete(backend.engine.payments.fulfillStarsSubscription(peerId: backend.engine.account.peerId, subscriptionId: id))
        return true
    }
}

func Star_SubscriptionScreen(context: any AccountContextProtocol, id: String) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    guard let modal = LoomScreens.make(
        .bundled(id: "stars.subscription", bundle: .module),
        environment: environment,
        account: context,
        state: ["subscriptionId": .string(id)],
        aboveNativesInScrolls: true
    ) as? LoomScreenModal else { return nil }
    _ = modal.screen.hostObject("page") { StarSubscriptionPage() }
    return modal
}
