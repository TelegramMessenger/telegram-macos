import Foundation; import ChatModeTypes
import LockdownMode
import TelegramCore
import SwiftSignalKit
import InputDataUI
import TelegramContext
import TelegramEngineBackend
import TelegramUtils
import LockdownDialogs
import LoomCore
import LoomTelegramAPI; import LoomUI
import MiniAppSecurity
import TelegramMediaImages
import PlatformServices

func WebGamePage(context: any AccountContextProtocol, messageId: EngineMessage.Id, gameUrl: String, browser: BrowserLinkManager) -> WebpageModalPage? {
    guard let webViews = Platform.current.webViews else { return nil }
    let page = WebGameSession(context: context, messageId: messageId, gameUrl: gameUrl, browser: browser, webViews: webViews)
    guard let controller = LoomScreens.controller("webapp.game", context: context,
        state: ["source": "game"], native: ["media": page.mediaFactory],
        onResult: { [weak page] value in if value == "close" { page?.close() } }) as? LoomScreenController else { return nil }
    _ = controller.hostObject("page") { WebPageBackend(page) }
    page.attach(controller: controller)
    return WebpageModalPage(controller: controller, page: page)
}

final class WebGameSession: BrowserPage {
    private let context: any AccountContextProtocol
    private let gameUrl: String
    private let browser: BrowserLinkManager
    private let webViews: PlatformWebViews

    private let statePromise = ValuePromise<WebpageModalState>(ignoreRepeated: true)
    private var state = WebpageModalState() { didSet { statePromise.set(state) } }
    private let messageId: EngineMessage.Id
    private var shared: (threadId: Int64?, update: LoomAppDataUpdate)?
    private var pendingLoad = false

    private var changed: ((Value) -> Void)?
    private var view: PlatformWebView?
    private var slot: LoomHostedControl?
    private weak var controller: LoomScreenHost?
    private weak var window: HandlerWindow?

    init(context: any AccountContextProtocol, messageId: EngineMessage.Id, gameUrl: String, browser: BrowserLinkManager, webViews: PlatformWebViews) {
        self.context = context
        self.messageId = messageId
        self.gameUrl = gameUrl
        self.browser = browser
        self.webViews = webViews
    }

    deinit {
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

    func start(with game: TelegramMediaGame, peer: EnginePeer?) {
        state = WebpageModalState(title: peer?.displayTitle ?? game.title, subtitle: game.name, peer: peer)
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
        case .failed where view?.host == nil: state.error = .generic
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
        confirmPageNavigation(of: .miniApps, to: PlatformWebNavigation(url: request.url, isLink: request.isLink, window: window)) { reply($0) }
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never, request.target != .subframe {
            _ = (controller as? LoomScreenController)?.handle("blockedMiniApps")
        }
    }

    func chooseRecipients(_ callback: @escaping ([EnginePeer.Id]) -> Void) {
        guard let window else { return }
        LoomScreens.present("share.modal", context: context, native: ["request": ShareRequest.recipients(callback)], window: window)
    }

    func close() { browser.close(confirm: false) }
}

extension WebGameSession: LoomPageBackend {
    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case .game = read.fields else { return nil }
        if let shared { emit(shared.update); return {} }
        let prefix = Value.string(context.meUrlPrefix)
        emit(LoomAppDataUpdate(["ready": false, "shareUser": "", "gameName": "", "linkPrefix": prefix]))
        let loading = (context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId)) |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, let message = value?._asMessage(), let game = message.anyMedia as? TelegramMediaGame else { return }
            let peer = message.inlinePeer.map { EnginePeer($0) }
            let update = LoomAppDataUpdate(["ready": true, "shareUser": .string(peer?.addressName ?? ""), "gameName": .string(game.name), "linkPrefix": prefix])
            self.shared = (message.threadId, update)
            self.start(with: game, peer: peer)
            emit(update)
        })
        return { loading.dispose() }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case .shareGameScore = action.fields else { return false }
        guard let shared else { return true }
        chooseRecipients { [engine = context.engine, messageId = messageId, threadId = shared.threadId] peerIds in
            _ = combineLatest(peerIds.map { engine.messages.forwardGameWithScore(messageId: messageId, to: $0, threadId: threadId, as: nil) }).startStandalone()
        }
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { false }
}
