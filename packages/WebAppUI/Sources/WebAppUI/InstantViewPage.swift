import InputDataUI
import Foundation
import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramContext
import Strings

final class InstantViewPage: BrowserPage {
    private let session: any BrowserInstantViewSession
    private let browser: BrowserLinkManager
    let screen: LoomScreenController
    private var window: HandlerWindow? { screen.window }

    init?(webPage: TelegramMediaWebpage, context: any AccountContextProtocol, url: String, anchor: String?, browser: BrowserLinkManager) {
        guard let session = BrowserHooks.makeInstantViewSession(context, webPage, url, anchor),
              let screen = LoomScreens.controller("instantPage.instantView", context: context, state: ["windowed": false], native: ["media": session.media],
                  onResult: { [weak browser] _ in browser?.close(confirm: false) }) as? LoomScreenController else { return nil }
        self.session = session
        self.browser = browser
        self.screen = screen
        screen.loadViewIfNeeded()
        Hosts.current.clip(screen.view)
        session.attach(screen)
        MiniAppAgentBridge.register(self)
    }

    func menuItems() -> Value {
        let serif = screen.currentState["serif"]?.isTruthy == true
        return .list([("San Francisco", false), ("Georgia", true)].map { title, isSerif in
            var record: [String: Value] = ["title": .string(title), "id": .string(isSerif ? "serif" : "sans")]
            if serif == isSerif { record["icon"] = .string("menu_check_selected") }
            return .record(record)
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
        guard let window else { return }
        let route: (String) -> Bool = { [weak self] in self?.screen.loomView?.handleTaking("key", [.string($0)]) == true }
        window.set(.Escape, nil, with: self, priority: .medium) { [weak window] _ in window?.isComposingText == true ? .invokeNext : (route("escape") ? .invoked : .rejected) }
        window.set(.Space, nil, with: self, priority: .low) { _ in route("space") ? .invoked : .rejected }
        window.set(.Space, [.shift], with: self, priority: .medium) { _ in route("shiftSpace") ? .invoked : .rejected }
        window.set(.G, [.command], with: self, priority: .medium) { route($0.modifiers.contains(.shift) ? "findPrevious" : "findNext") ? .invoked : .rejected }
        window.set(.Return, nil, with: self, priority: .modal) { route($0.modifiers.contains(.shift) ? "findShiftReturn" : "findReturn") ? .invoked : .rejected }
    }
}

extension InstantViewPage: MiniAppAgentPage {
    var agentWebView: PlatformWebView? { nil }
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
        return MiniAppAgentInfo(id: id, kind: "instant_view", title: title.isEmpty ? screen.defaultBarTitle : title, url: agentPage?.url ?? "", bot: nil, mainButton: nil, secondaryButton: nil, hasBackButton: session.canGoBack, hasSettings: false, isFront: MiniAppAgentBridge.isFront(agentHost))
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
