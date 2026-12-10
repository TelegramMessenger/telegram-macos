import Cocoa
import WebKit
import InputDataUI
import Foundation
import LoomCore
import TGUIKit
import SwiftSignalKit
import TelegramCore
import InAppSettings
import TelegramContext
import KeyboardKey
import Postbox
import TelegramTheme
import TelegramUtils

public final class InstantViewInBrowser: LoomScreenController, BrowserPage {

    public let context: any AccountContextProtocol
    fileprivate let session: any BrowserInstantViewSession
    private let browser: BrowserLinkManager

    private init(session: any BrowserInstantViewSession, context: any AccountContextProtocol, browser: BrowserLinkManager, environment: LoomUIEnvironment) throws {
        self.session = session
        self.context = context
        self.browser = browser
        try super.init(session.source, environment: environment, state: session.initialState)
        account = context
        bar = .init(height: 0)
        titleText = localizedString("Telegram.InstantViewInBrowser")
        libraries = session.libraries
        let sessionMedia = session.media
        let accountMedia = (context as? LoomUIContextProviding)?.loomMedia
        media = { element, changed in
            sessionMedia(element, changed) ?? accountMedia?(element, changed)
        }
        onResult = { [weak browser] _ in
            browser?.close(confirm: false)
        }
    }

    public convenience init?(webPage: TelegramMediaWebpage, context: any AccountContextProtocol, url: String, anchor: String?, browser: BrowserLinkManager) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let session = BrowserHooks.shared.makeInstantViewSession(context, webPage, url, anchor) else {
            return nil
        }
        do {
            try self.init(session: session, context: context, browser: browser, environment: environment)
        } catch {
            return nil
        }
    }

    public func contextMenu() -> ContextMenu {
        let menu = ContextMenu()
        let context = self.context
        let serif = session.fontSerif

        menu.addItem(ContextMenuItem("San Francisco", handler: {
            _ = updateInstantViewAppearanceSettingsInteractively(postbox: context.account.postbox, {
                $0.withUpdatedFontSerif(false)
            }).start()
        }, itemImage: serif ? nil : BrowserHooks.shared.menuIcon(.checkSelected)))

        menu.addItem(ContextMenuItem("Georgia", handler: {
            _ = updateInstantViewAppearanceSettingsInteractively(postbox: context.account.postbox, {
                $0.withUpdatedFontSerif(true)
            }).start()
        }, itemImage: serif ? BrowserHooks.shared.menuIcon(.checkSelected) : nil))

        return menu
    }

    public func backButtonPressed() {
        session.back()
    }

    public func reloadPage() {
    }

    public var externalState: Signal<WebpageModalState, NoError> {
        return session.chromeState |> map {
            return .init(isBackButton: $0.isBackButton, isLoading: false, isSite: true, title: $0.title)
        }
    }

    public func add(_ tab: BrowserTabData.Data) -> Bool {
        switch tab {
        case let .instantView(url, webPage, anchor):
            return session.add(url: url, webPage: webPage, anchor: anchor)
        default:
            return false
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        session.attach(self)
        MiniAppAgentBridge.register(self)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        session.viewWillAppear(animated)
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        session.setWindow(window)
        session.viewDidAppear(animated)
        installKeyboard()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session.viewWillDisappear(animated)
        window?.removeAllHandlers(for: self)
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        session.viewDidDisappear(animated)
    }

    private func installKeyboard() {
        let keys: [(KeyboardKey, NSEvent.ModifierFlags?, HandlerPriority, String)] = [
            (.Escape, nil, .medium, "escape"),
            (.Space, nil, .low, "space"),
            (.Space, [.shift], .medium, "shiftSpace")
        ]
        for (key, modifiers, priority, name) in keys {
            window?.set(handler: { [weak self] _ in
                if key == .Escape, (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return .invokeNext }
                return self?.loomView?.handleTaking("key", [.string(name)]) == true ? .invoked : .rejected
            }, with: self, for: key, priority: priority, modifierFlags: modifiers)
        }
        window?.set(handler: { [weak self] event in
            let name = event.modifierFlags.contains(.shift) ? "findPrevious" : "findNext"
            return self?.loomView?.handleTaking("key", [.string(name)]) == true ? .invoked : .rejected
        }, with: self, for: .G, priority: .medium, modifierFlags: [.command])
        window?.set(handler: { [weak self] event in
            let name = event.modifierFlags.contains(.shift) ? "findShiftReturn" : "findReturn"
            return self?.loomView?.handleTaking("key", [.string(name)]) == true ? .invoked : .rejected
        }, with: self, for: .Return, priority: .modal)
    }
}


extension InstantViewInBrowser: MiniAppAgentPage {
    var agentWebView: WKWebView? {
        return nil
    }

    var agentView: NSView? {
        return isLoaded() ? view : nil
    }

    private var agentPage: BrowserInstantViewArticle? {
        return session.currentArticle
    }

    private var articleTitle: String? {
        let blocks = agentPage?.instantPage?.blocks ?? []
        for block in blocks {
            if case let .title(text) = block {
                let value = text.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    func agentInfo(id: Int) -> MiniAppAgentInfo {
        let title = articleTitle ?? agentPage?.defaultBarTitle ?? ""
        return MiniAppAgentInfo(id: id, kind: "instant_view", title: title.isEmpty ? defaultBarTitle : title, url: agentPage?.url ?? "", bot: nil, botId: nil, mainButton: nil, secondaryButton: nil, hasBackButton: session.canGoBack, hasSettings: false, isFront: MiniAppAgentBridge.isFront(isLoaded() ? view : nil))
    }

    func agentPress(_ control: MiniAppAgentControl) -> Bool {
        if control == .close {
            browser.close(confirm: false)
            return true
        }
        guard control == .back, session.canGoBack else {
            return false
        }
        backButtonPressed()
        return true
    }

    func agentText(limit: Int) -> String? {
        guard let controller = agentPage else {
            return nil
        }
        let instantPage = controller.instantPage ?? {
            if case let .Loaded(content) = controller.webPage.content {
                return content.instantPage?._parse()
            }
            return nil
        }()
        guard let instantPage else {
            return nil
        }
        let text = InstantPageAgentText.text(instantPage, title: controller.defaultBarTitle)
        return text.count > limit ? String(text.prefix(limit)) : text
    }
}
