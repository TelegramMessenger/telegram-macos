import Foundation; import ChatModeTypes
import LockdownMode
import TelegramCore
import Postbox
import SwiftSignalKit
import InputDataUI
import TelegramContext
import TelegramEngineBackend
import TelegramUtils
import LockdownDialogs
import LoomCore
import LoomUI
import MiniAppSecurity
import PlatformServices

func WebGamePage(context: any AccountContextProtocol, messageId: MessageId, gameUrl: String, browser: BrowserLinkManager) -> WebpageModalPage? {
    guard let webViews = Platform.current.webViews else { return nil }
    let page = WebGameSession(context: context, gameUrl: gameUrl, browser: browser, webViews: webViews)
    guard let source = (context as? any LoomAppDataAccountProviding)?.loomAppData.game(messageId: messageId, present: { [weak page] game, peer in
        page?.start(with: game, peer: peer)
    }, recipients: { [weak page] callback in
        page?.chooseRecipients(callback)
    }) else { return nil }
    page.releaseSource = source.close
    guard let controller = LoomScreens.controller("webapp.game", context: context,
        state: ["source": .string(source.key)], native: ["media": page.mediaFactory],
        onResult: { [weak page] value in if value == "close" { page?.close() } }) as? LoomScreenHost else { return nil }
    page.attach(controller: controller)
    return WebpageModalPage(controller: controller, page: page)
}

final class WebGameSession: BrowserPage {
    private let context: any AccountContextProtocol
    private let gameUrl: String
    private let browser: BrowserLinkManager
    private let webViews: PlatformWebViews

    private let statePromise = ValuePromise<WebpageModalState>(ignoreRepeated: true)
    var releaseSource: (() -> Void)?
    private var pendingLoad = false

    private var changed: ((Value) -> Void)?
    private var view: PlatformWebView?
    private var slot: LoomHostedControl?
    private weak var controller: LoomScreenHost?
    private weak var window: HandlerWindow?

    init(context: any AccountContextProtocol, gameUrl: String, browser: BrowserLinkManager, webViews: PlatformWebViews) {
        self.context = context
        self.gameUrl = gameUrl
        self.browser = browser
        self.webViews = webViews
    }

    deinit {
        releaseSource?()
        window?.removeAllHandlers(for: self)
        view?.close()
    }

    var externalState: Signal<WebpageModalState, NoError> { statePromise.get() }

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
    func reloadPage() { view?.reload() }
    func add(_ tab: BrowserTabData.Data) -> Bool { false }

    var mediaFactory: LoomNativeControlFactory {
        { [weak self] element, changed in
            guard let self, element.style.image == "webGame:page" else { return nil }
            self.show(changed)
            return self.slot
        }
    }

    func start(with game: TelegramMediaGame, peer: Peer?) {
        statePromise.set(WebpageModalState(title: peer?.displayTitle ?? game.title, subtitle: game.name, peer: peer.map { EnginePeer($0) }))
        pendingLoad = true
        loadIfReady()
    }

    private func loadIfReady() {
        guard pendingLoad, let view else { return }
        pendingLoad = false
        if let url = URL(string: gameUrl) { view.load(PlatformWebRequest(url, prefersCache: true, timeout: 15)) }
    }

    func show(_ changed: @escaping (Value) -> Void) {
        self.changed = changed
        if view == nil {
            let view = webViews.makeView(.telegramPage([PlatformWebScript(WebAppBridgeSecurity.eventProxySource)])) { [weak self] in self?.receive($0) }
            (self.view, slot) = (view, (view.host as? LoomHost).map { LoomHostedControl($0) })
        }
        loadIfReady()
    }

    private func receive(_ event: PlatformWebEvent) {
        switch event {
        case let .decide(request, reply): decide(request, reply)
        case let .message(message): receive(message)
        case let .window(window): windowChanged(window as? HandlerWindow)
        default: break
        }
    }

    private func windowChanged(_ window: HandlerWindow?) {
        guard window !== self.window else { return }
        view?.host?.isHidden = window == nil
        self.window?.removeAllHandlers(for: self)
        self.window = window
        window?.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ in
            self?.changed?(.string("escape"))
            return .invoked
        }
    }

    private func receive(_ message: PlatformWebMessage) {
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never,
              message.isMainFrame, let eventName = message.fields["eventName"] else { return }
        changed?(.string(eventName))
    }

    private func decide(_ request: PlatformWebNavigationRequest, _ reply: PlatformReply<Bool>) {
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
            reply(false)
            if request.target != .subframe {
                _ = (controller as? LoomScreenController)?.handle("blockedMiniApps")
            }
        } else if LockdownMode.effectiveRule(for: .links, scope: .extended) != .allow, request.isLink, let url = request.url {
            guard let window else { return reply(false) }
            confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                reply(confirmed && LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never)
            }
        } else {
            reply(true)
        }
    }

    func chooseRecipients(_ callback: @escaping ([PeerId]) -> Void) {
        guard let window else { return }
        LoomScreens.present("share.modal", context: context, native: ["request": ShareRequest.recipients(callback)], window: window)
    }

    func close() { browser.close(confirm: false) }
}
