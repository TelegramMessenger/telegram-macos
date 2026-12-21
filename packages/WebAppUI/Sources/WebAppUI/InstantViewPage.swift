import WebKit
import InputDataUI
import Foundation
import LoomCore
import LoomAppKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import Strings
import Postbox

final class InstantViewPage: NSObject, BrowserPage {
    private let session: any BrowserInstantViewSession
    private let browser: BrowserLinkManager
    let screen: LoomScreenController
    private var window: Window? { screen.window }

    init?(webPage: TelegramMediaWebpage, context: any AccountContextProtocol, url: String, anchor: String?, browser: BrowserLinkManager) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let session = BrowserHooks.shared.makeInstantViewSession(context, webPage, url, anchor),
              let screen = LoomScreens.make(session.source, environment: environment, account: context,
                                            title: localizedString("Telegram.InstantViewInBrowser"), state: session.initialState,
                                            media: session.media,
                                            onResult: { [weak browser] _ in browser?.close(confirm: false) }) as? LoomScreenController else { return nil }
        self.session = session
        self.browser = browser
        self.screen = screen
        super.init()
        screen.barHeight = 0
        screen.loadViewIfNeeded()
        screen.view.wantsLayer = true
        screen.view.layer?.masksToBounds = true
        session.attach(screen)
        MiniAppAgentBridge.register(self)
    }

    func menuItems() -> Value {
        let serif = screen.loomView?.runtime.value(of: "serif")?.isTruthy == true
        return .list([("San Francisco", false), ("Georgia", true)].map { title, isSerif in
            var record: [String: Value] = ["title": .string(title), "id": .string(isSerif ? "serif" : "sans")]
            if serif == isSerif { record["icon"] = .string("menu_check_selected") }
            return .record(LoomRecord(record))
        })
    }

    func menuPick(_ id: Value) {
        _ = screen.handle("fontPicked", [id])
    }

    func backButtonPressed() { session.back() }
    func reloadPage() {}

    var externalState: Signal<WebpageModalState, NoError> {
        session.chromeState |> map { .init(isBackButton: $0.isBackButton, isLoading: false, isSite: true, title: $0.title) }
    }

    func add(_ tab: BrowserTabData.Data) -> Bool {
        if case let .instantView(url, webPage, anchor) = tab { return session.add(url: url, webPage: webPage, anchor: anchor) }
        return false
    }

    func willAppear(_ animated: Bool) { session.viewWillAppear(animated) }

    func didAppear(_ animated: Bool) {
        session.setWindow(window)
        session.viewDidAppear()
        installKeyboard()
    }

    func willDisappear() {
        session.viewWillDisappear(false)
        window?.removeAllHandlers(for: self)
    }

    func didDisappear() { session.viewDidDisappear(false) }

    private func installKeyboard() {
        let keys: [(KeyboardKey, NSEvent.ModifierFlags?, HandlerPriority, (NSEvent) -> String)] = [
            (.Escape, nil, .medium, { _ in "escape" }),
            (.Space, nil, .low, { _ in "space" }),
            (.Space, [.shift], .medium, { _ in "shiftSpace" }),
            (.G, [.command], .medium, { $0.modifierFlags.contains(.shift) ? "findPrevious" : "findNext" }),
            (.Return, nil, .modal, { $0.modifierFlags.contains(.shift) ? "findShiftReturn" : "findReturn" }),
        ]
        for (key, modifiers, priority, name) in keys {
            window?.set(handler: { [weak self] event in
                if key == .Escape, (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return .invokeNext }
                return self?.screen.loomView?.handleTaking("key", [.string(name(event))]) == true ? .invoked : .rejected
            }, with: self, for: key, priority: priority, modifierFlags: modifiers)
        }
    }
}

extension InstantViewPage: MiniAppAgentPage {
    var agentWebView: WKWebView? { nil }
    var agentScreen: LoomScreenController? { screen }
    private var agentPage: BrowserInstantViewArticle? { session.currentArticle }

    private var articleTitle: String? {
        for case let .title(text) in agentPage?.instantPage?.blocks ?? [] {
            let value = text.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        return nil
    }

    func agentInfo(id: Int) -> MiniAppAgentInfo {
        let title = articleTitle ?? agentPage?.defaultBarTitle ?? ""
        return MiniAppAgentInfo(id: id, kind: "instant_view", title: title.isEmpty ? screen.defaultBarTitle : title, url: agentPage?.url ?? "", bot: nil, mainButton: nil, secondaryButton: nil, hasBackButton: session.canGoBack, hasSettings: false, isFront: MiniAppAgentBridge.isFront(agentView))
    }

    func agentPress(_ control: MiniAppAgentControl) -> Bool {
        if control == .close { browser.close(confirm: false); return true }
        guard control == .back, session.canGoBack else { return false }
        backButtonPressed()
        return true
    }

    func agentText(limit: Int) -> String? {
        guard let controller = agentPage else { return nil }
        let instantPage = controller.instantPage ?? {
            if case let .Loaded(content) = controller.webPage.content { return content.instantPage?._parse() }
            return nil
        }()
        guard let instantPage else { return nil }
        let text = InstantPageAgentText.text(instantPage, title: controller.defaultBarTitle)
        return text.count > limit ? String(text.prefix(limit)) : text
    }
}
