import WebKit; import PlatformServices
import BrowserFind
import LockdownDialogs
import InAppSettings
import InputDataUI
import LockdownMode
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import LoomAppKit

func WebsitePage(context: any AccountContextProtocol, url: String, browser: BrowserLinkManager, environment: LoomUIEnvironment? = nil) -> WebpageModalPage? {
    guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let page = WebsiteSession(context: context, url: url, browser: browser)
    guard let login = BrowserHooks.shared.linkAuthorization?(context, { [weak page] token in page?.consumeLogin(token) }) else { return nil }
    page.login = login
    let media: LoomNativeControlFactory = { [weak page] element, _ in element.style.image == "website:page" ? page?.control : nil }
    guard let controller = LoomScreens.controller("webapp.website", environment: environment, account: context,
        state: ["source": .string(login.key), "address": .string(url)], native: ["media": media],
        onResult: { _ in browser.close(confirm: false) }) as? LoomScreenController else { return nil }
    page.attach(controller)
    return WebpageModalPage(controller: controller, page: page)
}

private final class WebsiteWebView: WKWebView {
    var onWindowChange: ((Window?) -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window as? Window)
    }
}

private final class WebsiteControl: LoomNativeControl {
    let webView: WebsiteWebView
    var view: NSView { webView }
    init(webView: WebsiteWebView) { self.webView = webView }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if let color = theme.colors["background"] {
            webView.setUnderPageBackground(color)
        }
    }
}

private final class WebsiteSession: NSObject, BrowserPage, WKNavigationDelegate, WKUIDelegate, MiniAppAgentPage {
    private let context: any AccountContextProtocol
    private let url: String
    private let browser: BrowserLinkManager
    private weak var screen: LoomScreenController?

    private var currentState: WebpageModalState {
        didSet {
            state.set(currentState)
            if currentState.url != oldValue.url || currentState.isBackButton != oldValue.isBackButton {
                publishLocation()
            }
        }
    }
    private let state: ValuePromise<WebpageModalState>
    private var backList: [WKBackForwardListItem] = []
    private var forwardList: [WKBackForwardListItem] = []

    private let faviconDisposable = MetaDisposable()
    var login: (key: String, cancel: () -> Void, close: () -> Void)?
    private var pendingLogin: (token: String, url: String, origin: String?)?
    private var observations: [NSKeyValueObservation] = []
    private var fullScreenObserver: NSObjectProtocol?
    private var enteredFullScreen = false
    private var didLoad = false
    private var documentID = UUID()
    private var oauthRequestID: UUID?
    private weak var escapeWindow: Window?

    private lazy var webView = makeWebView()
    fileprivate lazy var control = WebsiteControl(webView: webView)
    private lazy var findTargetStorage = WebKitPageFindTarget { [weak self] in self?.webView }
    var findTarget: (any BrowserPageFindTarget)? { findTargetStorage }
    var window: Window? { screen?.window }

    init(context: any AccountContextProtocol, url: String, browser: BrowserLinkManager) {
        self.context = context
        self.url = url
        self.browser = browser
        let initialState = WebpageModalState(backgroundColor: "#00000000", favicon: browser.getExternal()?.favicon, isSite: true, title: URL(string: url)?.host ?? "", url: url)
        self.currentState = initialState
        self.state = ValuePromise(initialState)
        super.init()
    }

    deinit {
        escapeWindow?.removeAllHandlers(for: self)
        removeFullScreenObserver()
        observations.forEach { $0.invalidate() }
        faviconDisposable.dispose()
        login?.close()
    }

    var externalState: Signal<WebpageModalState, NoError> {
        state.get()
    }

    private func publishLocation() {
        let address = currentState.url ?? url
        let parsed = URL(string: address)
        let parts = parsed.flatMap(BrowserHooks.shared.urlWithoutScheme)
        send("location", [.string(address), parsed?.scheme.map(Value.string) ?? .null,
            parts.map { .string($0.0) } ?? .null, parts.map { .string($0.1) } ?? .null, .bool(currentState.isBackButton)])
    }

