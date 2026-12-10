import ModalAlerts
import LockdownDialogs
import AppAnalytics
import Cocoa
import ColorPalette
import Foundation
import FoundationUtils
import ImageDecodeXPC
import InAppSettings
import InputDataUI
import KeyboardKey
import LocalAuthentication
import Localization
import LockdownMode
import LoomCore
import LoomTelegram
import LoomUI
import ObjcUtils
import Postbox
import Svg
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramIconsTheme
import TelegramTheme
import TelegramUtils
import TGUIKit
import WebKit

private func webAppOrigin(url: URL) -> String? {
    WebAppBridgeSecurity.origin(url: url)
}

private func webAppOrigin(securityOrigin: WKSecurityOrigin) -> String? {
    WebAppBridgeSecurity.origin(scheme: securityOrigin.protocol, host: securityOrigin.host, port: securityOrigin.port == 0 ? nil : securityOrigin.port)
}

private func webAppJsStringLiteral(_ value: String) -> String {
    WebAppBridgeSecurity.javaScriptString(value)
}

private func webAppBiometricTypeString(_ context: LAContext) -> String {
    if #available(macOS 10.13.2, *) {
        switch context.biometryType {
        case .faceID:
            return "face"
        case .touchID:
            return "finger"
        case .opticID:
            return "unknown"
        case .none:
            return "unknown"
        @unknown default:
            return "unknown"
        }
    } else {
        return "finger"
    }
}

private func webAppSecuredEventProxySource(trustedOrigin: String) -> String {
    """
    (function() {
        if (window.location.origin !== \(webAppJsStringLiteral(trustedOrigin))) {
            return;
        }
        var TelegramWebviewProxyProto = function() {};
        TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) {
            window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData});
        };
        window.TelegramWebviewProxy = new TelegramWebviewProxyProto();
    })();
    """
}

private func loomHexColor(_ color: NSColor) -> String {
    let rgb = color.usingColorSpace(.sRGB) ?? color
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 1
    rgb.getRed(&r, green: &g, blue: &b, alpha: &a)
    let ri = Int(round(max(0, min(1, r)) * 255))
    let gi = Int(round(max(0, min(1, g)) * 255))
    let bi = Int(round(max(0, min(1, b)) * 255))
    let ai = Int(round(max(0, min(1, a)) * 255))
    if ai < 255 {
        return String(format: "#%02x%02x%02x%02x", ri, gi, bi, ai)
    }
    return String(format: "#%02x%02x%02x", ri, gi, bi)
}

private final class NoScrollWebView: WKWebView {
    override func scrollWheel(with theEvent: NSEvent) {
        super.scrollWheel(with: theEvent)
    }

    override var isOpaque: Bool {
        false
    }
}

private final class WebpageWebViewHostView: NSView {
    let webView: NoScrollWebView
    var onWindowChange: ((Window?, Window?) -> Void)?
    var onResize: (() -> Void)?
    var onBackingChange: (() -> Void)?
    private weak var observedWindow: Window?

    init(webView: NoScrollWebView) {
        self.webView = webView
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(webView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        webView.frame = bounds
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        webView.frame = NSRect(origin: .zero, size: newSize)
        onResize?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let previous = observedWindow
        let current = window as? Window
        observedWindow = current
        onWindowChange?(previous, current)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        onBackingChange?()
    }
}

final class WebpageWebViewControl: LoomNativeControl {
    let view: NSView
    private let webView: WKWebView
    private var lastOpacity: CGFloat?

    init(hostView: NSView, webView: WKWebView) {
        self.view = hostView
        self.webView = webView
    }

    func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        let targetOpacity = element.style.opacity
        if lastOpacity != targetOpacity {
            lastOpacity = targetOpacity
            webView._change(opacity: targetOpacity, animated: animated)
        }
        let background = NSColor(cgColor: loomTheme.color(element.style.background, default: "card")) ?? theme.colors.background
        webView.background = background
    }
}

private final class WebpagePopupResult {
    private var completion: ((String?) -> Void)?

    init(_ completion: @escaping (String?) -> Void) {
        self.completion = completion
    }

    func complete(_ id: String?) {
        let callback = completion
        completion = nil
        callback?(id)
    }

    deinit {
        complete(nil)
    }
}

private struct WebpageBadgeMark {
    let media: String
    let size: CGSize
}

final class WebpageModalImages: LoomImageSource {
    private let fallback: LoomImageSource?
    private let placeholderData: Data?
    private var cachedPlaceholder: (color: NSColor, image: CGImage)?

    init(placeholderData: Data? = nil, fallback: LoomImageSource? = nil) {
        self.placeholderData = placeholderData
        self.fallback = fallback
    }

    static func iconImage(for name: String) -> CGImage? {
        switch name {
        case "webpage:close:dark":
            return TelegramThemeHooks.shared.image(.iconPipClose).precomposed(NSColor(0x000000))
        case "webpage:close:light":
            return TelegramThemeHooks.shared.image(.iconPipClose).precomposed(NSColor(0xffffff))
        case "webpage:back:dark":
            return TelegramThemeHooks.shared.image(.iconChatNavigationBack).precomposed(NSColor(0x000000))
        case "webpage:back:light":
            return TelegramThemeHooks.shared.image(.iconChatNavigationBack).precomposed(NSColor(0xffffff))
        case "webpage:more:dark":
            return TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed(NSColor(0x000000))
        case "webpage:more:light":
            return TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed(NSColor(0xffffff))
        default:
            return nil
        }
    }

    func placeholderImage() -> CGImage? {
        guard let data = placeholderData else { return nil }
        let color = theme.colors.grayText
        if let cached = cachedPlaceholder, cached.color == color {
            return cached.image
        }
        guard let image = generateStickerPlaceholderImage(data: data, size: NSMakeSize(50, 50), scale: System.backingScale, imageSize: NSMakeSize(512, 512), backgroundColor: nil, foregroundColor: color) else {
            return nil
        }
        cachedPlaceholder = (color, image)
        return image
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("webpage:") || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == "webpage:placeholder" {
            update(placeholderImage(), false)
            return nil
        }
        if let icon = Self.iconImage(for: name) {
            update(icon, false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }
}

private final class WebpageBackCaption {
    let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private var measured: (text: NSAttributedString, size: CGSize, generation: Int)?

    func measure(_ title: String, color: NSColor) -> (size: CGSize, generation: Int) {
        let attributed = NSAttributedString.initialize(string: title, color: color, font: .normal(.title))
        if let measured, attributed.isEqual(to: measured.text), title.utf16.elementsEqual(measured.text.string.utf16) {
            return (measured.size, measured.generation)
        }
        guard let layout = TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1) else {
            registry.unregister("back")
            measured = nil
            return (.zero, 0)
        }
        let generation = Int(registry.register("back", layout.withFixedColors()))
        measured = (attributed, layout.size, generation)
        return (layout.size, generation)
    }
}

enum WebpageModalLoomLibrary {
    struct Capabilities {
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let images: LoomImageSource
        let hostTextRegistry: LoomHostText
        let meta: [String: Value]
        let page: BrowserPage
        let attach: (ViewController) -> Void
    }

