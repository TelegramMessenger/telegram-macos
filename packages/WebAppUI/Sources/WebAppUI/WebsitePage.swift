import Foundation; import PlatformServices
import BrowserFind
import MiniAppSecurity
import LockdownDialogs
import InputDataUI
import LockdownMode
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramLinks
import TelegramTheme

func WebsitePage(context: any AccountContextProtocol, url: String, browser: BrowserLinkManager, environment: LoomUIEnvironment? = nil, store: @escaping () -> PlatformWebStore) -> WebpageModalPage? {
    guard let webViews = Platform.current.webViews, let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let page = WebsiteSession(context: context, url: url, browser: browser, webViews: webViews, store: store)
    let media: LoomNativeControlFactory = { [weak page] element, _ in element.style.image == "website:page" ? page?.slot : nil }
    guard let controller = LoomScreens.controller("webapp.website", environment: environment, account: context,
        state: ["source": "site", "address": .string(url)], native: ["media": media],
        onResult: { _ in browser.close(confirm: false) }) as? LoomScreenController else { return nil }
    _ = controller.hostObject("page") { WebPageBackend(page) }
    page.attach(controller)
    return WebpageModalPage(controller: controller, page: page)
}

final class WebsiteSession: BrowserPage, MiniAppAgentPage {
    private let context: any AccountContextProtocol
    private let url: String
    private let browser: BrowserLinkManager
    private let webViews: PlatformWebViews
    private let store: () -> PlatformWebStore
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
    private var backList: [PlatformWebHistoryItem] = []
    private var forwardList: [PlatformWebHistoryItem] = []

    private let faviconDisposable = MetaDisposable()
    private let authorization = MetaDisposable()
    private var pendingLogin: (token: String, url: String)?
    private var loginOrigin: String?
    private var fullScreenObserver: NSObjectProtocol?
    private var enteredFullScreen = false
    private var didLoad = false
    private var documentID = UUID()
    private var oauthRequestID: UUID?
    private weak var escapeWindow: PageWindow?

    private lazy var webView = makeWebView()
    fileprivate lazy var slot = WebPageSlot(webView) { [weak self] _, theme, _ in
        if let color = theme.colors["background"] { self?.webView.setBackground(PlatformColor(color)) }
    }
    private lazy var findTargetStorage = WebPageFindTarget { [weak self] in self?.webView }
    var findTarget: (any BrowserPageFindTarget)? { findTargetStorage }
    var window: PageWindow? { screen?.window as? PageWindow }

    init(context: any AccountContextProtocol, url: String, browser: BrowserLinkManager, webViews: PlatformWebViews, store: @escaping () -> PlatformWebStore) {
        self.context = context
        self.url = url
        self.browser = browser
        self.webViews = webViews
        self.store = store
        let initialState = WebpageModalState(backgroundColor: "#00000000", favicon: browser.getExternal()?.favicon, isSite: true, title: URL(string: url)?.host ?? "", url: url)
        self.currentState = initialState
        self.state = ValuePromise(initialState)
    }

    deinit {
        escapeWindow?.removeAllHandlers(for: self)
        removeFullScreenObserver()
        faviconDisposable.dispose()
        authorization.dispose()
    }

    var externalState: Signal<WebpageModalState, NoError> {
        state.get()
    }

    private func publishLocation() {
        let address = currentState.url ?? url
        let parsed = URL(string: address)
        let parts = parsed.flatMap(urlWithoutScheme(from:))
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
            case "popup": if args.count == 2, let url = args[1].asString { openPopup(url) }
            case "reply": if args.count == 3, let event = args[1].asString { reply(event, url: args[2].asString) }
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

    func menuPick(_ id: Value) { send("menuPicked", [id]) }
    func backButtonPressed() { send("back") }
    func reloadPage() { send("reload") }
    func add(_ tab: BrowserTabData.Data) -> Bool { false }

    func load() {
        guard !didLoad else { return }
        didLoad = true
        publishLocation()
        MiniAppAgentBridge.register(self)
        guard let url = URL(string: url) else { return }
        if url.isFileURL { webView.loadFile(url) } else { webView.load(PlatformWebRequest(url)) }
    }

    private func windowChanged(_ window: PageWindow?) {
        if let previous = escapeWindow, previous !== window { previous.removeAllHandlers(for: self) }
        escapeWindow = window
        window?.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ in
            self?.send("escape")
            return .invoked
        }
    }

