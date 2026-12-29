import PlatformServices
import Foundation
import AppAnalytics
import ChatModeTypes
import InputDataUI
import LoomSignalBridge
import LoomCore
import LoomUI
import TelegramCore
import SwiftSignalKit
import TelegramContext

public typealias PageWindow = HandlerWindow & DesktopWindow

public enum BrowserLinkKind {
    case tonConnect
    case tonsite(String)
    case other
}

public enum BrowserPreparedShareResult: String, Equatable {
    case accepted
    case partiallyAccepted
    case rejected
    case unknown
    case cancelled
    case notAccepted
}

public extension AppAction {
    static var browserClassifyLink: AppAction<String, BrowserLinkKind> { .init("browser.classifyLink") }
    static var browserOpenLink: AppAction<(String, PlatformWindow?, Bool, () -> Void), Void> { .init("browser.openLink") }
    static var browserOpenTelegramLink: AppAction<(String, PlatformWindow, () -> Void), Void> { .init("browser.openTelegramLink") }
    static var browserOpenInvoice: AppAction<(TelegramMediaInvoice, String, PlatformWindow, AnalyticsContext, (String) -> Void), Void> { .init("browser.openInvoice") }
    static var browserUploadStory: AppAction<(String, EnginePeer, String?, PlatformWindow), Void> { .init("browser.uploadStory") }
}


enum BrowserAppActions {
    static func openChatObserved(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, analyticsContext: AnalyticsContext) {
        let origin = analyticsContext.restricting(peerId: peerId)
        origin.withPresentation { context.openChat(.peer(peerId), analyticsContext: origin) }
    }

    static func openInvoiceObserved(_ context: any AccountContextProtocol, _ invoice: TelegramMediaInvoice, _ slug: String, _ window: PlatformWindow, analyticsContext: AnalyticsContext, completion: @escaping (String) -> Void) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let lifetime = origin.beginPresentation()
        let completed = Atomic(value: false)
        let observed: (String) -> Void = { status in
            guard ["paid", "failed", "cancelled", "pending"].contains(status), !completed.swap(true) else { return }
            defer { lifetime.end() }
            origin.withPresentation { completion(status) }
        }
        AppActions.perform(.browserOpenInvoice, context, (invoice, slug, window, origin, observed))
    }


}

public struct BrowserInstantViewChrome: Equatable {
    public let isBackButton: Bool
    public let title: String

    public init(isBackButton: Bool, title: String) {
        self.isBackButton = isBackButton
        self.title = title
    }
}

public struct BrowserInstantViewArticle {
    public let instantPage: InstantPage?
    public let webPage: TelegramMediaWebpage
    public let defaultBarTitle: String
    public let url: String

    public init(instantPage: InstantPage?, webPage: TelegramMediaWebpage, defaultBarTitle: String, url: String) {
        self.instantPage = instantPage
        self.webPage = webPage
        self.defaultBarTitle = defaultBarTitle
        self.url = url
    }
}

public protocol BrowserInstantViewSession: AnyObject {
    var chromeState: Signal<BrowserInstantViewChrome, NoError> { get }
    var canGoBack: Bool { get }
    var media: LoomNativeControlFactory { get }
    var currentArticle: BrowserInstantViewArticle? { get }
    func attach(_ screen: LoomScreenController)
    func setWindow(_ window: PlatformWindow?)
    func back()
    func add(url: String, webPage: TelegramMediaWebpage, anchor: String?) -> Bool
    func viewWillAppear(_ animated: Bool)
    func viewDidAppear()
    func viewWillDisappear(_ animated: Bool)
    func viewDidDisappear(_ animated: Bool)
}

public protocol BrowserSharePreviewMessage: AnyObject {
    var height: CGFloat { get }
    func makeSize(_ width: CGFloat)
    func mount(width: CGFloat, replacing: (any BrowserSharePreviewHost)?) -> (any BrowserSharePreviewHost)?
}

public protocol BrowserSharePreviewHost: AnyObject {
    var control: any LoomNativeControl { get }
    func frame(for rect: CGRect) -> CGRect
}

public typealias BrowserPageData = (
    key: String, close: () -> Void,
    biometry: (EnginePeer.Id) -> Signal<TelegramBotBiometricsState?, NoError>,
    setBiometry: (EnginePeer.Id, TelegramBotBiometricsState) -> Void,
    attached: (EnginePeer.Id?) -> Signal<Bool, NoError>,
    button: (EnginePeer.Id, String) -> Signal<ReplyMarkupButton, GetRequestedWebViewButtonError>,
    read: (EnginePeer.Id, String) -> Signal<String?, NoError>,
    write: (EnginePeer.Id, String, String?) -> Signal<Never, BotStorageError>,
    clear: (EnginePeer.Id) -> Signal<Never, BotStorageError>,
    canSend: (EnginePeer.Id) -> Signal<Bool, NoError>,
    allow: (EnginePeer.Id) -> Signal<Never, NoError>,
    blocked: (EnginePeer.Id) -> Signal<Bool, NoError>,
    share: (EnginePeer.Id, Bool) -> Signal<Bool, NoError>,
    invoke: (EnginePeer.Id, String, String) -> Signal<String, InvokeBotCustomMethodError>,
    send: (EnginePeer.Id, String, String) -> Signal<Never, SendWebViewDataError>, enableSensitive: () -> Void
)

public enum BrowserHooks {
    public static var webPage: ((any AccountContextProtocol, @escaping (@escaping (Value) -> Void) -> () -> Void, @escaping (String, String) -> Void) -> BrowserPageData?)?
    public static var makeSharePreviewMessage: (NSSize, any AccountContextProtocol, EngineMessage, @escaping () -> Void) -> any BrowserSharePreviewMessage = { _, _, _, _ in preconditionFailure("BrowserHooks not installed") }
    public static var makeInstantViewSession: (any AccountContextProtocol, TelegramMediaWebpage, String, String?) -> (any BrowserInstantViewSession)? = { _, _, _, _ in nil }
    public static var browser: ((any AccountContextProtocol, Signal<Value, NoError>, Signal<Value, NoError>, @escaping () -> Void) -> (String, () -> Void)?)?
    public static var prepareWebApp: ((any AccountContextProtocol, BrowserTabData.Data, Bool, [String: Any]) -> (String, () -> Void, Signal<(RequestWebViewResult, AttachMenuBot?, BotAppSettings?), RequestWebViewError>)?)?
}