    static func make(context: any AccountContextProtocol, url: String, title: String, effectiveSize: NSSize? = nil, requestData: WebpageModalRequestData? = nil, thumbFile: TelegramMediaFile? = nil, botPeer: Peer? = nil, fromMenu: Bool? = nil, hasSettings: Bool = false, browser: BrowserLinkManager? = nil, settings: BotAppSettings? = nil) -> Capabilities {
        let session = WebpageModalSession(context: context, url: url, title: title, effectiveSize: effectiveSize, requestData: requestData, thumbFile: thumbFile, botPeer: botPeer, fromMenu: fromMenu, hasSettings: hasSettings, browser: browser, settings: settings)
        let libraries = LoomLibraries([LoomTelegramLibraries.webpage])
        libraries.implementSource("webpage.state") { _, _, update in
            session.connect(update: update)
            return {
                session.disconnect()
            }
        }
        libraries.implementAction("webpage.pressMain") { _, _ in
            session.pressMainButton()
        }
        libraries.implementAction("webpage.pressSecondary") { _, _ in
            session.pressSecondaryButton()
        }
        libraries.implementAction("webpage.back") { _, _ in
            session.backButtonPressed()
        }
        libraries.implementAction("webpage.close") { args, _ in
            if args.first?.isTruthy == true {
                session.closeAnyway()
            } else {
                session.close()
            }
        }
        libraries.implementAction("webpage.toggleFullscreen") { _, _ in
            session.toggleFullscreen()
        }
        libraries.implementAction("webpage.reload") { _, _ in
            session.reloadPage()
        }
        libraries.implementAction("webpage.openSettings") { _, _ in
            session.settingsPressed()
        }
        libraries.implementAction("webpage.inviteToBot") { _, _ in
            session.inviteToBot()
        }
        libraries.implementAction("webpage.installBot") { _, _ in
            session.installBot()
        }
        libraries.implementAction("webpage.removeBot") { _, _ in
            session.removeBot()
        }
        let images = WebpageModalImages(placeholderData: settings?.placeholderData, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let meta: [String: Value]
        if browser == nil {
            let screenHeight = NSScreen.main?.frame.height ?? 900
            let defaultSize = NSMakeSize(400, min(420 + 420 * 0.6, screenHeight - 60) - 20)
            let size = effectiveSize ?? defaultSize
            meta = [
                "presentation": .string("modal"),
                "header": .bool(false),
                "size": .string("fixed"),
                "width": .int(Int(size.width)),
                "height": .int(Int(size.height)),
            ]
        } else {
            meta = [:]
        }
        return Capabilities(libraries: libraries, media: session.mediaFactory, images: images, hostTextRegistry: session.backCaption.registry, meta: meta, page: session, attach: { controller in
            session.attach(controller: controller)
        })
    }

    fileprivate static func stateRecord(
        standalone: Bool,
        title: String,
        state: WebpageModalState,
        inProgress: Bool,
        placeholderKind: String,
        preloadSticker: String,
        estimatedProgress: CGFloat,
        canShowMenuActions: Bool,
        isFullscreen: Bool,
        canInviteToBot: Bool,
        attachMenuState: String,
        backCaption: WebpageBackCaption,
        backingScale: CGFloat,
        verification: WebpageBadgeMark? = nil,
        status: WebpageBadgeMark? = nil
    ) -> Value {
        let resolvedBackground = state.backgroundColor ?? theme.colors.background
        let headerColor: NSColor
        let headerBackgroundToken: String
        if let key = state.headerColorKey {
            if key == "bg_color" {
                headerColor = resolvedBackground
                headerBackgroundToken = state.backgroundColor.map(loomHexColor) ?? "card"
            } else {
                headerColor = theme.colors.listBackground
                headerBackgroundToken = "background"
            }
        } else if let color = state.headerColor {
            headerColor = color
            headerBackgroundToken = loomHexColor(color)
        } else {
            headerColor = resolvedBackground
            headerBackgroundToken = state.backgroundColor.map(loomHexColor) ?? "card"
        }

        let headerLight = headerColor.lightness > 0.8
        let suffix = headerLight ? "dark" : "light"
        let headerTextColor = headerLight ? "#000000" : "#ffffff"
        let headerSubtitleColor = loomHexColor(headerLight ? darkPalette.grayText : dayClassicPalette.grayText)
        let closeIcon = "webpage:close:\(suffix)"
        let backIcon = "webpage:back:\(suffix)"
        let moreIcon = "webpage:more:\(suffix)"
        let closeSize = WebpageModalImages.iconImage(for: closeIcon)?.backingSize ?? CGSize(width: 14, height: 14)
        let backSize = WebpageModalImages.iconImage(for: backIcon)?.backingSize ?? CGSize(width: 10, height: 16)
        let moreSize = WebpageModalImages.iconImage(for: moreIcon)?.backingSize ?? CGSize(width: 20, height: 20)

        let backTitle = L.navigation.back
        let backForeground = headerLight ? NSColor(0x000000) : NSColor(0xffffff)
        let caption = state.isBackButton ? backCaption.measure(backTitle, color: backForeground) : (size: CGSize.zero, generation: 0)
        let backButtonWidth = backTitle.isEmpty ? backSize.width :
            (caption.size.width > 0 ? backSize.width + 6 + caption.size.width : 0)
        let backButtonHeight = caption.size.height > 0 ? caption.size.height : backSize.height
        let backButtonAnchor: Value = backButtonWidth > 0 ? .record([
            "x": .double(floorToScreenPixels(backingScale, backButtonWidth / 2) / backButtonWidth),
            "y": .double(floorToScreenPixels(backingScale, backButtonHeight / 2) / backButtonHeight)
        ]) : .null

        func buttonRecord(_ button: WebpageModalState.ButtonState?, includePosition: Bool) -> Value {
            guard let button, button.isVisible, let text = button.text, !text.isEmpty else {
                return .null
            }
            var fields: [String: Value] = [
                "text": .string(text),
                "backgroundColor": .string(loomHexColor(button.backgroundColor)),
                "pressColor": .string(loomHexColor(button.backgroundColor.darker())),
                "textColor": .string(loomHexColor(button.textColor)),
                "isLoading": .bool(button.isLoading),
                "isShining": .bool(button.isShining),
            ]
            if includePosition {
                fields["position"] = .string((button.position ?? .bottom).rawValue)
            }
            return .record(fields)
        }

        let backgroundToken: String = state.backgroundColor.map(loomHexColor) ?? "card"
        let verificationWidth: Double = Double(verification?.size.width ?? 0)
        let verificationHeight: Double = Double(verification?.size.height ?? 0)
        let statusWidth: Double = Double(status?.size.width ?? 0)
        let statusHeight: Double = Double(status?.size.height ?? 0)
        let progress: Double = Double(max(0, min(1, estimatedProgress)))
        let bottomBarToken: String = state.bottomBarColor.map(loomHexColor) ?? "track"
        let bottomBarBorderToken: String = state.backgroundColor.map(loomHexColor) ?? "separator"
        let mainButton: Value = buttonRecord(state.main, includePosition: false)
        let secondaryButton: Value = buttonRecord(state.secondary, includePosition: true)
        let closeIconWidth: Double = Double(closeSize.width)
        let closeIconHeight: Double = Double(closeSize.height)
        let backIconWidth: Double = Double(backSize.width)
        let backIconHeight: Double = Double(backSize.height)
        let moreIconWidth: Double = Double(moreSize.width)
        let moreIconHeight: Double = Double(moreSize.height)

        return .record([
            "standalone": .bool(standalone),
            "title": .string(title),
            "backgroundColor": .string(backgroundToken),
            "headerBackground": .string(headerBackgroundToken),
            "headerTextColor": .string(headerTextColor),
            "headerSubtitleColor": .string(headerSubtitleColor),
            "headerLight": .bool(headerLight),
            "isBackButton": .bool(state.isBackButton),
            "backButtonWidth": .double(backButtonWidth),
            "backButtonHeight": .double(backButtonHeight),
            "backButtonAnchor": backButtonAnchor,
            "backLabelWidth": .double(caption.size.width),
            "backLabelHeight": .double(caption.size.height),
            "backCaptionGeneration": .int(caption.generation),
            "hasVerification": .bool(verification != nil),
            "verificationMedia": .string(verification?.media ?? ""),
            "verificationWidth": .double(verificationWidth),
            "verificationHeight": .double(verificationHeight),
            "hasStatus": .bool(status != nil),
            "statusMedia": .string(status?.media ?? ""),
            "statusWidth": .double(statusWidth),
            "statusHeight": .double(statusHeight),
            "inProgress": .bool(inProgress),
            "placeholderKind": .string(placeholderKind),
            "preloadSticker": .string(preloadSticker),
            "estimatedProgress": .double(progress),
            "bottomBarColor": .string(bottomBarToken),
            "bottomBarBorderColor": .string(bottomBarBorderToken),
            "main": mainButton,
            "secondary": secondaryButton,
            "needCloseConfirmation": .bool(state.needConfirmation),
            "canShowMenuActions": .bool(canShowMenuActions),
            "isFullscreen": .bool(isFullscreen),
            "hasSettings": .bool(state.hasSettings),
            "canInviteToBot": .bool(canInviteToBot),
            "attachMenuState": .string(attachMenuState),
            "closeIcon": .string(closeIcon),
            "closeIconWidth": .double(closeIconWidth),
            "closeIconHeight": .double(closeIconHeight),
            "backIcon": .string(backIcon),
            "backIconWidth": .double(backIconWidth),
            "backIconHeight": .double(backIconHeight),
            "moreIcon": .string(moreIcon),
            "moreIconWidth": .double(moreIconWidth),
            "moreIconHeight": .double(moreIconHeight),
        ])
    }
}

private final class WebpageModalSession: NSObject, WKNavigationDelegate, WKUIDelegate, BrowserPage, MiniAppAgentPage {
    private let invoiceAction = BrowserInvoiceAction()
    private let preparedShareAction = BrowserPreparedShareAction()
    private let locationAction = BrowserLocationAction()
    private let emojiPermissionAction = BrowserEmojiPermissionAction()
    private let emojiStatusAction = BrowserEmojiStatusAction()
    private var acceptsLocationRequests = true

    private let statePromise = ValuePromise<WebpageModalState>(WebpageModalState(), ignoreRepeated: true)
    private let stateValue = Atomic(value: WebpageModalState())

    private func updateState(_ f: (WebpageModalState) -> WebpageModalState) {
        statePromise.set(stateValue.modify(f))
        publishViewState()
    }

    var externalState: Signal<WebpageModalState, NoError> {
        statePromise.get()
    }

    private(set) var url: String
    private let context: any AccountContextProtocol
    private var effectiveSize: NSSize?
    private var data: WebpageModalBotData?
    private var requestData: WebpageModalRequestData?
    private var trustedOriginState: WebAppTrustedOrigin?
    private var trustedOrigins: [String] {
        trustedOriginState?.origins ?? []
    }
    private let title: String
    private let thumbFile: TelegramMediaFile?
    private var browser: BrowserLinkManager?
    private let _fromMenu: Bool?
    private var botPeer: Peer?
    private let settings: BotAppSettings?

    private var keepAliveDisposable: Disposable?
    private let installedBotsDisposable = MetaDisposable()
    private var biometryDisposable: Disposable?
    private let appearanceDisposable = MetaDisposable()
    private let backDisposable = MetaDisposable()

    private var installedBots: [PeerId] = []
    private let laContext = LAContext()
    private var biometryState: TelegramBotBiometricsState? = TelegramBotBiometricsState.create()
    private let biometryOperation = WebAppBiometricOperation()
    private var biometryTokenStore: WebAppBiometricTokenStore {
        WebAppBiometricTokenStore(testingEnvironment: context.account.testingEnvironment)
    }

    private var clickCount: Int = 0
    private var lastTouchTimestamp: CFTimeInterval?
    private var inProgress: Bool = true
    private var estimatedProgress: CGFloat = 0
    private var didStart = false
    private var observingProgress = false

    private weak var controller: ViewController?
    private weak var observedWindow: Window?
    private var updateLoomState: ((Value) -> Void)?
    let backCaption = WebpageBackCaption()
    private var webViewControl: WebpageWebViewControl?
    private var webViewHost: WebpageWebViewHostView?
    private var webView: NoScrollWebView?
    var findWebView: WKWebView? { webView }

    private var needCloseConfirmation = false {
        didSet {
            updateState { current in
                var current = current
                current.needConfirmation = needCloseConfirmation
                return current
            }
        }
    }

    private var isBackButton: Bool = false {
        didSet {
            let isBackButton = isBackButton
            backDisposable.set(delaySignal(0.05).startStrict(completed: { [weak self] in
                self?.sendThemeChangedEvent()
                self?.updateState { current in
                    var current = current
                    current.isBackButton = isBackButton
                    return current
                }
            }))
        }
    }

    private var hasSettings: Bool = false {
        didSet {
            updateState { current in
                var current = current
                current.hasSettings = hasSettings
                return current
            }
        }
    }

    private var _backgroundColor: NSColor? {
        didSet {
            updateState { current in
                var current = current
                current.backgroundColor = _backgroundColor
                return current
            }
        }
    }

    private var _bottomBarColor: NSColor? {
        didSet {
            updateState { current in
                var current = current
                current.bottomBarColor = _bottomBarColor
                return current
            }
        }
    }

    private var _headerColorKey: String? {
        didSet {
            updateState { current in
                var current = current
                current.headerColorKey = _headerColorKey
                return current
            }
        }
    }

    private var _headerColor: NSColor? {
        didSet {
            updateState { current in
                var current = current
                current.headerColor = _headerColor
                return current
            }
        }
    }

    var bot: Peer? {
        requestData?.bot ?? botPeer ?? data?.bot
    }

    var fromMenu: Bool {
        _fromMenu ?? false
    }

    private var isWhiteListedBot: Bool {
        guard let botId = requestData?.bot.id else {
            return false
        }
        if let whiteListedBots = context.appConfiguration.data?["whitelisted_bots"] as? [Double] {
            let rawBotId = botId.id._internalGetInt64Value()
            for bot in whiteListedBots {
                if Int64(bot) == rawBotId {
                    return true
                }
            }
        }
        return false
    }

    private var window: Window? {
        browser?.window ?? (controller?.window) ?? (webViewHost?.window as? Window)
    }

    private var analyticsContext: AnalyticsContext? {
        controller?.analyticsContext
    }

    init(context: any AccountContextProtocol, url: String, title: String, effectiveSize: NSSize?, requestData: WebpageModalRequestData?, thumbFile: TelegramMediaFile?, botPeer: Peer?, fromMenu: Bool?, hasSettings: Bool, browser: BrowserLinkManager?, settings: BotAppSettings?) {
        self.url = url
        self.requestData = requestData
        self.data = nil
        self.hasSettings = hasSettings
        self._fromMenu = fromMenu
        self.browser = browser
        self.context = context
        self.title = title
        self.effectiveSize = effectiveSize
        self.thumbFile = thumbFile
        self.botPeer = botPeer
        self.settings = settings
        super.init()

        if let settings {
            let isDark = theme.colors.isDark
            self.updateState { current in
                var current = current
                current.backgroundColor = isDark ? settings.backgroundDarkColor.flatMap { NSColor(rgb: UInt32($0)) } : settings.backgroundColor.flatMap { NSColor(rgb: UInt32($0)) }
                current.headerColor = isDark ? settings.headerDarkColor.flatMap { NSColor(rgb: UInt32($0)) } : settings.headerColor.flatMap { NSColor(rgb: UInt32($0)) }
                current.hasSettings = hasSettings
                return current
            }
        } else if hasSettings {
            self.updateState { current in
                var current = current
                current.hasSettings = hasSettings
                return current
            }
        }
    }

    func attach(controller: ViewController) {
        self.controller = controller
        let screen = (controller as? LoomScreenController) ?? (controller as? LoomModalController)?.screen
        if browser != nil, let screen = controller as? LoomScreenController {
            screen.isEmbeddedPage = true
        }
        if let screen, let thumbFile {
            screen.stickerFiles.register(thumbFile)
        }
    }

    private func makeWebViewIfNeeded() -> WebpageWebViewControl {
        if let control = webViewControl {
            return control
        }
        let js = "var TelegramWebviewProxyProto = function() {}; " +
        "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { " +
        "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); " +
        "}; " +
        "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"

        let selectionSource = "var css = '*{-webkit-touch-callout:none;} :not(input):not(textarea):not([\"contenteditable\"=\"true\"]){-webkit-user-select:none;}';"
        + " var head = document.head || document.getElementsByTagName('head')[0];"
        + " var style = document.createElement('style'); style.type = 'text/css';"
        + " style.appendChild(document.createTextNode(css)); head.appendChild(style);"

        let configuration = WKWebViewConfiguration()
        let userController = WKUserContentController()

        if #available(macOS 14.0, *) {
            if !FastSettings.isDefaultAccount(context.account.id.int64) {
                if let uuid = FastSettings.getUUID(context.account.id.int64) {
                    let store = WKWebsiteDataStore(forIdentifier: uuid)
                    configuration.websiteDataStore = store
                }
            }
        }
        if BrowserHooks.shared.usesNonPersistentWebStorage(context.account, self.bot?.id) {
            configuration.websiteDataStore = .nonPersistent()
        }
        LockdownMode.applyWebLockdown(to: configuration)

