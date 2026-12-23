import InlineStickerLayer
import FeatureNavigation
import LockdownDialogs
import AppAnalytics
import Foundation
import ImageDecodeXPC
import InAppSettings
import InputDataUI
import LockdownMode
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import Colors; import FoundationUtils
import WebKit
import Strings
import BrowserFind

func webAppMediaRequestUrl(_ url: String) -> String {
    if URL(string: url) != nil { return url }
    return url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url
}

func webAppMediaData(url: String) -> Signal<Data?, NoError> {
    fetchHttpResource(url: webAppMediaRequestUrl(url), preserveExactUrl: true)
    |> mapToSignal { value -> Signal<Data?, MediaResourceDataFetchError> in
        if case let .dataPart(_, data, _, complete) = value, complete { return .single(data) }
        return .complete()
    }
    |> `catch` { _ -> Signal<Data?, NoError> in .single(nil) }
}

private func webAppOrigin(url: URL) -> String? {
    WebAppBridgeSecurity.origin(url: url)
}

private func webAppOrigin(securityOrigin: WKSecurityOrigin) -> String? {
    WebAppBridgeSecurity.origin(scheme: securityOrigin.protocol, host: securityOrigin.host, port: securityOrigin.port == 0 ? nil : securityOrigin.port)
}

func webAppBiometricTypeString(_ kind: PlatformBiometryKind?) -> String {
    switch kind {
    case .face?: return "face"
    case .fingerprint?: return "finger"
    case nil: return "unknown"
    }
}

