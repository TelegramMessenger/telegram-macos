import ClientSession
import ClientUploads
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientPages {
    private static let known: Set<String> = ["settings.privacy", "settings.privacy.selective", "settings.privacy.messages", "settings.autoremove", "settings.archive", "settings.sessions", "sessions.websites", "settings.blocked", "settings.notifications", "settings.reactionnotifications", "settings.notificationcategory",
                                             "settings.notificationsound", "settings.litemode", "settings.appearance", "settings.autonight", "settings.data_storage", "storage.usage", "storage.exceptions", "settings.language", "stickers.installed", "stickers.archived", "stickers.featured", "stickers.customEmoji", ClientFolderSettings.list]
    private static let sheets: [String: (button: String, destructive: Bool)] = ["contacts.add": ("Modal.Create", false), "sessions.session": ("Modal.OK", false), "settings.notificationexception": ("Modal.Done", false), "settings.privacy.payment": ("PrivacySettings.Desktop.Clear", true), "settings.privacy.messages.price": ("Modal.OK", false), "settings.logout": ("LogoutOptions.LogOut", true), "settings.about": ("", false)]
    private static let offered: [String: Set<String>] = [
        "settings.root": ["addAccount", "headerLogout"],
        ClientFolderSettings.list: ["edit", "addChats", "share", "delete"],
        "settings.notificationcategory": ["mute1h", "mute8h", "mute3d", "muteForever", "unmute", "previews", "storyOn", "storyOff", "sender", "sound", "remove"],
    ]
    private static let sections = ["privacy": "settings.privacy", "sessions": "settings.sessions", "notifications": "settings.notifications", "filters": ClientFolderSettings.list, "data": "settings.data_storage", "appearance": "settings.appearance", "power": "settings.litemode", "language": "settings.language", "stickers": "stickers.installed"]

    let destination = Promise<Value>(.null)
    let location = Promise<Value>([:])
    unowned let app: ClientApp
    let account: ClientAccount
    let labels: ClientLabels
    let avatars: ClientAvatars
    var chat: (PeerId) -> Void = { _ in }
    weak var photos: Attachments?
    var call: (PeerId) -> Void = { _ in }
    var reveal: (MessageId) -> Void = { _ in }
    var leave: (PeerId) -> Void = { _ in }
    var folder: (Int32) -> Void = { _ in }
    var topic: (PeerAndThreadId) -> Void = { _ in }
    var emoji: (String, Canvas, CGRect, Screen?) -> Bool = { _, _, _, _ in false }
    var icon: (String, Canvas, CGRect, Screen?) -> Bool = { _, _, _, _ in false }
    weak var media: ClientMedia?
    var play: (Message) -> Void = { _ in }
    var resume: (String) -> Bool = { _ in false }
    var sound: Signal<ClientSound, NoError> = .single(ClientSound())
    var preview: (() throws -> ClientAppearancePreview)?
    private struct Page {
        let id: String
        let screen: Screen
        var peer: PeerId?
        var facts: ClientProfile?
        var title = ""
        var button: String?
        var focus: [String] = []
    }

    private var stack: [Page] = []
    private var modals: [(screen: Screen, title: String, button: String?, destructive: Bool, size: CGSize, done: (Value) -> Void, cancelled: () -> Void)] = []
    private var modal: (screen: Screen, title: String, button: String?, destructive: Bool, size: CGSize, done: (Value) -> Void, cancelled: () -> Void)? { modals.last }
    private var focus: [String] = []
    var search: ClientSettingsSearch? { app.settingsSearch }
    var proxyServers: Signal<[ProxyServerSettings], NoError> { app.proxies?.saved ?? .single([]) }

    init(_ app: ClientApp, account: ClientAccount, labels: ClientLabels, avatars: ClientAvatars) {
        (self.app, self.account, self.labels, self.avatars) = (app, account, labels, avatars)
        account.pages = self
    }

    func isPage(_ id: String) -> Bool { Self.known.contains(id) }

    func isSheet(_ id: String) -> Bool { Self.sheets[id] != nil }

    var canAddAccount: Signal<Bool, NoError> {
        app.session.accounts |> map { accounts in
            let premium = accounts.contains { $0.user?.isPremium == true }
            return accounts.count < ClientSession.normalAccountLimit + (premium ? 1 : 0)
        }
    }

    func showSettings() {
        guard let root = make("settings.root", ["measureSettings": true]) else { return }
        app.place(root, "settings")
        app.show(["settings": true])
    }

    func leaveSettings() {
        clear()
        avatars.setAccounts([])
        app.place(nil, "settings")
        app.show(["settings": false])
    }

    private func showContacts() {
        guard let list = make("contacts.list", ["visible": true, "openOnPress": true], background: "card") else { return }
        app.place(list, "contacts")
        app.show(["contacts": true])
    }

    func leaveContacts() {
        app.place(nil, "contacts")
        app.show(["contacts": .null])
    }

    func section(_ id: String) {
        switch id {
        case "headerEdit":
            app.choose([["id": "editProfile", "title": .string(labels.text("EditAccount.Title")), "icon": "menu_edit"], ["id": "proxy", "title": .string(labels.text("AccountSettings.Proxy")), "icon": "menu_lock"], ["id": "headerLogout", "title": .string(labels.text("LogoutOptions.LogOut")), "icon": "menu_leave", "destructive": true]]) { [weak self] in self?.section($0.asString ?? "") }
        case "editProfile":
            clear()
            editProfile()
        case "proxy": app.proxies?.show()
        case "addAccount", "beginAddingAccount": app.session.beginAddingAccount()
        case _ where id.hasPrefix("account:"):
            if let value = Int64(id.dropFirst("account:".count)) { app.session.switchToAccount(AccountRecordId(rawValue: value)) }
        case _ where id.hasPrefix("accountLogout:"):
            if let value = Int64(id.dropFirst("accountLogout:".count)) { app.session.logout(AccountRecordId(rawValue: value)) }
        case "headerLogout":
            show("settings.logout", [:])
        case "stories", "myAccount", "info", "info-photo":
            clear()
            profile(account.account.peerId)
        default:
            guard let page = Self.sections[id] else { return unavailable() }
            section(screen: page)
        }
    }

    func section(screen id: String) {
        guard Self.known.contains(id) else { return unavailable() }
        clear()
        open(id)
    }

    func open(_ id: String, _ state: [String: Value] = [:]) {
        guard Self.known.contains(id), id != "settings.notificationsound" || state["target"] != nil else { return unavailable() }
        if id == "storage.usage" { return openStorage(ClientStorage.Place()) }
        if let screen = make(id, state) { push(Page(id: id, screen: screen)) }
    }

    @discardableResult
    func push(_ id: String, _ state: [String: Value], title: String, button: String? = nil, focus: [String] = [], backend: (any LoomAppDataBackend)? = nil, extend: @escaping (LoomLibraries) -> Void = { _ in }, _ published: @escaping (Value, Screen?) -> Void) -> Screen? {
        let screen = make(id, state, backend: backend) { libraries in
            libraries.implementAction("ui.publish") { arguments, call in published(arguments.first ?? .null, call.origin as? Screen) }
            extend(libraries)
        }
        guard let screen else { return nil }
        screen.emitted = { [weak self] name, _ in
            if name == "submit" { self?.act() }
            return name == "submit"
        }
        push(Page(id: id, screen: screen, title: title, button: button, focus: focus))
        return screen
    }

    private func push(_ page: Page) {
        page.screen.settled = { [weak self, weak screen = page.screen] in
            guard let self, let screen, self.stack.last?.screen === screen else { return false }
            if self.modal == nil, self.focus.contains(where: { screen.focus(on: $0) }) { self.focus = [] }
            self.showTitle()
            return false
        }
        (focus, stack) = (page.focus, stack + [page])
        _ = page.screen.send("appear")
        present()
    }

    func back() {
        guard let page = stack.popLast()?.screen else { return }
        _ = page.send("willDisappear")
        _ = page.send("removed")
        focus = stack.last?.focus ?? []
        _ = stack.last?.screen.send("reappear")
        _ = stack.last?.screen.send("willAppear")
        present()
    }

    func leave(_ family: String) {
        while stack.last?.id.hasPrefix(family) == true { back() }
    }

    func clear() {
        while !stack.isEmpty { back() }
    }

    func push(_ id: String, _ screen: Screen, title: String = "", focus: [String] = []) {
        _ = stack.last?.screen.send("willDisappear")
        push(Page(id: id, screen: screen, title: title, focus: focus))
        guard screen.value("bar") == .null, screen.value("canSave") != .null, let settled = screen.settled else { return }
        screen.settled = { [weak self, weak screen] in
            let isChanged = settled()
            guard let self, let screen, self.stack.last?.screen === screen else { return isChanged }
            self.app.show(["page": ["title": .string(self.title), "action": ["title": .string(self.labels.text("Navigation.Done")), "enabled": screen.value("canSave"), "loading": false]]])
            return isChanged
        }
    }

    func isOpen(_ screen: Screen) -> Bool { stack.last?.screen === screen }

    func close(_ screen: Screen?) { if let screen, stack.last?.screen === screen { back() } }

    func closeModal() {
        let cancelled = modals.popLast()?.cancelled
        placeModal()
        cancelled?()
    }

    func closeModals() { while modal != nil { closeModal() } }

    func handle(_ name: String) -> Bool {
        switch name {
        case "settings": showSettings()
        case "pageAction" where action == nil: if stack.last?.screen.value("canSave") == true { _ = stack.last?.screen.send("done") }
        case "settingsClosed": leaveSettings()
        case "contacts": showContacts()
        case "contactsClosed": leaveContacts()
        case "contactAdd": show("contacts.add", [:])
        case "pageClosed": if stack.last?.screen.send("back") != true { back() }
        case "pageAction": act()
        case "modalClosed": if modal?.screen.send("close") != true { closeModal() }
        case "modalPrimary": _ = modal?.screen.send("primary")
        default: return false
        }
        return true
    }

    func help(_ kind: String) {
        guard kind == "support" else { return app.visit("https://telegram.org/faq") }
        let _ = (account.engine.peers.supportPeerId() |> deliverOnMainQueue).start(next: { [weak self] in if let id = $0 { self?.chat(id) } })
    }

    func profile(_ id: PeerId, topic: Int64? = nil, savedMedia: Bool = false) {
        let account = self.account.account, place = PeerAndThreadId(peerId: id, threadId: topic)
        guard !savedMedia || id == account.peerId,
              let page = make("client.profile", savedMedia ? ["savedMedia": .bool(true)] : [:]) else { return }
        let facts = ClientProfile(page, place, engine: self.account.engine, account: account, labels: labels, avatars: avatars)
        if savedMedia {
            page.emitted = { [weak self, weak page, weak facts] name, arguments in
                guard let self, let page, self.stack.last?.screen === page else { return false }
                return facts?.handleSavedMedia(name, arguments.first?.asString, on: self) == true
            }
            push(Page(id: "client.profile", screen: page, facts: facts, title: "Peer.SavedMessages"))
            facts.startSavedMedia(HiddenChatsStorage.confirmedAbsent(accountManager: app.session.manager, postbox: account.postbox, userId: account.peerId))
            return
        }
        page.emitted = { [weak self] name, arguments in self?.handle(place, name, arguments.first?.asString ?? "") ?? false }
        push(Page(id: "client.profile", screen: page, peer: id, facts: facts))
    }

    private func handle(_ place: PeerAndThreadId, _ name: String, _ value: String) -> Bool {
        let engine = account.engine, id = place.peerId
        switch (name, value) {
        case ("copy", _): _ = Screen.copy(value)
        case ("member", _): if let member = Int64(value) { profile(PeerId(member)) }
        case ("action", "message"): chat(id)
        case ("action", "call"): call(id)
        case ("action", "mute"): let _ = engine.peers.togglePeerMuted(peerId: id, threadId: place.threadId).start()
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

    func toast(_ text: String) { app.toast(text) }

    func unavailable() { app.ask(ClientDialog(text: labels.text("UserInfo.Entries.Unavailable"), single: true)) { _ in } }

    private var title: String {
        guard let page = stack.last else { return "" }
        return labels.text([page.title, page.screen.value("navTitle").asString ?? "", page.screen.value("barTitle").asString ?? "", page.screen.value("headerTitle").asString ?? "", page.screen.title].first { !$0.isEmpty && $0 != page.id } ?? "")
    }

    private var action: (title: String, enabled: Bool, loading: Bool, id: Value?)? {
        let own = stack.last?.screen.value("bar") ?? .null, bar = own == .null ? stack.last?.screen.value("doneBar") : own, button = bar?.asList?.first?.fields
        guard let item = button ?? bar?.fields, let title = item["title"]?.asString ?? stack.last?.button, item["hidden"]?.isTruthy != true else { return nil }
        return (labels.text(title), item["enabled"]?.isTruthy != false, item["loading"]?.isTruthy == true, button?["id"])
    }

    private func act() {
        guard let page = stack.last?.screen, let action, action.enabled, !action.loading else { return }
        _ = action.id.map { page.send("barButton", [$0]) } ?? page.send("done")
    }

    private func showTitle() {
        let action = action.map { ["title": .string($0.title), "enabled": .bool($0.enabled), "loading": .bool($0.loading)] as Value } ?? .null
        app.show(["page": stack.isEmpty ? .null : ["title": .string(title), "action": action]])
    }

    private func present() {
        app.place(stack.last?.screen, "page")
        destination.set(.single(stack.first.map { ["screen": .string($0.id), "ownProfile": .bool($0.peer == account.account.peerId)] } ?? .null))
        showTitle()
    }

    func make(_ id: String, _ state: [String: Value] = [:], background: String? = nil, backend: (any LoomAppDataBackend)? = nil, art: @escaping (String, Canvas, CGRect) -> Bool = { _, _, _ in false },
              extend: @escaping (LoomLibraries) -> Void = { _ in }) -> Screen? {
        do {
            let account = backend ?? account
            let install: (LoomLibraries) -> Void = { [weak self] in
                self?.install($0, id)
                extend($0)
            }
            #if os(Linux) || os(Windows)
            let made = id == "settings.root" ? try app.hosted(id, state: state, backend: account, libraries: install) : try app.screen(id, background: background, state: state, backend: { _ in account }, libraries: install)
            #else
            let made = try app.screen(id, background: background, state: state, backend: { _ in account }, libraries: install)
            #endif
            let preview = id == "settings.appearance" ? try self.preview?() : nil
            made.sized = preview?.size
            made.draw { [weak self, weak made, avatars, appearance = app.appearance] in art($0, $1, $2) || appearance.thumbnail($0, $1, $2) || preview?.draw($0, $1, $2, on: made) == true || avatars.draw($0, $1, $2, on: made) || self?.emoji($0, $1, $2, made) == true }
            return made
        } catch {
            Log.warn("\(error)")
            return nil
        }
    }

    private func install(_ libraries: LoomLibraries, _ id: String) {
        func text(_ arguments: [Value], _ index: Int = 0) -> String { arguments.indices.contains(index) ? arguments[index].asString ?? "" : "" }
        func state(_ arguments: [Value]) -> [String: Value] { arguments.count > 1 ? arguments[1].fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:] : [:] }
        LoomAppData.installTokenizer(libraries, ClientSettingsSearch.words)
        libraries.implementAction("ui.open") { [weak self] arguments, _ in
            if text(arguments, 2) == "modal" { self?.show(text(arguments), state(arguments)) } else { self?.open(text(arguments), state(arguments)) }
        }
        libraries.implementAction("ui.push") { [weak self] arguments, _ in self?.open(text(arguments), state(arguments)) }
        if id == "settings.appearance" {
            libraries.implementAction("ui.publish") { [weak self] arguments, _ in
                guard arguments.first == "theme_wallpaper", let self, let made = make("wallpaper.picker") else { return }
                show(made, button: "Chat.WP.SelectFromFile", size: CGSize(width: 380, height: 400))
            }
        }
        libraries.implementSource("account.canAdd") { [weak self] _, _, emit in
            guard let self else {
                emit(.bool(false))
                return {}
            }
            let disposable = (self.canAddAccount |> deliverOnMainQueue).start(next: { emit(.bool($0)) })
            return { disposable.dispose() }
        }
        libraries.implementAsync("account.logoutWarning") { [weak self] _, call in
            call.reply(self == nil ? .null : ["balance": .null])
        }
        libraries.implementAction("account.logout") { [weak self] _, _ in
            guard let self else { return }
            self.app.session.logout(self.account.account.id)
        }
        libraries.implementAction("account.add") { [weak self] _, _ in
            self?.app.session.beginAddingAccount()
        }
        libraries.implementAction("ui.done") { [weak self] arguments, call in self?.finish(arguments.first ?? .null, call.origin as? Screen) }
        libraries.implementAction("ui.pickPeer") { [weak self] arguments, call in
            func values(_ index: Int) -> [String] { arguments.indices.contains(index) ? arguments[index].asList?.compactMap(\.asString) ?? [] : [] }
            self?.pick(ClientPicker.Request(title: text(arguments, 1), kinds: Set(values(2)), excluded: Set(values(3).compactMap(Int64.init).map { PeerId($0) }))) { ids, peers in
                guard let labels = self?.labels, let id = ids.first, let peer = Int64(id).flatMap({ peers[PeerId($0)] }) else { return }
                call.send(text(arguments), [.string(id), ["title": .string(labels.person(peer))]])
            }
        }
        libraries.implementAsync("ui.pickStorageExceptions") { [weak self] arguments, call in
            self?.pickStorageExceptions(text(arguments), excluded: arguments.last?.asList?.compactMap(\.asString) ?? [], call) ?? call.reply(.null)
        }
        libraries.implementAction("ui.modal") { [weak self] arguments, call in
            let event = text(arguments, 2)
            self?.show(text(arguments), state(arguments)) { value in
                if !event.isEmpty { call.send(event, [value]) }
            }
        }
        libraries.implementAction("app.presentModal") { [weak self] arguments, _ in self?.show(text(arguments), state(arguments)) }
        libraries.implementAction("app.closeModal") { [weak self] _, _ in self?.closeModal() }
        libraries.implementAction("ui.closeModals") { [weak self] _, _ in
            self?.closeModals()
            self?.clear()
        }
        libraries.implementAction("navigate.chat") { [weak self] arguments, _ in if let id = Int64(text(arguments)) { self?.chat(PeerId(id)) } }
        libraries.implementAction("navigate.back") { [weak self] _, _ in self?.back() }
        libraries.implementAction("navigate.peer") { [weak self] arguments, _ in if let id = Int64(text(arguments)) { self?.profile(PeerId(id)) } }
        for name in ["navigate.passcode", "navigate.premium"] { libraries.implementAction(name) { [weak self] _, _ in self?.unavailable() } }
        libraries.implementAction("navigate.changePhone") { [weak self] _, _ in self?.changeNumber() }
        libraries.implementAction("navigate.storage") { [weak self] _, _ in
            self?.closeModals()
            self?.section(screen: "storage.usage")
        }
        libraries.implementAction("navigate.faq") { [weak self] _, _ in self?.help("faq") }
        libraries.implementAction("navigate.support") { [weak self] _, _ in self?.help("support") }
        libraries.implementSource("peers.get") { [weak self] arguments, _, emit in
            let ids = arguments.first?.asList?.compactMap { ($0.asString ?? $0.asInt.map(String.init)).flatMap(Int64.init) } ?? []
            let disposable = self?.account.people(ids.map { PeerId($0) }).start(next: { emit($0) })
            return { disposable?.dispose() }
        }
        libraries.implementAsync("ui.choose") { [weak self] arguments, call in
            self?.app.ask(ClientDialog(title: text(arguments, 2), text: text(arguments), ok: text(arguments, 3), third: text(arguments, 1))) { call.reply($0 == "ok" ? .int(0) : $0 == "third" ? .int(1) : .null) }
        }
        guard let offered = Self.offered[id] else { return }
        libraries.implementAction("ui.menu") { [weak self] arguments, call in
            let name = text(arguments)
            let items = arguments.count > 1 ? arguments[1].asList ?? [] : []
            let actions = id == "settings.root" && name == "accountMenu" ? items.filter { $0.fields?["id"]?.fields?["action"] == .string("delete") } : ClientMenus.kept(items, offered)
            self?.app.choose(actions) { call.send(name, [$0]) }
        }
    }

    func show(_ id: String, _ state: [String: Value] = [:], _ done: @escaping (Value) -> Void = { _ in }) {
        guard let sheet = Self.sheets[id] else { return unavailable() }
        let size: CGSize = id == "settings.about" ? CGSize(width: 300, height: 240) : id == "settings.privacy.messages.price" ? CGSize(width: 360, height: 220) : CGSize(width: 440, height: 560)
        let focus = id == "settings.privacy.messages.price" ? ["price"] : id == "contacts.add" ? ["firstName"] : []
        if let made = make(id, state) { show(made, button: sheet.button.isEmpty ? nil : sheet.button, destructive: sheet.destructive, focus: focus, size: size, done) }
    }

    func show(_ made: Screen, title: String = "", button: String? = nil, destructive: Bool = false, focus: [String] = [], size: CGSize = CGSize(width: 440, height: 560), isAbove: Bool = false, cancelled: @escaping () -> Void = {}, _ done: @escaping (Value) -> Void = { _ in }) {
        (modals, self.focus) = ((isAbove ? modals : []) + [(made, title, button, destructive, size, done, cancelled)], focus)
        made.settled = { [weak self, weak made] in
            guard let self, let made, self.modal?.screen === made else { return false }
            if self.focus.contains(where: { made.focus(on: $0) }) { self.focus = [] }
            self.showModal()
            return false
        }
        app.place(made, "modal")
        _ = made.send("appear")
        showModal()
    }

    private func placeModal() {
        app.place(modal?.screen, "modal")
        modal == nil ? app.show(["modal": .null]) : showModal()
    }

    private func finish(_ value: Value, _ screen: Screen?) {
        guard let index = modals.lastIndex(where: { $0.screen === screen }) ?? modals.indices.last else { return back() }
        let done = modals[index].done
        modals.removeSubrange(index...)
        placeModal()
        done(value)
    }

    func replaceModal(_ made: Screen, title: String = "", button: String? = nil, focus: [String] = [], size: CGSize = CGSize(width: 440, height: 560), tag: String) {
        let previous = modals.popLast()?.done
        show(made, title: title, button: button, focus: focus, size: size, isAbove: !modals.isEmpty) { result in
            previous?(.list([.string(tag), result]))
        }
    }

    private func showModal() {
        guard let (made, title, key, destructive, size, _, _) = modal else { return }
        let button = made.value("primaryButton").fields ?? made.value("button").fields, heading = made.value("heading").fields?["text"]?.asString ?? ["heading", "modalTitle", "promptTitle", "title"].compactMap { made.value($0).asString }.first { !$0.isEmpty }.map { labels.text($0) }
        let canSave = made.value("canSave")
        let enabled = (button?["enabled"] ?? (canSave != .null ? canSave : made.value("valid"))) != false
        app.show(["modal": ["title": .string(title.isEmpty ? heading ?? labels.text(made.title) : title), "button": .string(key.map { labels.text(button?["title"]?.asString ?? $0) } ?? ""), "destructive": button?["destructive"] ?? .bool(destructive),
                            "loading": button?["loading"] ?? false, "enabled": .bool(enabled), "width": .int(Int(size.width)), "height": .int(Int(size.height))]])
    }
}

extension LoomAppDataBackend {
    func setting(_ key: String) -> LoomAppSetting? { nil }
    func present(_ native: Any, for call: LoomCall) {}
}
