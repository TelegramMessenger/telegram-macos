import Cocoa
import Foundation
import WebKit
import LockdownMode
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import InAppSettings
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import ModalAlerts
import LockdownDialogs
import LoomCore
import LoomTelegram
import LoomUI

enum WebGameLoomLibrary {
    static let page = "webGame:page"

    struct Capabilities {
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let page: BrowserPage
        let attach: (ViewController) -> Void
    }

    static func record(game: TelegramMediaGame?, peer: Peer?, linkPrefix: String) -> Value {
        .record([
            "ready": .bool(game != nil),
            "title": .string(peer?.displayTitle ?? game?.title ?? ""),
            "subtitle": .string(game?.name ?? ""),
            "shareUser": .string(peer?.addressName ?? ""),
            "gameName": .string(game?.name ?? ""),
            "linkPrefix": .string(linkPrefix),
        ])
    }

    static func make(context: any AccountContextProtocol, messageId: MessageId, gameUrl: String, browser: BrowserLinkManager) -> Capabilities {
        let session = WebGameSession(context: context, messageId: messageId, gameUrl: gameUrl, browser: browser)
        let libraries = LoomLibraries([LoomTelegramLibraries.webGame])
        libraries.implementSource("webGame.state") { _, _, update in
            session.connect(update: update)
            return {
                session.disconnect()
            }
        }
        libraries.implementAction("webGame.shareLink") { args, _ in
            session.shareLink(args.first?.text ?? "")
        }
        libraries.implementAction("webGame.shareScore") { _, _ in
            session.shareScore()
        }
        libraries.implementAction("webGame.close") { _, _ in
            session.close()
        }
        return Capabilities(libraries: libraries, media: session.mediaFactory, page: session, attach: { controller in
            session.attach(controller: controller)
        })
    }
}

private final class WebGameHostView: NSView {
    let webView: WKWebView
    var onWindowChange: ((Window?) -> Void)?

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        webView.autoresizingMask = [.width, .height]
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

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        webView.isHidden = window == nil
        onWindowChange?(window as? Window)
    }
}

private final class WebGameControl: LoomNativeControl {
    let host: WebGameHostView

    var view: NSView { host }
    var webView: WKWebView { host.webView }

