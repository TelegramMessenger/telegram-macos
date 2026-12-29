import AppAnalytics
import ChatHistoryModel
import InputDataUI
import LoomUI
import PlatformServices
import Postbox
import SettingsUI
import StarsUI
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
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
        recurrentNotificationAuthorizationStatus(keyWindow: context.window.keyWindowUpdater, status: { done in
            Platform.current.notifications.authorizationStatus { done(notificationStatus($0) ?? .authorized) }
        })
    }

    static func recurrentNotificationAuthorizationStatus(keyWindow: Signal<Bool, NoError>, status: @escaping (@escaping (NotificationAuthorizationStatus) -> Void) -> Void, interval: Double = 60.0) -> Signal<NotificationAuthorizationStatus, NoError> {
        let current: Signal<NotificationAuthorizationStatus, NoError> = Signal { subscriber in
            status {
                subscriber.putNext($0)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
        return keyWindow |> distinctUntilChanged |> mapToSignal { isKey in
            isKey ? ((current |> then(.complete() |> suspendAwareDelay(interval, queue: Queue.concurrentDefaultQueue()))) |> restart) : current
        } |> distinctUntilChanged
    }

    internal static func installPortableActions() {
        AppActions.register(.notificationAuthorizationStatus) { context, _ in recurrentNotificationAuthorizationStatus(context) }
        AppActions.register(.browserOpenInvoice) { presentBrowserInvoice(context: $0, invoice: $1.0, slug: $1.1, window: $1.2, analyticsContext: $1.3, completion: $1.4) }
        AppActions.register(.settingsWithWalletAvailability) { _, completion in completion(false) }
        AppActions.register(.browserUploadStory) { context, input in
            _ = (Sender.generateMedia(for: .init(path: input.0), account: context.account, isSecretRelated: false, isUniquelyReferencedTemporaryFile: false) |> deliverOnMainQueue).startStandalone(next: { media, _ in
                LoomScreens.present("stories.privacy", context: context, state: ["caption": .string(input.2 ?? "")], native: ["post": StoryPostMedia(context: context, presentation: theme, reason: .upload(EngineMedia(media), .init(input.1)))], window: input.3)
            })
        }
        AppActions.register(.settingsDownloadAndApplyCloudTheme) { AppTheme.downloadAndApplyCloudTheme(context: $0, theme: $1.0, palette: $1.1, install: $1.2) }
    }
}

private func presentBrowserInvoice(context: any AccountContextProtocol, invoice: TelegramMediaInvoice, slug: String, window: PlatformWindow, analyticsContext: AnalyticsContext, completion: @escaping (String) -> Void) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
    let deliverResult: (String) -> Void = { status in origin.withPresentation { completion(status) } }
    origin.withPresentation {
        let purchase: ModalPresentable? = invoice.currency == XTR
            ? LoomScreens.modal("stars.purchase", context: context, native: ["invoice": invoice, "source": BotPaymentInvoiceSource.slug(slug), "type": invoice.subscriptionPeriod != nil ? StarPurchaseType.botSubscription(invoice) : StarPurchaseType.bot, "analyticsContext": origin, "completion": { (status: StarPurchaseCompletionStatus) in deliverResult(status.rawValue) }])
            : LoomScreens.modal("payments.checkout", context: context, state: ["slug": .string(slug)], native: ["invoice": invoice, "analyticsContext": origin], onResult: { deliverResult($0.text) })
        guard let controller = purchase else {
            deliverResult(StarPurchaseCompletionStatus.failed.rawValue)
            return
        }
        controller.adoptAnalyticsPresentation(origin)
        LoomScreens.present(controller, for: window)
    }
}