private func webAppSecuredEventProxySource(trustedOrigin: String) -> String {
    """
    (function() {
        if (window.location.origin !== \(WebAppBridgeSecurity.javaScriptString(trustedOrigin))) {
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

private final class NoScrollWebView: WKWebView {
    var onWindowChange: ((Window?) -> Void)?
    var onResize: (() -> Void)?
    var onBackingChange: (() -> Void)?

    override var isOpaque: Bool { false }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onResize?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window as? Window)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        onBackingChange?()
    }
}

private final class WebpageWebViewControl: LoomNativeControl {
    let view: NSView
    let webView: WKWebView
    private var lastOpacity: CGFloat?

    init(webView: WKWebView) {
        self.view = webView
        self.webView = webView
    }

    func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        let targetOpacity = element.style.opacity
        if lastOpacity != targetOpacity {
            lastOpacity = targetOpacity
            webView._change(opacity: targetOpacity, animated: animated)
        }
        webView.layer?.backgroundColor = loomTheme.colorOrNil(element.style.background) ?? CGColor.clear
    }
}

final class WebpageModalImages: LoomImageSource {
    private let fallback: LoomImageSource?
    private let placeholderData: Data?
    init(placeholderData: Data? = nil, fallback: LoomImageSource? = nil) {
        self.placeholderData = placeholderData
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool { name.hasPrefix("webpage:") || fallback?.handles(name) == true }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == "webpage:placeholder", let placeholderData {
            let task = ImageDecodeClient.shared.stickerThumbnail(placeholderData, size: CGSize(width: 50, height: 50), scale: scale) { update($0, false) }
            return LoomImageRequest(cancel: task.cancel)
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }
}

private final class WebpageBackCaption {
    private static let inks = [("black", "#000000"), ("white", "#ffffff")]
    let registry = LoomHostText(limit: inks.count, keepsTextForRegistration: true)
    private var measured: (title: String, caption: Value)?

    func measure(_ title: String) -> Value {
        if let measured, title.utf16.elementsEqual(measured.title.utf16) { return measured.caption }
        var size = CGSize.zero
        var generations: [String: Value] = [:]
        for (name, ink) in Self.inks {
            let id = "back." + name
            guard let published = registry.publish(id, spans: .list([.record(["text": .string(title), "color": .string(ink)])]), font: FontSpec(size: 14), theme: .light,
                                                   maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1),
                  let generation = registry.entry(id)?.generation else {
                measured = nil
                return .null
            }
            size = published.size
            generations[name] = .int(Int(generation))
        }
        let caption: Value = .record(["width": .double(Double(size.width)), "height": .double(Double(size.height)), "generations": .record(LoomRecord(generations))])
        measured = (title, caption)
        return caption
    }
}

enum WebpageSurface {
    struct Capabilities {
        let key: String
        let media: LoomNativeControlFactory
        let images: LoomImageSource
        let hostTextRegistry: LoomHostText
        let meta: [String: Value]
        let page: BrowserPage
        let attach: (LoomScreenHost) -> Void
    }

    static func make(context: any AccountContextProtocol, url: String, title: String, effectiveSize: NSSize? = nil, requestData: WebpageModalRequestData? = nil, thumbFile: TelegramMediaFile? = nil, botPeer: Peer? = nil, fromMenu: Bool? = nil, hasSettings: Bool = false, browser: BrowserLinkManager? = nil, settings: BotAppSettings? = nil) -> Capabilities? {
        weak var target: WebpageModalSession?
        guard let services = BrowserHooks.shared.webPage?(context, { update in
            target?.connect(update: update)
            return { target?.disconnect() }
        }, { name, ticket in target?.dispatch(name, ticket) }) else { return nil }
        let session = WebpageModalSession(services: services, context: context, url: url, title: title, requestData: requestData, thumbFile: thumbFile, botPeer: botPeer, fromMenu: fromMenu, hasSettings: hasSettings, browser: browser, settings: settings)
        target = session
        let images = WebpageModalImages(placeholderData: settings?.placeholderData, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let meta: [String: Value]
        if browser == nil {
            let screenHeight = Platform.current.screens.main?.frame.height ?? 900
            let size = effectiveSize ?? NSMakeSize(400, min(420 + 420 * 0.6, screenHeight - 60) - 20)
            meta = ["presentation": .string("modal"), "header": .bool(false), "size": .string("fixed"), "width": .int(Int(size.width)), "height": .int(Int(size.height))]
        } else {
            meta = [:]
        }
        return Capabilities(key: services.key, media: session.mediaFactory, images: images, hostTextRegistry: session.backCaption.registry, meta: meta, page: session, attach: { session.attach(controller: $0) })
    }

    fileprivate static func stateRecord(
        standalone: Bool,
        title: String,
        state: WebpageModalState,
        inProgress: Bool,
        hasPlaceholder: Bool,
        preloadSticker: String,
        estimatedProgress: CGFloat,
        canShowMenuActions: Bool,
        isFullscreen: Bool,
        canInviteToBot: Bool,
        backCaption: Value,
        backingScale: CGFloat,
        badgePeer: Peer?
    ) -> Value {
        let hex: (String?) -> Value = { $0.map(Value.string) ?? .null }
        let size: (CGSize?) -> Value = { $0.map { .list([.double(Double($0.width)), .double(Double($0.height))]) } ?? .null }
        let buttonRecord: (WebpageModalState.ButtonState?) -> Value = { button in
            guard let button else { return .null }
            return .record([
                "text": button.text.map(Value.string) ?? .null,
                "backgroundColor": hex(button.backgroundColor),
                "textColor": hex(button.textColor),
                "isVisible": .bool(button.isVisible),
                "isLoading": .bool(button.isLoading),
                "isShining": .bool(button.isShining),
                "position": button.position.map { .string($0.rawValue) } ?? .null,
            ])
        }
        return .record([
            "standalone": .bool(standalone),
            "title": .string(title),
            "backgroundColor": hex(state.backgroundColor),
            "headerColor": hex(state.headerColor),
            "headerColorKey": state.headerColorKey.map(Value.string) ?? .null,
            "bottomBarColor": hex(state.bottomBarColor),
            "isBackButton": .bool(state.isBackButton),
            "backCaption": backCaption,
            "backingScale": .double(Double(backingScale)),
            "badgePeerId": .string(badgePeer.map { String($0.id.toInt64()) } ?? ""),
            "verificationSize": size(badgePeer.flatMap { PremiumStatusControl.controlSize($0, false, left: true) }),
            "statusSize": size(badgePeer.flatMap { PremiumStatusControl.controlSize($0, false, left: false) }),
            "inProgress": .bool(inProgress),
            "hasPlaceholder": .bool(hasPlaceholder),
            "preloadSticker": .string(preloadSticker),
            "estimatedProgress": .double(Double(estimatedProgress)),
            "main": buttonRecord(state.main),
            "secondary": buttonRecord(state.secondary),
            "needCloseConfirmation": .bool(state.needConfirmation),
            "canShowMenuActions": .bool(canShowMenuActions),
            "isFullscreen": .bool(isFullscreen),
            "hasSettings": .bool(state.hasSettings),
            "canInviteToBot": .bool(canInviteToBot),
            "attachMenuState": .string("none"),
        ])
    }
}

final class WebKitPageFindTarget: BrowserPageFindTarget {
    private let resolve: () -> WKWebView?

    init(_ resolve: @escaping () -> WKWebView?) {
        self.resolve = resolve
    }

    var isPageFindAvailable: Bool {
        if #available(macOS 11.0, *) {
            return resolve() != nil
        }
        return false
    }

    func find(_ query: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        guard #available(macOS 11.0, *), let webView = resolve() else {
            completion(false)
            return
        }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.caseSensitive = false
        configuration.wraps = true
        webView.find(query, configuration: configuration) { result in
            completion(result.matchFound)
        }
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

    private func updateState(_ update: (inout WebpageModalState) -> Void) {
        statePromise.set(stateValue.modify { var state = $0; update(&state); return state })
        publishViewState()
    }

    var externalState: Signal<WebpageModalState, NoError> { statePromise.get() }

    private(set) var url: String
    private let context: any AccountContextProtocol
    private var requestData: WebpageModalRequestData?
    private var trustedOriginState: WebAppTrustedOrigin?
    private var trustedOrigins: [String] { trustedOriginState?.origins ?? [] }
    private let title: String
    private let thumbFile: TelegramMediaFile?
    private var browser: BrowserLinkManager?
    private let _fromMenu: Bool?
    private var botPeer: Peer?
    private let settings: BotAppSettings?

    private var keepAliveDisposable: Disposable?
    private var biometryDisposable: Disposable?
    private let appearanceDisposable = MetaDisposable()
    private let backDisposable = MetaDisposable()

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
    private var progressObservation: NSKeyValueObservation?

    private weak var controller: LoomScreenHost?
    private var downloadedFile: URL?
    private weak var observedWindow: Window?
    private var updateLoomState: ((Value) -> Void)?
    let backCaption = WebpageBackCaption()
    private var webViewControl: WebpageWebViewControl?
    var findWebView: WKWebView? { webViewControl?.webView }
    private lazy var findTargetStorage = WebKitPageFindTarget { [weak self] in self?.findWebView }
    var findTarget: (any BrowserPageFindTarget)? { findTargetStorage }

    private var isBackButton: Bool = false {
        didSet {
            let value = isBackButton
            backDisposable.set((Signal<NoValue, NoError>.complete() |> delay(0.05, queue: .mainQueue())).startStrict(completed: { [weak self] in
                self?.sendThemeChangedEvent()
                self?.updateState { $0.isBackButton = value }
            }))
        }
    }

    var bot: Peer? { requestData?.bot ?? botPeer }
    var fromMenu: Bool { _fromMenu ?? false }

    private var isWhiteListedBot: Bool {
        guard let rawBotId = requestData?.bot.id.id._internalGetInt64Value(),
              let whiteListedBots = context.appConfiguration.data?["whitelisted_bots"] as? [Double] else { return false }
        return whiteListedBots.contains { Int64($0) == rawBotId }
    }

    private var hasRecentUserTouch: Bool {
        guard let timestamp = lastTouchTimestamp else { return false }
        let elapsed = ProcessInfo.processInfo.systemUptime - timestamp
        return elapsed >= 0 && elapsed <= 10
    }

    private func makeCanPresent(botId: PeerId, window: Window) -> () -> Bool {
        { [weak self, weak window] in
            guard let self, let window else { return false }
            return self.acceptsLocationRequests && self.bot?.id == botId && self.window === window
        }
    }

    private var window: Window? { browser?.window ?? controller?.window ?? (findWebView?.window as? Window) }
    private var analyticsContext: AnalyticsContext? { controller?.analyticsContext }

    private let services: BrowserPageData

    init(services: BrowserPageData, context: any AccountContextProtocol, url: String, title: String, requestData: WebpageModalRequestData?, thumbFile: TelegramMediaFile?, botPeer: Peer?, fromMenu: Bool?, hasSettings: Bool, browser: BrowserLinkManager?, settings: BotAppSettings?) {
        self.services = services
        self.url = url; self.requestData = requestData; self._fromMenu = fromMenu; self.browser = browser
        self.context = context; self.title = title
        self.thumbFile = thumbFile; self.botPeer = botPeer; self.settings = settings
        super.init()
        if let settings {
            let isDark = theme.colors.isDark
            updateState { current in
                current.backgroundColor = (isDark ? settings.backgroundDarkColor : settings.backgroundColor).map { WebAppColorHex.rgb(UInt32(truncatingIfNeeded: $0)) }
                current.headerColor = (isDark ? settings.headerDarkColor : settings.headerColor).map { WebAppColorHex.rgb(UInt32(truncatingIfNeeded: $0)) }
                current.hasSettings = hasSettings
            }
        } else if hasSettings {
            updateState { $0.hasSettings = hasSettings }
        }
    }

    func dispatch(_ name: String, _ ticket: String) {
        _ = screen?.handle("webRequest", [.string(name), .string(ticket)])
    }

    func attach(controller: LoomScreenHost) {
        self.controller = controller
        screen?.onPublish = { [self] value in
            guard case let .list(command) = value else { return }
            switch command.first?.asString {
            case "pressMain": pressMainButton()
            case "pressSecondary": pressSecondaryButton()
            case "back": backButtonPressed()
            case "toggleFullscreen": toggleFullscreen()
            case "reload": reloadPage()
            case "openSettings": settingsPressed()
            case "inviteToBot": inviteToBot()
            case "showDownload": showDownloadedFile()
            case "close": command.count > 1 && command[1].isTruthy ? closeAnyway() : close()
            default: break
            }
        }
        if browser != nil, let screen = controller as? LoomScreenController { screen.isEmbeddedPage = true }
        if let screen, let thumbFile { screen.stickerFiles.register(thumbFile) }
    }

    private var screen: LoomScreenController? {
        (controller as? LoomScreenController) ?? (controller as? LoomScreenModal)?.screen
    }

    private func notice(_ kind: String) {
        _ = screen?.handle("notice", [.string(kind)])
    }

    private func makeWebViewIfNeeded() -> WebpageWebViewControl {
        if let control = webViewControl { return control }
        let selectionSource = "var css = '*{-webkit-touch-callout:none;} :not(input):not(textarea):not([\"contenteditable\"=\"true\"]){-webkit-user-select:none;}';"
            + " var head = document.head || document.getElementsByTagName('head')[0];"
            + " var style = document.createElement('style'); style.type = 'text/css';"
            + " style.appendChild(document.createTextNode(css)); head.appendChild(style);"

        let configuration = WKWebViewConfiguration.sharingAppLifetimeProcessPool()
        let userController = WKUserContentController()
        let accountId = context.account.id.int64
        if #available(macOS 14.0, *), !FastSettings.isDefaultAccount(accountId), let uuid = FastSettings.getUUID(accountId) {
            configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: uuid)
        }
        let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
        if visibility.isPrivate || bot.map({ visibility.hiddenPeerIds.contains($0.id) }) == true {
            configuration.websiteDataStore = .nonPersistent()
        }
        LockdownMode.applyWebLockdown(to: configuration)
        if FastSettings.debugWebApp {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }

        trustedOriginState = requestData.map { WebAppTrustedOrigin(launchUrl: URL(string: $0.url), followsRedirects: !$0.sameOrigin) }
        let proxySource = requestData?.sameOrigin == true
            ? trustedOriginState?.launchOrigin.map(webAppSecuredEventProxySource)
            : WebAppBridgeSecurity.eventProxySource
        if let proxySource {
            userController.addUserScript(WKUserScript(source: proxySource, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        userController.addUserScript(WKUserScript(source: selectionSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        userController.add(WeakScriptMessageHandler { [weak self] in self?.handleScriptMessage($0) }, name: "performAction")
        configuration.userContentController = userController

        let holder = NoScrollWebView(frame: .zero, configuration: configuration)
        holder.setValue(false, forKey: "drawsBackground")
        holder.wantsLayer = true
        holder.background = .clear
        holder.uiDelegate = self
        holder.navigationDelegate = self
        progressObservation = holder.observe(\.estimatedProgress, options: []) { [weak self] _, _ in
            self?.estimatedProgressDidChange()
        }

        holder.onWindowChange = { [weak self] current in
            guard let self else { return }
            self.handleWindowChange(previous: self.observedWindow, current: current)
        }
        holder.onResize = { [weak self] in self?.updateSafeInsets() }
        holder.onBackingChange = { [weak self] in if self?.isBackButton == true { self?.publishViewState() } }

        let control = WebpageWebViewControl(webView: holder)
        webViewControl = control
        return control
    }

    var mediaFactory: LoomNativeControlFactory {
        { [weak self] element, _ in element.style.image == "webpage:webview" ? self?.makeWebViewIfNeeded() : nil }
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
        if let peerId = bot?.id { FastSettings.markWebAppAsConfirmed(peerId, accountId: context.peerId) }

        if let requestData {
            switch requestData {
            case let .simple(url, result, _), let .normal(url, result):
                self.url = url
                loadInitialPage(url: url)
                if let keepAliveSignal = result.keepAliveSignal {
                    keepAliveDisposable = (keepAliveSignal |> deliverOnMainQueue).start(error: { [weak self] _ in
                        self?.close()
                    }, completed: { [weak self] in
                        self?.close()
                    })
                }
            }
        } else {
            loadPage(url: url)
        }

        if let botPeer = requestData?.bot {
            let biometrySignal = services.biometry(botPeer.id) |> deliverOnMainQueue
            biometryDisposable = biometrySignal.start(next: { [weak self] result in
                guard let self else { return }
                if result?.accessGranted != true, self.biometryState?.accessGranted == true {
                    self.biometryOperation.cancel()
                }
                self.biometryState = result ?? TelegramBotBiometricsState.create()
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
            current.onToggleFullScreen = { [weak self] in self?.fullscreenChanged($0) }
        }
        current.set(mouseHandler: { [weak self] _ in
            guard let self else { return .rejected }
            self.clickCount += 1
            self.lastTouchTimestamp = ProcessInfo.processInfo.systemUptime
            delay(10, closure: { [weak self] in self?.clickCount = 0 })
            return .rejected
        }, with: self, for: .mouseDown, priority: .supreme)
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
        window.set(responder: { [weak self] in self?.findWebView }, with: self, priority: .modal)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let window, let webView = self?.findWebView, webView.window === window, !(window.firstResponder is NSTextView) else { return }
            _ = window.makeFirstResponder(webView)
        }
    }

    private func teardown() {
        keepAliveDisposable?.dispose(); keepAliveDisposable = nil
        biometryDisposable?.dispose(); biometryDisposable = nil
        appearanceDisposable.dispose()
        backDisposable.dispose()
        cancelPendingPageActions()
        if let holder = findWebView {
            progressObservation?.invalidate()
            progressObservation = nil
            holder.stopLoading()
            holder.loadHTMLString("", baseURL: nil)
            holder.removeFromSuperview()
        }
        observedWindow?.removeAllHandlers(for: self); observedWindow = nil
        webViewControl = nil
    }

    deinit {
        services.close()
        teardown()
    }

    private func publishViewState() {
        guard let updateLoomState else { return }
        let state = stateValue.with { $0 }
        let verifyAgeBot = context.appConfiguration.getStringValue("verify_age_bot_username", orElse: "")
        updateLoomState(WebpageSurface.stateRecord(
            standalone: browser == nil,
            title: title,
            state: state,
            inProgress: inProgress,
            hasPlaceholder: settings?.placeholderData != nil,
            preloadSticker: thumbFile.map { LoomStickerFiles.name($0) + ":tint" } ?? "",
            estimatedProgress: estimatedProgress,
            canShowMenuActions: bot?.addressName != verifyAgeBot,
            isFullscreen: window?.isFullScreen == true,
            canInviteToBot: (bot as? TelegramUser).map { canInviteUsersToBot($0) } ?? false,
            backCaption: state.isBackButton ? backCaption.measure(L.navigation.back) : .null,
            backingScale: window?.backingScaleFactor ?? System.backingScale,
            badgePeer: browser == nil ? bot : nil
        ))
    }

    @discardableResult
    private func loadPage(url: String) -> WKNavigation? {
        let navigation = URL(string: url).flatMap { findWebView?.load(URLRequest(url: $0)) }
        inProgress = true
        publishViewState()
        return navigation
    }

    private func loadInitialPage(url: String) {
        trustedOriginState?.beginInitialNavigation(loadPage(url: url))
    }

    private func estimatedProgressDidChange() {
        if let holder = findWebView {
            estimatedProgress = CGFloat(holder.estimatedProgress)
            publishViewState()
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { cancelPendingPageActions() }
    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) { trustedOriginState?.redirect(navigation, to: webView.url) }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { trustedOriginState?.commit(navigation, url: webView.url) }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        inProgress = false
        updatePageLoadError(nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { pageLoadFailed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { pageLoadFailed(error) }

    private func pageLoadFailed(_ error: Error) {
        guard let loadError = webAppPageLoadError(error as NSError) else { return }
        inProgress = false
        updatePageLoadError(loadError)
    }

    private func updatePageLoadError(_ error: RequestWebViewError?) { updateState { $0.error = error } }

    @available(macOS 10.12, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let allowDirectories: Bool
        if #available(macOS 10.13.4, *) { allowDirectories = parameters.allowsDirectories } else { allowDirectories = true }
        guard let window else { completionHandler(nil); return }
        FeatureFilePanelsHooks.filePanel(allowMultiple: parameters.allowsMultipleSelection, canChooseDirectories: allowDirectories, for: window, completion: { files in
            completionHandler(files?.map(URL.init(fileURLWithPath:)))
        })
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let window else { completionHandler(false); return }
        let result = OneShot(completionHandler)
        LoomAppUI.ask(message, title: requestData?.bot.displayTitle ?? appName, plain: true, for: window) { result.finish($0.ok) }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let window else { completionHandler(); return }
        LoomAppUI.info(message, title: requestData?.bot.displayTitle ?? appName, plain: true, for: window) { _ in completionHandler() }
    }

    @available(macOS 12.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let result = OneShot(decisionHandler)
        guard let peer = requestData?.bot else { result.finish(.deny); return }
        let accountId = context.peerId
        if FastSettings.botAccessTo(type.rawValue, peerId: peer.id, accountId: accountId) { result.finish(.grant); return }
        let runConfirm: () -> Void = { [weak self] in
            let info = webAppAlertInformation { values in
                switch type {
                case .camera: return L.webApp.accessVideo(values.insert(peer.displayTitle))
                case .microphone: return L.webApp.accessAudio(values.insert(peer.displayTitle))
                case .cameraAndMicrophone: return L.webApp.accessAudioVideo(values.insert(peer.displayTitle))
                @unknown default: return "unknown"
                }
            }
            guard let window = self?.window else { result.finish(.deny); return }
            LoomAppUI.ask(plain: info, ok: L.webApp.accessAllow, for: window) { answer in
                guard answer.ok else { result.finish(.deny); return }
                result.finish(.grant)
                FastSettings.allowBotAccessTo(type.rawValue, peerId: peer.id, accountId: accountId)
            }
        }
        let permission: Signal<Bool, NoError>
        switch type {
        case .camera: permission = BrowserHooks.shared.requestMediaPermission(.video)
        case .microphone: permission = BrowserHooks.shared.requestMediaPermission(.audio)
        case .cameraAndMicrophone:
            permission = combineLatest(BrowserHooks.shared.requestMediaPermission(.video), BrowserHooks.shared.requestMediaPermission(.audio)) |> map { $0 && $1 }
        @unknown default:
            notice("unknownErrorAlert")
            result.finish(.deny)
            return
        }
        _ = permission.start(next: { if $0 { runConfirm() } else { result.finish(.deny) } })
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            if bot != nil, url.absoluteString == "tg://resolve" { return nil }
            AppActions.perform(.browserOpenLink, context, (url.absoluteString, window, true, { [weak self] in self?.closeAnyway() }))
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
            decisionHandler(.cancel)
            if navigationAction.targetFrame?.isMainFrame != false {
                notice("blockedMiniApps")
            }
            return
        }
        if navigationAction.sourceFrame.isMainFrame, navigationAction.targetFrame?.isMainFrame == true, let url = navigationAction.request.url {
            if bot != nil, url.absoluteString == "tg://resolve" { decisionHandler(.cancel); return }
            let isTonConnect: Bool = if case .tonConnect = AppActions.perform(.browserClassifyLink, context, url.absoluteString) ?? .other { true } else { false }
            if isTonConnect || !WKWebView.handlesURLScheme(url.scheme ?? "") {
                decisionHandler(.cancel)
                guard isTonConnect || clickCount > 0 else { return }
                AppActions.perform(.browserOpenLink, context, (url.absoluteString, window, true, { [weak self] in if !isTonConnect { self?.closeAnyway() } }))
                return
            }
        }
        guard navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else { decisionHandler(.allow); return }
        if let currentUrl = URL(string: self.url) {
            let linksRule = LockdownMode.effectiveRule(for: .links)
            if webAppOrigin(url: currentUrl) == webAppOrigin(url: url) || (linksRule == .allow && url.scheme == "tg") {
                if linksRule != .allow, navigationAction.targetFrame != nil {
                    guard let window else { decisionHandler(.cancel); return }
                    confirmLockdownCategory(for: window, category: .links, title: L.webpage.modalControllerOpenLinkTitle, information: url.absoluteString, action: L.webpage.modalControllerOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                        decisionHandler(confirmed && LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never ? .allow : .cancel)
                    }
                } else {
                    decisionHandler(.allow)
                }
                return
            }
        }
        AppActions.perform(.browserOpenLink, context, (url.absoluteString, window, true, { [weak self] in self?.closeAnyway() }))
        decisionHandler(.cancel)
    }

    private func isTrustedMainFrameMessage(_ message: WKScriptMessage, event: String) -> Bool {
        WebAppBridgeSecurity.accepts(event: event, sameOrigin: requestData?.sameOrigin == true, mainFrame: message.frameInfo.isMainFrame, trustedOrigins: trustedOrigins, messageOrigin: webAppOrigin(securityOrigin: message.frameInfo.securityOrigin), currentOrigin: findWebView?.url.flatMap { webAppOrigin(url: $0) })
    }

    private func handleScriptMessage(_ message: WKScriptMessage) {
        let context = self.context
        guard let window, LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never,
              let body = message.body as? [String: Any], let eventName = body["eventName"] as? String else { return }
        let rawData = body["eventData"] as? String
        let json = rawData?.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0, options: []) as? [String: Any] }

        guard isTrustedMainFrameMessage(message, event: eventName) else {
            if let script = WebAppBridgeSecurity.rejectionScript(event: eventName, eventData: json, sameOrigin: requestData?.sameOrigin == true, mainFrame: message.frameInfo.isMainFrame, senderOrigin: webAppOrigin(securityOrigin: message.frameInfo.securityOrigin)) {
                findWebView?.evaluateJavaScript(script, completionHandler: { _, _ in })
            }
            return
        }

        switch eventName {
        case "web_app_data_send":
            updateState { $0.needConfirmation = false }
            if let rawData, case .simple? = requestData { handleSendData(data: rawData) }
        case "web_app_read_text_from_clipboard":
            if let requestId = json?["req_id"] as? String {
                let botId = requestData?.bot.id, isAttachMenu = fromMenu, isWhiteListed = isWhiteListedBot
                _ = (services.attached(botId) |> deliverOnMainQueue).start(next: { [weak self] activated in
                    guard let self else { return }
                    let currentTimestamp = ProcessInfo.processInfo.systemUptime
                    var fillData = false
                    if isAttachMenu || activated || isWhiteListed,
                       let lastTouchTimestamp = self.lastTouchTimestamp, currentTimestamp < lastTouchTimestamp + 10.0 {
                        self.lastTouchTimestamp = nil
                        fillData = true
                    }
                    self.sendClipboardTextEvent(requestId: requestId, fillData: fillData)
                })
            }
        case "web_app_ready":
            delay(0.1, closure: { [weak self] in self?.webAppReady() })
        case "web_app_switch_inline_query":
            if let data = bot, let json, let query = json["query"] as? String {
                let inputQuery = "@\(data.addressName ?? "") " + query
                updateState { $0.needConfirmation = false }
                if let chatTypes = json["chat_types"] as? [String], !chatTypes.isEmpty {
                    AppActions.perform(.browserShareInlineQuery, context, (inputQuery, chatTypes, nil, {}))
                    close()
                } else {
                    close()
                    AppActions.perform(.browserShareInlineQuery, context, (inputQuery, nil, data.id, {}))
                }
            }
        case "web_app_setup_main_button": updateBottomButton(.main, payload: json)
        case "web_app_setup_secondary_button": updateBottomButton(.secondary, payload: json)
        case "web_app_request_viewport": updateSize()
        case "web_app_expand": break
        case "web_app_close": closeAnyway()
        case "web_app_open_scan_qr_popup": notice("qrUnsupported")
        case "web_app_setup_closing_behavior": updateState { $0.needConfirmation = json?["need_confirmation"] as? Bool ?? false }
        case "web_app_open_popup": if let json { showPopup(json, in: window) }
        case "web_app_open_link":
            if clickCount > 0, let json, let url = json["url"] as? String {
                let opensApp = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines))?.scheme.map { !WKWebView.handlesURLScheme($0) } ?? false
                if (json["try_instant_view"] as? Bool ?? false) && LockdownMode.effectiveRule(for: .links) == .allow {
                    let signal = pendingToast(AppActions.perform(.browserResolveInstantView, context, url) ?? .single(nil), for: window)
                    _ = signal.start(next: { [weak self] webPage in
                        guard let self else { return }
                        if let webPage { self.browser?.open(.instantView(url: url, webPage: webPage, anchor: nil)) }
                        else { AppActions.perform(.browserOpenLink, context, (url, self.window, opensApp, {})) }
                    })
                } else {
                    AppActions.perform(.browserOpenLink, context, (url, window, opensApp, {}))
                }
            }
            clickCount = 0
        case "web_app_open_tg_link":
            if let pathFull = json?["path_full"] as? String {
                let trimmed = pathFull.hasPrefix("/") ? String(pathFull.dropFirst()) : pathFull
                AppActions.perform(.browserOpenTelegramLink, context, (context.meUrlPrefix + trimmed, window, {}))
            }
        case "web_app_setup_back_button":
            if let isVisible = json?["is_visible"] as? Bool { isBackButton = isVisible }
        case "web_app_setup_settings_button":
            if let isVisible = json?["is_visible"] as? Bool { updateState { $0.hasSettings = isVisible } }
        case "web_app_open_invoice":
            if let slug = json?["slug"] as? String {
                let origin = analyticsContext ?? Analytics.shared.unresolvedContext()
                invoiceAction.open(context: context, slug: slug, window: window, analyticsContext: origin, canPresent: { [weak self] in
                    self?.window === window
                }, completion: { [weak self] status in
                    self?.sendEvent(name: "invoice_closed", payload: ["slug": slug, "status": status])
                })
            }
        case "web_app_set_background_color":
            if let colorValue = json?["color"] as? String, let color = WebAppColorHex.parse(colorValue) {
                updateState { $0.backgroundColor = color }
            }
        case "web_app_set_header_color":
            if let colorKey = json?["color_key"] as? String, ["bg_color", "secondary_bg_color"].contains(colorKey) {
                updateState { $0.headerColorKey = colorKey; $0.headerColor = nil }
            } else if let color = json?["color"] as? String {
                updateState { $0.headerColor = WebAppColorHex.parse(color); $0.headerColorKey = nil }
            }
        case "web_app_set_bottom_bar_color":
            if let colorValue = json?["color"] as? String, let color = WebAppColorHex.parse(colorValue) {
                updateState { $0.bottomBarColor = color }
            }
        case "web_app_request_write_access": requestWriteAccess()
        case "web_app_request_phone": shareAccountContact()
        case "web_app_invoke_custom_method":
            if let json, let requestId = json["req_id"] as? String, let method = json["method"] as? String, let params = json["params"] {
                let paramsString = (params as? String)
                    ?? (try? JSONSerialization.data(withJSONObject: params, options: [])).flatMap { String(data: $0, encoding: .utf8) }
                    ?? "{}"
                invokeCustomMethod(requestId: requestId, method: method, params: paramsString)
            }
        case "web_app_biometry_get_info":
            if let biometryState { sendBiometricInfo(biometryState: biometryState) }
        case "web_app_biometry_request_access":
            guard let botPeer = requestData?.bot, var biometryState = self.biometryState else { return }
            var string = webAppBiometricTypeString(Platform.current.userVerification.biometry.kind) == "finger" ? L.webApp.biometryConfirmTouchId(botPeer.displayTitle) : L.webApp.biometryConfirmFaceId(botPeer.displayTitle)
            if let reason = json?["reason"] as? String { string += "\n\n" + reason }
            let accountId = context.peerId
            guard !biometryState.accessGranted, let operation = biometryOperation.begin() else {
                sendBiometricInfo(biometryState: biometryState)
                return
            }
            LoomAppUI.ask(string, ok: L.webApp.accessAllow, cancel: L.webApp.accessDeny, plain: true, for: window) { [weak self] answer in
                guard let self, self.biometryOperation.finish(operation), self.canSendSensitiveResponse else { return }
                if answer.ok { FastSettings.allowBotAccessToBiometric(peerId: botPeer.id, accountId: accountId) }
                biometryState.accessGranted = answer.ok; biometryState.accessRequested = true
                self.sendBiometricInfo(biometryState: biometryState)
            }
        case "web_app_biometry_update_token":
            guard let botPeer = requestData?.bot, let token = json?["token"] as? String else { return }
            guard biometryState?.accessGranted == true, let operation = biometryOperation.begin() else {
                sendEvent(name: "biometry_token_updated", data: "{status: \"failed\"}")
                return
            }
            let accountId = context.peerId.toInt64(), botId = botPeer.id.toInt64(), store = biometryTokenStore, biometryOperation = self.biometryOperation
            DispatchQueue.global().async { [weak self] in
                let result = Result { try store.set(token.isEmpty ? nil : Data(token.utf8), accountId: accountId, botId: botId, accessGranted: true, isCurrent: { biometryOperation.isCurrent(operation) }) }
                DispatchQueue.main.async {
                    guard let self, self.biometryOperation.finish(operation), self.canSendSensitiveResponse, var state = self.biometryState, state.accessGranted else { return }
                    let succeeded: Bool = if case .success = result { true } else { false }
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
            if let mediaUrl = json?["media_url"] as? String {
                let text = json?["text"] as? String
                let transfer = pendingToast(webAppMediaData(url: mediaUrl), for: window)
                |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
                |> map { data -> (Data, Bool)? in
                    guard let data else { return nil }
                    let encoded = isolatedCGImage(data: data).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
                    return (encoded ?? data, encoded != nil)
                }
                |> deliverOnMainQueue
                _ = transfer.start(next: { [weak self] media in
                    guard let self else { return }
                    guard case let (data, isImage)? = media else {
                        self.notice("unknownError")
                        return
                    }
                    let tempFile = TempBox.shared.tempFile(fileName: isImage ? "image.png" : "image.mp4")
                    if (try? data.write(to: URL(fileURLWithPath: tempFile.path), options: .atomic)) != nil,
                       let botPeer = self.bot, let window = self.window {
                        AppActions.perform(.browserUploadStory, context, (tempFile.path, botPeer, text, window))
                    }
                })
            }
        case "web_app_set_emoji_status": setEmojiStatus(json)
        case "web_app_request_emoji_status_access": requestEmojiStatusAccess()
        case "web_app_request_file_download":
            if let json, let url = json["url"] as? String, let fileName = json["file_name"] as? String, let bot {
                if LockdownMode.effectiveRule(for: .riskyFiles) == .allow, #available(macOS 10.15, *) {
                    _ = (FileDownload.getFileSize(url: url) |> deliverOnMainQueue).start(next: { [weak self] fileSize in
                        self?.downloadFile(url: url, fileName: fileName, fileSize: webAppDownloadSizeText(fileSize), bot: bot, window: window)
                    })
                } else {
                    downloadFile(url: url, fileName: fileName, fileSize: "", bot: bot, window: window)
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
            if let failure = WebAppMiniAppReply.fullscreenFailure(isFullScreen: window.isFullScreen) {
                sendEvent(name: failure.name, data: failure.data)
            } else {
                window.toggleFullScreen(nil)
            }
        case "web_app_exit_fullscreen": if window.isFullScreen { window.toggleFullScreen(nil) }
        case "web_app_request_safe_area", "web_app_request_content_safe_area": updateSafeInsets()
        case "web_app_request_location": requestLocation()
        case "web_app_check_location": checkLocation()
        case "web_app_open_location_settings": openLocationSettings()
        case "web_app_device_storage_save_key": handleStorage(.device, operation: .save, payload: json)
        case "web_app_device_storage_get_key": handleStorage(.device, operation: .get, payload: json)
        case "web_app_device_storage_clear": handleStorage(.device, operation: .clear, payload: json)
        case "web_app_secure_storage_save_key": handleStorage(.secure, operation: .save, payload: json)
        case "web_app_secure_storage_get_key": handleStorage(.secure, operation: .get, payload: json)
        case "web_app_secure_storage_clear": handleStorage(.secure, operation: .clear, payload: json)
        case "web_app_secure_storage_restore_key":
            if let json, let requestId = json["req_id"] as? String, let botId = bot?.id, let key = json["key"] as? String {
                _ = (WebAppSecureStorage.checkRestoreAvailability(context: context, botId: botId, key: key) |> deliverOnMainQueue).start(next: { [weak self] storedKeys in
                    guard let self else { return }
                    if storedKeys.isEmpty {
                        self.sendEvent(name: "secure_storage_failed", payload: ["req_id": requestId, "error": "RESTORE_UNAVAILABLE"])
                    } else {
                        self.openSecureBotStorageTransfer(requestId: requestId, key: key, storedKeys: storedKeys)
                    }
                }, error: { [weak self] error in
                    let errorValue = error == .storageNotEmpty ? "STORAGE_NOT_EMPTY" : "UNKNOWN_ERROR"
                    self?.sendEvent(name: "secure_storage_failed", payload: ["req_id": requestId, "error": errorValue])
                })
            }
        case "web_app_request_theme": sendThemeChangedEvent()
        case "web_app_verify_age":
            if let json, let passed = json["passed"] as? Bool, let age = json["age"] as? Double, bot?.addressName == context.appConfiguration.getStringValue("verify_age_bot_username", orElse: "") {
                let verified = passed && context.appConfiguration.getGeneralValue("verify_age_min", orElse: 18) <= Int32(age)
                LoomAppUI.toast(verified ? L.verifyAge.alertPassedInfo : L.verifyAge.alertFailedInfo, title: verified ? L.verifyAge.alertPassedHeader : L.verifyAge.alertFailedHeader, for: context.window)
                FastSettings.lastAgeVerification = Date().timeIntervalSince1970
                guard verified else { break }
                services.enableSensitive()
                context.contentConfig.sensitiveContentEnabled = true
                NotificationCenter.default.post(name: NSNotification.Name("external_age_verify"), object: nil)
            }
        case "web_app_request_chat":
            if let requestId = json?["req_id"] as? String, let botPeerId = bot?.id {
                _ = (services.button(botPeerId, requestId) |> deliverOnMainQueue).start(next: { [weak self] button in
                    guard let self else { return }
                    if case let .requestPeer(peerType, buttonId, maxQuantity) = button.action {
                        AppActions.perform(.browserSelectPeerForWebView, context, (peerType, botPeerId, requestId, buttonId, maxQuantity, self.window ?? context.window, { [weak self] success in
                            self?.sendEvent(name: success ? "requested_chat_sent" : "requested_chat_failed", payload: ["req_id": requestId])
                        }))
                    } else {
                        self.sendEvent(name: "requested_chat_failed", payload: ["req_id": requestId])
                    }
                }, error: { [weak self] _ in
                    self?.sendEvent(name: "requested_chat_failed", payload: ["req_id": requestId])
                })
            }
        default: break
        }
    }

    private func updateBottomButton(_ priority: WebpageModalState.ButtonState.Priority, payload: [String: Any]?) {
        defer { updateSize() }
        guard let payload, let isVisible = payload["is_visible"] as? Bool else { return }
        let state = WebpageModalState.ButtonState(
            priority: priority,
            text: payload["text"] as? String,
            backgroundColor: (payload["color"] as? String).flatMap(WebAppColorHex.parse),
            textColor: (payload["text_color"] as? String).flatMap(WebAppColorHex.parse),
            isVisible: isVisible,
            isLoading: payload["is_progress_visible"] as? Bool ?? false,
            isShining: payload["has_shine_effect"] as? Bool ?? false,
            position: priority == .secondary ? (payload["position"] as? String).flatMap(WebpageModalState.ButtonState.Position.init(rawValue:)) : nil
        )
        updateState { if priority == .main { $0.main = state } else { $0.secondary = state } }
    }

    private enum StorageKind: String {
        case device, secure
        func event(_ name: String) -> String { "\(rawValue)_storage_\(name)" }
    }

    private enum StorageOperation { case save, get, clear }

    private enum StorageFailure: String, Error {
        case unknown = "UNKNOWN_ERROR", quota = "QUOTA_EXCEEDED", key = "KEY_INVALID", value = "VALUE_INVALID"
        init(_ error: WebAppSecureStorage.Error) {
            switch error {
            case .quotaExceeded: self = .quota
            case .keyInvalid: self = .key
            case .valueInvalid: self = .value
            default: self = .unknown
            }
        }
    }

    private func handleStorage(_ kind: StorageKind, operation: StorageOperation, payload: [String: Any]?) {
        guard let payload, let requestId = payload["req_id"] as? String, let botId = bot?.id else { return }
        if operation == .clear { clearStorage(kind, botId: botId, requestId: requestId); return }
        guard let key = payload["key"] as? String else { sendStorageFailure(kind, requestId: requestId, error: .key); return }
        if operation == .get { getStorageValue(kind, botId: botId, requestId: requestId, key: key); return }
        let value: String?
        switch payload["value"] {
        case let string as String: value = string
        case is NSNull: value = nil
        default: sendStorageFailure(kind, requestId: requestId, error: .value); return
        }
        saveStorageValue(kind, botId: botId, requestId: requestId, key: key, value: value)
    }

    private func sendStorageFailure(_ kind: StorageKind, requestId: String, error: StorageFailure) {
        sendEvent(name: kind.event("failed"), payload: ["req_id": requestId, "error": error.rawValue])
    }

    private func saveStorageValue(_ kind: StorageKind, botId: PeerId, requestId: String, key: String, value: String?) {
        let signal: Signal<Never, StorageFailure> = switch kind {
        case .device:
            services.write(botId, key, value) |> mapError { if case .quotaExceeded = $0 { return .quota }; return .unknown }
        case .secure:
            WebAppSecureStorage.setValue(context: context, botId: botId, key: key, value: value) |> mapError(StorageFailure.init)
        }
        _ = (signal |> deliverOnMainQueue).start(error: { [weak self] in
            self?.sendStorageFailure(kind, requestId: requestId, error: $0)
        }, completed: { [weak self] in
            self?.sendEvent(name: kind.event("key_saved"), payload: ["req_id": requestId])
        })
    }

    private func getStorageValue(_ kind: StorageKind, botId: PeerId, requestId: String, key: String) {
        let next: (String?) -> Void = { [weak self] value in
            self?.sendEvent(name: kind.event("key_received"), payload: ["req_id": requestId, "value": value ?? NSNull()])
        }
        switch kind {
        case .device:
            _ = (services.read(botId, key) |> deliverOnMainQueue).start(next: next)
        case .secure:
            _ = (WebAppSecureStorage.getValue(context: context, botId: botId, key: key) |> deliverOnMainQueue).start(next: next, error: { [weak self] error in
                if case .canRestore = error {
                    self?.sendEvent(name: kind.event("key_received"), payload: ["req_id": requestId, "value": NSNull(), "canRestore": true])
                } else {
                    self?.sendStorageFailure(kind, requestId: requestId, error: .unknown)
                }
            })
        }
    }

    private func clearStorage(_ kind: StorageKind, botId: PeerId, requestId: String) {
        let completed: () -> Void = { [weak self] in self?.sendEvent(name: kind.event("cleared"), payload: ["req_id": requestId]) }
        switch kind {
        case .device:
            _ = (services.clear(botId) |> deliverOnMainQueue).start(completed: completed)
        case .secure:
            _ = (WebAppSecureStorage.clearStorage(context: context, botId: botId) |> deliverOnMainQueue).start(error: { [weak self] _ in
                self?.sendStorageFailure(kind, requestId: requestId, error: .unknown)
            }, completed: completed)
        }
    }

    private func sendClipboardTextEvent(requestId: String, fillData: Bool) {
        var dict: [String: Any] = ["req_id": requestId]
        if fillData { dict["data"] = Platform.current.pasteboard.string(forType: .string) ?? "" }
        sendEvent(name: "clipboard_text_received", data: JSON(dictionary: dict)?.string)
    }

    private func openSecureBotStorageTransfer(requestId: String, key: String, storedKeys: [WebAppSecureStorage.ExistingKey]) {
        guard let window, let bot else { return }
        let botId = bot.id
        let completion: (String?) -> Void = { [weak self] uuid in
            guard let self, self.canSendSensitiveResponse else { return }
            guard let uuid else {
                self.sendEvent(name: "secure_storage_failed", payload: ["req_id": requestId, "error": "RESTORE_CANCELLED"])
                return
            }
            _ = (WebAppSecureStorage.transferAllValues(context: self.context, fromUuid: uuid, botId: botId) |> deliverOnMainQueue).start(error: { [weak self] _ in
                self?.sendEvent(name: "secure_storage_failed", payload: ["req_id": requestId, "error": "UNKNOWN_ERROR"])
            }, completed: { [weak self] in
                guard let self else { return }
                _ = (WebAppSecureStorage.getValue(context: self.context, botId: botId, key: key) |> deliverOnMainQueue).start(next: { [weak self] value in
                    self?.sendEvent(name: "secure_storage_key_restored", payload: ["req_id": requestId, "value": value ?? NSNull()])
                    self?.notice("dataTransferred")
                }, error: { [weak self] _ in
                    self?.sendEvent(name: "secure_storage_failed", payload: ["req_id": requestId, "error": "UNKNOWN_ERROR"])
                })
            })
        }
        let result = OneShot(completion, onDeinit: { nil })
        LoomScreens.present("webapp.transferdata", context: context, state: ["model": .record([
            "bot": WebAppLoomPeer.model(bot), "botId": .string(String(bot.id.toInt64())),
            "accounts": .list(storedKeys.map { .record(["name": .string($0.accountName), "timestamp": .int(Int($0.timestamp))]) })
        ])], native: ["avatarPeers": [bot]], window: window, onResult: { value in
            if let index = value.asInt, storedKeys.indices.contains(index) { result.finish(storedKeys[index].uuid) }
        })
    }

    private func sendThemeChangedEvent() {
        let pairs = generateWebAppThemeParams(theme).compactMap { key, value -> String? in
            guard let value = value as? Int32 else { return nil }
            return "\"\(key)\": \"\(WebAppColorHex.rgb(UInt32(bitPattern: value)).uppercased())\""
        }
        sendEvent(name: "theme_changed", data: "{theme_params: {\(pairs.joined(separator: ", "))}}")
    }

    private func setEmojiStatus(_ data: [String: Any]?) {
        guard acceptsLocationRequests, !emojiStatusAction.isPending, hasRecentUserTouch else { return }
        let parameters: BrowserEmojiStatusAction.Parameters
        switch BrowserEmojiStatusAction.parse(data, timestamp: context.timestamp) {
        case let .success(value): parameters = value
        case let .failure(error): sendEvent(name: "emoji_status_failed", payload: ["error": error.rawValue]); return
        }
        guard let bot, let window else { sendEvent(name: "emoji_status_failed", payload: ["error": "UNKNOWN_ERROR"]); return }
        emojiStatusAction.open(context: context, bot: bot, parameters: parameters, window: window, canPresent: makeCanPresent(botId: bot.id, window: window), completion: { [weak self] error in
            if let error { self?.sendEvent(name: "emoji_status_failed", payload: ["error": error.rawValue]) }
            else { self?.sendEvent(name: "emoji_status_set", data: nil) }
        })
    }

    private func requestEmojiStatusAccess() {
        guard acceptsLocationRequests, hasRecentUserTouch else { return }
        guard let bot, let window else { sendEvent(name: "emoji_status_access_requested", payload: ["status": "cancelled"]); return }
        emojiPermissionAction.open(context: context, bot: bot, window: window, canPresent: makeCanPresent(botId: bot.id, window: window), completion: { [weak self] status in
            self?.sendEvent(name: "emoji_status_access_requested", payload: ["status": status])
        })
    }

    private func openLocationSettings() {
        guard acceptsLocationRequests, let botId = bot?.id, hasRecentUserTouch else { return }
        lastTouchTimestamp = nil
        AppActions.perform(.browserOpenPeerInfo, context, botId)
        context.window.makeKeyAndOrderFront(nil)
    }

    private func checkLocation() {
        guard acceptsLocationRequests, let botId = bot?.id else { return }
        locationAction.check(context: context, botId: botId, canPresent: { [weak self] in
            self?.acceptsLocationRequests == true && self?.bot?.id == botId
        }, completion: { [weak self] data in
            self?.sendEvent(name: "location_checked", data: JSON(dictionary: data)?.string)
        })
    }

    private func requestLocation() {
        guard acceptsLocationRequests else { return }
        guard let bot, let window else { sendEvent(name: "location_requested", payload: ["available": false]); return }
        locationAction.open(context: context, bot: bot, window: window, canPresent: makeCanPresent(botId: bot.id, window: window), completion: { [weak self, weak window] data, error in
            guard let self, window != nil else { return }
            if let error {
                switch error {
                case .denied, .restricted: self.notice("locationDenied")
                case .wifiRequired: self.notice("locationWifi")
                default: self.notice("locationDisabled")
                }
            }
            self.sendEvent(name: "location_requested", data: JSON(dictionary: data)?.string)
        })
    }

    private func downloadFile(url: String, fileName: String, fileSize: String, bot: Peer, window: Window) {
        let name = fileName.lowercased()
        let (title, downloadKind): (String, String)
        if [".jpg", ".png", ".gif", ".tiff"].contains(where: name.hasSuffix) {
            (title, downloadKind) = (L.webapp.documentDownloadPhotoTitle, "webPhoto")
        } else if [".mp4", ".mov"].contains(where: name.hasSuffix) {
            (title, downloadKind) = (L.webapp.documentDownloadVideoTitle, "webVideo")
        } else {
            (title, downloadKind) = (L.webapp.documentDownload, "webPhoto")
        }
        let context = self.context
        let cancelDownload: () -> Void = { [weak self] in
            self?.sendEvent(name: "file_download_requested", data: "{status: \"cancelled\"}")
        }
        let performDownload: () -> Void = { [weak self, window] in
            guard let self else { return }
            guard LockdownMode.effectiveRule(for: .riskyFiles) != .never, LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else {
                cancelDownload()
                self.notice("blockedDownloads")
                return
            }
            self.sendEvent(name: "file_download_requested", data: "{status: \"downloading\"}")
            _ = pendingToast(webAppMediaData(url: url), for: window).startStandalone(next: { [weak self, weak window] data in
                guard let self, let window else { return }
                guard let data else {
                    self.notice("unknownError")
                    return
                }
                let tempFile = TempBox.shared.tempFile(fileName: fileName)
                let fileURL = URL(fileURLWithPath: tempFile.path)
                let rule = LockdownMode.effectiveRule(for: .riskyFiles)
                if rule == .never || LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
                    TempBox.shared.dispose(tempFile)
                    cancelDownload()
                    self.notice("blockedDownloads")
                    return
                }
                if rule == .ask {
                    do {
                        try data.write(to: fileURL, options: .atomic)
                        Platform.current.workspace.markDownloaded(fileURL)
                        self.downloadedFile = fileURL
                        self.notice("downloaded")
                    } catch {
                        TempBox.shared.dispose(tempFile)
                        self.notice("unknownError")
                    }
                    return
                }
                try? data.write(to: fileURL, options: .atomic)
                BrowserHooks.shared.saveFilePanel(tempFile.path, fileName, window, { [weak window] path in
                    guard let window else { return }
                    AppActions.perform(.browserShowSavedToDownloads, context, (window, downloadKind, {
                        Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }))
                })
            })
        }
        switch LockdownMode.effectiveRule(for: .riskyFiles) {
        case .never:
            cancelDownload()
            notice("blockedDownloads")
        case .ask:
            confirmLockdownAction(for: window, title: L.webpage.modalControllerDownloadFileFromMiniAppTitle, information: L.webpage.modalControllerDownloadFileInfo(bot.displayTitle, fileName), action: L.webpage.modalControllerDownload, useLoomCaption: true) { confirmed in
                if confirmed { performDownload() } else { cancelDownload() }
            }
        case .allow:
            let information = webAppAlertInformation { values in
                L.webapp.documentDownloadInfo(values.insert(bot.displayTitle), "**" + values.insert(fileName) + "**" + values.insert(fileSize))
            }
            LoomAppUI.ask(plain: information, title: title, ok: L.webapp.documentDownloadOK, for: window) { answer in
                if answer.ok { performDownload() } else { cancelDownload() }
            }
        }
    }

    private func requestWriteAccess() {
        guard let data = requestData, let window else { return }
        let services = self.services
        let send: (Bool) -> Void = { [weak self] in
            self?.sendEvent(name: "write_access_requested", data: $0 ? "{status: \"allowed\"}" : "{status: \"cancelled\"}")
        }
        _ = pendingToast(services.canSend(data.bot.id), for: window).start(next: { [weak self] result in
            if result {
                send(true)
            } else if let window = self?.window {
                let information = webAppAlertInformation { L.webapp.allowMessagesText($0.insert(data.bot.displayTitle)) }
                LoomAppUI.ask(plain: information, title: L.webapp.allowMessagesTitle, ok: L.webapp.allowMessagesOK, for: window) { answer in
                    guard answer.ok else { send(false); return }
                    _ = pendingToast(services.allow(data.bot.id), for: window).start(completed: { send(true) })
                }
            }
        })
    }

    private func shareAccountContact() {
        guard let botPeer = bot else { return }
        let services = self.services
        let send: (Bool) -> Void = { [weak self] in
            self?.sendEvent(name: "phone_requested", data: $0 ? "{status: \"sent\"}" : "{status: \"cancelled\"}")
        }
        let isBlocked = services.blocked(botPeer.id)
        |> deliverOnMainQueue
        |> take(1)
        _ = isBlocked.start(next: { [weak self] isBlocked in
            guard let window = self?.window else { return }
            let text = webAppAlertInformation {
                isBlocked ? L.conversation.shareBotContactConfirmationUnblock($0.insert(botPeer.displayTitle)) : L.conversation.shareBotContactConfirmation($0.insert(botPeer.displayTitle))
            }
            LoomAppUI.ask(plain: text, title: L.conversation.shareBotContactConfirmationTitle, ok: L.conversation.shareBotContactConfirmationOK, for: window) { answer in
                guard answer.ok else { send(false); return }
                _ = (WebAppMiniAppReply.phoneShare(services.share(botPeer.id, isBlocked)) |> deliverOnMainQueue).start(next: send)
            }
        })
    }

    private var canSendSensitiveResponse: Bool {
        window != nil && WebAppBridgeSecurity.permitsResponse(event: "biometry_auth_requested", sameOrigin: true, trustedOrigins: trustedOrigins, currentOrigin: findWebView?.url.flatMap { webAppOrigin(url: $0) })
    }

    private func authenticateBiometricToken(bot: Peer, operation: UInt64, importLegacy: Bool = false) {
        let store = biometryTokenStore, accountId = context.peerId.toInt64(), botId = bot.id.toInt64(), biometryOperation = self.biometryOperation
        let reason = L.webpage.modalControllerAccessMiniAppToken(bot.displayTitle)
        DispatchQueue.global().async { [weak self] in
            let result: Result<Data?, Swift.Error> = Result {
                if importLegacy {
                    return try store.importLegacy(accountId: accountId, botId: botId, reason: reason, accessGranted: true, userConfirmed: true, isCurrent: { biometryOperation.isCurrent(operation) })
                }
                return try store.read(accountId: accountId, botId: botId, accessGranted: true, reason: reason)
            }
            DispatchQueue.main.async {
                guard let self, self.biometryOperation.isCurrent(operation) else { return }
                guard self.canSendSensitiveResponse, var state = self.biometryState, state.accessGranted else {
                    _ = self.biometryOperation.finish(operation)
                    return
                }
                if case .success(nil) = result, !importLegacy, store.saved(accountId: accountId, botId: botId).legacyPending, let window = self.window {
                    var accountName = self.context.myPeer?.displayTitle ?? String(accountId)
                    if let phone = (self.context.myPeer as? TelegramUser)?.phone, !phone.isEmpty { accountName += " (+\(phone))" }
                    LoomAppUI.ask(L.webpage.modalControllerImportTokenInformation(bot.displayTitle, accountName), title: L.webpage.modalControllerImportExistingMiniAppToken, ok: L.webpage.modalControllerImportToken, plain: true, for: window) { [weak self] answer in
                        guard let self else { return }
                        guard answer.ok else {
                            guard self.biometryOperation.finish(operation) else { return }
                            self.sendEvent(name: "biometry_auth_requested", data: "{status: \"failed\"}")
                            return
                        }
                        guard self.biometryOperation.isCurrent(operation), self.canSendSensitiveResponse, self.biometryState?.accessGranted == true else {
                            _ = self.biometryOperation.finish(operation)
                            return
                        }
                        self.authenticateBiometricToken(bot: bot, operation: operation, importLegacy: true)
                    }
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
        let biometry = Platform.current.userVerification.biometry
        let type = webAppBiometricTypeString(biometry.kind), available = biometry.isAvailable
        let tokenSaved = requestData.map {
            biometryTokenStore.tokenSaved(accountId: context.peerId.toInt64(), botId: $0.bot.id.toInt64(), legacyOwner: biometryState.opaqueToken != nil)
        } ?? false
        if self.biometryState != biometryState, let bot = requestData?.bot {
            services.setBiometry(bot.id, biometryState)
        }
        self.biometryState = biometryState
        if let uuid = FastSettings.defaultUUID()?.uuidString {
            sendEvent(name: "biometry_info_received", data: "{available: \(available), type:\"\(type)\", access_requested:\(biometryState.accessRequested), access_granted:\(biometryState.accessGranted), token_saved:\(tokenSaved), device_id:\"\(uuid)\"}")
        }
    }

    private func invokeCustomMethod(requestId: String, method: String, params: String) {
        guard let peerId = bot?.id else { return }
        _ = (services.invoke(peerId, method, params) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            let parsed = result.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0, options: [.fragmentsAllowed]) } ?? [:]
            guard let jsonData = try? JSONSerialization.data(withJSONObject: ["req_id": requestId, "result": parsed]),
                  let jsonString = String(data: jsonData, encoding: .utf8) else { return }
            self.sendEvent(name: "custom_method_invoked", data: jsonString)
        })
    }

    private func webAppReady() {
        inProgress = false
        sendThemeChangedEvent()
        publishViewState()
    }

    private func updateSafeInsets() {
        let isFullscreen = window?.isFullScreen ?? false
        sendEvent(name: "safe_area_changed", data: "{top:\(isFullscreen ? 60 : 0), bottom:0.0, left:0.0, right:0.0}")
    }

    private func updateSize() { sendEvent(name: "viewport_changed", data: nil) }

    private func showPopup(_ json: [String: Any], in window: Window) {
        var entries: [Value] = []
        for button in json["buttons"] as? [[String: Any]] ?? [] {
            let kind = (button["type"] as? String) ?? "default"
            var fields: [String: Value] = ["type": .string(kind)]
            switch kind {
            case "default", "destructive": fields["title"] = .string(button["text"] as? String ?? "")
            case "ok", "close", "cancel": break
            default: continue
            }
            if let id = button["id"] as? String { fields["id"] = .string(id) }
            entries.append(.record(fields))
            if entries.count == 3 { break }
        }
        guard !entries.isEmpty else { return }
        let result = OneShot<String?>({ [weak self] in self?.popupDidClose($0) }, onDeinit: { nil })
        if let controller = LoomScreens.modal("webapp.popup", context: context, state: [
            "title": .string((json["title"] as? String) ?? appName),
            "popup": .record([
                "message": .string((json["message"] as? String) ?? ""),
                "buttons": .list(entries),
            ]),
        ], onResult: { value in
            if case let .record(fields) = value { result.finish(fields["id"]?.asString) }
        }, onClose: { result.finish(nil) }) {
            LoomScreens.present(controller, for: window)
        }
    }

    private func popupDidClose(_ id: String?) {
        if let id { sendEvent(name: "popup_closed", payload: ["button_id": id]) }
        else { sendEvent(name: "popup_closed", data: "{}") }
    }

    private func sendEvent(name: String, payload: JSON) { sendEvent(name: name, data: payload.string) }

    func sendEvent(name: String, data: String?) {
        if !Thread.isMainThread {
            Queue.mainQueue().async { [weak self] in self?.sendEvent(name: name, data: data) }
            return
        }
        let currentOrigin = findWebView?.url.flatMap { webAppOrigin(url: $0) }
        guard WebAppBridgeSecurity.permitsResponse(event: name, sameOrigin: requestData?.sameOrigin == true, trustedOrigins: trustedOrigins, currentOrigin: currentOrigin),
              let script = WebAppBridgeSecurity.responseScript(event: name, data: data, sameOrigin: requestData?.sameOrigin == true, origin: currentOrigin) else { return }
        findWebView?.evaluateJavaScript(script, completionHandler: { _, _ in })
    }

    func pressMainButton() { sendEvent(name: "main_button_pressed", data: nil) }
    func pressSecondaryButton() { sendEvent(name: "secondary_button_pressed", data: nil) }
    func backButtonPressed() { sendEvent(name: "back_button_pressed", data: nil) }
    func settingsPressed() { sendEvent(name: "settings_button_pressed", data: nil) }
    func toggleFullscreen() { window?.toggleFullScreen(nil) }

    func fullscreenChanged(_ isFullscreen: Bool) {
        sendEvent(name: "fullscreen_changed", data: "{is_fullscreen: \(isFullscreen ? "true" : "false")}")
        publishViewState()
    }

    func inviteToBot() {
        guard let bot = bot as? TelegramUser, canInviteUsersToBot(bot), let window else { return }
        BrowserHooks.shared.presentBotInvitePicker(context, window, bot)
    }

    func add(_ tab: BrowserTabData.Data) -> Bool { false }

    func menuItems() -> Value {
        publishViewState()
        _ = screen?.handle("menuRequested")
        return screen?.currentState["menu"] ?? .list([])
    }

    func menuPick(_ id: Value) {
        _ = screen?.handle("menuPicked", [id])
    }

    private func handleSendData(data string: String) {
        if let data = string.data(using: .utf8),
           let jsonArray = try? JSONSerialization.jsonObject(with: data, options: .allowFragments) as? [String: Any],
           let payload = jsonArray["data"],
           let requestData {
            let resultString = (payload as? String)
                ?? (try? JSONSerialization.data(withJSONObject: payload, options: .prettyPrinted)).flatMap { String(data: $0, encoding: .utf8) }
            if let resultString {
                services.send(requestData.bot.id, requestData.buttonText, resultString)
            }
        }
        close()
    }

    func showDownloadedFile() {
        if let downloadedFile { Platform.current.workspace.activateFileViewerSelecting([downloadedFile]) }
    }

    func closeAnyway() {
        cancelPendingPageActions()
        if let browser { browser.close(confirm: false) }
        else if let modal = controller as? ModalPresentable { modal.close() }
        else if let window { LoomModals.closeAll(in: window) }
    }

    func close() {
        let needConfirmation = stateValue.with { $0.needConfirmation }
        if let browser {
            browser.close(confirm: needConfirmation)
        } else if !needConfirmation || screen?.handle("requestClose") != true {
            closeAnyway()
        }
    }

    func cancelPendingInvoices() { invoiceAction.reset() }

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
            loadInitialPage(url: url)
        } else {
            findWebView?.reload()
        }
        sendThemeChangedEvent()
        publishViewState()
    }

    var agentWebView: WKWebView? { findWebView }

    func agentInfo(id: Int) -> MiniAppAgentInfo {
        let state = stateValue.with { $0 }
        let visibleText: (WebpageModalState.ButtonState?) -> String? = { button in
            guard let button, button.isVisible, let text = button.text, !text.isEmpty else { return nil }
            return text
        }
        let view = controller?.isLoaded() == true ? controller?.view : nil
        return MiniAppAgentInfo(id: id, kind: "mini_app", title: state.title ?? title, url: agentWebView?.url?.absoluteString ?? url, bot: bot?.addressName ?? bot?.displayTitle, mainButton: visibleText(state.main), secondaryButton: visibleText(state.secondary), hasBackButton: state.isBackButton, hasSettings: state.hasSettings, isFront: MiniAppAgentBridge.isFront(view))
    }

    func agentPress(_ control: MiniAppAgentControl) -> Bool {
        let state = stateValue.with { $0 }
        switch control {
        case .main: guard state.main?.isVisible == true else { return false }; pressMainButton()
        case .secondary: guard state.secondary?.isVisible == true else { return false }; pressSecondaryButton()
        case .back: guard state.isBackButton else { return false }; backButtonPressed()
        case .settings: guard state.hasSettings else { return false }; settingsPressed()
        case .reload: reloadPage()
        case .close: close()
        }
        return true
    }
}

func webAppDownloadSizeText(_ size: Int64?) -> String {
    size.map { " (\(String.prettySized(with: $0)))" } ?? ""
}