    init(webView: WKWebView) {
        self.host = WebGameHostView(webView: webView)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

private final class WebGameSession: NSObject, WKNavigationDelegate, BrowserPage {
    private let context: any AccountContextProtocol
    private let messageId: MessageId
    private let gameUrl: String
    private let browser: BrowserLinkManager

    private let statePromise = ValuePromise<WebpageModalState>(ignoreRepeated: true)
    private let messageDisposable = MetaDisposable()

    private var game: TelegramMediaGame?
    private var peer: Peer?
    private var threadId: Int64?
    private var pendingLoad = false

    private var update: ((Value) -> Void)?
    private var changed: ((Value) -> Void)?
    private var control: WebGameControl?
    private weak var controller: ViewController?
    private weak var escapeWindow: Window?

    init(context: any AccountContextProtocol, messageId: MessageId, gameUrl: String, browser: BrowserLinkManager) {
        self.context = context
        self.messageId = messageId
        self.gameUrl = gameUrl
        self.browser = browser
        super.init()
    }

    deinit {
        messageDisposable.dispose()
        escapeWindow?.removeAllHandlers(for: self)
        if let webView = control?.webView {
            webView.stopLoading()
            webView.loadHTMLString("", baseURL: nil)
            webView.removeFromSuperview()
        }
    }

    var externalState: Signal<WebpageModalState, NoError> {
        statePromise.get()
    }

    private var window: Window? {
        control?.view.window as? Window
    }

    func attach(controller: ViewController) {
        self.controller = controller
        (controller as? LoomScreenController)?.isEmbeddedPage = true
    }

    func contextMenu() -> ContextMenu {
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(L.modal.share, handler: { [weak self] in
            self?.changed?(.string("share_game"))
        }, itemImage: BrowserHooks.shared.menuIcon(.share)))
        return menu
    }

    func backButtonPressed() {
    }

    func reloadPage() {
        control?.webView.reload()
    }

    func add(_ tab: BrowserTabData.Data) -> Bool {
        return false
    }

    var mediaFactory: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let self, element.style.image == WebGameLoomLibrary.page else { return nil }
            self.changed = changed
            let control = self.control ?? self.makeControl()
            self.loadIfReady()
            return control
        }
    }

    func connect(update: @escaping (Value) -> Void) {
        self.update = update
        publish()
        guard game == nil else { return }
        messageDisposable.set((context.account.postbox.messageAtId(messageId) |> deliverOnMainQueue).start(next: { [weak self] message in
            if let message = message, let game = Self.gameMedia(in: message) {
                self?.start(with: game, peer: Self.inlinePeer(for: message), threadId: message.threadId)
            }
        }))
    }

    private static func gameMedia(in message: Message) -> TelegramMediaGame? {
        if let media = message.media.first as? TelegramMediaInvoice, case let .full(extended) = media.extendedMedia {
            return extended as? TelegramMediaGame
        }
        if let media = message.media.first as? TelegramMediaStory,
           let story = message.associatedStories[media.storyId]?.get(Stories.StoredItem.self),
           case let .item(item) = story {
            return item.media as? TelegramMediaGame
        }
        return message.media.first as? TelegramMediaGame
    }

    private static func inlinePeer(for message: Message) -> Peer? {
        for attribute in message.attributes {
            if let attribute = attribute as? InlineBotMessageAttribute, let peerId = attribute.peerId {
                return message.peers[peerId]
            }
        }
        if let peer = coreMessageMainPeer(message), peer.isBot {
            return peer
        }
        return nil
    }

    func disconnect() {
        update = nil
        messageDisposable.set(nil)
    }

    private func publish() {
        update?(WebGameLoomLibrary.record(game: game, peer: peer, linkPrefix: context.meUrlPrefix))
    }

    private func start(with game: TelegramMediaGame, peer: Peer?, threadId: Int64?) {
        let first = self.game == nil
        self.game = game
        self.peer = peer
        self.threadId = threadId
        statePromise.set(WebpageModalState(title: peer?.displayTitle ?? game.title, subtitle: game.name, peer: peer.map { EnginePeer($0) }))
        publish()
        if first {
            pendingLoad = true
            loadIfReady()
        }
    }

    private func loadIfReady() {
        guard pendingLoad, let webView = control?.webView else { return }
        pendingLoad = false
        if let url = URL(string: gameUrl) {
            webView.load(URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15))
        }
    }

    private func makeControl() -> WebGameControl {
        let js = "var TelegramWebviewProxyProto = function() {}; " +
            "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { " +
            "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); " +
            "}; " +
        "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"

        let configuration = WKWebViewConfiguration()
        LockdownMode.applyWebLockdown(to: configuration)

        if FastSettings.debugWebApp {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }

        let userController = WKUserContentController()

        let userScript = WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        userController.addUserScript(userScript)

        userController.add(WeakScriptMessageHandler { [weak self] message in
            self?.handleScriptMessage(message)
        }, name: "performAction")

        configuration.userContentController = userController

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        let control = WebGameControl(webView: webView)
        control.host.onWindowChange = { [weak self] window in
            self?.windowChanged(window)
        }
        self.control = control
        return control
    }

    private func windowChanged(_ window: Window?) {
        if let previous = escapeWindow, previous !== window {
            previous.removeAllHandlers(for: self)
        }
        escapeWindow = window
        window?.set(escape: { [weak self] _ -> KeyHandlerResult in
            self?.changed?(.string("escape"))
            return .invoked
        }, with: self, priority: .modal)
    }

    private func handleScriptMessage(_ message: WKScriptMessage) {
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else {
            return
        }
        guard let body = message.body as? [String: Any] else {
            return
        }
        guard message.frameInfo.isMainFrame else {
            return
        }
        guard let eventName = body["eventName"] as? String else {
            return
        }
        changed?(.string(eventName))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
            decisionHandler(.cancel)
            if navigationAction.targetFrame?.isMainFrame != false, let window = self.window {
                showModalText(for: window, text: L.lockdown.blockedMiniApps)
            }
        } else if LockdownMode.effectiveRule(for: .links, scope: .extended) != .allow, navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            guard let window = self.window else {
                decisionHandler(.cancel)
                return
            }
            confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                decisionHandler(confirmed && LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never ? .allow : .cancel)
            }
        } else {
            decisionHandler(.allow)
        }
    }

    func shareLink(_ url: String) {
        guard !url.isEmpty, let window else { return }
        AppActions.perform(.browserShareLink, context, (url, window))
    }

    func shareScore() {
        let context = self.context
        let messageId = self.messageId
        let threadId = self.threadId
        if let window {
            AppActions.perform(.browserShareViaCallback, context, (window, { peerIds in
                let signals = peerIds.map { context.engine.messages.forwardGameWithScore(messageId: messageId, to: $0, threadId: threadId, as: nil) }
                _ = combineLatest(signals).startStandalone()
            }))
        }
    }

    func close() {
        browser.close(confirm: false)
    }
}
