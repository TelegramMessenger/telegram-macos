import CLoomHost
import ClientSession
import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientApp {
    static let version = "12.0"

    let strings: Environment
    let events: ClientEvents
    let session: ClientSession
    let presence: ClientPresence
    let skins: ClientSkins
    var sample: Bool { options.sample }
    var isWalking: Bool { options.walk > 0 }
    private let options: ClientOptions
    private let folder: URL
    private(set) var window: Screen?
    private(set) var screens: [String: Screen] = [:]
    private var auth: ClientAuth?
    private var wanted: String?
    private(set) var main: ClientMain?
    private var walk: ClientWalk?
    private(set) var proxies: ClientProxies?
    var art: ((String, Canvas, CGRect) -> Bool)?
    private var dialogs: [(ClientDialog, (String) -> Void)] = []
    private var levels: [[Value]] = []
    private var picked: ((Value) -> Void)?
    private var escaped = false
    private let state = MetaDisposable()
    private let adopting = MetaDisposable()
    private var theme: ClientTheme?
    private var waiting: [ClientRoute] = []

    init(_ options: ClientOptions, presence: ClientPresence? = nil) throws {
        self.options = options
        self.presence = presence ?? ClientPresence(isUsed: options.rest.contains("--shot"))
        folder = try options.documents ?? Self.find()
        let assets = folder.deletingLastPathComponent().appendingPathComponent("assets")
        strings = try Environment(assets.appendingPathComponent("Localizable.strings"))
        events = try ClientEvents(strings, folder: folder)
        skins = ClientSkins(assets: assets, root: URL(fileURLWithPath: options.root), explicit: options.skin)
        session = try ClientSession(root: options.root, testing: !options.production, version: Self.version, device: "Portable client", online: !options.sample,
                                    present: options.sample ? nil : self.presence.changes)
        let theme = ClientTheme(explicit: options.rest.contains("--theme") ? try settings("client.window").resolvedTheme(mockTheme: nil) : nil, application: Platform.current.application) {
            Screen.theme = $0
            loom_host_redraw()
        }
        Screen.theme = theme.name
        self.theme = theme
        skins.onChange = { [weak self] in self?.reloadSkin() }
        let window = try screen("client.window", libraries: { _ in })
        window.embedded = { [weak self] in $0.hasPrefix("screen:") ? self?.screens[String($0.dropFirst(7))] : nil }
        window.emitted = { [weak self] name, arguments in self?.handle(name, arguments) ?? false }
        window.draw { [weak self] in self?.art?($0, $1, $2) ?? false }
        window.settled = { [weak self] in
            self?.placeFocus()
            return false
        }
        self.window = window
        Desktop.back = { [weak self] in self?.escape() ?? false }
        Desktop.taken = { [weak self] in self?.accept($0) == true || self?.scroll($0) == true }
    }

    private func placeFocus() {
        guard let window else { return }
        if let wanted, window.focus(on: wanted) {
            self.wanted = nil
        } else if !isEditing {
            let chat = window.value("chat") != .null, found = window.pressedAt.x < screens["search"]?.size.width ?? 0
            _ = window.focus(on: window.value("searching").isTruthy && (found || !chat) ? "search" : "draft")
        }
    }

    private var isEditing: Bool { window?.editing == true || screens.values.contains(where: \.editing) }

    private func accept(_ name: String) -> Bool {
        guard name == "enter", let editor = screens["editor"], let window, ["menu", "dialog"].allSatisfy({ window.value($0) == .null }) else { return false }
        return editor.send("done")
    }

    private func scroll(_ name: String) -> Bool {
        guard ["pageup", "pagedown"].contains(name), let window, let history = screens["history"], !screens.values.contains(where: \.editing) else { return false }
        guard !window.value("finding").isTruthy, ["page", "menu", "dialog", "modal", "editor"].allSatisfy({ window.value($0) == .null }) else { return false }
        history.key(name, modifiers: 0)
        return true
    }

    private func escape() -> Bool {
        if let settings = screens["settings"], settings.editing, let window, ["menu", "dialog", "modal", "editor"].allSatisfy({ window.value($0) == .null }) {
            settings.show(["query": ""])
            settings.key("escape", modifiers: 0)
            return true
        }
        escaped = true
        return window?.send("escape") == true && escaped
    }

    deinit {
        state.dispose()
        adopting.dispose()
    }

    private static func find() throws -> URL {
        var base = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() ?? URL(fileURLWithPath: ".")
        while base.pathComponents.count > 1 {
            let folder = base.appendingPathComponent("app/fixtures")
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("client.window.loom").path) { return folder }
            base.deleteLastPathComponent()
        }
        throw Failure("no app folder beside the executable; pass --documents")
    }

    func settings(_ id: String) throws -> Options {
        let skinned = skins.preludeURL != nil
        return try settings(file: ClientScreens.file(id, in: folder, skinned: skinned))
    }

    func settings(file: URL) throws -> Options {
        var made = try Options([file.path] + options.rest)
        made.mock = nil
        let assets = folder.deletingLastPathComponent().appendingPathComponent("assets")
        if made.strings == nil { made.strings = assets.appendingPathComponent("Localizable.strings") }
        if made.media == nil { made.media = assets.appendingPathComponent("media/media.json") }
        if made.size == nil { made.size = CGSize(width: 900, height: 640) }
        if let prelude = skins.preludeURL { made.prelude = prelude }
        if let theme = skins.themeURL { made.theme = theme }
        if let icons = skins.iconsURL { made.icons = icons }
        return made
    }

    var skinChromeState: [String: Value] {
        [
            "hideTabBar": .bool(skins.hidesTabBar),
            "hasDrawer": .bool(skins.hasDrawer),
            "drawerWidth": .int(skins.drawerWidth),
            "sidebarWidth": .int(skins.sidebarWidth),
            "layerWidth": .int(skins.settingsLayerWidth ?? 392),
        ]
    }

    func reloadSkin() {
        window?.show(skinChromeState.merging(["drawer": false]) { $1 })
        main?.reloadSkin()
        loom_host_redraw()
    }

    func screen(_ id: String, background: String? = nil, state: [String: Value] = [:], backend: @escaping (LoomAppDataScope) -> (any LoomAppDataBackend)? = { _ in nil }, libraries: @escaping (LoomLibraries) -> Void) throws -> Screen {
        try screen(settings: try settings(id), background: background, state: state, backend: backend, libraries: libraries)
    }

    func screen(file: URL, background: String? = nil, state: [String: Value] = [:], backend: @escaping (LoomAppDataScope) -> (any LoomAppDataBackend)? = { _ in nil }, libraries: @escaping (LoomLibraries) -> Void) throws -> Screen {
        try screen(settings: try settings(file: file), background: background, state: state, backend: backend, libraries: libraries)
    }

    private func screen(settings initial: Options, background: String?, state: [String: Value], backend: @escaping (LoomAppDataScope) -> (any LoomAppDataBackend)?, libraries: @escaping (LoomLibraries) -> Void) throws -> Screen {
        var settings = initial
        Log.verbose = settings.verbose
        settings.background = background
        let library = ClientLibraries(self, backend: backend, extend: libraries)
        let made = try Screen(settings, state: state, host: library)
        library.screen = made
        made.opened = { [weak self] in self?.visit($0) }
        return made
    }

    func start() {
        state.set((session.state.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0) }))
        session.start()
        options.links.forEach(visit)
    }

    func run() throws -> Bool {
        guard let window else { return false }
        if !options.rest.contains("--shot") { presence.follow() }
        return try Desktop.run(window, settings("client.window"))
    }

    private func reset() {
        adopting.set(nil)
        proxies?.close()
        proxies = nil
        screens = [:]
        auth = nil
        walk = nil
        main = nil
        art = nil
        wanted = nil
        dialogs.removeAll()
        picked = nil
        levels.removeAll()
        window?.show(skinChromeState.merging([
            "stage": "loading", "notice": "", "chat": .null, "draft": "", "quote": .null, "forwarding": "",
            "attached": [], "attachedLast": "", "folders": false, "contacts": .null, "place": .null,
            "settings": false, "settingsLayer": false, "drawer": false, "page": .null, "modal": .null, "editor": .null, "searching": false, "search": "", "dialog": .null, "menu": .null,
        ]) { $1 })
    }

    private func apply(_ state: ClientSession.State) {
        do {
            switch state {
            case .loading:
                reset()
            case let .signIn(account) where options.sample:
                reset()
                let samples = folder.deletingLastPathComponent().appendingPathComponent("assets/sample")
                adopting.set(ClientSample.adopt(account, session, samples: samples).start())
            case let .signIn(account):
                guard auth?.account.id != account.id else { return }
                reset()
                proxies = ClientProxies(self, network: account.network)
                let made = try ClientAuth(self, account: account)
                auth = made
                screens["auth"] = made.root
                window?.show(["stage": "auth"])
            case let .ready(account):
                guard main?.account.id != account.id else { return }
                reset()
                proxies = ClientProxies(self, network: account.network)
                if options.sample { ClientSample.serve(account) }
                let made = try ClientMain(self, account: account)
                main = made
                if isWalking { walk = ClientWalk(made, count: options.walk) }
            }
        } catch {
            Log.warn("\(error)")
            window?.show(["stage": "loading", "notice": .string("\(error)")])
        }
        let routes = waiting
        waiting = []
        routes.forEach(follow)
        loom_host_redraw()
    }

    func visit(_ link: String) { follow(ClientRoute(link)) }

    private func follow(_ route: ClientRoute) {
        switch route {
        case let .web(url): if !Platform.current.workspace.open(url) { loom_host_open_url(url.absoluteString) }
        case _ where proxies == nil: waiting.append(route)
        case let .proxy(server): proxies?.offer(server)
        case let .chat(target, message) where main != nil: main?.follow(target, message: message)
        case let .invite(hash) where main != nil: main?.join(hash)
        case .chat, .invite: waiting.append(route)
        case .unsupported: refuse()
        case .rejected: ask(ClientDialog(text: strings.localized("InAppLinks.InvalidWalletLink"), single: true)) { _ in }
        }
    }

    func refuse() { ask(ClientDialog(title: strings.localized("Chat.Message.OpenLink"), text: strings.localized("MediaCell.Unsupported"), single: true)) { _ in } }

    func place(_ screen: Screen?, _ name: String) {
        screens[name] = screen
        loom_host_redraw()
    }

    func show(_ values: [String: Value]) { window?.show(values) }

    func focus(_ field: String) {
        wanted = field
        loom_host_redraw()
    }

    private func handle(_ name: String, _ arguments: [Value]) -> Bool {
        switch name {
        case "answered":
            guard !dialogs.isEmpty else { return true }
            let done = dialogs.removeFirst().1
            present()
            done(arguments.first?.asString ?? "")
        case "menuPick": pick(arguments.first?.asInt ?? -1)
        case "menuClosed": pick(nil)
        case "escapeUnused": escaped = false
        default: return proxies?.handle(name) == true || main?.handle(name, arguments) == true
        }
        return true
    }

    func ask(_ dialog: ClientDialog, _ done: @escaping (String) -> Void) {
        dialogs.append((dialog, done))
        if dialogs.count == 1 { present() }
    }

    private func present() {
        guard let dialog = dialogs.first?.0 else {
            window?.show(["dialog": .null])
            return
        }
        let cancel = dialog.single ? "" : dialog.cancel.isEmpty ? dialog.third.isEmpty ? strings.localized("Alert.Cancel") : "" : dialog.cancel
        window?.show(["dialog": [
            "title": .string(dialog.title), "text": .string(dialog.text), "ok": .string(dialog.ok.isEmpty ? strings.localized("Alert.OK") : dialog.ok),
            "cancel": .string(cancel), "third": .string(dialog.third), "destructive": .bool(dialog.destructive),
        ]])
    }

    func choose(_ items: [Value], _ done: @escaping (Value) -> Void) {
        guard !items.isEmpty else { return }
        picked = done
        levels = [items]
        let point = window?.pressedAt ?? .zero
        window?.show(["menuAt": ["x": .double(Double(point.x)), "y": .double(Double(point.y))]])
        unfold()
    }

    private func unfold() { window?.show(["menu": levels.last.map { .list(ClientMenus.shown($0, back: levels.count > 1 ? strings.localized("Navigation.back") : nil)) } ?? .null]) }

    private func pick(_ index: Int?) {
        let lead = levels.count > 1 ? 2 : 0
        if let index, index < lead {
            levels.removeLast()
            return unfold()
        }
        let item = index.flatMap { index in levels.last.flatMap { $0.indices.contains(index - lead) ? $0[index - lead] : nil } }
        if let inner = item?.fields?["items"]?.asList {
            levels.append(inner)
            return unfold()
        }
        let done = picked
        (picked, levels) = (nil, [])
        unfold()
        if let index, let item { done?(item.fields?["id"] ?? .int(index - lead)) }
    }
}
