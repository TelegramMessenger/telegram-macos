import Cocoa
import WebKit
import ModalAlerts
import LockdownDialogs
import InAppSettings
import InputDataUI
import Localization
import LockdownMode
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

enum WebsiteLoomLibrary {
    static let mediaName = "website:page"

    struct Capabilities {
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let page: BrowserPage
        let attach: (ViewController) -> Void
        let onResult: (Value) -> Void
    }

    static func make(context: any AccountContextProtocol, url: String, browser: BrowserLinkManager) -> Capabilities {
        let session = WebsiteSession(context: context, url: url, browser: browser)
        let libraries = LoomLibraries([LoomTelegramLibraries.website])
        libraries.implementSource("website.state") { _, _, update in
            let disposable = session.state.get().start(next: { update(record($0)) })
            return { disposable.dispose() }
        }
        libraries.implementAction("website.load") { _, _ in session.load() }
        libraries.implementAction("website.navigate") { args, _ in
            session.navigate(args[0].text, target: args[1])
        }
        libraries.implementAction("website.copyLink") { args, _ in
            if session.window != nil { copyToClipboard(args[0].text) }
        }
        libraries.implementAction("website.openPopup") { args, _ in session.openPopup(args[0].text) }
        libraries.implementAction("website.enterFullscreen") { _, _ in session.enterFullscreen() }
        libraries.implementAction("website.authorize") { args, _ in session.authorize(args[0].text) }
        libraries.implementAction("website.oauthReply") { args, _ in
            session.reply(args[0].text, url: args[1].asString)
        }
        return Capabilities(libraries: libraries, media: { [weak session] element, _ in
            element.style.image == mediaName ? session?.control : nil
        }, page: session, attach: { controller in
            session.attach(controller)
        }, onResult: { _ in
            browser.close(confirm: false)
        })
    }

    private static func record(_ state: BrowserContentState) -> Value {
        func history(_ items: [BrowserContentState.HistoryItem]) -> Value {
            .list(items.map { .record(["url": .string($0.url), "title": .string($0.title)]) })
        }

        var mainPage = ""
        if let url = URL(string: state.url), let (address, host) = BrowserHooks.shared.urlWithoutScheme(url),
           address != host, let scheme = url.scheme {
            mainPage = scheme + "://" + host
        }
        return .record([
            "title": .string(state.title),
            "url": .string(state.url),
            "mainPage": .string(mainPage),
            "canGoBack": .bool(state.canGoBack),
            "canGoForward": .bool(state.canGoForward),
            "estimatedProgress": .double(state.estimatedProgress),
            "isSecure": .bool(state.isSecure),
            "backList": history(state.backList),
            "forwardList": history(state.forwardList),
            "error": .string(state.error == nil ? "" : "generic"),
        ])
    }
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

    init(webView: WebsiteWebView) {
        self.webView = webView
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if #available(macOS 12.0, *), let color = theme.colors["background"].flatMap(NSColor.init(cgColor:)) {
            webView.underPageBackgroundColor = color
        }
    }
}

private final class WebsiteSession: NSObject, BrowserPage, WKNavigationDelegate, WKUIDelegate, MiniAppAgentPage {
    private let context: any AccountContextProtocol
    private let url: String
    private let browser: BrowserLinkManager
    private weak var screen: LoomScreenController?

    private var currentState: BrowserContentState {
        didSet { state.set(currentState) }
    }
    let state: ValuePromise<BrowserContentState>

    private let faviconDisposable = MetaDisposable()
    private let oauthDisposable = MetaDisposable()
    private var observations: [NSKeyValueObservation] = []
    private var fullScreenObserver: NSObjectProtocol?
    private var enteredFullScreen = false
    private var didLoad = false
    private var documentID = UUID()
    private var oauthRequestID: UUID?
    private weak var escapeWindow: Window?

    private lazy var webView = makeWebView()
    fileprivate lazy var control = WebsiteControl(webView: webView)
    var findWebView: WKWebView? { webView }

    init(context: any AccountContextProtocol, url: String, browser: BrowserLinkManager) {
        self.context = context
        self.url = url
        self.browser = browser
        let initialState = BrowserContentState(
            title: URL(string: url)?.host ?? "",
            url: url,
            estimatedProgress: 0,
            readingProgress: 0,
            contentType: .webPage,
            favicon: browser.getExternal()?.favicon,
            error: nil
        )
        self.currentState = initialState
        self.state = ValuePromise(initialState)
        super.init()
    }

