import Cocoa
import AppAnalytics
import HostedRows
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext

public enum BrowserLinkKind {
    case external
    case shareUrl
    case tonConnect
    case tonsite(String)
    case instantView
    case other
}

public enum BrowserLoginWidgetResult {
    case accepted(url: String?)
    case cancelled
    case failed
}

public enum BrowserPreparedShareResult: Equatable {
    case accepted
    case partiallyAccepted
    case rejected
    case unknown
    case cancelled
    case notAccepted
}

public extension AppAction where Input == String, Output == BrowserLinkKind {
    static var browserClassifyLink: Self { .init("browser.classifyLink") }
}

public extension AppAction where Input == (String, Window?, Bool, () -> Void), Output == Void {
    static var browserOpenLink: Self { .init("browser.openLink") }
}

public extension AppAction where Input == String, Output == Signal<TelegramMediaWebpage?, NoError> {
    static var browserResolveInstantView: Self { .init("browser.resolveInstantView") }
}

public extension AppAction where Input == (String, [String]?, PeerId?, () -> Void), Output == Void {
    static var browserShareInlineQuery: Self { .init("browser.shareInlineQuery") }
}

public extension AppAction where Input == (String, Window), Output == Void {
    static var browserShareLink: Self { .init("browser.shareLink") }
}

public extension AppAction where Input == (Window, ([PeerId]) -> Void), Output == Void {
    static var browserShareViaCallback: Self { .init("browser.shareViaCallback") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var browserOpenPeerInfo: Self { .init("browser.openPeerInfo") }
}

public extension AppAction where Input == (PeerId, AnalyticsContext), Output == Void {
    static var browserOpenChat: Self { .init("browser.openChat") }
}

public extension AppAction where Input == Window, Output == Void {
    static var browserOpenPremiumBoarding: Self { .init("browser.openPremiumBoarding") }
}

public extension AppAction where Input == (TelegramMediaInvoice, String, Window, AnalyticsContext, (String) -> Void), Output == Void {
    static var browserOpenInvoice: Self { .init("browser.openInvoice") }
}

public extension AppAction where Input == (String, Peer, MessageActionUrlAuthResult.ClientData?, MessageActionUrlAuthResult.Flags, [String]?, EnginePeer.Id?, String, String?, (BrowserLoginWidgetResult) -> Void), Output == Void {
    static var browserShowLoginWidget: Self { .init("browser.showLoginWidget") }
}

public extension AppAction where Input == (TelegramUser, CGImage?, () -> Void), Output == ContextMenuItem? {
    static var browserMakeRecommendedAppItem: Self { .init("browser.makeRecommendedAppItem") }
}

public extension AppAction where Input == (TelegramMediaWebpage, String, String?, BrowserLinkManager), Output == (ViewController & BrowserPage)? {
    static var browserMakeInstantViewPage: Self { .init("browser.makeInstantViewPage") }
}

public extension AppAction where Input == (Window, NSAttributedString, () -> Void), Output == Void {
    static var browserShowSavedToDownloads: Self { .init("browser.showSavedToDownloads") }
}

public extension AppAction where Input == (String, Peer, String?, Window), Output == Void {
    static var browserUploadStory: Self { .init("browser.uploadStory") }
}

public extension AppAction where Input == (ReplyMarkupButtonRequestPeerType, PeerId, String, Int32, Int32, Window, (Bool) -> Void), Output == Void {
    static var browserSelectPeerForWebView: Self { .init("browser.selectPeerForWebView") }
}

public extension AppAction where Input == (PreparedInlineMessage, AnalyticsContext, (BrowserPreparedShareResult) -> Void), Output == ModalViewController? {
    static var browserMakeShareChatContextResultModal: Self { .init("browser.makeShareChatContextResultModal") }
}

public enum BrowserAppActions {
    public static func openChatObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, analyticsContext: AnalyticsContext) {
        let origin = analyticsContext.restricting(peerId: peerId)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.browserOpenChat, context, (peerId, origin))
    }

    public static func openInvoiceObserved(_ context: any AccountContextProtocol, _ invoice: TelegramMediaInvoice, _ slug: String, _ window: Window, analyticsContext: AnalyticsContext, completion: @escaping (String) -> Void) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let lifetime = origin.beginPresentation()
        let completed = Atomic(value: false)
        let observed: (String) -> Void = { status in
            guard ["paid", "failed", "cancelled", "pending"].contains(status), !completed.swap(true) else { return }
            let delivery = origin.beginPresentation()
            defer { delivery.end(); lifetime.end() }
            completion(status)
        }
        AppActions.perform(.browserOpenInvoice, context, (invoice, slug, window, origin, observed))
    }

    public static func makeShareChatContextResultModalObservedResult(_ context: any AccountContextProtocol, _ preparedMessage: PreparedInlineMessage, analyticsContext: AnalyticsContext, completion: @escaping (BrowserPreparedShareResult) -> Void) -> ModalViewController? {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext).restricting(peerId: preparedMessage.botId)
        let lifetime = origin.beginPresentation()
        let completed = Atomic(value: false)
        let observed: (BrowserPreparedShareResult) -> Void = { value in
            withExtendedLifetime(lifetime) {
                guard !completed.swap(true) else { return }
                let delivery = origin.beginPresentation()
                defer { delivery.end() }
                completion(value)
            }
        }
        let controller = AppActions.perform(.browserMakeShareChatContextResultModal, context, (preparedMessage, origin, observed)) ?? nil
        controller?.analyticsContext = origin
        return controller
    }
}

public struct BrowserHooks {
    public let makeSharePreviewMessageItem: (NSSize, any AccountContextProtocol, Message, @escaping () -> Void) -> HostedRowItem

    public init(makeSharePreviewMessageItem: @escaping (NSSize, any AccountContextProtocol, Message, @escaping () -> Void) -> HostedRowItem) {
        self.makeSharePreviewMessageItem = makeSharePreviewMessageItem
    }

    private static var value: BrowserHooks?

    public static var shared: BrowserHooks {
        guard let value = value else {
            preconditionFailure("BrowserHooks not installed")
        }
        return value
    }

    public static func install(_ hooks: BrowserHooks) {
        self.value = hooks
    }
}

public func installBrowserHooks(_ hooks: BrowserHooks) {
    BrowserHooks.install(hooks)
}