    private func makeWebView() -> PlatformWebView {
        let setup = PlatformWebViewSetup.telegramPage([PlatformWebScript(videoSource), PlatformWebScript(WebAppBridgeSecurity.loginProxySource)], store: store())
        setup.loaders["tonsite"] = tonSiteLoader(proxyServerHost: context.appConfiguration.getStringValue("ton_proxy_address", orElse: "magic.org"))
        let view = webViews.makeView(setup) { [weak self] in self?.receive($0) }
        view.setBackground(theme.colors.listBackground)
        return view
    }

    private func receive(_ event: PlatformWebEvent) {
        switch event {
        case let .decide(request, reply): decide(request, reply)
        case .committed: pageChanged()
        case .finished: pageLoaded()
        case let .failed(error, isCommitted): if !isCommitted { currentState.error = webView.host == nil || [.hostNotFound, .fileNotFound, .interrupted].contains(error) ? .generic : nil }
        case let .message(message):
            if message.isMainFrame, message.fields["eventName"] == "oauth_request" { receiveLogin(message.fields["url"], from: message.origin) }
        case let .title(title): currentState.title = title
        case let .address(url): currentState.url = url.absoluteString
        case let .canGoBack(isPossible): currentState.isBackButton = isPossible
        case let .window(window): windowChanged(window as? PageWindow)
        case let .newWindow(url): browser.whenShown("newWindow") { [weak self] in self?.send("popup", [.string(url.absoluteString)]) }
        case .closed: send("webClosed")
        default: break
        }
    }

    func navigate(_ command: String, target: Value) {
        switch command {
        case "back": webView.goBack()
        case "forward": webView.goForward()
        case "reload": webView.reload()
        case "stop": webView.stopLoading()
        case "backHistory", "forwardHistory":
            let items = command == "backHistory" ? backList : forwardList
            if let index = target.asInt, items.indices.contains(index) { webView.go(to: items[index]) }
        case "address":
            guard let address = target.asString, let url = URL(string: explicitUrl(address)) else { return }
            confirmLockdownCategory(for: window ?? context.hostWindow, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks) { [weak self] confirmed in
                if confirmed { self?.webView.load(PlatformWebRequest(url)) }
            }
        default: break
        }
    }