    deinit {
        escapeWindow?.removeAllHandlers(for: self)
        removeFullScreenObserver()
        observations.forEach { $0.invalidate() }
        faviconDisposable.dispose()
        oauthDisposable.dispose()
    }

    var window: Window? {
        screen?.window
    }

    var externalState: Signal<WebpageModalState, NoError> {
        state.get() |> map { state in
            WebpageModalState(backgroundColor: .clear, isBackButton: state.canGoBack, favicon: state.favicon, error: state.error, isSite: true, title: state.title, url: state.url)
        }
    }

    func attach(_ controller: ViewController) {
        screen = controller as? LoomScreenController
        screen?.isEmbeddedPage = true
    }

    private func send(_ event: String, _ arguments: [Value] = []) {
        _ = screen?.handle(event, arguments)
    }

    func contextMenu() -> ContextMenu {
        send("menuRequested")
        let menu = ContextMenu()
        for item in LoomMenuItem.parse(screen?.currentState["menu"] ?? .null) {
            let image = item.icon.flatMap { BrowserHooks.shared.menuIconByName($0) }
            menu.addItem(ContextMenuItem(item.title, handler: { [weak self] in
                self?.send("menuPicked", [item.reply])
            }, itemImage: image))
        }
        return menu
    }

    func backButtonPressed() { send("back") }
    func reloadPage() { send("reload") }
    func add(_ tab: BrowserTabData.Data) -> Bool { false }