        if FastSettings.debugWebApp {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }

        self.trustedOriginState = self.requestData.map { WebAppTrustedOrigin(launchUrl: URL(string: $0.url), followsRedirects: !$0.sameOrigin) }
        if let requestData, requestData.sameOrigin {
            if let trustedOrigin = self.trustedOriginState?.launchOrigin {
                let userScript = WKUserScript(source: webAppSecuredEventProxySource(trustedOrigin: trustedOrigin), injectionTime: .atDocumentStart, forMainFrameOnly: true)
                userController.addUserScript(userScript)
            }
        } else {
            let userScript = WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            userController.addUserScript(userScript)
        }

        let selectionScript = WKUserScript(source: selectionSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        userController.addUserScript(selectionScript)

        userController.add(WeakScriptMessageHandler { [weak self] message in
            self?.handleScriptMessage(message)
        }, name: "performAction")

        configuration.userContentController = userController

        let holder = NoScrollWebView(frame: .zero, configuration: configuration)
        holder.setValue(false, forKey: "drawsBackground")
        holder.wantsLayer = true
        holder.background = .clear
        holder.uiDelegate = self
        holder.navigationDelegate = self
        holder.addObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress), options: [], context: nil)
        observingProgress = true

        let host = WebpageWebViewHostView(webView: holder)
        host.onWindowChange = { [weak self] previous, current in
            self?.handleWindowChange(previous: previous, current: current)
        }
        host.onResize = { [weak self] in
            self?.updateSafeInsets()
        }
        host.onBackingChange = { [weak self] in
            guard let self, self.isBackButton else { return }
            self.publishViewState()
        }

        let control = WebpageWebViewControl(hostView: host, webView: holder)
        self.webView = holder
        self.webViewHost = host
        self.webViewControl = control
        return control
    }

    var mediaFactory: LoomNativeControlFactory {
        return { [weak self] element, _ in
            guard let self else { return nil }
            switch element.style.image {
            case "webpage:webview":
                return self.makeWebViewIfNeeded()
            default:
                return nil
            }
        }
    }

    func connect(update: @escaping (Value) -> Void) {
        updateLoomState = update
        startIfNeeded()
        publishViewState()
    }

    func disconnect() {
        updateLoomState = nil
        teardown()
    }

