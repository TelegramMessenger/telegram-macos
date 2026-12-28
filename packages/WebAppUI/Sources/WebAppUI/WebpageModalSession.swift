import TelegramLinks
import InlineStickerLayer; import ChatModeTypes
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
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import Colors; import FoundationUtils
import Strings
import BrowserFind
import MiniAppSecurity
import WebAppState

func webAppMediaRequestUrl(_ url: String) -> String {
    if URL(string: url) != nil { return url }
    return url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url
}

func webAppMediaData(url: String) -> Signal<Data?, NoError> {
    fetchHttpResource(url: webAppMediaRequestUrl(url), preserveExactUrl: true)
    |> mapToSignal { value -> Signal<Data?, EngineMediaResourceDataFetchError> in
        if case let .dataPart(_, data, _, complete) = value, complete { return .single(data) }
        return .complete()
    }
    |> `catch` { _ -> Signal<Data?, NoError> in .single(nil) }
}

private func webAppOrigin(url: URL) -> String? {
    WebAppBridgeSecurity.origin(url: url)
}

func webAppOrigin(_ origin: PlatformWebOrigin?) -> String? {
    WebAppBridgeSecurity.origin(scheme: origin?.scheme, host: origin?.host, port: origin?.port)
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

final class WebpageModalImages: LoomLayeredImageSource {
    let fallback: LoomImageSource?
    private let placeholderData: Data?
    init(placeholderData: Data? = nil, fallback: LoomImageSource? = nil) {
        self.placeholderData = placeholderData
        self.fallback = fallback
    }

    func owns(_ name: String) -> Bool { name == "webpage:placeholder" && placeholderData != nil }

    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let placeholderData else { return nil }
        let task = ImageDecodeClient.shared.stickerThumbnail(placeholderData, size: CGSize(width: 50, height: 50), scale: scale) { update($0, false) }
        return LoomImageRequest(cancel: task.cancel)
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

    static func make(context: any AccountContextProtocol, url: String, title: String, effectiveSize: NSSize? = nil, requestData: WebpageModalRequestData? = nil, thumbFile: TelegramMediaFile? = nil, botPeer: EnginePeer? = nil, fromMenu: Bool? = nil, hasSettings: Bool = false, browser: BrowserLinkManager? = nil, settings: BotAppSettings? = nil, store: @escaping () -> PlatformWebStore) -> Capabilities? {
        weak var target: WebpageModalSession?
        guard let webViews = Platform.current.webViews, let services = BrowserHooks.webPage?(context, { update in
            target?.connect(update: update)
            return { target?.disconnect() }
        }, { name, ticket in target?.dispatch(name, ticket) }) else { return nil }
        let session = WebpageModalSession(services: services, webViews: webViews, store: store, context: context, url: url, title: title, requestData: requestData, thumbFile: thumbFile, botPeer: botPeer, fromMenu: fromMenu, hasSettings: hasSettings, browser: browser, settings: settings)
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
        badgePeer: EnginePeer?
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
                "isActive": .bool(button.isActive),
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
            "verificationSize": size(badgePeer.flatMap { PremiumStatusControl.controlSize($0._asPeer(), false, left: true) }),
            "statusSize": size(badgePeer.flatMap { PremiumStatusControl.controlSize($0._asPeer(), false, left: false) }),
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

private final class WebpageModalSession: BrowserPage, MiniAppAgentPage {
    private let invoiceAction = BrowserInvoiceAction()
    private let preparedShareAction = BrowserPreparedShareAction()
    private let locationAction = BrowserLocationAction()
    private let emojiPermissionAction = BrowserEmojiPermissionAction()
    private let emojiStatusAction = BrowserEmojiStatusAction()
    private var acceptsLocationRequests = true
    private var isSendingAnswer = false

    private let statePromise = ValuePromise<WebpageModalState>(WebpageModalState(), ignoreRepeated: true)
    private let stateValue = Atomic(value: WebpageModalState())

    private func updateState(_ update: (inout WebpageModalState) -> Void) {
        statePromise.set(stateValue.modify { var state = $0; update(&state); return state })
        publishViewState()
    }

    private func updateStateIfChanged(_ update: (inout WebpageModalState) -> Bool) {
        var changed = false
        let updated = stateValue.modify { var next = $0; changed = update(&next); return changed ? next : $0 }
        guard changed else { return }
        statePromise.set(updated); publishViewState()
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
    private var botPeer: EnginePeer?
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

    private var userGesture = MiniAppUserGesture()
    private var inProgress: Bool = true
    private var estimatedProgress: CGFloat = 0
    private var didStart = false

    private weak var controller: LoomScreenHost?
    private var downloadedFile: URL?
    private weak var observedWindow: PageWindow?
    private lazy var windowWatch = PlatformWindowWatch([.scale, .minimization]) { [weak self] event in
        if event == .minimization { self?.updateVisibility() } else if self?.isBackButton == true { self?.publishViewState() }
    }
    private var visibility = MiniAppVisibility()
    private var updateLoomState: ((Value) -> Void)?
    let backCaption = WebpageBackCaption()
    private var webView: PlatformWebView?
    private var slot: WebPageSlot?
    private lazy var findTargetStorage = WebPageFindTarget { [weak self] in self?.webView }
    var findTarget: (any BrowserPageFindTarget)? { findTargetStorage }

    private var isBackButton: Bool = false {
        didSet {
            guard isBackButton != oldValue else { return }
            let value = isBackButton
            backDisposable.set((Signal<NoValue, NoError>.complete() |> delay(0.05, queue: .mainQueue())).startStrict(completed: { [weak self] in
                self?.sendThemeChangedEvent()
                self?.updateState { $0.isBackButton = value }
            }))
        }
    }

    var bot: EnginePeer? { requestData?.bot ?? botPeer }
    var fromMenu: Bool { _fromMenu ?? false }

    private var isWhiteListedBot: Bool {
        MiniAppBridgeRules.isWhitelistedBot(rawBotId: bot?.id.id._internalGetInt64Value(), configuredValues: context.appConfiguration.data?["whitelisted_bots"] as? [Any])
    }

    private var hasRecentUserTouch: Bool { userGesture.isRecent(now: ProcessInfo.processInfo.systemUptime) }

    private func makeCanPresent(botId: EnginePeer.Id, window: PageWindow) -> () -> Bool {
        { [weak self, weak window] in
            guard let self, let window else { return false }
            return self.acceptsLocationRequests && self.bot?.id == botId && self.window === window
        }
    }

    private var window: PageWindow? { browser?.window ?? controller?.window as? PageWindow ?? observedWindow }
    private var analyticsContext: AnalyticsContext? { controller?.analyticsContext }

    private let services: BrowserPageData
    private let webViews: PlatformWebViews
    private let store: () -> PlatformWebStore

    init(services: BrowserPageData, webViews: PlatformWebViews, store: @escaping () -> PlatformWebStore, context: any AccountContextProtocol, url: String, title: String, requestData: WebpageModalRequestData?, thumbFile: TelegramMediaFile?, botPeer: EnginePeer?, fromMenu: Bool?, hasSettings: Bool, browser: BrowserLinkManager?, settings: BotAppSettings?) {
        self.services = services; self.webViews = webViews; self.store = store
        self.url = url; self.requestData = requestData; self._fromMenu = fromMenu; self.browser = browser
        self.context = context; self.title = title
        self.thumbFile = thumbFile; self.botPeer = botPeer; self.settings = settings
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

    private func makeWebViewIfNeeded() {
        guard webView == nil else { return }
        let selectionSource = "var css = '*{-webkit-touch-callout:none;} :not(input):not(textarea):not([\"contenteditable\"=\"true\"]){-webkit-user-select:none;}';"
            + " var head = document.head || document.getElementsByTagName('head')[0];"
            + " var style = document.createElement('style'); style.type = 'text/css';"
            + " style.appendChild(document.createTextNode(css)); head.appendChild(style);"
        trustedOriginState = requestData.map { WebAppTrustedOrigin(launchUrl: URL(string: $0.url), followsRedirects: !$0.sameOrigin) }
        let proxySource = requestData?.sameOrigin == true
            ? trustedOriginState?.launchOrigin.map(webAppSecuredEventProxySource)
            : WebAppBridgeSecurity.eventProxySource
        let scripts = [proxySource.map { PlatformWebScript($0, mainFrameOnly: true) }, PlatformWebScript(selectionSource, at: .documentEnd, mainFrameOnly: true)]
        let setup = PlatformWebViewSetup.telegramPage(scripts.compactMap { $0 }, store: store())
        setup.isTransparent = true
        let view = webViews.makeView(setup) { [weak self] in self?.receive($0) }
        webView = view
        slot = WebPageSlot(view) { [weak self] element, theme, _ in
            self?.slot?.view.layer?.backgroundColor = theme.colorOrNil(element.background) ?? .clear
        }
    }

    private func receive(_ event: PlatformWebEvent) {
        guard let browser, let request = Self.request(in: event) else { return handle(event) }
        browser.whenShown(request) { [weak self] in self?.handle(event) }
    }

    private static func request(in event: PlatformWebEvent) -> String? {
        switch event {
        case let .message(message): message.fields["eventName"].flatMap { WebAppBridgeSecurity.worksWhileHidden($0) ? nil : $0 }
        case let .decide(request, _): request.isLink || request.target != .subframe ? "link" : nil
        case .newWindow: "newWindow"
        case .alert: "alert"
        case .confirm: "confirm"
        case .chooseFiles: "chooseFiles"
        case .capture: "capture"
        default: nil
        }
    }

    private func handle(_ event: PlatformWebEvent) {
        switch event {
        case let .decide(request, reply): decide(request, reply)
        case .started: cancelPendingPageActions()
        case let .redirected(navigation): trustedOriginState?.redirect(navigation, to: webView?.url)
        case let .committed(navigation): trustedOriginState?.commit(navigation, url: webView?.url)
        case .finished:
            inProgress = false
            updatePageLoadError(nil)
        case let .failed(error, _): pageLoadFailed(error)
        case let .message(message): receive(message)
        case let .progress(progress):
            estimatedProgress = CGFloat(progress)
            publishViewState()
        case let .window(window):
            handleWindowChange(previous: observedWindow, current: window as? PageWindow)
            updateVisibility()
        case .resized: updateSafeArea(); updateContentSafeArea()
        case let .newWindow(url):
            if bot != nil, url.absoluteString == "tg://resolve" { return }
            AppActions.perform(.browserOpenLink, context, (url.absoluteString, window, true, { [weak self] in self?.closeAnyway() }))
        case let .alert(message, reply):
            guard let window else { return }
            LoomAppUI.info(message, title: requestData?.bot.displayTitle ?? appName, plain: true, for: window) { _ in reply(()) }
        case let .confirm(message, reply):
            guard let window else { return }
            LoomAppUI.ask(message, title: requestData?.bot.displayTitle ?? appName, plain: true, for: window) { reply($0.ok) }
        case let .chooseFiles(multiple, folders, reply):
            guard let window else { return }
            FeatureFilePanelsHooks.filePanel(allowMultiple: multiple, canChooseDirectories: folders, for: window) { reply($0?.map(URL.init(fileURLWithPath:))) }
        case let .capture(kind, reply): allowCapture(kind, reply)
        default: break
        }
    }

    var mediaFactory: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let self, element.style.image == "webpage:webview" else { return nil }
            makeWebViewIfNeeded()
            return slot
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
        makeWebViewIfNeeded()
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

    private func handleWindowChange(previous: PageWindow?, current: PageWindow?) {
        if let previous {
            previous.removeAllHandlers(for: self)
            appearanceDisposable.set(nil)
            if current == nil {
                biometryOperation.cancel()
                acceptsLocationRequests = false
                userGesture.reset()
                locationAction.reset()
                emojiPermissionAction.reset()
                emojiStatusAction.reset()
            }
        }
        observedWindow = current
        windowWatch.watch(current)
        guard let current else { return }
        acceptsLocationRequests = true

        if browser == nil {
            current.onToggleFullScreen = { [weak self] in self?.fullscreenChanged($0) }
        }
        current.set(.mouseDown, with: self, priority: .supreme) { [weak self] _ in
            guard let self else { return .rejected }
            self.userGesture.record(now: ProcessInfo.processInfo.systemUptime)
            return .rejected
        }
        current.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ in
            guard let self else { return .rejected }
            _ = (self.controller as? LoomScreenController)?.handle("escape", [.bool(self.isBackButton)])
            return .invoked
        }

        focusWebView(in: current)
        appearanceDisposable.set(appearanceSignal.start(next: { [weak self] _ in
            self?.sendThemeChangedEvent()
            self?.publishViewState()
        }))
        sendThemeChangedEvent()
        publishViewState()
    }

    private func focusWebView(in window: PageWindow) {
        window.set(responder: { [weak self] in self?.slot?.view }, with: self, priority: .modal, ignoreKeys: [])
        DispatchQueue.main.async { [weak self, weak window] in
            guard let window, let view = self?.slot?.view, view.window === window, !window.isEditingText else { return }
            window.makeFirstResponder(view)
        }
    }

    private func teardown() {
        keepAliveDisposable?.dispose(); keepAliveDisposable = nil
        biometryDisposable?.dispose(); biometryDisposable = nil
        appearanceDisposable.dispose()
        backDisposable.dispose()
        cancelPendingPageActions()
        webView?.close()
        handleWindowChange(previous: observedWindow, current: nil)
        (webView, slot) = (nil, nil)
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
            canShowMenuActions: !MiniAppBridgeRules.isVerifyAgeBot(botUsername: bot?.addressName, configuredUsername: verifyAgeBot),
            isFullscreen: window?.isFullScreen == true,
            canInviteToBot: canInviteUsersToBot(bot?._asPeer()),
            backCaption: state.isBackButton ? backCaption.measure(L.navigation.back) : .null,
            backingScale: window?.backingScaleFactor ?? System.backingScale,
            badgePeer: browser == nil ? bot : nil
        ))
    }

    @discardableResult
    private func loadPage(url: String) -> PlatformWebLoad? {
        let navigation = URL(string: url).flatMap { webView?.load(PlatformWebRequest($0)) }
        inProgress = true
        publishViewState()
        return navigation
    }

    private func loadInitialPage(url: String) {
        trustedOriginState?.beginInitialNavigation(loadPage(url: url))
    }

    private func pageLoadFailed(_ error: PlatformWebLoadError) {
        guard let loadError = webAppPageLoadError(error) else { return }
        inProgress = false
        updatePageLoadError(loadError)
    }

    private func updatePageLoadError(_ error: RequestWebViewError?) { updateState { $0.error = error } }

    private func allowCapture(_ kind: PlatformWebCapture, _ reply: PlatformReply<PlatformWebCaptureAnswer>) {
        guard let peer = requestData?.bot else { return reply(.deny) }
        let accountId = context.peerId
        if FastSettings.botAccessTo(kind.rawValue, peerId: peer.id, accountId: accountId) { return reply(.allow) }
        let runConfirm: () -> Void = { [weak self] in
            let info = webAppAlertInformation { values in
                switch kind {
                case .camera: return L.webApp.accessVideo(values.insert(peer.displayTitle))
                case .microphone: return L.webApp.accessAudio(values.insert(peer.displayTitle))
                case .cameraAndMicrophone: return L.webApp.accessAudioVideo(values.insert(peer.displayTitle))
                }
            }
            guard let window = self?.window else { return reply(.deny) }
            LoomAppUI.ask(plain: info, ok: L.webApp.accessAllow, for: window) { answer in
                guard answer.ok else { return reply(.deny) }
                reply(.allow)
                FastSettings.allowBotAccessTo(kind.rawValue, peerId: peer.id, accountId: accountId)
            }
        }
        let permission: Signal<Bool, NoError>
        switch kind {
        case .camera: permission = requestMediaPermission(.video)
        case .microphone: permission = requestMediaPermission(.audio)
        case .cameraAndMicrophone:
            permission = combineLatest(requestMediaPermission(.video), requestMediaPermission(.audio)) |> map { $0 && $1 }
        }
        _ = permission.start(next: { if $0 { runConfirm() } else { reply(.deny) } })
    }

    private func decide(_ request: PlatformWebNavigationRequest, _ reply: PlatformReply<Bool>) {
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
            reply(false)
            if request.target != .subframe {
                notice("blockedMiniApps")
            }
            return
        }
        if request.isFromMainFrame, request.target == .mainFrame, let url = request.url {
            if bot != nil, url.absoluteString == "tg://resolve" { return reply(false) }
            let isTonConnect: Bool = if case .tonConnect = AppActions.perform(.browserClassifyLink, context, url.absoluteString) ?? .other { true } else { false }
            if isTonConnect || !webViews.canLoad(scheme: url.scheme ?? "") {
                reply(false)
                guard isTonConnect || hasRecentUserTouch else { return }
                AppActions.perform(.browserOpenLink, context, (url.absoluteString, window, true, { [weak self] in if !isTonConnect { self?.closeAnyway() } }))
                return
            }
        }
        guard request.isLink, let url = request.url else { return reply(true) }
        if let currentUrl = URL(string: self.url) {
            let linksRule = LockdownMode.effectiveRule(for: .links)
            if webAppOrigin(url: currentUrl) == webAppOrigin(url: url) || (linksRule == .allow && url.scheme == "tg") {
                if linksRule != .allow, request.target != .newWindow {
                    guard let window else { return reply(false) }
                    confirmLockdownCategory(for: window, category: .links, title: L.webpage.modalControllerOpenLinkTitle, information: url.absoluteString, action: L.webpage.modalControllerOpenLink, blockedInformation: L.lockdown.blockedLinks) { confirmed in
                        reply(confirmed && LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never)
                    }
                } else {
                    reply(true)
                }
                return
            }
        }
        AppActions.perform(.browserOpenLink, context, (url.absoluteString, window, true, { [weak self] in self?.closeAnyway() }))
        reply(false)
    }

    private var currentOrigin: String? { webView?.url.flatMap { webAppOrigin(url: $0) } }

    private func isTrustedMainFrameMessage(_ message: PlatformWebMessage, event: String) -> Bool {
        WebAppBridgeSecurity.accepts(event: event, sameOrigin: requestData?.sameOrigin == true, mainFrame: message.isMainFrame, trustedOrigins: trustedOrigins, messageOrigin: webAppOrigin(message.origin), currentOrigin: currentOrigin)
    }

    private func receive(_ message: PlatformWebMessage) {
        let context = self.context
        guard let window, LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never,
              let eventName = message.fields["eventName"] else { return }
        let rawData = message.fields["eventData"]
        let payload = MiniAppPayload(rawJSON: rawData)

        guard isTrustedMainFrameMessage(message, event: eventName) else {
            if let script = WebAppBridgeSecurity.rejectionScript(event: eventName, payload: payload, sameOrigin: requestData?.sameOrigin == true, mainFrame: message.isMainFrame, senderOrigin: webAppOrigin(message.origin)) {
                webView?.run(script, completion: nil)
            }
            return
        }

        switch eventName {
        case "web_app_data_send":
            if case .simple? = requestData, let requestData, let body = MiniAppBridgeRules.sendData(parsed: payload, isSimple: true) {
                sendAnswer(body, of: requestData)
            }
        case "web_app_read_text_from_clipboard":
            if let requestId = payload?.string("req_id") {
                let botId = bot?.id, isAttachMenu = fromMenu, isWhiteListed = isWhiteListedBot
                _ = (services.attached(botId) |> deliverOnMainQueue).start(next: { [weak self] activated in
                    guard let self else { return }
                    let fillData = (isAttachMenu || activated || isWhiteListed) && self.userGesture.consumeIfRecent(now: ProcessInfo.processInfo.systemUptime)
                    self.sendClipboardTextEvent(requestId: requestId, fillData: fillData)
                })
            }
        case "web_app_ready":
            delay(0.1, closure: { [weak self] in self?.webAppReady() })
        case "web_app_switch_inline_query":
            if let data = bot, let inline = MiniAppBridgeRules.switchInlineQuery(parsed: payload, botUsername: data.addressName) {
                let action: ChatInitialAction = .inputText(text: .init(inputText: inline.inputText), behavior: .automatic)
                updateState { $0.needConfirmation = false }
                if !inline.chatTypes.isEmpty {
                    LoomScreens.present("share.modal", context: context, native: ["request": ShareRequest.topic(inline.chatTypes) { [context] peerId, threadId in
                        if let threadId { AppActions.perform(.chatOpenTopic, context, (peerId, threadId, action)) } else { context.openChat(.peer(peerId), action: action, additional: true) }
                    }])
                    close()
                } else {
                    close()
                    context.openChat(.peer(data.id), action: action, additional: true)
                }
            }
        case "web_app_setup_main_button": updateBottomButton(.main, payload: payload)
        case "web_app_setup_secondary_button": updateBottomButton(.secondary, payload: payload)
        case "web_app_request_viewport": updateSize()
        case "web_app_expand": break
        case "web_app_close": closeAnyway()
        case "web_app_open_scan_qr_popup":
            notice("qrUnsupported")
            answerUnsupported(eventName)
        case "web_app_setup_closing_behavior": updateStateIfChanged { MiniAppChromeRules.applyClosingBehavior(payload, to: &$0) }
        case "web_app_open_popup": if let payload { showPopup(payload, in: window) }
        case "web_app_open_link":
            if let target = MiniAppBridgeRules.openLink(parsed: payload), userGesture.consumeIfRecent(now: ProcessInfo.processInfo.systemUptime) {
                let opensApp = !webViews.canLoad(scheme: target.scheme)
                if target.tryInstantView && LockdownMode.effectiveRule(for: .links) == .allow {
                    let signal = pendingToast(instantViewPage(account: context.account, url: target.url), for: window)
                    _ = signal.start(next: { [weak self] webPage in
                        guard let self else { return }
                        if let webPage { self.browser?.open(.instantView(url: target.url, webPage: webPage, anchor: nil)) }
                        else { AppActions.perform(.browserOpenLink, context, (target.url, self.window, opensApp, {})) }
                    })
                } else {
                    AppActions.perform(.browserOpenLink, context, (target.url, window, opensApp, {}))
                }
            }
        case "web_app_open_tg_link":
            if let pathFull = payload?.string("path_full"), let link = MiniAppBridgeRules.telegramLink(pathFull: pathFull, meUrlPrefix: context.meUrlPrefix) {
                AppActions.perform(.browserOpenTelegramLink, context, (link, window, {}))
            }
        case "web_app_setup_back_button": if let next = MiniAppChromeRules.nextBackButton(payload, current: isBackButton) { isBackButton = next }
        case "web_app_setup_settings_button": updateStateIfChanged { MiniAppChromeRules.applySettingsButton(payload, to: &$0) }
        case "web_app_open_invoice":
            if let slug = payload?.string("slug") {
                let origin = analyticsContext ?? Analytics.shared.unresolvedContext()
                invoiceAction.open(context: context, slug: slug, window: window, analyticsContext: origin, canPresent: { [weak self] in
                    self?.window === window
                }, completion: { [weak self] status in
                    self?.sendEvent(MiniAppEventReply.invoiceClosed(slug: slug, status: status))
                })
            }
        case "web_app_set_background_color": updateStateIfChanged { MiniAppChromeRules.applyBackgroundColor(payload, to: &$0, parseColor: WebAppColorHex.parse) }
        case "web_app_set_header_color": updateStateIfChanged { MiniAppChromeRules.applyHeaderColor(payload, to: &$0, parseColor: WebAppColorHex.parse) }
        case "web_app_set_bottom_bar_color": updateStateIfChanged { MiniAppChromeRules.applyBottomBarColor(payload, to: &$0, parseColor: WebAppColorHex.parse) }
        case "web_app_request_write_access": requestWriteAccess()
        case "web_app_request_phone": shareAccountContact()
        case "web_app_invoke_custom_method": if let call = MiniAppBridgeRules.customMethod(parsed: payload) { invokeCustomMethod(call) }
        case "web_app_biometry_get_info":
            if let biometryState { sendBiometricInfo(biometryState: biometryState) }
        case "web_app_biometry_request_access":
            guard let botPeer = requestData?.bot, var biometryState = self.biometryState else { return }
            var string = webAppBiometricTypeString(Platform.current.userVerification.biometry.kind) == "finger" ? L.webApp.biometryConfirmTouchId(botPeer.displayTitle) : L.webApp.biometryConfirmFaceId(botPeer.displayTitle)
            if let reason = payload?.string("reason") { string += "\n\n" + reason }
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
            switch MiniAppBridgeRules.biometryTokenUpdate(parsed: payload) {
            case .ignore: return
            case .invalid: sendEvent(MiniAppEventReply.biometryTokenUpdated(status: "failed")); return
            case let .update(token):
                guard let botPeer = requestData?.bot, biometryState?.accessGranted == true, let operation = biometryOperation.begin() else {
                    sendEvent(MiniAppEventReply.biometryTokenUpdated(status: "failed")); return
                }
                let accountId = context.peerId.toInt64(), botId = botPeer.id.toInt64(), store = biometryTokenStore, biometryOperation = self.biometryOperation
                DispatchQueue.global().async { [weak self] in
                    let result = Result { try store.set(token.isEmpty ? nil : Data(token.utf8), accountId: accountId, botId: botId, accessGranted: true, isCurrent: { biometryOperation.isCurrent(operation) }) }
                    DispatchQueue.main.async {
                        guard let self, self.biometryOperation.finish(operation), self.canSendSensitiveResponse, var state = self.biometryState, state.accessGranted else { return }
                        let succeeded: Bool = if case .success = result { true } else { false }
                        if succeeded { state.opaqueToken = token.isEmpty ? nil : .init(publicKey: Data(), data: Data()) }
                        let status = succeeded ? (token.isEmpty ? "removed" : "updated") : "failed"
                        self.sendEvent(MiniAppEventReply.biometryTokenUpdated(status: status))
                        self.sendBiometricInfo(biometryState: state)
                    }
                }
            }
        case "web_app_biometry_request_auth":
            guard let botPeer = requestData?.bot, biometryState?.accessGranted == true, let operation = biometryOperation.begin() else {
                sendEvent(MiniAppEventReply.biometryAuthRequested(status: "failed"))
                return
            }
            authenticateBiometricToken(bot: botPeer, operation: operation)
        case "web_app_share_to_story":
            if let share = MiniAppBridgeRules.shareToStory(parsed: payload) {
                let transfer = pendingToast(webAppMediaData(url: share.mediaUrl), for: window)
                |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
                |> map { data -> (Data, Bool)? in
                    guard let data else { return nil }
                    let encoded = isolatedCGImage(data: data).flatMap { Platform.current.pngData($0) }
                    return (encoded ?? data, encoded != nil)
                }
                |> deliverOnMainQueue
                _ = transfer.start(next: { [weak self] media in
                    guard let self else { return }
                    guard case let (data, isImage)? = media else {
                        self.notice("unknownError")
                        return
                    }
                    let tempFile = EngineTempBox.shared.tempFile(fileName: isImage ? "image.png" : "image.mp4")
                    if (try? data.write(to: URL(fileURLWithPath: tempFile.path), options: .atomic)) != nil,
                       let botPeer = self.bot, let window = self.window {
                        AppActions.perform(.browserUploadStory, context, (tempFile.path, botPeer, share.text, window))
                    }
                })
            }
        case "web_app_set_emoji_status": setEmojiStatus(payload)
        case "web_app_request_emoji_status_access": requestEmojiStatusAccess()
        case "web_app_request_file_download":
            switch MiniAppBridgeRules.downloadRequest(parsed: payload) {
            case .ignore: break
            case .reject: sendEvent(MiniAppEventReply.fileDownloadRequested(status: "cancelled"))
            case let .download(url, fileName, kind):
                guard let bot else { sendEvent(MiniAppEventReply.fileDownloadRequested(status: "cancelled")); break }
                if LockdownMode.effectiveRule(for: .riskyFiles) == .allow, #available(macOS 10.15, *) {
                    _ = (FileDownload.getFileSize(url: url) |> deliverOnMainQueue).start(next: { [weak self] fileSize in
                        self?.downloadFile(url: url, fileName: fileName, fileSize: webAppDownloadSizeText(fileSize), kind: kind, bot: bot, window: window)
                    })
                } else {
                    downloadFile(url: url, fileName: fileName, fileSize: "", kind: kind, bot: bot, window: window)
                }
            }
        case "web_app_send_prepared_message":
            if let id = payload?.string("id"), let bot {
                let origin = analyticsContext ?? Analytics.shared.unresolvedContext()
                preparedShareAction.open(context: context, bot: bot, id: id, window: window, analyticsContext: origin, canPresent: { [weak self] in
                    self?.window === window
                }, completion: { [weak self] failure in
                    if let failure { self?.sendEvent(MiniAppEventReply.preparedMessageFailed(error: failure)) }
                    else { self?.sendEvent(name: "prepared_message_sent", data: nil) }
                })
            }
        case "web_app_request_fullscreen":
            if let failure = WebAppMiniAppReply.fullscreenFailure(isFullScreen: window.isFullScreen) {
                sendEvent(name: failure.name, data: failure.data)
            } else {
                window.toggleFullScreen(nil)
            }
        case "web_app_exit_fullscreen": if window.isFullScreen { window.toggleFullScreen(nil) }
        case "web_app_request_safe_area": updateSafeArea()
        case "web_app_request_content_safe_area": updateContentSafeArea()
        case "web_app_request_location": requestLocation()
        case "web_app_check_location": checkLocation()
        case "web_app_open_location_settings": openLocationSettings()
        case "web_app_device_storage_save_key": handleStorage(.device, operation: .save, payload: payload)
        case "web_app_device_storage_get_key": handleStorage(.device, operation: .get, payload: payload)
        case "web_app_device_storage_clear": handleStorage(.device, operation: .clear, payload: payload)
        case "web_app_secure_storage_save_key": handleStorage(.secure, operation: .save, payload: payload)
        case "web_app_secure_storage_get_key": handleStorage(.secure, operation: .get, payload: payload)
        case "web_app_secure_storage_clear": handleStorage(.secure, operation: .clear, payload: payload)
        case "web_app_secure_storage_restore_key": handleStorage(.secure, operation: .restore, payload: payload)
        case "web_app_request_theme": sendThemeChangedEvent()
        case "web_app_verify_age":
            let configuredBot = context.appConfiguration.getStringValue("verify_age_bot_username", orElse: "")
            let minimumAge = context.appConfiguration.getGeneralValue("verify_age_min", orElse: 18)
            if let verified = MiniAppBridgeRules.verifyAge(parsed: payload, minimumAge: minimumAge, isVerifyAgeBot: MiniAppBridgeRules.isVerifyAgeBot(botUsername: bot?.addressName, configuredUsername: configuredBot)) {
                LoomAppUI.toast(verified ? L.verifyAge.alertPassedInfo : L.verifyAge.alertFailedInfo, title: verified ? L.verifyAge.alertPassedHeader : L.verifyAge.alertFailedHeader, for: context.hostWindow)
                FastSettings.lastAgeVerification = Date().timeIntervalSince1970
                guard verified else { break }
                services.enableSensitive()
                context.contentConfig.sensitiveContentEnabled = true
                NotificationCenter.default.post(name: NSNotification.Name("external_age_verify"), object: nil)
            }
        case "web_app_request_chat":
            if let requestId = payload?.string("req_id"), let botPeerId = bot?.id {
                _ = (services.button(botPeerId, requestId) |> deliverOnMainQueue).start(next: { [weak self] button in
                    guard let self else { return }
                    if case let .requestPeer(peerType, buttonId, maxQuantity) = button.action {
                        LoomPeerPicker.selectSpecificPeerForWebView(context: context, peerType: peerType, botPeerId: botPeerId, requestId: requestId, buttonId: buttonId, maxQuantity: maxQuantity, window: self.window ?? context.hostWindow, completion: { [weak self] success in
                            self?.sendEvent(MiniAppEventReply.requestedChat(requestId: requestId, sent: success))
                        })
                    } else {
                        self.sendEvent(MiniAppEventReply.requestedChat(requestId: requestId, sent: false))
                    }
                }, error: { [weak self] _ in
                    self?.sendEvent(MiniAppEventReply.requestedChat(requestId: requestId, sent: false))
                })
            }
        default: answerUnsupported(eventName)
        }
    }

    private func updateBottomButton(_ priority: WebpageModalState.ButtonState.Priority, payload: MiniAppPayload?) {
        var applied = false
        updateStateIfChanged { applied = MiniAppChromeRules.applyBottomButton(priority, payload: payload, to: &$0, parseColor: WebAppColorHex.parse); return applied }
        if applied { updateSize() }
    }

    private static func storageFailure(_ error: WebAppSecureStorage.Error) -> MiniAppStorageFailure {
        switch error {
        case .quotaExceeded: return .quota
        case .keyInvalid: return .key
        case .valueInvalid: return .value
        case .storageNotEmpty: return .storageNotEmpty
        default: return .unknown
        }
    }

    private func handleStorage(_ kind: MiniAppStorageKind, operation: MiniAppStorageOperation, payload: MiniAppPayload?) {
        switch MiniAppBridgeRules.storageRequest(kind: kind, operation: operation, parsed: payload, hasBot: bot != nil) {
        case .ignore: return
        case let .fail(requestId, error): sendStorageFailure(kind, requestId: requestId, error: error)
        case let .clear(requestId): if let botId = bot?.id { clearStorage(kind, botId: botId, requestId: requestId) }
        case let .get(requestId, key): if let botId = bot?.id { getStorageValue(kind, botId: botId, requestId: requestId, key: key) }
        case let .save(requestId, key, value): if let botId = bot?.id { saveStorageValue(kind, botId: botId, requestId: requestId, key: key, value: value) }
        case let .restore(requestId, key): if let botId = bot?.id { restoreStorageValue(botId: botId, requestId: requestId, key: key) }
        }
    }

    private func sendStorageFailure(_ kind: MiniAppStorageKind, requestId: String, error: MiniAppStorageFailure) {
        sendEvent(MiniAppEventReply.storageFailed(kind: kind, requestId: requestId, error: error))
    }

    private func saveStorageValue(_ kind: MiniAppStorageKind, botId: EnginePeer.Id, requestId: String, key: String, value: String?) {
        let signal: Signal<Never, MiniAppStorageFailure> = switch kind {
        case .device:
            services.write(botId, key, value) |> mapError { if case .quotaExceeded = $0 { return .quota }; return .unknown }
        case .secure:
            WebAppSecureStorage.setValue(account: .init(context), botId: botId, key: key, value: value) |> mapError(Self.storageFailure)
        }
        _ = (signal |> deliverOnMainQueue).start(error: { [weak self] in
            self?.sendStorageFailure(kind, requestId: requestId, error: $0)
        }, completed: { [weak self] in
            self?.sendEvent(MiniAppEventReply.storageKeySaved(kind: kind, requestId: requestId))
        })
    }

    private func getStorageValue(_ kind: MiniAppStorageKind, botId: EnginePeer.Id, requestId: String, key: String) {
        let next: (String?) -> Void = { [weak self] value in
            self?.sendEvent(MiniAppEventReply.storageKeyReceived(kind: kind, requestId: requestId, value: value))
        }
        switch kind {
        case .device:
            _ = (services.read(botId, key) |> deliverOnMainQueue).start(next: next)
        case .secure:
            _ = (WebAppSecureStorage.getValue(account: .init(context), botId: botId, key: key) |> deliverOnMainQueue).start(next: next, error: { [weak self] error in
                if case .canRestore = error {
                    self?.sendEvent(MiniAppEventReply.storageKeyReceived(kind: kind, requestId: requestId, value: nil, canRestore: true))
                } else {
                    self?.sendStorageFailure(kind, requestId: requestId, error: Self.storageFailure(error))
                }
            })
        }
    }

    private func restoreStorageValue(botId: EnginePeer.Id, requestId: String, key: String) {
        _ = (WebAppSecureStorage.checkRestoreAvailability(account: .init(context), botId: botId, key: key) |> deliverOnMainQueue).start(next: { [weak self] storedKeys in
            guard let self else { return }
            if storedKeys.isEmpty {
                self.sendStorageFailure(.secure, requestId: requestId, error: .restoreUnavailable)
            } else {
                self.openSecureBotStorageTransfer(requestId: requestId, key: key, storedKeys: storedKeys)
            }
        }, error: { [weak self] error in
            self?.sendStorageFailure(.secure, requestId: requestId, error: Self.storageFailure(error))
        })
    }

    private func clearStorage(_ kind: MiniAppStorageKind, botId: EnginePeer.Id, requestId: String) {
        let completed: () -> Void = { [weak self] in self?.sendEvent(MiniAppEventReply.storageCleared(kind: kind, requestId: requestId)) }
        switch kind {
        case .device:
            _ = (services.clear(botId) |> deliverOnMainQueue).start(completed: completed)
        case .secure:
            _ = (WebAppSecureStorage.clearStorage(account: .init(context), botId: botId) |> deliverOnMainQueue).start(error: { [weak self] in
                self?.sendStorageFailure(kind, requestId: requestId, error: Self.storageFailure($0))
            }, completed: completed)
        }
    }

    private func sendClipboardTextEvent(requestId: String, fillData: Bool) {
        let text = fillData ? (Platform.current.pasteboard.string(forType: .string) ?? "") : nil
        sendEvent(MiniAppEventReply.clipboardTextReceived(requestId: requestId, text: text))
    }

    private func openSecureBotStorageTransfer(requestId: String, key: String, storedKeys: [WebAppSecureStorage.ExistingKey]) {
        guard let window, let bot else { return }
        let botId = bot.id
        let completion: (String?) -> Void = { [weak self] uuid in
            guard let self, self.canSendSensitiveResponse else { return }
            guard let uuid else {
                self.sendStorageFailure(.secure, requestId: requestId, error: .restoreCancelled)
                return
            }
            _ = (WebAppSecureStorage.transferAllValues(account: .init(self.context), fromUuid: uuid, botId: botId) |> deliverOnMainQueue).start(error: { [weak self] _ in
                self?.sendStorageFailure(.secure, requestId: requestId, error: .unknown)
            }, completed: { [weak self] in
                guard let self else { return }
                _ = (WebAppSecureStorage.getValue(account: .init(self.context), botId: botId, key: key) |> deliverOnMainQueue).start(next: { [weak self] value in
                    self?.sendEvent(MiniAppEventReply.storageKeyRestored(requestId: requestId, value: value))
                    self?.notice("dataTransferred")
                }, error: { [weak self] _ in
                    self?.sendStorageFailure(.secure, requestId: requestId, error: .unknown)
                })
            })
        }
        let result = PlatformReply(fallback: nil, completion)
        LoomScreens.present("webapp.transferdata", context: context, state: ["model": .record([
            "bot": WebAppLoomPeer.model(bot), "botId": .string(String(bot.id.toInt64())),
            "accounts": .list(storedKeys.map { .record(["name": .string($0.accountName), "timestamp": .int(Int($0.timestamp))]) })
        ])], native: ["avatarPeers": [bot._asPeer()]], window: window, onResult: { value in
            if let index = value.asInt, storedKeys.indices.contains(index) { result(storedKeys[index].uuid) }
        })
    }

    private func sendThemeChangedEvent() {
        let hexParams = generateWebAppThemeParams(theme).compactMapValues { ($0 as? Int32).map { WebAppColorHex.rgb(UInt32(bitPattern: $0)).uppercased() } }
        sendEvent(MiniAppEventReply.themeChanged(hexParams: hexParams))
    }

    private func setEmojiStatus(_ data: MiniAppPayload?) {
        guard acceptsLocationRequests, !emojiStatusAction.isPending, hasRecentUserTouch else { return }
        let parameters: BrowserEmojiStatusAction.Parameters
        switch MiniAppBridgeRules.parseEmojiStatus(parsed: data, timestamp: context.timestamp) {
        case let .success(value): parameters = value
        case let .failure(error): sendEvent(MiniAppEventReply.emojiStatusFailed(error: error)); return
        }
        guard let bot, let window else { sendEvent(MiniAppEventReply.emojiStatusFailed(error: .unknownError)); return }
        emojiStatusAction.open(context: context, bot: bot, parameters: parameters, window: window, canPresent: makeCanPresent(botId: bot.id, window: window), completion: { [weak self] error in
            if let error { self?.sendEvent(MiniAppEventReply.emojiStatusFailed(error: error)) }
            else { self?.sendEvent(name: "emoji_status_set", data: nil) }
        })
    }

    private func requestEmojiStatusAccess() {
        guard acceptsLocationRequests, hasRecentUserTouch else { return }
        guard let bot, let window else { sendEvent(MiniAppEventReply.emojiStatusAccessRequested(status: "cancelled")); return }
        emojiPermissionAction.open(context: context, bot: bot, window: window, canPresent: makeCanPresent(botId: bot.id, window: window), completion: { [weak self] status in
            self?.sendEvent(MiniAppEventReply.emojiStatusAccessRequested(status: status))
        })
    }

    private func openLocationSettings() {
        guard acceptsLocationRequests, let botId = bot?.id, userGesture.consumeIfRecent(now: ProcessInfo.processInfo.systemUptime) else { return }
        context.openProfile(botId)
        (context.hostWindow as? PageWindow)?.makeKeyAndOrderFront(nil)
    }

    private func checkLocation() {
        guard acceptsLocationRequests, let botId = bot?.id else { return }
        locationAction.check(context: context, botId: botId, canPresent: { [weak self] in
            self?.acceptsLocationRequests == true && self?.bot?.id == botId
        }, completion: { [weak self] data in
            self?.sendEvent(name: "location_checked", data: MiniAppEventReply.encodeObject(data))
        })
    }

    private func requestLocation() {
        guard acceptsLocationRequests else { return }
        guard let bot, let window else { sendEvent(name: "location_requested", data: MiniAppEventReply.encodeObject(["available": false])); return }
        locationAction.open(context: context, bot: bot, window: window, canPresent: makeCanPresent(botId: bot.id, window: window), completion: { [weak self, weak window] data, error in
            guard let self, window != nil else { return }
            if let error {
                switch error {
                case .denied, .restricted: self.notice("locationDenied")
                case .wifiRequired: self.notice("locationWifi")
                default: self.notice("locationDisabled")
                }
            }
            self.sendEvent(name: "location_requested", data: MiniAppEventReply.encodeObject(data))
        })
    }

    private func downloadFile(url: String, fileName: String, fileSize: String, kind: MiniAppDownloadKind, bot: EnginePeer, window: PageWindow) {
        let title: String
        switch kind {
        case .photo: title = L.webapp.documentDownloadPhotoTitle
        case .video: title = L.webapp.documentDownloadVideoTitle
        case .file: title = L.webapp.documentDownload
        }
        let downloadKind = kind.savedNoticeKind
        let context = self.context
        let cancelDownload: () -> Void = { [weak self] in
            self?.sendEvent(MiniAppEventReply.fileDownloadRequested(status: "cancelled"))
        }
        let performDownload: () -> Void = { [weak self, window] in
            guard let self else { return }
            guard LockdownMode.effectiveRule(for: .riskyFiles) != .never, LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else {
                cancelDownload()
                self.notice("blockedDownloads")
                return
            }
            self.sendEvent(MiniAppEventReply.fileDownloadRequested(status: "downloading"))
            _ = pendingToast(webAppMediaData(url: url), for: window).startStandalone(next: { [weak self, weak window] data in
                guard let self, let window else { return }
                guard let data else {
                    self.notice("unknownError")
                    return
                }
                let tempFile = EngineTempBox.shared.tempFile(fileName: fileName)
                let fileURL = URL(fileURLWithPath: tempFile.path)
                let rule = LockdownMode.effectiveRule(for: .riskyFiles)
                if rule == .never || LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
                    EngineTempBox.shared.dispose(tempFile)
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
                        EngineTempBox.shared.dispose(tempFile)
                        self.notice("unknownError")
                    }
                    return
                }
                try? data.write(to: fileURL, options: .atomic)
                FeatureFilePanelsHooks.savePanel(file: tempFile.path, named: fileName, for: window, completion: { [weak window] path in
                    guard let window else { return }
                    AppActions.perform(.featureShowSavedToDownloads, context, (window, downloadKind, {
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
            presentLockdownActionConfirmation(for: window, title: L.webpage.modalControllerDownloadFileFromMiniAppTitle, information: L.webpage.modalControllerDownloadFileInfo(bot.displayTitle, fileName), action: L.webpage.modalControllerDownload) { confirmed in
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
            self?.sendEvent(MiniAppEventReply.writeAccessRequested(allowed: $0))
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
            self?.sendEvent(MiniAppEventReply.phoneRequested(sent: $0))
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
        window != nil && WebAppBridgeSecurity.permitsResponse(event: "biometry_auth_requested", sameOrigin: true, trustedOrigins: trustedOrigins, currentOrigin: currentOrigin)
    }

    private func authenticateBiometricToken(bot: EnginePeer, operation: UInt64, importLegacy: Bool = false) {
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
                            self.sendEvent(MiniAppEventReply.biometryAuthRequested(status: "failed"))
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
                let reply: MiniAppAnswer.Event
                if case let .success(value?) = result, let token = String(data: value, encoding: .utf8) {
                    reply = MiniAppEventReply.biometryAuthRequested(status: "authorized", token: token)
                    state.opaqueToken = .init(publicKey: Data(), data: Data())
                } else {
                    reply = MiniAppEventReply.biometryAuthRequested(status: "failed")
                }
                self.sendEvent(reply)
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
        if self.biometryState != biometryState, let bot = requestData?.bot { services.setBiometry(bot.id, biometryState) }
        self.biometryState = biometryState
        sendEvent(MiniAppEventReply.biometryInfo(available: available, type: type, accessRequested: biometryState.accessRequested, accessGranted: biometryState.accessGranted, tokenSaved: tokenSaved, deviceId: FastSettings.defaultUUID()?.uuidString))
    }

    private func invokeCustomMethod(_ call: MiniAppCustomMethod) {
        guard let peerId = bot?.id else { sendEvent(MiniAppEventReply.customMethodFailed(requestId: call.requestId)); return }
        _ = (services.invoke(peerId, call.method, call.params) |> deliverOnMainQueue).start(next: { [weak self] result in
            self?.sendEvent(MiniAppEventReply.customMethodInvoked(requestId: call.requestId, resultJSON: result))
        }, error: { [weak self] _ in
            self?.sendEvent(MiniAppEventReply.customMethodFailed(requestId: call.requestId))
        })
    }

    /// The page stays open until Telegram accepts the answer. A page that the person closes first does not take the answer back.
    private func sendAnswer(_ body: String, of request: WebpageModalRequestData) {
        guard !isSendingAnswer else { return }
        isSendingAnswer = true
        _ = (services.send(request.bot.id, request.buttonText, body) |> deliverOnMainQueue).start(error: { [weak self, weak context] _ in
            guard let self else {
                if let context { LoomAppUI.toast(L.unscoped.unknownError, for: context.hostWindow) }
                return
            }
            self.isSendingAnswer = false
            if let window = self.window { LoomAppUI.info(L.unscoped.unknownError, title: request.bot.displayTitle, plain: true, for: window) }
        }, completed: { [weak self] in
            guard let self else { return }
            self.isSendingAnswer = false
            self.updateState { $0.needConfirmation = false }
            self.close()
        })
    }

    private func webAppReady() {
        inProgress = false; sendThemeChangedEvent(); publishViewState()
    }

    private func updateSafeArea() { sendEvent(MiniAppEventReply.safeAreaChanged(top: window?.isFullScreen == true ? 60 : 0)) }
    private func updateContentSafeArea() { sendEvent(MiniAppEventReply.contentSafeAreaChanged(top: 0)) }
    private func updateSize() { sendEvent(name: "viewport_changed", data: nil) }

    private func updateVisibility() {
        guard let event = visibility.update(hasWindow: observedWindow != nil, isMinimized: windowWatch.state.isMinimized) else { return }
        sendEvent(event)
    }

    private func answerUnsupported(_ request: String) {
        guard let event = MiniAppAnswer.unsupported(request) else { return }
        sendEvent(event)
    }

    private func showPopup(_ payload: MiniAppPayload, in window: PageWindow) {
        guard let popup = MiniAppBridgeRules.popup(parsed: payload, defaultTitle: appName) else { return }
        let entries: [Value] = popup.buttons.map { button in
            var fields: [String: Value] = ["type": .string(button.kind.rawValue), "id": .string(button.id)]
            if let title = button.title { fields["title"] = .string(title) }
            return .record(fields)
        }
        let result = PlatformReply<String?>(fallback: nil) { [weak self] in self?.popupDidClose($0) }
        if let controller = LoomScreens.modal("webapp.popup", context: context, state: [
            "title": .string(popup.title),
            "popup": .record(["message": .string(popup.message), "buttons": .list(entries)]),
        ], onResult: { value in
            if case let .record(fields) = value { result(fields["id"]?.asString) }
        }, onClose: { result(nil) }) {
            LoomScreens.present(controller, for: window)
        }
    }

    private func popupDidClose(_ id: String?) { sendEvent(MiniAppEventReply.popupClosed(buttonId: id)) }
    private func sendEvent(_ event: MiniAppAnswer.Event) { sendEvent(name: event.name, data: event.data) }

    func sendEvent(name: String, data: String?) {
        if !Thread.isMainThread {
            Queue.mainQueue().async { [weak self] in self?.sendEvent(name: name, data: data) }
            return
        }
        guard WebAppBridgeSecurity.permitsResponse(event: name, sameOrigin: requestData?.sameOrigin == true, trustedOrigins: trustedOrigins, currentOrigin: currentOrigin),
              let script = WebAppBridgeSecurity.responseScript(event: name, data: data, sameOrigin: requestData?.sameOrigin == true, origin: currentOrigin) else { return }
        webView?.run(script, completion: nil)
    }

    func pressMainButton() { if MiniAppChromeRules.canPress(stateValue.with { $0.main }) { sendEvent(name: "main_button_pressed", data: nil) } }
    func pressSecondaryButton() { if MiniAppChromeRules.canPress(stateValue.with { $0.secondary }) { sendEvent(name: "secondary_button_pressed", data: nil) } }

    func backButtonPressed() { sendEvent(name: "back_button_pressed", data: nil) }
    func settingsPressed() { sendEvent(name: "settings_button_pressed", data: nil) }
    func toggleFullscreen() { window?.toggleFullScreen(nil) }

    func fullscreenChanged(_ isFullscreen: Bool) {
        sendEvent(MiniAppEventReply.fullscreenChanged(isFullscreen))
        publishViewState()
    }

    func inviteToBot() {
        guard case let .user(bot)? = bot, canInviteUsersToBot(bot), let window else { return }
        LoomPeerPicker.presentBotInvite(context: context, window: window, bot: bot)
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
        browser?.dropWaiting()
        biometryOperation.cancel()
        userGesture.reset()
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
            webView?.reload()
        }
        sendThemeChangedEvent()
        publishViewState()
    }

    var agentWebView: PlatformWebView? { webView }

    func agentInfo(id: Int) -> MiniAppAgentInfo {
        let state = stateValue.with { $0 }
        return MiniAppAgentInfo(id: id, kind: "mini_app", title: state.title ?? title, url: webView?.url?.absoluteString ?? url, bot: bot?.addressName ?? bot?.displayTitle, mainButton: MiniAppChromeRules.visibleButtonText(state.main), secondaryButton: MiniAppChromeRules.visibleButtonText(state.secondary), hasBackButton: state.isBackButton, hasSettings: state.hasSettings, isFront: MiniAppAgentBridge.isFront(controller?.isLoaded() == true ? controller?.view : nil))
    }

    func agentPress(_ control: MiniAppAgentControl) -> Bool {
        let state = stateValue.with { $0 }
        switch control {
        case .main: guard MiniAppChromeRules.canPress(state.main) else { return false }; pressMainButton()
        case .secondary: guard MiniAppChromeRules.canPress(state.secondary) else { return false }; pressSecondaryButton()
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
