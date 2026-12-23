import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientPages {
    private static let known: Set<String> = ["settings.privacy", "settings.privacy.selective", "settings.sessions", "settings.blocked", "settings.notifications", "settings.reactionnotifications"]
    private static let sections = ["privacy": "settings.privacy", "sessions": "settings.sessions", "notifications": "settings.notifications"]

    let destination = Promise<Value>(.null)
    private unowned let app: ClientApp
    private let account: ClientAccount
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    var chat: (PeerId) -> Void = { _ in }
    var reveal: (MessageId) -> Void = { _ in }
    var leave: (PeerId) -> Void = { _ in }
    private var stack: [(id: String, screen: Screen, facts: ClientProfile?)] = []
    private var modal: Screen?

    init(_ app: ClientApp, account: ClientAccount, labels: ClientLabels, avatars: ClientAvatars) {
        (self.app, self.account, self.labels, self.avatars) = (app, account, labels, avatars)
        account.pages = self
    }

    func showSettings() {
        guard let root = make("settings.root") else { return }
        app.place(root, "settings")
        app.show(["settings": true])
    }

    func leaveSettings() {
        clear()
        app.place(nil, "settings")
        app.show(["settings": false])
    }

    func section(_ id: String) {
        switch id {
        case "headerEdit":
            app.choose([["id": "editProfile", "title": .string(labels.text("EditAccount.Title")), "icon": "menu_edit"], ["id": "proxy", "title": .string(labels.text("AccountSettings.Proxy")), "icon": "menu_lock"], ["id": "headerLogout", "title": .string(labels.text("LogoutOptions.LogOut")), "icon": "menu_leave", "destructive": true]]) { [weak self] in self?.section($0.asString ?? "") }
        case "editProfile":
            clear()
            editProfile()
        case "proxy": app.proxies?.show()
        case "headerLogout":
            app.ask(ClientDialog(title: labels.text("Account.Confirm.Logout"), text: labels.text("Account.Confirm.LogoutText"), ok: labels.text("LogoutOptions.LogOut"), destructive: true)) { [weak self] in
                if $0 == "ok" { self?.app.logout() }
            }
        case "stories", "myAccount", "info", "info-photo": profile(account.account.peerId)
        default:
            guard let page = Self.sections[id] else { return unavailable() }
            clear()
            open(page)
        }
    }

    func open(_ id: String, _ state: [String: Value] = [:]) {
        guard Self.known.contains(id) else { return unavailable() }
        guard let page = make(id, state) else { return }
        push(id, page)
    }

    private func push(_ id: String, _ page: Screen, _ facts: ClientProfile? = nil) {
        page.settled = { [weak self, weak page] in
            if let self, let page, self.stack.last?.screen === page { self.showTitle() }
            return false
        }
        stack.append((id, page, facts))
        _ = page.send("appear")
        present()
    }

    func back() {
        guard let page = stack.popLast()?.screen else { return }
        _ = page.send("willDisappear")
        _ = page.send("removed")
        _ = stack.last?.screen.send("reappear")
        _ = stack.last?.screen.send("willAppear")
        present()
    }

    func clear() {
        while !stack.isEmpty { back() }
    }

    func push(_ id: String, _ screen: Screen) {
        _ = stack.last?.screen.send("willDisappear")
        push(Page(id: id, screen: screen))
        guard screen.value("bar") == .null, screen.value("canSave") != .null, let settled = screen.settled else { return }
        screen.settled = { [weak self, weak screen] in
            let isChanged = settled()
            guard let self, let screen, self.stack.last?.screen === screen else { return isChanged }
            self.app.show(["page": ["title": .string(self.title), "action": ["title": .string(self.labels.text("Navigation.Done")), "enabled": screen.value("canSave"), "loading": false]]])
            return isChanged
        }
    }

    func close(_ screen: Screen?) { if let screen, stack.last?.screen === screen { back() } }

    func closeModal() {
        modal = nil
        app.place(nil, "modal")
        app.show(["modal": .null])
    }

    func handle(_ name: String) -> Bool {
        switch name {
        case "settings": showSettings()
        case "pageAction" where action == nil: if stack.last?.screen.value("canSave") == true { _ = stack.last?.screen.send("done") }
        case "settingsClosed": leaveSettings()
        case "pageClosed": back()
        case "modalClosed": if modal?.send("close") != true { closeModal() }
        case "modalPrimary": _ = modal?.send("primary")
        default: return false
        }
        return true
    }

    func help(_ kind: String) {
        guard kind == "support" else { return app.visit("https://telegram.org/faq") }
        let _ = (account.engine.peers.supportPeerId() |> deliverOnMainQueue).start(next: { [weak self] in if let id = $0 { self?.chat(id) } })
    }

    func profile(_ id: PeerId) {
        guard let page = make("client.profile") else { return }
        page.emitted = { [weak self] name, arguments in self?.handle(id, name, arguments.first?.asString ?? "") ?? false }
        push("client.profile", page, ClientProfile(page, id, engine: account.engine, account: account.account, labels: labels, avatars: avatars))
    }

    private func handle(_ id: PeerId, _ name: String, _ value: String) -> Bool {
        let engine = account.engine
        switch (name, value) {
        case ("copy", _): _ = Screen.copy(value)
        case ("member", _): if let member = Int64(value) { profile(PeerId(member)) }
        case ("action", "message"): chat(id)
        case ("action", "mute"): let _ = engine.peers.togglePeerMuted(peerId: id, threadId: nil).start()
        case ("action", "join"): let _ = engine.peers.joinChannel(peerId: id, hash: nil).start()
        case ("action", "leave"): leave(id)
        case ("action", "block"):
            let _ = (account.account.postbox.transaction { ($0.getPeerCachedData(peerId: id) as? CachedUserData)?.isBlocked == true } |> mapToSignal { engine.privacy.requestUpdatePeerIsBlocked(peerId: id, isBlocked: !$0) }).start()
        default: return stack.last?.facts?.handle(name, value, on: self) == true
        }
        return true
    }

    func ask(_ dialog: ClientDialog, _ done: @escaping (String) -> Void = { _ in }) { app.ask(dialog, done) }

    func choose(_ items: [Value], _ done: @escaping (Value) -> Void) { app.choose(items, done) }

    private func unavailable() { app.ask(ClientDialog(text: labels.text("UserInfo.Entries.Unavailable"), single: true)) { _ in } }

    private var title: String {
        guard let page = stack.last?.screen else { return "" }
        return labels.text(page.value("barTitle").asString.flatMap { $0.isEmpty ? nil : $0 } ?? page.title)
    }

    private func showTitle() { app.show(["page": stack.isEmpty ? .null : ["title": .string(title)]]) }

    private func present() {
        app.place(stack.last?.screen, "page")
        destination.set(.single(stack.first.map { ["screen": .string($0.id)] } ?? .null))
        showTitle()
    }

    private func make(_ id: String, _ state: [String: Value] = [:]) -> Screen? {
        do {
            let account = account
            let made = try app.screen(id, state: state, backend: { _ in account }) { [weak self] in self?.install($0, id) }
            avatars.attach(made)
            return made
        } catch {
            Log.warn("\(error)")
            return nil
        }
    }

    private func install(_ libraries: LoomLibraries, _ id: String) {
        func text(_ arguments: [Value], _ index: Int = 0) -> String { arguments.indices.contains(index) ? arguments[index].asString ?? "" : "" }
        func state(_ arguments: [Value]) -> [String: Value] { arguments.count > 1 ? arguments[1].fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:] : [:] }
        libraries.implementAction("ui.open") { [weak self] arguments, _ in self?.open(text(arguments), state(arguments)) }
        libraries.implementAction("ui.modal") { [weak self] _, _ in self?.unavailable() }
        libraries.implementAction("ui.copy") { arguments, _ in _ = Screen.copy(text(arguments)) }
        libraries.implementAction("app.presentModal") { [weak self] arguments, _ in self?.show(text(arguments), state(arguments)) }
        libraries.implementAction("app.closeModal") { [weak self] _, _ in self?.closeModal() }
        libraries.implementAction("navigate.back") { [weak self] _, _ in self?.back() }
        libraries.implementSource("peers.get") { [weak self] arguments, _, emit in
            let ids = arguments.first?.asList?.compactMap { ($0.asString ?? $0.asInt.map(String.init)).flatMap(Int64.init) } ?? []
            let disposable = self?.account.people(ids.map { PeerId($0) }).start(next: { emit($0) })
            return { disposable?.dispose() }
        }
        libraries.implementAsync("ui.choose") { [weak self] arguments, call in
            self?.app.ask(ClientDialog(title: text(arguments, 2), text: text(arguments), ok: text(arguments, 3), third: text(arguments, 1))) { call.reply($0 == "ok" ? .int(0) : $0 == "third" ? .int(1) : .null) }
        }
        guard id == "settings.root" else { return }
        libraries.implementAction("ui.menu") { [weak self] arguments, call in
            self?.app.choose(ClientMenus.kept(arguments.count > 1 ? arguments[1].asList ?? [] : [], ["headerLogout"])) { call.send(text(arguments), [$0]) }
        }
    }

    private func show(_ id: String, _ state: [String: Value]) {
        guard id == "sessions.session" else { return unavailable() }
        guard let made = make(id, state) else { return }
        modal = made
        made.settled = { [weak self, weak made] in
            if let self, let made, self.modal === made { self.showModal(made) }
            return false
        }
        app.place(made, "modal")
        _ = made.send("appear")
        showModal(made)
    }

    private func showModal(_ made: Screen) {
        let button = made.value("primaryButton").fields
        app.show(["modal": ["title": .string(labels.text(made.title)), "button": .string(labels.text(button?["title"]?.asString ?? "Modal.OK")), "destructive": button?["destructive"] ?? false, "loading": button?["loading"] ?? false]])
    }
}