    private func startIfNeeded() {
        guard !didStart else { return }
        didStart = true

        _ = makeWebViewIfNeeded()
        MiniAppAgentBridge.register(self)

        if let peerId = bot?.id {
            FastSettings.markWebAppAsConfirmed(peerId)
        }

        if let requestData = requestData {
            switch requestData {
            case let .simple(url, result, _), let .normal(url, result):
                self.url = url
                self.loadInitialPage(url: url)
                if let keepAliveSignal = result.keepAliveSignal {
                    self.keepAliveDisposable = (keepAliveSignal |> deliverOnMainQueue).start(error: { [weak self] _ in
                        self?.close()
                    }, completed: { [weak self] in
                        self?.close()
                    })
                }
            }
        } else {
            loadPage(url: url)
        }

        let bots = self.context.engine.messages.attachMenuBots() |> deliverOnMainQueue
        installedBotsDisposable.set(bots.start(next: { [weak self] items in
            self?.installedBots = items.filter { $0.flags.contains(.showInAttachMenu) }.map { $0.peer.id }
            self?.publishViewState()
        }))

        if let botPeer = requestData?.bot {
            let biometrySignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.BotBiometricsState(id: botPeer.id)) |> deliverOnMainQueue
            biometryDisposable = biometrySignal.start(next: { [weak self] result in
                if let self {
                    if result?.accessGranted != true, self.biometryState?.accessGranted == true {
                        self.biometryOperation.cancel()
                    }
                    self.biometryState = result ?? TelegramBotBiometricsState.create()
                }
            })
        }
    }

    private func handleWindowChange(previous: Window?, current: Window?) {
        if let previous {
            previous.removeAllHandlers(for: self)
            appearanceDisposable.set(nil)
            if current == nil {
                biometryOperation.cancel()
                acceptsLocationRequests = false
                lastTouchTimestamp = nil
                locationAction.reset()
                emojiPermissionAction.reset()
                emojiStatusAction.reset()
            }
        }
        observedWindow = current
        guard let current else { return }
        acceptsLocationRequests = true

        if browser == nil {
            current.onToggleFullScreen = { [weak self] fullscreen in
                self?.fullscreenChanged(fullscreen)
            }
        }

        current.set(mouseHandler: { [weak self] _ in
            guard let strongSelf = self else {
                return .rejected
            }
            strongSelf.clickCount += 1
            strongSelf.lastTouchTimestamp = CACurrentMediaTime()
            delay(10, closure: { [weak strongSelf] in
                strongSelf?.clickCount = 0
            })
            return .rejected
        }, with: self, for: .leftMouseDown, priority: .supreme)

        current.set(escape: { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .rejected }
            _ = (self.controller as? LoomScreenController)?.handle("escape", [.bool(self.isBackButton)])
            return .invoked
        }, with: self, priority: .modal)

        focusWebView(in: current)

        appearanceDisposable.set(appearanceSignal.start(next: { [weak self] _ in
            self?.sendThemeChangedEvent()
            self?.publishViewState()
        }))

        sendThemeChangedEvent()
        publishViewState()
    }

    private func focusWebView(in window: Window) {
        window.set(responder: { [weak self] in
            self?.webView
        }, with: self, priority: .modal)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let window, let webView = self?.webView, webView.window === window else { return }
            if window.firstResponder is NSTextView { return }
            _ = window.makeFirstResponder(webView)
        }
    }

    private func teardown() {
        keepAliveDisposable?.dispose()
        keepAliveDisposable = nil
        installedBotsDisposable.dispose()
        biometryDisposable?.dispose()
        biometryDisposable = nil
        appearanceDisposable.dispose()
        backDisposable.dispose()
        cancelPendingPageActions()
        observedWindow?.removeAllHandlers(for: self)
        observedWindow = nil
        if let holder = webView {
            if observingProgress {
                holder.removeObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress))
                observingProgress = false
            }
            holder.stopLoading()
            holder.loadHTMLString("", baseURL: nil)
            holder.removeFromSuperview()
            webView = nil
        }
        webViewControl = nil
        webViewHost = nil
    }

    deinit {
        teardown()
    }

    private func badgeMarks() -> (verification: WebpageBadgeMark?, status: WebpageBadgeMark?) {
        guard browser == nil, let peer = bot else {
            return (nil, nil)
        }
        let id = String(peer.id.toInt64())
        let verification = BrowserHooks.shared.premiumStatusControlSize(peer, false, true).map { WebpageBadgeMark(media: "peerStatus:\(id):left", size: $0) }
        let status = BrowserHooks.shared.premiumStatusControlSize(peer, false, false).map { WebpageBadgeMark(media: "peerStatus:\(id)", size: $0) }
        return (verification, status)
    }

    private func publishViewState() {
        guard let updateLoomState else { return }
        let state = stateValue.with { $0 }
        let badges = badgeMarks()
        let placeholderKind: String
        if settings?.placeholderData != nil {
            placeholderKind = "placeholder"
        } else if thumbFile != nil {
            placeholderKind = "sticker"
        } else {
            placeholderKind = "spinner"
        }
        let verifyAgeBot = context.appConfiguration.getStringValue("verify_age_bot_username", orElse: "")
        let canShowMenuActions = bot?.addressName != verifyAgeBot
        let canInvite = (bot as? TelegramUser).map { canInviteUsersToBot($0) } ?? false
        let attachMenuState: String
        if let data = self.data, let bot = data.bot as? TelegramUser, let botInfo = bot.botInfo, botInfo.flags.contains(.canBeAddedToAttachMenu) {
            attachMenuState = installedBots.contains(bot.id) ? "remove" : "install"
        } else {
            attachMenuState = "none"
        }
        let record = WebpageModalLoomLibrary.stateRecord(
            standalone: browser == nil,
            title: title,
            state: state,
            inProgress: inProgress,
            placeholderKind: placeholderKind,
            preloadSticker: thumbFile.map { LoomStickerFiles.name($0) + ":tint" } ?? "",
            estimatedProgress: estimatedProgress,
            canShowMenuActions: canShowMenuActions,
            isFullscreen: window?.isFullScreen == true,
            canInviteToBot: canInvite,
            attachMenuState: attachMenuState,
            backCaption: backCaption,
            backingScale: window?.backingScaleFactor ?? System.backingScale,
            verification: badges.verification,
            status: badges.status
        )
        updateLoomState(record)
    }

    @discardableResult
    private func loadPage(url: String) -> WKNavigation? {
        var navigation: WKNavigation?
        if let parsed = URL(string: url) {
            navigation = webView?.load(URLRequest(url: parsed))
        }
        inProgress = true
        publishViewState()
        return navigation
    }

    private func loadInitialPage(url: String) {
        let navigation = loadPage(url: url)
        trustedOriginState?.beginInitialNavigation(navigation)
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == "estimatedProgress", let holder = webView {
            estimatedProgress = CGFloat(holder.estimatedProgress)
            publishViewState()
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        cancelPendingPageActions()
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        trustedOriginState?.redirect(navigation, to: webView.url)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        trustedOriginState?.commit(navigation, url: webView.url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        inProgress = false
        updatePageLoadError(nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        pageLoadFailed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageLoadFailed(error)
    }

    private func pageLoadFailed(_ error: Error) {
        guard let loadError = webAppPageLoadError(error as NSError) else {
            return
        }
        inProgress = false
        updatePageLoadError(loadError)
    }

    private func updatePageLoadError(_ error: RequestWebViewError?) {
        updateState { current in
            var current = current
            current.error = error
            return current
        }
    }

    @available(macOS 10.12, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let allowDirectories: Bool
        if #available(macOS 10.13.4, *) {
            allowDirectories = parameters.allowsDirectories
        } else {
            allowDirectories = true
        }
        guard let window = self.window else {
            completionHandler(nil)
            return
        }
        BrowserHooks.shared.openFilePanel(parameters.allowsMultipleSelection, allowDirectories, window, { files in
            completionHandler(files?.map { URL(fileURLWithPath: $0) })
        })
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let window = self.window else {
            completionHandler(false)
            return
        }
        var completion: ((Bool) -> Void)? = completionHandler
        let complete: (Bool) -> Void = { value in
            let handler = completion
            completion = nil
            handler?(value)
        }
        verifyAlert_button(for: window, header: requestData?.bot.displayTitle ?? appName, information: nil, successHandler: { _ in
            complete(true)
        }, cancelHandler: {
            complete(false)
        }, onDeinit: {
            complete(false)
        }, attributedInfo: NSAttributedString(string: String(decoding: message.utf16.prefix(16_384), as: UTF16.self), attributes: [.font: NSFont.normal(.text), .foregroundColor: theme.colors.darkGrayText]))
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let window = self.window else {
            completionHandler()
            return
        }
        alert(for: window, header: requestData?.bot.displayTitle ?? appName, info: nil, onDeinit: completionHandler, attributedInfo: NSAttributedString(string: String(decoding: message.utf16.prefix(16_384), as: UTF16.self), attributes: [.font: NSFont.normal(.text), .foregroundColor: theme.colors.darkGrayText]))
    }

    @available(macOS 12.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        var completion: ((WKPermissionDecision) -> Void)? = decisionHandler
        let complete: (WKPermissionDecision) -> Void = { decision in
            let handler = completion
            completion = nil
            handler?(decision)
        }
        let request: (Peer) -> Void = { [weak self] peer in
            if FastSettings.botAccessTo(type, peerId: peer.id) {
                complete(.grant)
            } else {
                let runConfirm: () -> Void = {
                    let info = webAppAlertInformation { values in
                        switch type {
                        case .camera:
                            return L.webApp.accessVideo(values.insert(peer.displayTitle))
                        case .microphone:
                            return L.webApp.accessAudio(values.insert(peer.displayTitle))
                        case .cameraAndMicrophone:
                            return L.webApp.accessAudioVideo(values.insert(peer.displayTitle))
                        @unknown default:
                            return "unknown"
                        }
                    }
                    if let window = self?.window {
                        verifyAlert_button(for: window, information: nil, ok: L.webApp.accessAllow, successHandler: { _ in
                            complete(.grant)
                            FastSettings.allowBotAccessTo(type, peerId: peer.id)
                        }, cancelHandler: {
                            complete(.deny)
                        }, onDeinit: {
                            complete(.deny)
                        }, attributedInfo: info)
                    } else {
                        complete(.deny)
                    }
                }
                switch type {
                case .camera:
                    _ = BrowserHooks.shared.requestMediaPermission(.video).start(next: { value in
                        if value {
                            runConfirm()
                        } else {
                            complete(.deny)
                        }
                    })
                case .microphone:
                    _ = BrowserHooks.shared.requestMediaPermission(.audio).start(next: { value in
                        if value {
                            runConfirm()
                        } else {
                            complete(.deny)
                        }
                    })
                case .cameraAndMicrophone:
                    _ = combineLatest(BrowserHooks.shared.requestMediaPermission(.video), BrowserHooks.shared.requestMediaPermission(.audio)).start(next: { audio, video in
                        if audio && video {
                            runConfirm()
                        } else {
                            complete(.deny)
                        }
                    })
                @unknown default:
                    if let window = self?.window {
                        alert(for: window, info: L.unscoped.unknownError)
                    }
                    complete(.deny)
                }
            }
        }
        if let requestData = self.requestData {
            request(requestData.bot)
        } else {
            complete(.deny)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            if self.bot != nil, url.absoluteString == "tg://resolve" {
                return nil
            }
            AppActions.perform(.browserOpenLink, context, (url.absoluteString, self.window, true, { [weak self] in
                self?.closeAnyway()
            }))
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
            decisionHandler(.cancel)
            if navigationAction.targetFrame?.isMainFrame != false, let window = self.window {
                showModalText(for: window, text: L.lockdown.blockedMiniApps)
            }
            return
        }
        if navigationAction.sourceFrame.isMainFrame, navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url {
            if self.bot != nil, url.absoluteString == "tg://resolve" {
                decisionHandler(.cancel)
                return
            }
            if case .tonConnect = AppActions.perform(.browserClassifyLink, context, url.absoluteString) ?? .other {
                decisionHandler(.cancel)
                AppActions.perform(.browserOpenLink, context, (url.absoluteString, self.window, true, {}))
                return
            }
        }
        if navigationAction.navigationType == .linkActivated {
            if let url = navigationAction.request.url {
                if let currentUrl = URL(string: self.url) {
                    let linksRule = LockdownMode.effectiveRule(for: .links)
                    if webAppOrigin(url: currentUrl) == webAppOrigin(url: url) || (linksRule == .allow && url.scheme == "tg") {
                        if linksRule != .allow, navigationAction.targetFrame != nil {
                            guard let window = self.window else {
                                decisionHandler(.cancel)
                                return
                            }
                            confirmLockdownCategory(for: window, category: .links, title: L.webpage.modalControllerOpenLinkTitle, information: url.absoluteString, action: L.webpage.modalControllerOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                                decisionHandler(confirmed && LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never ? .allow : .cancel)
                            }
                        } else {
                            decisionHandler(.allow)
                        }
                        return
                    }
                }
                let context = self.context
                AppActions.perform(.browserOpenLink, context, (url.absoluteString, self.window, true, { [weak self] in
                    self?.closeAnyway()
                }))
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        } else {
            decisionHandler(.allow)
        }
    }

    private func isTrustedMainFrameMessage(_ message: WKScriptMessage, event: String) -> Bool {
        WebAppBridgeSecurity.accepts(event: event, sameOrigin: requestData?.sameOrigin == true, mainFrame: message.frameInfo.isMainFrame, trustedOrigins: trustedOrigins, messageOrigin: webAppOrigin(securityOrigin: message.frameInfo.securityOrigin), currentOrigin: webView?.url.flatMap { webAppOrigin(url: $0) })
    }

    private func handleScriptMessage(_ message: WKScriptMessage) {
        let context = self.context
        guard let window = self.window else {
            return
        }
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else {
            return
        }
        guard let body = message.body as? [String: Any] else {
            return
        }
        guard let eventName = body["eventName"] as? String else {
            return
        }
        let eventData = (body["eventData"] as? String)?.data(using: .utf8)
        let json = try? JSONSerialization.jsonObject(with: eventData ?? Foundation.Data(), options: []) as? [String: Any]

        guard isTrustedMainFrameMessage(message, event: eventName) else {
            if let script = WebAppBridgeSecurity.rejectionScript(event: eventName, eventData: json, sameOrigin: requestData?.sameOrigin == true, mainFrame: message.frameInfo.isMainFrame, senderOrigin: webAppOrigin(securityOrigin: message.frameInfo.securityOrigin)) {
                webView?.evaluateJavaScript(script, completionHandler: { _, _ in })
            }
            return
        }

        switch eventName {
        case "web_app_data_send":
            self.needCloseConfirmation = false
            if let eventData = body["eventData"] as? String, let requestData = requestData {
                switch requestData {
                case .simple:
                    self.handleSendData(data: eventData)
                default:
                    break
                }
            }
        case "web_app_read_text_from_clipboard":
            if let json = json, let requestId = json["req_id"] as? String {
                let botId = self.requestData?.bot.id
                let isAttachMenu = self.fromMenu
                let isWhiteListedBot = self.isWhiteListedBot

                let _ = (context.engine.messages.attachMenuBots()
                |> take(1)
                |> deliverOnMainQueue).start(next: { [weak self] attachMenuBots in
                    guard let self else { return }
                    let currentTimestamp = CACurrentMediaTime()
                    var fillData = false

                    let attachMenuBot = attachMenuBots.first(where: { bot in
                        guard let botId = botId else { return false }
                        return bot.peer.id == botId && !bot.flags.contains(.notActivated)
                    })

                    if isAttachMenu || attachMenuBot != nil || isWhiteListedBot {
                        if let lastTouchTimestamp = self.lastTouchTimestamp, currentTimestamp < lastTouchTimestamp + 10.0 {
                            self.lastTouchTimestamp = nil
                            fillData = true
                        }
                    }

                    self.sendClipboardTextEvent(requestId: requestId, fillData: fillData)
                })
            }
        case "web_app_ready":
            delay(0.1, closure: { [weak self] in
                self?.webAppReady()
            })
        case "web_app_switch_inline_query":
            if let data = self.bot, let json = json, let query = json["query"] as? String {
                let address = data.addressName ?? ""
                let inputQuery = "@\(address)" + " " + query
                if let chatTypes = json["chat_types"] as? [String], !chatTypes.isEmpty {
                    AppActions.perform(.browserShareInlineQuery, context, (inputQuery, chatTypes, nil, {}))
                    self.needCloseConfirmation = false
                    self.close()
                } else {
                    self.needCloseConfirmation = false
                    self.close()
                    AppActions.perform(.browserShareInlineQuery, context, (inputQuery, nil, data.id, {}))
                }
            }
        case "web_app_setup_main_button":
            if let eventData = (body["eventData"] as? String)?.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: eventData, options: []) as? [String: Any], let isVisible = json["is_visible"] as? Bool {
                let text = json["text"] as? String
                let backgroundColorString = json["color"] as? String
                let backgroundColor = backgroundColorString.flatMap({ NSColor(hexString: $0) }) ?? theme.colors.accent
                let textColorString = json["text_color"] as? String
                let textColor = textColorString.flatMap({ NSColor(hexString: $0) }) ?? theme.colors.underSelectedColor
                let isLoading = json["is_progress_visible"] as? Bool
                let isShining = json["has_shine_effect"] as? Bool ?? false
                let state = WebpageModalState.ButtonState(priority: .main, text: text, backgroundColor: backgroundColor, textColor: textColor, isVisible: isVisible, isLoading: isLoading ?? false, isShining: isShining)
                self.updateState { current in
                    var current = current
                    current.main = state
                    return current
                }
            }
            self.updateSize()
        case "web_app_setup_secondary_button":
            if let eventData = (body["eventData"] as? String)?.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: eventData, options: []) as? [String: Any], let isVisible = json["is_visible"] as? Bool {
                let text = json["text"] as? String
                let backgroundColorString = json["color"] as? String
                let backgroundColor = backgroundColorString.flatMap({ NSColor(hexString: $0) }) ?? theme.colors.accent
                let textColorString = json["text_color"] as? String
                let textColor = textColorString.flatMap({ NSColor(hexString: $0) }) ?? theme.colors.underSelectedColor
                let isLoading = json["is_progress_visible"] as? Bool
                let isShining = json["has_shine_effect"] as? Bool ?? false
                let position = (json["position"] as? String).flatMap { WebpageModalState.ButtonState.Position(rawValue: $0) }
                let state = WebpageModalState.ButtonState(priority: .secondary, text: text, backgroundColor: backgroundColor, textColor: textColor, isVisible: isVisible, isLoading: isLoading ?? false, isShining: isShining, position: position)
                self.updateState { current in
                    var current = current
                    current.secondary = state
                    return current
                }
            }
            self.updateSize()
        case "web_app_request_viewport":
            self.updateSize()
        case "web_app_expand":
            break
        case "web_app_close":
            self.closeAnyway()
        case "web_app_open_scan_qr_popup":
            alert(for: window, info: L.webApp.qrIsNotSupported)
        case "web_app_setup_closing_behavior":
            if let json = json, let need_confirmation = json["need_confirmation"] as? Bool {
                self.needCloseConfirmation = need_confirmation
            } else {
                self.needCloseConfirmation = false
            }
        case "web_app_open_popup":
            if let json = json {
                self.showPopup(json, in: window)
            }
        case "web_app_open_link":
            if clickCount > 0 {
                if let eventData = (body["eventData"] as? String)?.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: eventData, options: []) as? [String: Any], let url = json["url"] as? String {
                    let tryInstantView = json["try_instant_view"] as? Bool ?? false
                    if tryInstantView && LockdownMode.effectiveRule(for: .links) == .allow {
                        let signal = showModalProgress(signal: AppActions.perform(.browserResolveInstantView, context, url) ?? .single(nil), for: window)
                        let _ = signal.start(next: { [weak self] webPage in
                            guard let strongSelf = self else { return }
                            if let webPage = webPage {
                                strongSelf.browser?.open(.instantView(url: url, webPage: webPage, anchor: nil))
                            } else {
                                AppActions.perform(.browserOpenLink, context, (url, strongSelf.window, false, {}))
                            }
                        })
                    } else {
                        AppActions.perform(.browserOpenLink, context, (url, self.window, false, {}))
                    }
                }
            }
            clickCount = 0
        case "web_app_open_tg_link":
            if let eventData = (body["eventData"] as? String)?.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: eventData, options: []) as? [String: Any], let path_full = json["path_full"] as? String {
                AppActions.perform(.browserOpenLink, context, (context.meUrlPrefix + "\(path_full.hasPrefix("/") ? String(path_full.dropFirst()) : path_full)", self.window, false, { [weak self] in
                    self?.closeAnyway()
                }))
            }
        case "web_app_setup_back_button":
            if let eventData = (body["eventData"] as? String)?.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: eventData, options: []) as? [String: Any], let isVisible = json["is_visible"] as? Bool {
                self.isBackButton = isVisible
            }
        case "web_app_setup_settings_button":
            if let eventData = (body["eventData"] as? String)?.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: eventData, options: []) as? [String: Any], let isVisible = json["is_visible"] as? Bool {
                self.hasSettings = isVisible
            }
        case "web_app_open_invoice":
            if let slug = json?["slug"] as? String {
                let origin = analyticsContext ?? Analytics.shared.unresolvedContext()
                invoiceAction.open(context: context, slug: slug, window: window, analyticsContext: origin, canPresent: { [weak self] in
                    self?.window === window
                }, completion: { [weak self] status in
                    let data: JSON = ["slug": slug, "status": status]
                    self?.sendEvent(name: "invoice_closed", data: data.string)
                })
            }
        case "web_app_set_background_color":
            if let json = json, let colorValue = json["color"] as? String, let color = NSColor(hexString: colorValue) {
                self._backgroundColor = color
            }
        case "web_app_set_header_color":
            if let json = json, let colorKey = json["color_key"] as? String, ["bg_color", "secondary_bg_color"].contains(colorKey) {
                self._headerColorKey = colorKey
                self._headerColor = nil
            } else if let json = json, let color = json["color"] as? String {
                self._headerColor = NSColor(hexString: color)
                self._headerColorKey = nil
            }
        case "web_app_set_bottom_bar_color":
            if let json = json, let colorValue = json["color"] as? String, let color = NSColor(hexString: colorValue) {
                self._bottomBarColor = color
            }
        case "web_app_request_write_access":
            self.requestWriteAccess()
        case "web_app_request_phone":
            self.shareAccountContact()
        case "web_app_invoke_custom_method":
            if let json = json, let requestId = json["req_id"] as? String, let method = json["method"] as? String, let params = json["params"] {
                var paramsString: String?
                if let string = params as? String {
                    paramsString = string
                } else if let data1 = try? JSONSerialization.data(withJSONObject: params, options: []), let convertedString = String(data: data1, encoding: .utf8) {
                    paramsString = convertedString
                }
                self.invokeCustomMethod(requestId: requestId, method: method, params: paramsString ?? "{}")
            }
        case "web_app_biometry_get_info":
            guard let biometryState else { return }
            self.sendBiometricInfo(biometryState: biometryState)
        case "web_app_biometry_request_access":
            guard let botPeer = requestData?.bot, var biometryState = self.biometryState else { return }
            var string: String
            if webAppBiometricTypeString(laContext) == "finger" {
                string = L.webApp.biometryConfirmTouchId(botPeer.displayTitle)
            } else {
                string = L.webApp.biometryConfirmFaceId(botPeer.displayTitle)
            }
            if let json = json, let reason = json["reason"] as? String {
                string += "\n\n" + reason
            }
            let accountId = context.peerId
            guard !biometryState.accessGranted, let operation = biometryOperation.begin() else {
                self.sendBiometricInfo(biometryState: biometryState)
                return
            }
            verifyAlert(for: window, information: string, ok: L.webApp.accessAllow, cancel: L.webApp.accessDeny, successHandler: { [weak self] _ in
                guard let self, self.biometryOperation.finish(operation), self.canSendSensitiveResponse else { return }
                FastSettings.allowBotAccessToBiometric(peerId: botPeer.id, accountId: accountId)
                biometryState.accessGranted = true
                biometryState.accessRequested = true
                self.sendBiometricInfo(biometryState: biometryState)
            }, cancelHandler: { [weak self] in
                guard let self, self.biometryOperation.finish(operation), self.canSendSensitiveResponse else { return }
                biometryState.accessGranted = false
                biometryState.accessRequested = true
                self.sendBiometricInfo(biometryState: biometryState)
            })
        case "web_app_biometry_update_token":
            guard let botPeer = requestData?.bot, let token = json?["token"] as? String else { return }
            guard biometryState?.accessGranted == true, let operation = biometryOperation.begin() else {
                sendEvent(name: "biometry_token_updated", data: "{status: \"failed\"}")
                return
            }
            let accountId = context.peerId.toInt64()
            let botId = botPeer.id.toInt64()
            let store = biometryTokenStore
            let biometryOperation = self.biometryOperation
            DispatchQueue.global().async { [weak self] in
                let result = Result { try store.set(token.isEmpty ? nil : Data(token.utf8), accountId: accountId, botId: botId, accessGranted: true, isCurrent: { biometryOperation.isCurrent(operation) }) }
                DispatchQueue.main.async {
                    guard let self, self.biometryOperation.finish(operation), self.canSendSensitiveResponse, var state = self.biometryState, state.accessGranted else { return }
                    let succeeded: Bool
                    if case .success = result { succeeded = true } else { succeeded = false }
                    if succeeded { state.opaqueToken = token.isEmpty ? nil : .init(publicKey: Data(), data: Data()) }
                    let status = succeeded ? (token.isEmpty ? "removed" : "updated") : "failed"
                    self.sendEvent(name: "biometry_token_updated", data: "{status: \"\(status)\"}")
                    self.sendBiometricInfo(biometryState: state)
                }
            }
        case "web_app_biometry_request_auth":
            guard let botPeer = requestData?.bot, biometryState?.accessGranted == true, let operation = biometryOperation.begin() else {
                sendEvent(name: "biometry_auth_requested", data: "{status: \"failed\"}")
                return
            }
            authenticateBiometricToken(bot: botPeer, operation: operation)
        case "web_app_share_to_story":
            if let json = json, let mediaUrl = json["media_url"] as? String {
                let text = json["text"] as? String
                enum FetchResult {
                    case result(Data, Bool)
                    case progress(Float)
                }
                let _ = (showModalProgress(signal: fetchHttpResource(url: mediaUrl), for: window)
                |> map(Optional.init)
                |> `catch` { _ in
                    .single(nil)
                }
                |> mapToSignal { value -> Signal<FetchResult, NoError> in
                    if case let .dataPart(_, data, _, complete) = value, complete {
                        return .single(data) |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { data in
                            let encoded = isolatedCGImage(data: data).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
                            return .result(encoded ?? data, encoded != nil)
                        }
                    } else if case let .progressUpdated(progress) = value {
                        return .single(.progress(progress))
                    } else {
                        return .complete()
                    }
                }
                |> deliverOnMainQueue).start(next: { [weak self] next in
                    guard let self else { return }
                    switch next {
                    case let .result(data, isImage):
                        var source: String?
                        if isImage {
                            let tempFile = TempBox.shared.tempFile(fileName: "image.png")
                            if (try? data.write(to: URL(fileURLWithPath: tempFile.path), options: .atomic)) != nil {
                                source = tempFile.path
                            }
                        } else {
                            let tempFile = TempBox.shared.tempFile(fileName: "image.mp4")
                            if (try? data.write(to: URL(fileURLWithPath: tempFile.path), options: .atomic)) != nil {
                                source = tempFile.path
                            }
                        }
                        if let source, let botPeer = self.bot, let window = self.window {
                            AppActions.perform(.browserUploadStory, context, (source, botPeer, text, window))
                        }
                    default:
                        break
                    }
                })
            }
        case "web_app_set_emoji_status":
            setEmojiStatus(json)
        case "web_app_request_emoji_status_access":
            requestEmojiStatusAccess()
        case "web_app_request_file_download":
            if let json = json, let url = json["url"] as? String, let fileName = json["file_name"] as? String, let bot = bot {
                if LockdownMode.effectiveRule(for: .riskyFiles) != .allow {
                    downloadFile(url: url, fileName: fileName, fileSize: "", bot: bot, window: window)
                } else if #available(macOS 10.15, *) {
                    let _ = (FileDownload.getFileSize(url: url)
                    |> deliverOnMainQueue).start(next: { [weak self] fileSize in
                        guard let self else { return }
                        var fileSizeString = ""
                        if let fileSize {
                            fileSizeString = " (\(fileSize.prettyNumber))"
                        }
                        self.downloadFile(url: url, fileName: fileName, fileSize: fileSizeString, bot: bot, window: window)
                    })
                }
            }
        case "web_app_send_prepared_message":
            if let id = json?["id"] as? String, let bot {
                let origin = analyticsContext ?? Analytics.shared.unresolvedContext()
                preparedShareAction.open(context: context, bot: bot, id: id, window: window, analyticsContext: origin, canPresent: { [weak self] in
                    self?.window === window
                }, completion: { [weak self] success in
                    self?.sendEvent(name: success ? "prepared_message_sent" : "prepared_message_failed", data: nil)
                })
            }
        case "web_app_request_fullscreen":
            if !window.isFullScreen {
                window.toggleFullScreen(nil)
            }
        case "web_app_exit_fullscreen":
            if window.isFullScreen {
                window.toggleFullScreen(nil)
            }
        case "web_app_request_safe_area", "web_app_request_content_safe_area":
            updateSafeInsets()
        case "web_app_request_location":
            self.requestLocation()
        case "web_app_check_location":
            self.checkLocation()
        case "web_app_open_location_settings":
            self.openLocationSettings()
        case "web_app_device_storage_save_key":
            if let json, let requestId = json["req_id"] as? String, let botId = bot?.id {
                if let key = json["key"] as? String {
                    let value = json["value"]
                    var effectiveValue: String?
                    if let stringValue = value as? String {
                        effectiveValue = stringValue
                    } else if value is NSNull {
                        effectiveValue = nil
                    } else {
                        let data: JSON = ["req_id": requestId, "error": "VALUE_INVALID"]
                        self.sendEvent(name: "device_storage_failed", data: data.string)
                        return
                    }
                    let _ = (self.context.engine.peers.setBotStorageValue(peerId: botId, key: key, value: effectiveValue)
                    |> deliverOnMainQueue).start(error: { [weak self] error in
                        var errorValue = "UNKNOWN_ERROR"
                        if case .quotaExceeded = error {
                            errorValue = "QUOTA_EXCEEDED"
                        }
                        let data: JSON = ["req_id": requestId, "error": errorValue]
                        self?.sendEvent(name: "device_storage_failed", data: data.string)
                    }, completed: { [weak self] in
                        let data: JSON = ["req_id": requestId]
                        self?.sendEvent(name: "device_storage_key_saved", data: data.string)
                    })
                } else {
                    let data: JSON = ["req_id": requestId, "error": "KEY_INVALID"]
                    self.sendEvent(name: "device_storage_failed", data: data.string)
                }
            }
        case "web_app_device_storage_get_key":
            if let json, let requestId = json["req_id"] as? String, let botId = bot?.id {
                if let key = json["key"] as? String {
                    let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BotStorageValue(id: botId, key: key))
                    |> deliverOnMainQueue).start(next: { [weak self] value in
                        let data: JSON = ["req_id": requestId, "value": value ?? NSNull()]
                        self?.sendEvent(name: "device_storage_key_received", data: data.string)
                    })
                } else {
                    let data: JSON = ["req_id": requestId, "error": "KEY_INVALID"]
                    self.sendEvent(name: "device_storage_failed", data: data.string)
                }
            }
        case "web_app_device_storage_clear":
            if let json, let requestId = json["req_id"] as? String, let botId = bot?.id {
                let _ = (self.context.engine.peers.clearBotStorage(peerId: botId)
                |> deliverOnMainQueue).start(completed: { [weak self] in
                    let data: JSON = ["req_id": requestId]
                    self?.sendEvent(name: "device_storage_cleared", data: data.string)
                })
            }
        case "web_app_secure_storage_save_key":
            if let json, let requestId = json["req_id"] as? String, let botId = bot?.id {
                if let key = json["key"] as? String {
                    let value = json["value"]
                    var effectiveValue: String?
                    if let stringValue = value as? String {
                        effectiveValue = stringValue
                    } else if value is NSNull {
                        effectiveValue = nil
                    } else {
                        let data: JSON = ["req_id": requestId, "error": "VALUE_INVALID"]
                        self.sendEvent(name: "secure_storage_failed", data: data.string)
                        return
                    }
                    let _ = (WebAppSecureStorage.setValue(context: self.context, botId: botId, key: key, value: effectiveValue)
                    |> deliverOnMainQueue).start(error: { [weak self] error in
                        var errorValue = "UNKNOWN_ERROR"
                        if case .quotaExceeded = error {
                            errorValue = "QUOTA_EXCEEDED"
                        } else if case .keyInvalid = error {
                            errorValue = "KEY_INVALID"
                        } else if case .valueInvalid = error {
                            errorValue = "VALUE_INVALID"
                        }
                        let data: JSON = ["req_id": requestId, "error": errorValue]
                        self?.sendEvent(name: "secure_storage_failed", data: data.string)
                    }, completed: { [weak self] in
                        let data: JSON = ["req_id": requestId]
                        self?.sendEvent(name: "secure_storage_key_saved", data: data.string)
                    })
                } else {
                    let data: JSON = ["req_id": requestId, "error": "KEY_INVALID"]
                    self.sendEvent(name: "secure_storage_failed", data: data.string)
                }
            }
        case "web_app_secure_storage_get_key":
            if let json, let requestId = json["req_id"] as? String, let botId = bot?.id {
                if let key = json["key"] as? String {
                    let _ = (WebAppSecureStorage.getValue(context: self.context, botId: botId, key: key)
                    |> deliverOnMainQueue).start(next: { [weak self] value in
                        let data: JSON = ["req_id": requestId, "value": value ?? NSNull()]
                        self?.sendEvent(name: "secure_storage_key_received", data: data.string)
                    }, error: { [weak self] error in
                        if case .canRestore = error {
                            let data: JSON = ["req_id": requestId, "value": NSNull(), "canRestore": true]
                            self?.sendEvent(name: "secure_storage_key_received", data: data.string)
                        } else {
                            let data: JSON = ["req_id": requestId, "error": "UNKNOWN_ERROR"]
                            self?.sendEvent(name: "secure_storage_failed", data: data.string)
                        }
                    })
                } else {
                    let data: JSON = ["req_id": requestId, "error": "KEY_INVALID"]
                    self.sendEvent(name: "secure_storage_failed", data: data.string)
                }
            }
        case "web_app_secure_storage_restore_key":
            if let json, let requestId = json["req_id"] as? String, let botId = bot?.id, let key = json["key"] as? String {
                let _ = (WebAppSecureStorage.checkRestoreAvailability(context: self.context, botId: botId, key: key)
                |> deliverOnMainQueue).start(next: { [weak self] storedKeys in
                    guard let self else { return }
                    guard !storedKeys.isEmpty else {
                        let data: JSON = ["req_id": requestId, "error": "RESTORE_UNAVAILABLE"]
                        self.sendEvent(name: "secure_storage_failed", data: data.string)
                        return
                    }
                    self.openSecureBotStorageTransfer(requestId: requestId, key: key, storedKeys: storedKeys)
                }, error: { [weak self] error in
                    var errorValue = "UNKNOWN_ERROR"
                    if case .storageNotEmpty = error {
                        errorValue = "STORAGE_NOT_EMPTY"
                    }
                    let data: JSON = ["req_id": requestId, "error": errorValue]
                    self?.sendEvent(name: "secure_storage_failed", data: data.string)
                })
            }
        case "web_app_request_theme":
            self.sendThemeChangedEvent()
        case "web_app_secure_storage_clear":
            if let json, let requestId = json["req_id"] as? String, let botId = bot?.id {
                let _ = (WebAppSecureStorage.clearStorage(context: self.context, botId: botId)
                |> deliverOnMainQueue).start(error: { [weak self] _ in
                    let data: JSON = ["req_id": requestId, "error": "UNKNOWN_ERROR"]
                    self?.sendEvent(name: "secure_storage_failed", data: data.string)
                }, completed: { [weak self] in
                    let data: JSON = ["req_id": requestId]
                    self?.sendEvent(name: "secure_storage_cleared", data: data.string)
                })
            }
        case "web_app_verify_age":
            let verify_age_bot = context.appConfiguration.getStringValue("verify_age_bot_username", orElse: "")
            if let json, let passed = json["passed"] as? Bool, let age = json["age"] as? Double, bot?.addressName == verify_age_bot {
                let passed = passed && context.appConfiguration.getGeneralValue("verify_age_min", orElse: 18) <= Int32(age)
                let header = passed ? L.verifyAge.alertPassedHeader : L.verifyAge.alertFailedHeader
                let info = passed ? L.verifyAge.alertPassedInfo : L.verifyAge.alertFailedInfo
                showModalText(for: context.window, text: info, title: header)
                _ = updateRemoteContentSettingsConfiguration(postbox: context.account.postbox, network: context.account.network, sensitiveContentEnabled: true).start()
                context.contentConfig.sensitiveContentEnabled = true
                NotificationCenter.default.post(name: NSNotification.Name("external_age_verify"), object: nil)
                FastSettings.lastAgeVerification = Date().timeIntervalSince1970
            }
        case "web_app_request_chat":
            if let json, let requestId = json["req_id"] as? String, let bot = self.bot {
                let botPeerId = bot.id
                _ = (context.engine.peers.getRequestedWebViewButton(botId: botPeerId, requestId: requestId)
                |> deliverOnMainQueue).start(next: { [weak self] button in
                    guard let self else { return }
                    if case let .requestPeer(peerType, buttonId, maxQuantity) = button.action {
                        AppActions.perform(.browserSelectPeerForWebView, context, (peerType, botPeerId, requestId, buttonId, maxQuantity, self.window ?? context.window, { [weak self] success in
                            let data: JSON = ["req_id": requestId]
                            self?.sendEvent(name: success ? "requested_chat_sent" : "requested_chat_failed", data: data.string)
                        }))
                    } else {
                        let data: JSON = ["req_id": requestId]
                        self.sendEvent(name: "requested_chat_failed", data: data.string)
                    }
                }, error: { [weak self] _ in
                    let data: JSON = ["req_id": requestId]
                    self?.sendEvent(name: "requested_chat_failed", data: data.string)
                })
            }
        default:
            break
        }
    }

    private func sendClipboardTextEvent(requestId: String, fillData: Bool) {
        var dict: [String: Any] = ["req_id": requestId]
        if fillData {
            dict["data"] = NSPasteboard.general.string(forType: .string) ?? ""
        }
        sendEvent(name: "clipboard_text_received", data: JSON(dictionary: dict)?.string)
    }

    private func openSecureBotStorageTransfer(requestId: String, key: String, storedKeys: [WebAppSecureStorage.ExistingKey]) {
        guard let window = self.window, let bot = bot else {
            return
        }
        let botId = bot.id
        let completion: (String?) -> Void = { [weak self] uuid in
            guard let self, self.canSendSensitiveResponse else { return }
            guard let uuid else {
                let data: JSON = ["req_id": requestId, "error": "RESTORE_CANCELLED"]
                self.sendEvent(name: "secure_storage_failed", data: data.string)
                return
            }
            let _ = (WebAppSecureStorage.transferAllValues(context: self.context, fromUuid: uuid, botId: botId)
            |> deliverOnMainQueue).start(error: { [weak self] _ in
                let data: JSON = ["req_id": requestId, "error": "UNKNOWN_ERROR"]
                self?.sendEvent(name: "secure_storage_failed", data: data.string)
            }, completed: { [weak self] in
                guard let self else { return }
                let _ = (WebAppSecureStorage.getValue(context: self.context, botId: botId, key: key)
                |> deliverOnMainQueue).start(next: { [weak self] value in
                    let data: JSON = ["req_id": requestId, "value": value ?? NSNull()]
                    self?.sendEvent(name: "secure_storage_key_restored", data: data.string)
                    showModalText(for: window, text: L.webApp.transferDataTransfered)
                }, error: { [weak self] _ in
                    let data: JSON = ["req_id": requestId, "error": "UNKNOWN_ERROR"]
                    self?.sendEvent(name: "secure_storage_failed", data: data.string)
                })
            })
        }
        if let controller = LoomScreens.modal("webapp.transferdata", context: context, native: [
            "peer": EnginePeer(bot),
            "storedKeys": storedKeys,
            "completion": completion,
        ]) {
            showModal(with: controller, for: window)
        }
    }

    private func sendThemeChangedEvent() {
        let themeParams = generateWebAppThemeParams(theme)
        var themeParamsString = "{theme_params: {"
        for (key, value) in themeParams {
            if let value = value as? Int32 {
                let color = NSColor(rgb: UInt32(bitPattern: value))
                if themeParamsString.count > 16 {
                    themeParamsString.append(", ")
                }
                themeParamsString.append("\"\(key)\": \"\(color.hexString)\"")
            }
        }
        themeParamsString.append("}}")
        self.sendEvent(name: "theme_changed", data: themeParamsString)
    }

    private func setEmojiStatus(_ data: [String: Any]?) {
        guard acceptsLocationRequests, !emojiStatusAction.isPending, let timestamp = lastTouchTimestamp else {
            return
        }
        let elapsed = CACurrentMediaTime() - timestamp
        guard elapsed >= 0 && elapsed <= 10 else { return }
        let parameters: BrowserEmojiStatusAction.Parameters
        switch BrowserEmojiStatusAction.parse(data, timestamp: context.timestamp) {
        case let .success(value):
            parameters = value
        case let .failure(error):
            self.sendEvent(name: "emoji_status_failed", data: JSON(dictionary: ["error": error.rawValue])?.string)
            return
        }
        guard let bot = self.bot, let window = self.window else {
            self.sendEvent(name: "emoji_status_failed", data: JSON(dictionary: ["error": "UNKNOWN_ERROR"])?.string)
            return
        }
        let botId = bot.id
        emojiStatusAction.open(context: context, bot: bot, parameters: parameters, window: window, canPresent: { [weak self, weak window] in
            guard let self, let window else { return false }
            return self.acceptsLocationRequests && self.bot?.id == botId && self.window === window
        }, completion: { [weak self] error in
            if let error {
                self?.sendEvent(name: "emoji_status_failed", data: JSON(dictionary: ["error": error.rawValue])?.string)
            } else {
                self?.sendEvent(name: "emoji_status_set", data: nil)
            }
        })
    }

    private func requestEmojiStatusAccess() {
        guard acceptsLocationRequests, let timestamp = lastTouchTimestamp else {
            return
        }
        let elapsed = CACurrentMediaTime() - timestamp
        guard elapsed >= 0 && elapsed <= 10 else { return }
        guard let bot = self.bot, let window = self.window else {
            self.sendEvent(name: "emoji_status_access_requested", data: JSON(dictionary: ["status": "cancelled"])?.string)
            return
        }
        let botId = bot.id
        emojiPermissionAction.open(context: context, bot: bot, window: window, canPresent: { [weak self, weak window] in
            guard let self, let window else { return false }
            return self.acceptsLocationRequests && self.bot?.id == botId && self.window === window
        }, completion: { [weak self] status in
            self?.sendEvent(name: "emoji_status_access_requested", data: JSON(dictionary: ["status": status])?.string)
        })
    }

    private func openLocationSettings() {
        guard acceptsLocationRequests, let botId = self.bot?.id, let timestamp = lastTouchTimestamp else {
            return
        }
        let elapsed = CACurrentMediaTime() - timestamp
        guard elapsed >= 0 && elapsed <= 10 else { return }
        lastTouchTimestamp = nil
        AppActions.perform(.browserOpenPeerInfo, context, botId)
        context.window.makeKeyAndOrderFront(nil)
    }

    private func checkLocation() {
        guard acceptsLocationRequests, let botId = self.bot?.id else { return }
        locationAction.check(context: context, botId: botId, canPresent: { [weak self] in
            self?.acceptsLocationRequests == true && self?.bot?.id == botId
        }, completion: { [weak self] data in
            self?.sendEvent(name: "location_checked", data: JSON(dictionary: data)?.string)
        })
    }

    private func requestLocation() {
        guard acceptsLocationRequests else { return }
        guard let bot = self.bot, let window = self.window else {
            self.sendEvent(name: "location_requested", data: JSON(dictionary: ["available": false])?.string)
            return
        }
        let botId = bot.id
        locationAction.open(context: context, bot: bot, window: window, canPresent: { [weak self, weak window] in
            guard let self, let window else { return false }
            return self.acceptsLocationRequests && self.bot?.id == botId && self.window === window
        }, completion: { [weak self, weak window] data, error in
            guard let self, let window else { return }
            if let error {
                let text: String
                switch error {
                case .denied, .restricted:
                    text = L.webApp.locationPermissionDeniedError
                case .wifiRequired:
                    text = L.webApp.locationPermissionWifiError
                default:
                    text = L.webApp.locationPermissionDisabledError
                }
                showModalText(for: window, text: text)
            }
            self.sendEvent(name: "location_requested", data: JSON(dictionary: data)?.string)
        })
    }

    private func downloadFile(url: String, fileName: String, fileSize: String, bot: Peer, window: Window) {
        var title: String?
        let photoExtensions = [".jpg", ".png", ".gif", ".tiff"]
        let videoExtensions = [".mp4", ".mov"]
        var downloadedText: String = L.webapp.documentDownloadImage
        let lowercasedFilename = fileName.lowercased()
        for ext in photoExtensions {
            if lowercasedFilename.hasSuffix(ext) {
                title = L.webapp.documentDownloadPhotoTitle
                downloadedText = L.webapp.documentDownloadImage
                break
            }
        }
        if title == nil {
            for ext in videoExtensions {
                if lowercasedFilename.hasSuffix(ext) {
                    title = L.webapp.documentDownloadVideoTitle
                    downloadedText = L.webapp.documentDownloadVideo
                    break
                }
            }
        }
        if title == nil {
            title = L.webapp.documentDownload
        }
        let context = self.context
        let performDownload = { [weak self, window] in
            guard let self else { return }
            guard LockdownMode.effectiveRule(for: .riskyFiles) != .never, LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else {
                self.sendEvent(name: "file_download_requested", data: "{status: \"cancelled\"}")
                showModalText(for: window, text: L.lockdown.blockedFileDownloads)
                return
            }
            self.sendEvent(name: "file_download_requested", data: "{status: \"downloading\"}")
            enum FetchResult {
                case result(Data)
                case progress(Float)
            }
            let signal = (showModalProgress(signal: fetchHttpResource(url: url), for: window)
            |> map(Optional.init)
            |> `catch` { _ in
                .single(nil)
            }
            |> mapToSignal { value -> Signal<FetchResult, NoError> in
                if case let .dataPart(_, data, _, complete) = value, complete {
                    return .single(.result(data))
                } else if case let .progressUpdated(progress) = value {
                    return .single(.progress(progress))
                } else {
                    return .complete()
                }
            })
            _ = signal.startStandalone(next: { [weak self, weak window] result in
                guard self != nil, let window = window else { return }
                switch result {
                case let .result(data):
                    let tempFile = TempBox.shared.tempFile(fileName: fileName)
                    let url = URL(fileURLWithPath: tempFile.path)
                    let rule = LockdownMode.effectiveRule(for: .riskyFiles)
                    if rule == .never || LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
                        TempBox.shared.dispose(tempFile)
                        self?.sendEvent(name: "file_download_requested", data: "{status: \"cancelled\"}")
                        showModalText(for: window, text: L.lockdown.blockedFileDownloads)
                        return
                    }
                    if rule == .ask {
                        do {
                            try data.write(to: url, options: .atomic)
                            BrowserHooks.shared.markFileQuarantine(tempFile.path)
                            showModalText(for: window, text: L.webpage.modalControllerDownloadedToTemporaryFolder, button: L.webpage.modalControllerShowInFinder, callback: { _ in
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            })
                        } catch {
                            TempBox.shared.dispose(tempFile)
                            showModalText(for: window, text: L.unscoped.unknownError)
                        }
                        return
                    }
                    try? data.write(to: url, options: .atomic)
                    BrowserHooks.shared.saveFilePanel(tempFile.path, fileName, window, { [weak window] path in
                        if let window {
                            let attributedText = parseMarkdownIntoAttributedString(downloadedText, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .bold(15), textColor: .white), bold: MarkdownAttributeSet(font: .bold(15), textColor: .white), link: MarkdownAttributeSet(font: .bold(15), textColor: .link), linkAttribute: { contents in
                                (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink(contents, { _ in }))
                            }))
                            AppActions.perform(.browserShowSavedToDownloads, context, (window, attributedText, {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            }))
                        }
                    })
                default:
                    break
                }
            })
        }
        let cancelDownload: () -> Void = { [weak self] in
            self?.sendEvent(name: "file_download_requested", data: "{status: \"cancelled\"}")
        }
        switch LockdownMode.effectiveRule(for: .riskyFiles) {
        case .never:
            cancelDownload()
            showModalText(for: window, text: L.lockdown.blockedFileDownloads)
        case .ask:
            let information = L.webpage.modalControllerDownloadFileInfo(bot.displayTitle, fileName)
            confirmLockdownAction(for: window, title: L.webpage.modalControllerDownloadFileFromMiniAppTitle, information: information, action: L.webpage.modalControllerDownload, useLoomCaption: true) { confirmed in
                if confirmed {
                    performDownload()
                } else {
                    cancelDownload()
                }
            }
        case .allow:
            let information = webAppAlertInformation { values in
                L.webapp.documentDownloadInfo(values.insert(bot.displayTitle), "**" + values.insert(fileName) + "**" + values.insert(fileSize))
            }
            verifyAlert(for: window, header: title!, information: nil, ok: L.webapp.documentDownloadOK, successHandler: { _ in
                performDownload()
            }, cancelHandler: cancelDownload, attributedInfo: information)
        }
    }

    private func requestWriteAccess() {
        guard let data = self.requestData, let window = self.window else { return }
        let context = self.context
        let sendEvent: (Bool) -> Void = { [weak self] success in
            let paramsString = success ? "{status: \"allowed\"}" : "{status: \"cancelled\"}"
            self?.sendEvent(name: "write_access_requested", data: paramsString)
        }
        let _ = showModalProgress(signal: self.context.engine.messages.canBotSendMessages(botId: data.bot.id), for: window).start(next: { [weak self] result in
            if result {
                sendEvent(true)
            } else if let window = self?.window {
                let information = webAppAlertInformation { values in
                    L.webapp.allowMessagesText(values.insert(data.bot.displayTitle))
                }
                verifyAlert_button(for: window, header: L.webapp.allowMessagesTitle, information: nil, ok: L.webapp.allowMessagesOK, successHandler: { _ in
                    let _ = showModalProgress(signal: context.engine.messages.allowBotSendMessages(botId: data.bot.id), for: window).start(completed: {
                        sendEvent(true)
                    })
                }, cancelHandler: {
                    sendEvent(false)
                }, attributedInfo: information)
            }
        })
    }

    private func shareAccountContact() {
        guard let botPeer = self.bot else { return }
        let context = self.context
        let sendEvent: (Bool) -> Void = { [weak self] success in
            let paramsString = success ? "{status: \"sent\"}" : "{status: \"cancelled\"}"
            self?.sendEvent(name: "phone_requested", data: paramsString)
        }
        let isBlocked = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.IsBlocked(id: botPeer.id))
        |> deliverOnMainQueue
        |> map { $0.knownValue ?? false }
        |> take(1)
        _ = isBlocked.start(next: { [weak self] isBlocked in
            let text = webAppAlertInformation { values in
                if isBlocked {
                    return L.conversation.shareBotContactConfirmationUnblock(values.insert(botPeer.displayTitle))
                } else {
                    return L.conversation.shareBotContactConfirmation(values.insert(botPeer.displayTitle))
                }
            }
            if let window = self?.window {
                verifyAlert_button(for: window, header: L.conversation.shareBotContactConfirmationTitle, information: nil, ok: L.conversation.shareBotContactConfirmationOK, successHandler: { _ in
                    let _ = (context.account.postbox.loadedPeerWithId(context.peerId) |> deliverOnMainQueue).start(next: { peer in
                        if let peer = peer as? TelegramUser, let phone = peer.phone, !phone.isEmpty {
                            let sendMessageSignal = enqueueMessages(account: context.account, peerId: botPeer.id, messages: [
                                .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: TelegramMediaContact(firstName: peer.firstName ?? "", lastName: peer.lastName ?? "", phoneNumber: phone, peerId: peer.id, vCardData: nil)), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                            ])
                            |> mapToSignal { messageIds -> Signal<Bool, NoError> in
                                if let maybeMessageId = messageIds.first, let messageId = maybeMessageId {
                                    return context.account.pendingMessageManager.pendingMessageStatus(messageId)
                                    |> mapToSignal { status, _ -> Signal<Bool, NoError> in
                                        status != nil ? .never() : .single(true)
                                    }
                                    |> take(1)
                                } else {
                                    return .single(true)
                                }
                            }
                            let invoke: () -> Void = {
                                let _ = (sendMessageSignal |> deliverOnMainQueue).start(next: { _ in
                                    sendEvent(true)
                                })
                            }
                            if isBlocked {
                                _ = (context.blockedPeersContext.remove(peerId: botPeer.id) |> deliverOnMainQueue).start(completed: invoke)
                            } else {
                                invoke()
                            }
                        }
                    })
                }, cancelHandler: {
                    sendEvent(false)
                }, attributedInfo: text)
            }
        })
    }

    private var canSendSensitiveResponse: Bool {
        window != nil && WebAppBridgeSecurity.permitsResponse(event: "biometry_auth_requested", sameOrigin: true, trustedOrigins: trustedOrigins, currentOrigin: webView?.url.flatMap { webAppOrigin(url: $0) })
    }

    private func authenticateBiometricToken(bot: Peer, operation: UInt64, importLegacy: Bool = false) {
        let store = biometryTokenStore
        let accountId = context.peerId.toInt64()
        let botId = bot.id.toInt64()
        let biometryOperation = self.biometryOperation
        let reason = L.webpage.modalControllerAccessMiniAppToken(bot.displayTitle)
        DispatchQueue.global().async { [weak self] in
            let result: Result<Data?, Swift.Error> = Result {
                let authentication = LAContext()
                authentication.localizedReason = reason
                if importLegacy {
                    return try store.importLegacy(accountId: accountId, botId: botId, reason: reason, accessGranted: true, userConfirmed: true, isCurrent: { biometryOperation.isCurrent(operation) })
                }
                return try store.read(accountId: accountId, botId: botId, accessGranted: true, authentication: authentication)
            }
            DispatchQueue.main.async {
                guard let self, self.biometryOperation.isCurrent(operation) else { return }
                guard self.canSendSensitiveResponse, var state = self.biometryState, state.accessGranted else {
                    _ = self.biometryOperation.finish(operation)
                    return
                }
                if case .success(nil) = result, !importLegacy, store.saved(accountId: accountId, botId: botId).legacyPending, let window = self.window {
                    var accountName = self.context.myPeer?.displayTitle ?? String(accountId)
                    if let phone = (self.context.myPeer as? TelegramUser)?.phone, !phone.isEmpty {
                        accountName += " (+\(phone))"
                    }
                    let information = L.webpage.modalControllerImportTokenInformation(bot.displayTitle, accountName)
                    verifyAlert(for: window, header: L.webpage.modalControllerImportExistingMiniAppToken, information: information, ok: L.webpage.modalControllerImportToken, successHandler: { [weak self] _ in
                        guard let self else { return }
                        guard self.biometryOperation.isCurrent(operation), self.canSendSensitiveResponse, self.biometryState?.accessGranted == true else {
                            _ = self.biometryOperation.finish(operation)
                            return
                        }
                        self.authenticateBiometricToken(bot: bot, operation: operation, importLegacy: true)
                    }, cancelHandler: { [weak self] in
                        guard let self, self.biometryOperation.finish(operation) else { return }
                        self.sendEvent(name: "biometry_auth_requested", data: "{status: \"failed\"}")
                    })
                    return
                }
                guard self.biometryOperation.finish(operation) else { return }
                let data: JSON
                if case let .success(value?) = result, let token = String(data: value, encoding: .utf8) {
                    data = ["status": "authorized", "token": token]
                    state.opaqueToken = .init(publicKey: Data(), data: Data())
                } else {
                    data = ["status": "failed"]
                }
                self.sendEvent(name: "biometry_auth_requested", data: data.string)
                self.sendBiometricInfo(biometryState: state)
            }
        }
    }

    private func sendBiometricInfo(biometryState: TelegramBotBiometricsState) {
        let type: String = webAppBiometricTypeString(laContext)
        let error: NSErrorPointer = .none
        let available = laContext.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: error)
        let access_requested = biometryState.accessRequested
        let access_granted = biometryState.accessGranted
        let token_saved = requestData.map { request in
            biometryTokenStore.tokenSaved(accountId: context.peerId.toInt64(), botId: request.bot.id.toInt64(), legacyOwner: biometryState.opaqueToken != nil)
        } ?? false
        if self.biometryState != biometryState, let bot = requestData?.bot {
            context.engine.peers.updateBotBiometricsState(peerId: bot.id, update: { _ in biometryState })
        }
        self.biometryState = biometryState
        if let uuid = FastSettings.defaultUUID()?.uuidString {
            let paramsString: String = "{available: \"\(available)\", type:\"\(type)\", access_requested:\(access_requested), access_granted:\(access_granted), token_saved:\(token_saved), device_id:\"\(uuid)\"}"
            self.sendEvent(name: "biometry_info_received", data: paramsString)
        }
    }

    private func invokeCustomMethod(requestId: String, method: String, params: String) {
        guard let peerId = self.bot?.id else { return }
        let _ = (self.context.engine.messages.invokeBotCustomMethod(botId: peerId, method: method, params: params)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            var payload: [String: Any] = ["req_id": requestId]
            if let data = result.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                payload["result"] = json
            } else {
                payload["result"] = [:]
            }
            guard let jsonData = try? JSONSerialization.data(withJSONObject: payload), let jsonDataString = String(data: jsonData, encoding: .utf8) else {
                return
            }
            self.sendEvent(name: "custom_method_invoked", data: jsonDataString)
        })
    }

    private func webAppReady() {
        inProgress = false
        sendThemeChangedEvent()
        publishViewState()
    }

    private func updateSafeInsets() {
        let isFullscreen = window?.isFullScreen ?? false
        let contentInsetsData = "{top:\(isFullscreen ? 60 : 0), bottom:0.0, left:0.0, right:0.0}"
        sendEvent(name: "safe_area_changed", data: contentInsetsData)
    }

    private func updateSize() {
        sendEvent(name: "viewport_changed", data: nil)
    }

    private func showPopup(_ json: [String: Any], in window: Window) {
        var entries: [Value] = []
        var widest: CGFloat = 0
        let buttons = json["buttons"] as? [[String: Any]] ?? []
        for button in buttons {
            let kind = (button["type"] as? String) ?? "default"
            var fields: [String: Value] = ["type": .string(kind)]
            let title: String
            switch kind {
            case "default", "destructive":
                title = button["text"] as? String ?? ""
                fields["title"] = .string(title)
            case "ok":
                title = L.alert.ok
            case "close":
                title = L.navigation.close
            case "cancel":
                title = L.alert.cancel
            default:
                continue
            }
            widest = max(widest, ceil((title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width))
            if let id = button["id"] as? String {
                fields["id"] = .string(id)
            }
            entries.append(.record(fields))
            if entries.count == 3 {
                break
            }
        }
        guard !entries.isEmpty else {
            return
        }
        let halfWidth = floor((280 - 50) / 2)
        let stacked = entries.count > 2 || (entries.count == 2 && widest + 40 > halfWidth)
        let result = WebpagePopupResult { [weak self] id in
            self?.popupDidClose(id)
        }
        let controller = LoomScreens.modal("webapp.popup", context: context, state: [
            "title": .string((json["title"] as? String) ?? appName),
            "popup": .record([
                "message": .string((json["message"] as? String) ?? ""),
                "stacked": .bool(stacked),
                "secondColor": .string(loomHexColor(theme.colors.darkGrayText)),
                "buttons": .list(entries),
            ]),
        ], onResult: { value in
            if case let .record(fields) = value {
                result.complete(fields["id"]?.asString)
            }
        }, onClose: {
            result.complete(nil)
        })
        if let controller {
            showModal(with: controller, for: window)
        }
    }

    private func popupDidClose(_ id: String?) {
        if let id {
            let data: JSON = ["button_id": id]
            sendEvent(name: "popup_closed", data: data.string)
        } else {
            sendEvent(name: "popup_closed", data: "{}")
        }
    }

    func sendEvent(name: String, data: String?) {
        if !Thread.isMainThread {
            Queue.mainQueue().async { [weak self] in
                self?.sendEvent(name: name, data: data)
            }
            return
        }
        let currentOrigin = webView?.url.flatMap { webAppOrigin(url: $0) }
        guard WebAppBridgeSecurity.permitsResponse(event: name, sameOrigin: requestData?.sameOrigin == true, trustedOrigins: trustedOrigins, currentOrigin: currentOrigin),
              let script = WebAppBridgeSecurity.responseScript(event: name, data: data, sameOrigin: requestData?.sameOrigin == true, origin: currentOrigin) else { return }
        webView?.evaluateJavaScript(script, completionHandler: { _, _ in })
    }

    func pressMainButton() {
        sendEvent(name: "main_button_pressed", data: nil)
    }

    func pressSecondaryButton() {
        sendEvent(name: "secondary_button_pressed", data: nil)
    }

    func backButtonPressed() {
        sendEvent(name: "back_button_pressed", data: nil)
    }

    func settingsPressed() {
        sendEvent(name: "settings_button_pressed", data: nil)
    }

    func toggleFullscreen() {
        window?.toggleFullScreen(nil)
    }

    func fullscreenChanged(_ isFullscreen: Bool) {
        sendEvent(name: "fullscreen_changed", data: "{is_fullscreen: \(isFullscreen ? "true" : "false")}")
        publishViewState()
    }

    func inviteToBot() {
        guard let bot = self.bot as? TelegramUser, canInviteUsersToBot(bot), let window = self.window else { return }
        BrowserHooks.shared.presentBotInvitePicker(context, window, bot)
    }

    func installBot() {
        guard let bot = self.data?.bot else { return }
        addBotToAttachMenu(bot: bot)
    }

    func removeBot() {
        guard let bot = self.data?.bot else { return }
        removeBotFromAttachMenu(bot: bot)
    }

    func add(_ tab: BrowserTabData.Data) -> Bool {
        false
    }

    func contextMenu() -> ContextMenu {
        var items: [ContextMenuItem] = []
        let verify_age_bot = context.appConfiguration.getStringValue("verify_age_bot_username", orElse: "")
        if self.bot?.addressName != verify_age_bot {
            let inFullscreen = window?.isFullScreen == true
            items.append(.init(!inFullscreen ? L.webApp.fullscreen : L.webApp.exitFullscreen, handler: { [weak self] in
                self?.window?.toggleFullScreen(nil)
            }, itemImage: self.window?.isFullScreen == false ? BrowserHooks.shared.menuIcon(.expand) : BrowserHooks.shared.menuIcon(.collapse)))
            items.append(.init(L.webApp.reload, handler: { [weak self] in
                self?.reloadPage()
            }, itemImage: BrowserHooks.shared.menuIcon(.reload)))
            if self.hasSettings {
                items.append(.init(L.webApp.settings, handler: { [weak self] in
                    self?.settingsPressed()
                }, itemImage: BrowserHooks.shared.menuIcon(.gear)))
            }
            if let bot = self.bot as? TelegramUser, canInviteUsersToBot(bot) {
                items.append(.init(L.webpage.modalControllerInviteToBot, handler: { [weak self] in
                    self?.inviteToBot()
                }, itemImage: BrowserHooks.shared.menuIcon(.plus)))
            }
            if let data = self.data, let bot = data.bot as? TelegramUser, let botInfo = bot.botInfo, botInfo.flags.contains(.canBeAddedToAttachMenu) {
                if installedBots.contains(where: { $0 == bot.id }) {
                    items.append(ContextSeparatorItem())
                    items.append(.init(L.webApp.removeBot, handler: { [weak self] in
                        self?.removeBotFromAttachMenu(bot: bot)
                    }, itemMode: .destruct, itemImage: BrowserHooks.shared.menuIcon(.delete)))
                } else {
                    items.append(.init(L.webApp.installBot, handler: { [weak self] in
                        self?.addBotToAttachMenu(bot: bot)
                    }, itemImage: BrowserHooks.shared.menuIcon(.plus)))
                }
            }
        }
        if self.isBackButton, browser == nil {
            items.append(.init(L.webApp.close, handler: { [weak self] in
                self?.close()
            }, itemImage: BrowserHooks.shared.menuIcon(.clearHistory)))
        }
        let menu = ContextMenu()
        for item in items {
            menu.addItem(item)
        }
        return menu
    }

    private func handleSendData(data string: String) {
        if let data = string.data(using: .utf8), let jsonArray = try? JSONSerialization.jsonObject(with: data, options: .allowFragments) as? [String: Any], let payload = jsonArray["data"] {
            var resultString: String?
            if let string = payload as? String {
                resultString = string
            } else if let data1 = try? JSONSerialization.data(withJSONObject: payload, options: .prettyPrinted), let convertedString = String(data: data1, encoding: .utf8) {
                resultString = convertedString
            }
            if let resultString = resultString, let requestData = self.requestData {
                let _ = self.context.engine.messages.sendWebViewData(botId: requestData.bot.id, buttonText: requestData.buttonText, data: resultString).start()
            }
        }
        self.close()
    }

    func closeAnyway() {
        cancelPendingPageActions()
        if let browser {
            browser.close(confirm: false)
        } else if let modal = controller as? ModalViewController {
            modal.close()
        } else if let window {
            closeAllModals(window: window)
        }
    }

    func close() {
        if let browser {
            browser.close(confirm: needCloseConfirmation)
        } else if needCloseConfirmation, let window {
            verifyAlert_button(for: window, information: L.webpage.confirmClose, ok: L.webpage.confirmOk, successHandler: { [weak self] _ in
                self?.closeAnyway()
            })
        } else {
            closeAnyway()
        }
    }

    func cancelPendingInvoices() {
        invoiceAction.reset()
    }

    func cancelPendingPageActions() {
        biometryOperation.cancel()
        lastTouchTimestamp = nil
        locationAction.reset()
        emojiPermissionAction.reset()
        emojiStatusAction.reset()
        cancelPendingInvoices()
        preparedShareAction.reset()
    }

    func reloadPage() {
        cancelPendingPageActions()
        if stateValue.with({ $0.error != nil }) {
            updatePageLoadError(nil)
            loadInitialPage(url: self.url)
        } else {
            webView?.reload()
        }
        sendThemeChangedEvent()
        publishViewState()
    }

    private func removeBotFromAttachMenu(bot: Peer) {
        let context = self.context
        if let window = self.window {
            _ = showModalProgress(signal: context.engine.messages.removeBotFromAttachMenu(botId: bot.id), for: window).start(next: { [weak self] value in
                if value, let window = self?.window {
                    showModalText(for: window, text: L.webApp.attachRemoveSuccess(bot.displayTitle))
                }
            })
        }
        installedBots.removeAll(where: { $0 == bot.id })
        publishViewState()
    }

    private func addBotToAttachMenu(bot: Peer) {
        let context = self.context
        installAttachMenuBot(context: context, peer: bot, completion: { [weak self] value in
            if value, let window = self?.window {
                self?.installedBots.append(bot.id)
                self?.publishViewState()
                showModalText(for: window, text: L.webApp.attachSuccess(bot.displayTitle))
            }
        })
    }

    var agentWebView: WKWebView? {
        webView
    }

    func agentInfo(id: Int) -> MiniAppAgentInfo {
        let state = stateValue.with { $0 }
        let visibleText: (WebpageModalState.ButtonState?) -> String? = { button in
            guard let button, button.isVisible, let text = button.text, !text.isEmpty else {
                return nil
            }
            return text
        }
        let view = controller?.isLoaded() == true ? controller?.view : nil
        return MiniAppAgentInfo(id: id, kind: "mini_app", title: state.title ?? title, url: agentWebView?.url?.absoluteString ?? url, bot: bot?.addressName ?? bot.map { $0.displayTitle }, botId: bot?.id, mainButton: visibleText(state.main), secondaryButton: visibleText(state.secondary), hasBackButton: state.isBackButton, hasSettings: state.hasSettings, isFront: MiniAppAgentBridge.isFront(view))
    }

    func agentPress(_ control: MiniAppAgentControl) -> Bool {
        let state = stateValue.with { $0 }
        switch control {
        case .main:
            guard state.main?.isVisible == true else { return false }
            pressMainButton()
        case .secondary:
            guard state.secondary?.isVisible == true else { return false }
            pressSecondaryButton()
        case .back:
            guard state.isBackButton else { return false }
            backButtonPressed()
        case .settings:
            guard state.hasSettings else { return false }
            settingsPressed()
        case .reload:
            reloadPage()
        case .close:
            close()
        }
        return true
    }
}
