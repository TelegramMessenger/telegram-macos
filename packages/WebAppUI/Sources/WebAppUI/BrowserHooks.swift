import Cocoa
import AppAnalytics
import InputDataUI
import LoomCore
import LoomUI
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
    var source: LoomScreenSource { get }
    var initialState: [String: Value] { get }
    var libraries: LoomLibraries { get }
    var media: LoomNativeControlFactory { get }
    var chromeState: Signal<BrowserInstantViewChrome, NoError> { get }
    var fontSerif: Bool { get }
    var canGoBack: Bool { get }
    var currentArticle: BrowserInstantViewArticle? { get }
    func attach(_ screen: LoomScreenController)
    func setWindow(_ window: Window?)
    func back()
    func add(url: String, webPage: TelegramMediaWebpage, anchor: String?) -> Bool
    func viewWillAppear(_ animated: Bool)
    func viewDidAppear(_ animated: Bool)
    func viewWillDisappear(_ animated: Bool)
    func viewDidDisappear(_ animated: Bool)
}

public enum BrowserMediaPermission {
    case video
    case audio
}

public protocol BrowserSharePreviewMessage: AnyObject {
    var height: CGFloat { get }
    var accessibilityLabel: String? { get }
    func makeSize(_ width: CGFloat)
}

public protocol BrowserSharePreviewHost: NSView {
    func host(_ item: any BrowserSharePreviewMessage)
    func placeRow()
}

public protocol BrowserPeerAvatars: AnyObject, LoomImageSource {
    func update(_ peers: [Peer])
}

private final class EmptyBrowserPeerAvatars: BrowserPeerAvatars {
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func update(_ peers: [Peer]) {
    }
}

public protocol BrowserToolbarLottieHost: AnyObject {
    func hostedLayer(_ element: Element) -> LoomHostedLayer?
}

public enum BrowserMenuIcon {
    case checkSelected
    case share
    case clearHistory
    case apps
    case closeMultiple
    case expand
    case collapse
    case reload
    case gear
    case plus
    case delete
}

public struct BrowserHooks {
    public let makeSharePreviewMessage: (NSSize, any AccountContextProtocol, Message, @escaping () -> Void) -> any BrowserSharePreviewMessage
    public let makeSharePreviewHost: () -> any BrowserSharePreviewHost
    public let makeInstantViewSession: (any AccountContextProtocol, TelegramMediaWebpage, String, String?) -> (any BrowserInstantViewSession)?
    public var importFavicon: (Data, CGSize, CGFloat, Bool) -> Signal<NSImage?, NoError> = { _, _, _, _ in .single(nil) }
    public var hiddenChatsActivityFilter: (Account) -> Signal<(PeerId) -> Bool, NoError> = { _ in .single({ _ in true }) }
    public var usesNonPersistentWebStorage: (Account, PeerId?) -> Bool = { _, _ in false }
    public var loadInlineEmoji: (any AccountContextProtocol, Int64) -> Signal<TelegramMediaFile?, NoError> = { _, _ in .single(nil) }
    public var markFileQuarantine: (String) -> Void = { _ in }
    public var presentBotInvitePicker: (any AccountContextProtocol, Window, TelegramUser) -> Void = { _, _, _ in }
    public var openFilePanel: (Bool, Bool, Window, @escaping ([String]?) -> Void) -> Void = { _, _, _, completion in completion(nil) }
    public var saveFilePanel: (String, String, Window, @escaping (String) -> Void) -> Void = { _, _, _, _ in }
    public var requestMediaPermission: (BrowserMediaPermission) -> Signal<Bool, NoError> = { _ in .single(false) }
    public var premiumStatusControlSize: (Peer, Bool, Bool) -> NSSize? = { _, _, _ in nil }
    public var makeEmojiStatusLayer: (Element, any BrowserPeerAvatars, any AccountContextProtocol) -> LoomHostedLayer? = { _, _, _ in nil }
    public var makePeerAvatars: (Account, LoomImageSource?, @escaping (CGSize) -> NSFont) -> any BrowserPeerAvatars = { _, fallback, _ in EmptyBrowserPeerAvatars(fallback: fallback) }
    public var peerAvatarName: (PeerId) -> String = { "peer:\($0.toInt64())" }
    public var makeToolbarLottieHost: () -> (any BrowserToolbarLottieHost)? = { nil }
    public var menuIcon: (BrowserMenuIcon) -> ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)? = { _ in nil }
    public var menuIconByName: (String) -> ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)? = { _ in nil }
    public var folderBotThumbFile: () -> TelegramMediaFile? = { nil }
    public var urlWithoutScheme: (URL) -> (url: String, host: String)? = { _ in nil }
    public var explicitUrl: (String) -> String = { $0 }

    public init(makeSharePreviewMessage: @escaping (NSSize, any AccountContextProtocol, Message, @escaping () -> Void) -> any BrowserSharePreviewMessage,
                makeSharePreviewHost: @escaping () -> any BrowserSharePreviewHost,
                makeInstantViewSession: @escaping (any AccountContextProtocol, TelegramMediaWebpage, String, String?) -> (any BrowserInstantViewSession)? = { _, _, _, _ in nil }) {
        self.makeSharePreviewMessage = makeSharePreviewMessage
        self.makeSharePreviewHost = makeSharePreviewHost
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
