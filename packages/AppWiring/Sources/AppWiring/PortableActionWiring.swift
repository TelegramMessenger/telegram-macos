import AppAnalytics
import ChatModeTypes
import FeatureScreensUI
import InputDataUI
import LoomUI
import PeerInfoUI
import PlatformServices
import Postbox
import StarsUI
import StatisticsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramUtils
import WebAppUI

private func notificationStatus(_ status: PlatformNotificationAuthorization) -> NotificationAuthorizationStatus? {
    switch status {
    case .notDetermined: .notDetermined
    case .denied: .denied
    case .authorized: .authorized
    case .provisional: .provisional
    case .unsupported: nil
    }
}

public extension AppHooks {
    static var notificationAuthorizationStatus: Signal<NotificationAuthorizationStatus, NoError> {
        Signal { subscriber in
            Platform.current.notifications.authorizationStatus { status in
                if let value = notificationStatus(status) { subscriber.putNext(value) }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    static func recurrentNotificationAuthorizationStatus(_ context: any AccountContextProtocol) -> Signal<NotificationAuthorizationStatus, NoError> {
        let current: Signal<NotificationAuthorizationStatus, NoError> = Signal { subscriber in
            Platform.current.notifications.authorizationStatus {
                subscriber.putNext(notificationStatus($0) ?? .authorized)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
        return context.window.keyWindowUpdater |> mapToSignal { _ in
            (current |> then(.complete() |> suspendAwareDelay(1 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
        } |> distinctUntilChanged
    }

    internal static func installPortableActions() {
        AppActions.register(.notificationAuthorizationStatus) { context, _ in recurrentNotificationAuthorizationStatus(context) }
        AppActions.register(.browserOpenInvoice) { presentBrowserInvoice(context: $0, invoice: $1.0, slug: $1.1, window: $1.2, analyticsContext: $1.3, completion: $1.4) }
        AppActions.register(.settingsDownloadAndApplyCloudTheme) { AppTheme.downloadAndApplyCloudTheme(context: $0, theme: $1.0, palette: $1.1, install: $1.2) }
        register(.peerInfoMakeInviteLinksManager, or: nil) { context, peerId in
            let store = context.loomAppData.inviteLinkStore(peerId, adminId: nil)
            return (store, store.state |> map { LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1 ? $0.totalCount : $0.effectiveCount })
        }
        var loadingFragments = Set<PeerId>()
        AppActions.register(.peerInfoOpenFragment) { context, input in
            let peerId = input.0
            guard loadingFragments.insert(peerId).inserted else { return }
            let fragmentSubject: FragmentItemInfoScreenSubject
            switch input.1 {
            case let .username(value, _): fragmentSubject = .username(value)
            case let .phoneNumber(value): fragmentSubject = .phoneNumber(value)
            }
            let item = FragmentItemInitialData(context: context, peerId: peerId, subject: fragmentSubject)
                |> deliverOnMainQueue
                |> afterDisposed { loadingFragments.remove(peerId) }
            let lookup = peerInfoActionWait()?(item) ?? pendingToast(item, for: context.window)
            _ = lookup.startStandalone(next: { data in
                switch input.1 {
                case let .username(value, isMain):
                    if !isMain, let data {
                        LoomScreens.present("wallet.collectible", context: context, state: data.screenState)
                    } else {
                        let link = ShareLinkObject(context, link: "https://t.me/\(value)")
                        LoomScreens.present("share.modal", context: link.context, state: ["collectible": data?.usernameDetails ?? .null], native: ["share": link], window: context.window)
                    }
                case let .phoneNumber(value):
                    if let data {
                        LoomScreens.present("fragment.collectible", context: context, state: data.screenState)
                    } else {
                        input.2(formatPhoneNumber(context: context, number: value))
                    }
                }
            })
        }
    }
}

private func presentBrowserInvoice(context: any AccountContextProtocol, invoice: TelegramMediaInvoice, slug: String, window: PlatformWindow, analyticsContext: AnalyticsContext, completion: @escaping (String) -> Void) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
    let lifetime = origin.beginPresentation()
    let deliverResult: (String) -> Void = { status in
        let delivery = origin.beginPresentation()
        defer { delivery.end() }
        completion(status)
    }
    let purchase: ModalPresentable? = invoice.currency == XTR
        ? LoomScreens.modal("stars.purchase", context: context, native: ["invoice": invoice, "source": BotPaymentInvoiceSource.slug(slug), "type": invoice.subscriptionPeriod != nil ? StarPurchaseType.botSubscription(invoice) : StarPurchaseType.bot, "analyticsContext": origin, "completion": { (status: StarPurchaseCompletionStatus) in deliverResult(status.rawValue) }])
        : LoomScreens.modal("payments.checkout", context: context, state: ["slug": .string(slug)], native: ["invoice": invoice, "analyticsContext": origin], onResult: { deliverResult($0.text) })
    guard let controller = purchase else {
        deliverResult(StarPurchaseCompletionStatus.failed.rawValue)
        lifetime.end()
        return
    }
    let onDeinit = controller.onDeinit
    controller.onDeinit = { onDeinit?(); lifetime.end() }
    LoomScreens.present(controller, for: window)
}
