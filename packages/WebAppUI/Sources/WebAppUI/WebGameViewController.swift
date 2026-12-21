import Foundation
import WebKit
import LockdownMode
import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import LockdownDialogs
import LoomCore
import LoomUI

func WebGamePage(context: any AccountContextProtocol, messageId: MessageId, gameUrl: String, browser: BrowserLinkManager) -> WebpageModalPage? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let page = WebGameSession(context: context, gameUrl: gameUrl, browser: browser)
    guard let source = BrowserHooks.shared.game?(context, messageId, { [weak page] game, peer in
        page?.start(with: game, peer: peer)
    }, { [weak page] callback in
        page?.chooseRecipients(callback)
    }) else { return nil }
    page.releaseSource = source.close
    guard let controller = LoomScreens.make(.bundled(id: "webapp.game", bundle: .module),
        environment: environment, account: context, state: ["source": .string(source.key)], media: page.mediaFactory,
        onResult: { [weak page] value in if value == "close" { page?.close() } }) as? LoomScreenHost else { return nil }
    page.attach(controller: controller)
    return WebpageModalPage(controller: controller, page: page)
}

private final class WebGameControl: LoomNativeControl {
    let webView: WKWebView
    var view: NSView { webView }
    private let windowObservation: NSKeyValueObservation

    init(webView: WKWebView, onWindowChange: @escaping (Window?) -> Void) {
        self.webView = webView
        windowObservation = webView.observe(\.window, options: [.old, .new]) { view, change in
            guard (change.oldValue ?? nil) !== view.window else { return }
            view.isHidden = view.window == nil
            onWindowChange(view.window as? Window)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class WebGameSession: NSObject, WKNavigationDelegate, BrowserPage {
    private let context: any AccountContextProtocol
    private let gameUrl: String
    private let browser: BrowserLinkManager

    private let statePromise = ValuePromise<WebpageModalState>(ignoreRepeated: true)
    var releaseSource: (() -> Void)?
    private var pendingLoad = false

    private var changed: ((Value) -> Void)?
    private var control: WebGameControl?
    private weak var controller: LoomScreenHost?
    private weak var escapeWindow: Window?

    init(context: any AccountContextProtocol, gameUrl: String, browser: BrowserLinkManager) {
        self.context = context
        self.gameUrl = gameUrl
        self.browser = browser
        super.init()
    }

    deinit {
        releaseSource?()
        escapeWindow?.removeAllHandlers(for: self)
        if let webView = control?.webView {
            webView.stopLoading()
            webView.loadHTMLString("", baseURL: nil)
            webView.removeFromSuperview()
        }
    }

    var externalState: Signal<WebpageModalState, NoError> { statePromise.get() }
    private var window: Window? { control?.view.window as? Window }

    func attach(controller: LoomScreenHost) {
        self.controller = controller
        (controller as? LoomScreenController)?.isEmbeddedPage = true
    }

    func menuItems() -> Value {
        guard let screen = controller as? LoomScreenController else { return .list([]) }
        _ = screen.handle("menuRequested")
        return screen.currentState["menu"] ?? .list([])
    }

    func menuPick(_ id: Value) {
        _ = (controller as? LoomScreenController)?.handle("menuPicked", [id])
    }

    func backButtonPressed() {}
    func reloadPage() { control?.webView.reload() }
    func add(_ tab: BrowserTabData.Data) -> Bool { false }

    var mediaFactory: LoomNativeControlFactory {
        { [weak self] element, changed in
            guard let self, element.style.image == "webGame:page" else { return nil }
            self.changed = changed
            let control = self.control ?? self.makeControl()
            self.loadIfReady()
            return control
        }
    }

    func start(with game: TelegramMediaGame, peer: Peer?) {
        statePromise.set(WebpageModalState(title: peer?.displayTitle ?? game.title, subtitle: game.name, peer: peer.map { EnginePeer($0) }))
        pendingLoad = true
        loadIfReady()
    }

    private func loadIfReady() {
        guard pendingLoad, let webView = control?.webView else { return }
        pendingLoad = false
        if let url = URL(string: gameUrl) {
            webView.load(URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15))
        }
    }

    private func makeControl() -> WebGameControl {
        let configuration = WKWebViewConfiguration.sharingAppLifetimeProcessPool()
        LockdownMode.applyWebLockdown(to: configuration)
        if FastSettings.debugWebApp {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }
        let userController = WKUserContentController()
        userController.addUserScript(WKUserScript(source: WebAppBridgeSecurity.eventProxySource, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        userController.add(WeakScriptMessageHandler { [weak self] in self?.handleScriptMessage($0) }, name: "performAction")
        configuration.userContentController = userController
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        let control = WebGameControl(webView: webView) { [weak self] in self?.windowChanged($0) }
        self.control = control
        return control
    }

    private func windowChanged(_ window: Window?) {
        if let previous = escapeWindow, previous !== window { previous.removeAllHandlers(for: self) }
        escapeWindow = window
        window?.set(escape: { [weak self] _ -> KeyHandlerResult in
            self?.changed?(.string("escape"))
            return .invoked
        }, with: self, priority: .modal)
    }

    private func handleScriptMessage(_ message: WKScriptMessage) {
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never,
              message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any],
              let eventName = body["eventName"] as? String else { return }
        changed?(.string(eventName))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
            decisionHandler(.cancel)
            if navigationAction.targetFrame?.isMainFrame != false {
                _ = (controller as? LoomScreenController)?.handle("blockedMiniApps")
            }
        } else if LockdownMode.effectiveRule(for: .links, scope: .extended) != .allow, navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            guard let window else { decisionHandler(.cancel); return }
            confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                decisionHandler(confirmed && LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never ? .allow : .cancel)
            }
        } else {
            decisionHandler(.allow)
        }
    }

    func chooseRecipients(_ callback: @escaping ([PeerId]) -> Void) {
        guard let window else { return }
        AppActions.perform(.browserShareViaCallback, context, (window, callback))
    }

    func close() { browser.close(confirm: false) }
}