    private func decide(_ request: PlatformWebNavigationRequest, _ reply: PlatformReply<Bool>) {
        guard LockdownMode.effectiveRule(for: .links, scope: .baseline) != .allow, request.isLink, request.target != .newWindow, let url = request.url else { return reply(true) }
        guard let window else { return reply(false) }
        confirmLink(url.absoluteString, in: window) { reply($0) }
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

    private func confirmLink(_ url: String, in window: PageWindow, completion: @escaping (Bool) -> Void) {
        confirmLockdownCategory(for: window, category: .links, title: L.website.controllerOpenLinkTitle, information: url, action: L.website.controllerOpenLink, blockedInformation: L.lockdown.blockedLinks, completion: completion)
    }

    private func pageChanged() {
        browser.dropWaiting()
        documentID = UUID()
        oauthRequestID = nil
        pendingLogin = nil
        loginOrigin = nil
        authorization.set(nil)
        faviconDisposable.set(nil)
        currentState.error = nil
    }

    private func pageLoaded() {
        if webView.url?.isFileURL == true { send("fileLoaded") }
        (backList, forwardList) = webView.history
        loadFavicon()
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

    private func receiveLogin(_ url: String?, from sender: PlatformWebOrigin?) {
        guard let sender, let origin = sender.scheme.lowercased() == "tonsite" ? "tonsite://\(sender.host.lowercased())" + (sender.port.map { ":\($0)" } ?? "") : webAppOrigin(sender) else { return }
        loginOrigin = origin
        guard let url, url.utf8.count <= 65536 else { return send("oauthRequest", [""]) }
        let token = UUID().uuidString
        pendingLogin = (token, url)
        send("oauthRequest", [.string(token)])
    }

    func consumeLogin(_ token: String) -> (url: String, origin: String?, reply: (MessageActionUrlAuthResult) -> Void)? {
        guard let request = pendingLogin, request.token == token, let origin = loginOrigin else { return nil }
        pendingLogin = nil
        let url = request.url, document = documentID, requestID = UUID()
        oauthRequestID = requestID
        let isCurrent: (WebsiteSession) -> Bool = { $0.documentID == document && $0.oauthRequestID == requestID }
        return (url, origin, { [weak self] result in
            guard let self, isCurrent(self) else { return }
            switch result {
            case let .accepted(url): self.sendOAuthResult(true, url: url)
            case .default: self.sendOAuthResult(false, url: nil)
            case let .request(domain, bot, clientData, flags, matchCodes, userIdHint):
                self.context.confirmLogin(.init(domain: domain, bot: EnginePeer(bot), clientData: clientData, flags: flags, subject: .url(url: url, inAppOrigin: origin), matchCodes: matchCodes, userIdHint: userIdHint)) { [weak self] result in
                    guard let self, isCurrent(self) else { return }
                    guard case let .accepted(url) = result else { return self.sendOAuthResult(false, url: nil) }
                    self.sendOAuthResult(true, url: url)
                }
            }
        })
    }

    private func sendOAuthResult(_ accepted: Bool, url: String?) {
        oauthRequestID = nil
        send("oauthResult", [.bool(accepted), url.map(Value.string) ?? .null])
    }

    func reply(_ event: String, url: String?) {
        guard let loginOrigin else { return }
        let data = url.flatMap { try? JSONSerialization.data(withJSONObject: ["result_url": $0]) }
            .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        let name = WebAppBridgeSecurity.javaScriptString(event)
        let script = "window.location.origin === \(WebAppBridgeSecurity.javaScriptString(loginOrigin)) && window.TelegramGameProxy && window.TelegramGameProxy.receiveEvent && window.TelegramGameProxy.receiveEvent(\(name), \(data))"
        webView.run(script, completion: nil)
    }

    private func loadFavicon() {
        let document = documentID
        let script = """
        Array.from(document.querySelectorAll('link[rel][href]')).filter(link =>
            link.rel === 'icon' || link.rel === 'shortcut icon' || link.rel.startsWith('apple-touch-icon')
        ).map(link => ({url: link.getAttribute('href'), sizes: link.getAttribute('sizes')}))
        """
        webView.run(script) { [weak self] result in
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

    var agentWebView: PlatformWebView? { didLoad ? webView : nil }

    func agentInfo(id: Int) -> MiniAppAgentInfo {
        let title = currentState.title ?? ""
        return MiniAppAgentInfo(id: id, kind: "website", title: title.isEmpty ? localizedString("WebAppUI.WebsiteController") : title, url: currentState.url ?? url, bot: nil, mainButton: nil, secondaryButton: nil, hasBackButton: currentState.isBackButton, hasSettings: false, isFront: MiniAppAgentBridge.isFront(agentHost))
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

extension WebsiteSession: LoomPageBackend {
    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? { nil }
    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .authorizeLink(_, token) = action.fields else { return false }
        if let login = consumeLogin(token) {
            authorization.set((context.engine.messages.requestMessageActionUrlAuth(subject: .url(url: login.url, inAppOrigin: login.origin)) |> deliverOnMainQueue).start(next: login.reply))
        }
        return true
    }
    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { false }
}

final class WebPageBackend: LoomPageBackend {
    private weak var page: (any LoomPageBackend)?
    init(_ page: any LoomPageBackend) { self.page = page }
    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? { page?.observe(read, call, backend, emit) }
    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { page?.perform(action, call, backend) ?? false }
    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { false }
}