    func attach(_ controller: LoomScreenController) {
        screen = controller
        controller.isEmbeddedPage = true
        controller.onPublish = { [weak self] value in
            guard let self, let args = value.asList, let command = args.first?.asString else { return }
            switch command {
            case "load": load()
            case "fullscreen": enterFullscreen()
            case "popup":
                if args.count == 2, let url = args[1].asString { openPopup(url) }
            case "reply":
                if args.count == 3, let event = args[1].asString { reply(event, url: args[2].asString) }
            default: navigate(command, target: args.count > 1 ? args[1] : .null)
            }
        }
    }

    private func send(_ event: String, _ arguments: [Value] = []) {
        _ = screen?.handle(event, arguments)
    }

    func menuItems() -> Value {
        send("menuRequested")
        return screen?.currentState["menu"] ?? .list([])
    }

    func menuPick(_ id: Value) {
        send("menuPicked", [id])
    }

    func backButtonPressed() { send("back") }
    func reloadPage() { send("reload") }
    func add(_ tab: BrowserTabData.Data) -> Bool { false }

    func load() {
        guard !didLoad else { return }
        didLoad = true
        publishLocation()
        MiniAppAgentBridge.register(self)
        guard let url = URL(string: url) else { return }
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    private func windowChanged(_ window: Window?) {
        if let previous = escapeWindow, previous !== window {
            previous.removeAllHandlers(for: self)
        }
        escapeWindow = window
        window?.set(escape: { [weak self] _ -> KeyHandlerResult in
            self?.send("escape")
            return .invoked
        }, with: self, priority: .modal)
    }

    private func makeWebView() -> WebsiteWebView {
        let configuration = WKWebViewConfiguration.sharingAppLifetimeProcessPool()
        let proxyServerHost = context.appConfiguration.getStringValue("ton_proxy_address", orElse: "magic.org")
        configuration.setURLSchemeHandler(TonSchemeHandler(proxyServerHost: proxyServerHost), forURLScheme: "tonsite")
        let userContent = configuration.userContentController
        userContent.addUserScript(WKUserScript(source: videoSource, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        userContent.addUserScript(WKUserScript(source: WebAppBridgeSecurity.loginProxySource, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        userContent.add(WeakScriptMessageHandler { [weak self] message in
            guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
                  body["eventName"] as? String == "oauth_request" else { return }
            self?.receiveLogin(body["url"] as? String)
        }, name: "performAction")

        let accountId = context.account.id.int64
        if #available(macOS 14.0, *), !FastSettings.isDefaultAccount(accountId), let uuid = FastSettings.getUUID(accountId) {
            configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: uuid)
        }
        LockdownMode.applyWebLockdown(to: configuration)
        if FastSettings.debugWebApp {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }

        let view = WebsiteWebView(frame: .zero, configuration: configuration)
        view.onWindowChange = { [weak self] in self?.windowChanged($0) }
        view.allowsLinkPreview = true
        if #available(macOS 12.0, *) { view.underPageBackgroundColor = theme.colors.listBackground.nsColor }
        view.navigationDelegate = self
        view.uiDelegate = self
        observations = [
            view.observe(\.title) { [weak self] v, _ in self?.currentState.title = v.title ?? "" },
            view.observe(\.url) { [weak self] v, _ in if let url = v.url { self?.currentState.url = url.absoluteString } },
            view.observe(\.canGoBack) { [weak self] v, _ in self?.currentState.isBackButton = v.canGoBack },
        ]
        return view
    }

    func navigate(_ command: String, target: Value) {
        switch command {
        case "back": webView.goBack()
        case "forward": webView.goForward()
        case "reload": webView.reload()
        case "stop": webView.stopLoading()
        case "backHistory", "forwardHistory":
            let items = command == "backHistory" ? backList : forwardList
            if let index = target.asInt, items.indices.contains(index) {
                webView.go(to: items[index])
            }
        case "address":
            guard let address = target.asString, let url = URL(string: BrowserHooks.shared.explicitUrl(address)) else { return }
            confirmLockdownCategory(for: window ?? context.window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { [weak self] confirmed in
                if confirmed { self?.webView.load(URLRequest(url: url)) }
            }
        default: break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard LockdownMode.effectiveRule(for: .links, scope: .baseline) != .allow,
              navigationAction.navigationType == .linkActivated, navigationAction.targetFrame != nil,
              let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        guard let window else {
            decisionHandler(.cancel)
            return
        }
        confirmLink(url.absoluteString, in: window) { decisionHandler($0 ? .allow : .cancel) }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            send("popup", [.string(url.absoluteString)])
        }
        return nil
    }

    func openPopup(_ url: String) {
        switch AppActions.perform(.browserClassifyLink, context, url) ?? .other {
        case let .tonsite(link):
            if LockdownMode.effectiveRule(for: .links, scope: .baseline) == .allow {
                browser.open(.tonsite(url: link))
            } else if let window {
                confirmLink(link, in: window) { [weak self] confirmed in
                    if confirmed { self?.browser.open(.tonsite(url: link)) }
                }
            }
        default:
            AppActions.perform(.browserOpenLink, context, (url, window, false, {}))
        }
    }

    private func confirmLink(_ url: String, in window: Window, completion: @escaping (Bool) -> Void) {
        confirmLockdownCategory(for: window, category: .links, title: L.website.controllerOpenLinkTitle, information: url, action: L.website.controllerOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true, completion: completion)
    }

    func webViewDidClose(_ webView: WKWebView) { send("webClosed") }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        documentID = UUID()
        oauthRequestID = nil
        pendingLogin = nil
        login?.cancel()
        faviconDisposable.set(nil)
        currentState.error = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView.url?.isFileURL == true { send("fileLoaded") }
        backList = webView.backForwardList.backList
        forwardList = webView.backForwardList.forwardList
        loadFavicon()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let generic = [-1003, -1100, 102].contains((error as NSError).code)
        currentState.error = generic ? .generic : nil
    }

    func enterFullscreen() {
        guard !enteredFullScreen, webView.url?.isFileURL == true, let window, !window.isFullScreen else { return }
        enteredFullScreen = true
        fullScreenObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidExitFullScreen), object: window, queue: .main) { [weak self] _ in
            self?.removeFullScreenObserver()
            self?.send("fullscreenExited")
        }
        window.toggleFullScreen(nil)
    }

    private func removeFullScreenObserver() {
        if let observer = fullScreenObserver {
            NotificationCenter.default.removeObserver(observer)
            fullScreenObserver = nil
        }
    }

    private var oauthOrigin: String? {
        guard let url = webView.url ?? URL(string: currentState.url ?? self.url),
              let scheme = url.scheme, let host = url.host else { return nil }
        return url.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
    }

    private func receiveLogin(_ url: String?) {
        guard let url, url.utf8.count <= 65536 else {
            send("oauthRequest", [""])
            return
        }
        let token = UUID().uuidString
        pendingLogin = (token, url, oauthOrigin)
        send("oauthRequest", [.string(token)])
    }

    func consumeLogin(_ token: String) -> (url: String, origin: String?, reply: (MessageActionUrlAuthResult) -> Void)? {
        guard let request = pendingLogin, request.token == token, request.origin == oauthOrigin else { return nil }
        pendingLogin = nil
        let url = request.url
        let origin = request.origin
        let document = documentID
        let requestID = UUID()
        oauthRequestID = requestID
        let isCurrent: (WebsiteSession) -> Bool = {
            $0.documentID == document && $0.oauthOrigin == origin && $0.oauthRequestID == requestID
        }
        return (url, origin, { [weak self] result in
            guard let self, isCurrent(self) else { return }
            switch result {
            case let .accepted(url): self.sendOAuthResult(true, url: url)
            case .default: self.sendOAuthResult(false, url: nil)
            case let .request(domain, bot, clientData, flags, matchCodes, userIdHint):
                AppActions.perform(.browserShowLoginWidget, self.context, (domain, bot, clientData, flags, matchCodes, userIdHint, url, origin, { [weak self] result in
                    guard let self else { return }
                    guard self.oauthOrigin == origin else {
                        self.send("oauthResult", [.bool(false), .null])
                        return
                    }
                    guard isCurrent(self) else { return }
                    if case let .accepted(url) = result {
                        self.sendOAuthResult(true, url: url)
                    } else {
                        self.sendOAuthResult(false, url: nil)
                    }
                }))
            }
        })
    }

    private func sendOAuthResult(_ accepted: Bool, url: String?) {
        oauthRequestID = nil
        send("oauthResult", [.bool(accepted), url.map(Value.string) ?? .null])
    }

    func reply(_ event: String, url: String?) {
        let data = url.flatMap { try? JSONSerialization.data(withJSONObject: ["result_url": $0]) }
            .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        let name = WebAppBridgeSecurity.javaScriptString(event)
        let script = "window.TelegramGameProxy && window.TelegramGameProxy.receiveEvent && window.TelegramGameProxy.receiveEvent(\(name), \(data))"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func loadFavicon() {
        let document = documentID
        let script = """
        Array.from(document.querySelectorAll('link[rel][href]')).filter(link =>
            link.rel === 'icon' || link.rel === 'shortcut icon' || link.rel.startsWith('apple-touch-icon')
        ).map(link => ({url: link.getAttribute('href'), sizes: link.getAttribute('sizes')}))
        """
        webView.evaluateJavaScript(script) { [weak self] result, _ in
            guard let self, self.documentID == document, let links = result as? [[String: Any]] else { return }
            let candidates = links.compactMap { link -> (url: URL, width: Int32)? in
                guard let href = link["url"] as? String,
                      let url = URL(string: href, relativeTo: self.webView.url)?.absoluteURL else { return nil }
                let dimensions = (link["sizes"] as? String)?.split(separator: "x") ?? []
                let width = dimensions.count == 2 && Int32(dimensions[1]) != nil ? Int32(dimensions[0]) ?? 0 : 0
                return (url, width)
            }
            let fallback = self.webView.url?.deletingPathExtension().appendingPathComponent("favicon.ico")
            guard let url = candidates.max(by: { $0.width < $1.width })?.url ?? fallback else { return }
            let size = NSMakeSize(20, 20)
            self.faviconDisposable.set((fetchFavicon(context: self.context, url: url.absoluteString, size: size)
            |> deliverOnMainQueue).startStrict(next: { [weak self] favicon in
                guard let self, self.documentID == document else { return }
                self.currentState.favicon = favicon
            }))
        }
    }

    var agentWebView: WKWebView? { didLoad ? webView : nil }

    func agentInfo(id: Int) -> MiniAppAgentInfo {
        let title = currentState.title ?? ""
        return MiniAppAgentInfo(id: id, kind: "website", title: title.isEmpty ? localizedString("WebAppUI.WebsiteController") : title, url: currentState.url ?? url, bot: nil, mainButton: nil, secondaryButton: nil, hasBackButton: currentState.isBackButton, hasSettings: false, isFront: MiniAppAgentBridge.isFront(agentWebView))
    }

    func agentPress(_ control: MiniAppAgentControl) -> Bool {
        switch control {
        case .back:
            guard currentState.isBackButton else { return false }
            backButtonPressed()
        case .reload: reloadPage()
        case .close: send("agentClose")
        case .main, .secondary, .settings: return false
        }
        return true
    }
}
