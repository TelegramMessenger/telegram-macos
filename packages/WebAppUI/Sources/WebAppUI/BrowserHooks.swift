import PlatformServices
import Foundation
import AppAnalytics
import InputDataUI
import LoomSignalBridge
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext

public typealias PageWindow = HandlerWindow & DesktopWindow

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

public enum BrowserPreparedShareResult: String, Equatable {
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

public extension AppAction where Input == (String, PlatformWindow?, Bool, () -> Void), Output == Void {
    static var browserOpenLink: Self { .init("browser.openLink") }
}

public extension AppAction where Input == (String, PlatformWindow, () -> Void), Output == Void {
    static var browserOpenTelegramLink: Self { .init("browser.openTelegramLink") }
}

public extension AppAction where Input == String, Output == Signal<TelegramMediaWebpage?, NoError> {
    static var browserResolveInstantView: Self { .init("browser.resolveInstantView") }
}

public extension AppAction where Input == (String, [String]?, PeerId?, () -> Void), Output == Void {
    static var browserShareInlineQuery: Self { .init("browser.shareInlineQuery") }
}

public extension AppAction where Input == (PlatformWindow, ([PeerId]) -> Void), Output == Void {
    static var browserShareViaCallback: Self { .init("browser.shareViaCallback") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var browserOpenPeerInfo: Self { .init("browser.openPeerInfo") }
}

public extension AppAction where Input == (PeerId, AnalyticsContext), Output == Void {
    static var browserOpenChat: Self { .init("browser.openChat") }
}

public extension AppAction where Input == (TelegramMediaInvoice, String, PlatformWindow, AnalyticsContext, (String) -> Void), Output == Void {
    static var browserOpenInvoice: Self { .init("browser.openInvoice") }
}

public extension AppAction where Input == (String, Peer, MessageActionUrlAuthResult.ClientData?, MessageActionUrlAuthResult.Flags, [String]?, EnginePeer.Id?, String, String?, (BrowserLoginWidgetResult) -> Void), Output == Void {
    static var browserShowLoginWidget: Self { .init("browser.showLoginWidget") }
}

public extension AppAction where Input == (PlatformWindow, String, () -> Void), Output == Void {
    static var browserShowSavedToDownloads: Self { .init("browser.showSavedToDownloads") }
}

public extension AppAction where Input == (String, Peer, String?, PlatformWindow), Output == Void {
    static var browserUploadStory: Self { .init("browser.uploadStory") }
}

public extension AppAction where Input == (ReplyMarkupButtonRequestPeerType, PeerId, String, Int32, Int32, PlatformWindow, (Bool) -> Void), Output == Void {
    static var browserSelectPeerForWebView: Self { .init("browser.selectPeerForWebView") }
}


enum BrowserAppActions {
    static func openChatObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, analyticsContext: AnalyticsContext) {
        let origin = analyticsContext.restricting(peerId: peerId)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.browserOpenChat, context, (peerId, origin))
    }

    static func openInvoiceObserved(_ context: any AccountContextProtocol, _ invoice: TelegramMediaInvoice, _ slug: String, _ window: PlatformWindow, analyticsContext: AnalyticsContext, completion: @escaping (String) -> Void) {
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

public enum BrowserMediaPermission {
    case video
    case audio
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

public protocol BrowserToolbarLottieHost: AnyObject {
    func hostedLayer(_ element: Element) -> LoomHostedLayer?
}

public typealias BrowserPageData = (
    key: String, close: () -> Void,
    biometry: (PeerId) -> Signal<TelegramBotBiometricsState?, NoError>,
    setBiometry: (PeerId, TelegramBotBiometricsState) -> Void,
    attached: (PeerId?) -> Signal<Bool, NoError>,
    button: (PeerId, String) -> Signal<ReplyMarkupButton, GetRequestedWebViewButtonError>,
    read: (PeerId, String) -> Signal<String?, NoError>,
    write: (PeerId, String, String?) -> Signal<Never, BotStorageError>,
    clear: (PeerId) -> Signal<Never, BotStorageError>,
    canSend: (PeerId) -> Signal<Bool, NoError>,
    allow: (PeerId) -> Signal<Never, NoError>,
    blocked: (PeerId) -> Signal<Bool, NoError>,
    share: (PeerId, Bool) -> Signal<Bool, NoError>,
    invoke: (PeerId, String, String) -> Signal<String, InvokeBotCustomMethodError>,
    send: (PeerId, String, String) -> Void, enableSensitive: () -> Void
)

public struct BrowserHooks {
    public var webPage: ((any AccountContextProtocol, @escaping (@escaping (Value) -> Void) -> () -> Void, @escaping (String, String) -> Void) -> BrowserPageData?)?
    public let makeSharePreviewMessage: (NSSize, any AccountContextProtocol, Message, @escaping () -> Void) -> any BrowserSharePreviewMessage
    public let makeInstantViewSession: (any AccountContextProtocol, TelegramMediaWebpage, String, String?) -> (any BrowserInstantViewSession)?
    public var importFavicon: (Data, CGSize, CGFloat, Bool) -> Signal<LoomPixelImage?, NoError> = { _, _, _, _ in .single(nil) }
    public typealias LoginRequest = (String) -> (url: String, origin: String?, reply: (MessageActionUrlAuthResult) -> Void)?
    public var browser: ((any AccountContextProtocol, Signal<Value, NoError>, Signal<Value, NoError>, @escaping () -> Void) -> (String, () -> Void)?)?
    public var prepareWebApp: ((any AccountContextProtocol, BrowserTabData.Data, Bool, [String: Any]) -> (String, () -> Void, Signal<(RequestWebViewResult, AttachMenuBot?, BotAppSettings?), RequestWebViewError>)?)?
    public var linkAuthorization: ((any AccountContextProtocol, @escaping LoginRequest) -> (key: String, cancel: () -> Void, close: () -> Void)?)?
    public var game: ((any AccountContextProtocol, MessageId, @escaping (TelegramMediaGame, Peer?) -> Void, @escaping (@escaping ([PeerId]) -> Void) -> Void) -> (key: String, close: () -> Void)?)?
    public var presentBotInvitePicker: (any AccountContextProtocol, PlatformWindow, TelegramUser) -> Void = { _, _, _ in }
    public var saveFilePanel: (String, String, PlatformWindow, @escaping (String) -> Void) -> Void = { _, _, _, _ in }
    public var requestMediaPermission: (BrowserMediaPermission) -> Signal<Bool, NoError> = { _ in .single(false) }
    public var makeToolbarLottieHost: () -> (any BrowserToolbarLottieHost)? = { nil }
    public var folderBotThumbFile: () -> TelegramMediaFile? = { nil }
    public var urlWithoutScheme: (URL) -> (url: String, host: String)? = { _ in nil }
    public var explicitUrl: (String) -> String = { $0 }

    public init(makeSharePreviewMessage: @escaping (NSSize, any AccountContextProtocol, Message, @escaping () -> Void) -> any BrowserSharePreviewMessage,
                makeInstantViewSession: @escaping (any AccountContextProtocol, TelegramMediaWebpage, String, String?) -> (any BrowserInstantViewSession)? = { _, _, _, _ in nil }) {
        self.makeSharePreviewMessage = makeSharePreviewMessage
        self.makeInstantViewSession = makeInstantViewSession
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