    func load() {
        guard !didLoad else { return }
        didLoad = true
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
        let configuration = WKWebViewConfiguration()
        let proxyServerHost = context.appConfiguration.getStringValue("ton_proxy_address", orElse: "magic.org")
        configuration.setURLSchemeHandler(TonSchemeHandler(proxyServerHost: proxyServerHost), forURLScheme: "tonsite")
        let userContent = configuration.userContentController
        userContent.addUserScript(WKUserScript(source: videoSource, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        userContent.addUserScript(WKUserScript(source: eventProxySource, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        userContent.add(WeakScriptMessageHandler { [weak self] message in
            guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
                  body["eventName"] as? String == "oauth_request" else { return }
            self?.send("oauthRequest", [.string(body["eventData"] as? String ?? "")])
        }, name: "performAction")

        let accountId = context.account.id.int64
        if #available(macOS 14.0, *), !FastSettings.isDefaultAccount(accountId),
           let uuid = FastSettings.getUUID(accountId) {
            configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: uuid)
        }
        LockdownMode.applyWebLockdown(to: configuration)
        if FastSettings.debugWebApp {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }

        let view = WebsiteWebView(frame: .zero, configuration: configuration)
        view.onWindowChange = { [weak self] window in
            self?.windowChanged(window)
        }
        view.allowsLinkPreview = true
        if #available(macOS 12.0, *) {
            view.underPageBackgroundColor = theme.colors.listBackground
        }
        view.navigationDelegate = self
        view.uiDelegate = self
        observations = [
            view.observe(\.title) { [weak self] view, _ in self?.updateState { $0.withUpdatedTitle(view.title ?? "") } },
            view.observe(\.url) { [weak self] view, _ in
                if let url = view.url { self?.updateState { $0.withUpdatedUrl(url.absoluteString) } }
            },
            view.observe(\.estimatedProgress) { [weak self] view, _ in self?.updateState { $0.withUpdatedEstimatedProgress(view.estimatedProgress) } },
            view.observe(\.canGoBack) { [weak self] view, _ in self?.updateState { $0.withUpdatedCanGoBack(view.canGoBack) } },
            view.observe(\.canGoForward) { [weak self] view, _ in self?.updateState { $0.withUpdatedCanGoForward(view.canGoForward) } },
            view.observe(\.hasOnlySecureContent) { [weak self] view, _ in self?.updateState { $0.withUpdatedIsSecure(view.hasOnlySecureContent) } },
        ]
        return view
    }

    private func updateState(_ transform: (BrowserContentState) -> BrowserContentState) {
        currentState = transform(currentState)
    }

    func navigate(_ command: String, target: Value) {
        switch command {
        case "back":
            webView.goBack()
        case "forward":
            webView.goForward()
        case "reload":
            webView.reload()
        case "stop":
            webView.stopLoading()
        case "backHistory", "forwardHistory":
            let items = command == "backHistory" ? currentState.backList : currentState.forwardList
            if let index = target.asInt, items.indices.contains(index), let item = items[index].webItem {
                webView.go(to: item)
            }
        case "address":
            guard let address = target.asString, let url = URL(string: BrowserHooks.shared.explicitUrl(address)) else { return }
            confirmLockdownCategory(for: window ?? context.window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { [weak self] confirmed in
                if confirmed { self?.webView.load(URLRequest(url: url)) }
            }
        default:
            break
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
        confirmLink(url.absoluteString, in: window) { confirmed in
            decisionHandler(confirmed ? .allow : .cancel)
        }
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

    func webViewDidClose(_ webView: WKWebView) {
        send("webClosed")
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        documentID = UUID()
        oauthRequestID = nil
        oauthDisposable.set(nil)
        faviconDisposable.set(nil)
        updateState { $0.withUpdatedError(nil) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView.url?.isFileURL == true {
            send("fileLoaded")
        }
        updateState {
            $0.withUpdatedBackList(webView.backForwardList.backList.map(BrowserContentState.HistoryItem.init(webItem:)))
                .withUpdatedForwardList(webView.backForwardList.forwardList.map(BrowserContentState.HistoryItem.init(webItem:)))
        }
        loadFavicon()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let generic = [-1003, -1100, 102].contains((error as NSError).code)
        updateState { $0.withUpdatedError(generic ? .generic : nil) }
    }

    func enterFullscreen() {
        guard !enteredFullScreen, webView.url?.isFileURL == true, let window, !window.isFullScreen else { return }
        enteredFullScreen = true
        fullScreenObserver = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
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
        guard let url = webView.url ?? URL(string: currentState.url),
              let scheme = url.scheme, let host = url.host else { return nil }
        if let port = url.port { return "\(scheme)://\(host):\(port)" }
        return "\(scheme)://\(host)"
    }

    func authorize(_ request: String) {
        guard let data = request.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let url = json["url"] as? String else { return }

        let origin = oauthOrigin
        let document = documentID
        let requestID = UUID()
        oauthRequestID = requestID
        let isCurrent: (WebsiteSession) -> Bool = { session in
            session.documentID == document && session.oauthOrigin == origin && session.oauthRequestID == requestID
        }
        oauthDisposable.set((context.engine.messages.requestMessageActionUrlAuth(subject: .url(url: url, inAppOrigin: origin))
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, isCurrent(self) else { return }
            switch result {
            case let .accepted(url):
                self.sendOAuthResult(true, url: url)
            case .default:
                self.sendOAuthResult(false, url: nil)
            case let .request(domain, bot, clientData, flags, matchCodes, userIdHint):
                AppActions.perform(.browserShowLoginWidget, self.context, (domain, bot, clientData, flags, matchCodes, userIdHint, url, origin, { [weak self] result in
                    guard let self else { return }
                    guard self.oauthOrigin == origin else {
                        self.send("oauthResult", [.bool(false), .null])
                        return
                    }
                    guard isCurrent(self) else { return }
                    switch result {
                    case let .accepted(url):
                        self.sendOAuthResult(true, url: url)
                    case .cancelled, .failed:
                        self.sendOAuthResult(false, url: nil)
                    }
                }))
            }
        }))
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
                let rounded = favicon?._cgImage.flatMap { image in
                    generateImage(size, contextGenerator: { size, ctx in
                        ctx.clear(size.bounds)
                        ctx.round(size, 4)
                        ctx.draw(image, in: size.bounds)
                    }).map { NSImage(cgImage: $0, size: size) }
                }
                self.updateState { $0.withUpdatedFavicon(rounded) }
            }))
        }
    }

    var agentWebView: WKWebView? { didLoad ? webView : nil }

    func agentInfo(id: Int) -> MiniAppAgentInfo {
        let title = currentState.title.isEmpty ? localizedString("WebAppUI.WebsiteController") : currentState.title
        return MiniAppAgentInfo(id: id, kind: "website", title: title, url: currentState.url, bot: nil, botId: nil, mainButton: nil, secondaryButton: nil, hasBackButton: currentState.canGoBack, hasSettings: false, isFront: MiniAppAgentBridge.isFront(agentWebView))
    }

    func agentPress(_ control: MiniAppAgentControl) -> Bool {
        switch control {
        case .back:
            guard currentState.canGoBack else { return false }
            backButtonPressed()
        case .reload:
            reloadPage()
        case .close:
            send("agentClose")
        case .main, .secondary, .settings:
            return false
        }
        return true
    }
}
