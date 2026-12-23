import CLoomHost
import ClientSecurity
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
    private(set) var session: ClientSession!
    private(set) var lock: ClientLock!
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
    private let gate = ClientGate<ClientDialog>()
    private var levels: [[Value]] = []
    private var picked: ((Value) -> Void)?
    private var escaped = false
    private let state = MetaDisposable()
    private let adopting = MetaDisposable()
    private var theme: ClientTheme?
    private var waiting: [ClientRoute] = []

    init(_ options: ClientOptions) throws {
        self.options = options
        folder = try options.documents ?? Self.find()
        strings = try Environment(folder.deletingLastPathComponent().appendingPathComponent("assets/Localizable.strings"))
        events = try ClientEvents(strings, folder: folder)
        let theme = ClientTheme(explicit: options.rest.contains("--theme") ? try settings("client.window").resolvedTheme(mockTheme: nil) : nil, application: Platform.current.application) {
            Screen.theme = $0
            loom_host_redraw()
        }
        Screen.theme = theme.name
        self.theme = theme
        let window = try screen("client.window", libraries: { _ in })
        window.embedded = { [weak self] in $0 == "screen:lock" ? self?.lock.screen : $0.hasPrefix("screen:") ? self?.screens[String($0.dropFirst(7))] : nil }
        window.emitted = { [weak self] name, arguments in self?.handle(name, arguments) ?? false }
        window.draw { [weak self] in self?.art?($0, $1, $2) ?? false }
        window.settled = { [weak self] in
            self?.placeFocus()
            return false
        }
        self.window = window
        lock = try ClientLock(self, vault: ClientVault(root: options.root))
        if !lock.hasPasscode { try open() }
        Desktop.back = { [weak self] in self?.escape() ?? false }
        Desktop.taken = { [weak self] in self?.scroll($0) ?? false }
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

    private func scroll(_ name: String) -> Bool {
        guard !gate.isLocked, let window else { return false }
        if window.value("gallery") != .null {
            guard ["menu", "dialog"].allSatisfy({ window.value($0) == .null }) else { return false }
            if let step = ["left": -1, "right": 1][name] { main?.turn(step) }
            return true
        }
        guard ["pageup", "pagedown"].contains(name), let history = screens["history"], !screens.values.contains(where: \.editing) else { return false }
        guard !window.value("finding").isTruthy, ["page", "menu", "dialog", "modal"].allSatisfy({ window.value($0) == .null }) else { return false }
        history.key(name, modifiers: 0)
        return true
    }

    private func escape() -> Bool {
        if !gate.isLocked, let settings = screens["settings"], settings.editing, let window, ["menu", "dialog", "modal", "gallery"].allSatisfy({ window.value($0) == .null }) {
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
        var made = try Options([ClientScreens.file(id, in: folder).path] + options.rest)
        made.mock = nil
        if made.size == nil { made.size = CGSize(width: 900, height: 640) }
        return made
    }

    func screen(_ id: String, background: String? = nil, state: [String: Value] = [:], backend: @escaping (LoomAppDataScope) -> (any LoomAppDataBackend)? = { _ in nil }, libraries: @escaping (LoomLibraries) -> Void) throws -> Screen {
        var settings = try settings(id)
        Log.verbose = settings.verbose
        settings.background = background
        let library = ClientLibraries(self, backend: backend, extend: libraries)
        let made = try Screen(settings, state: state, host: library)
        library.screen = made
        made.opened = { [weak self] in self?.visit($0) }
        return made
    }

    private func open() throws {
        session = try ClientSession(vault: lock.vault, testing: !options.production, version: Self.version, device: "Portable client", online: !options.sample, locked: lock.locked.get())
        lock.attach(session.manager)
    }

    func start() {
        guard let session else { return lock.lock() }
        state.set((session.state.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0) }))
        session.start()
        options.links.forEach(visit)
    }

    func run() throws -> Bool {
        guard let window else { return false }
        if !options.rest.contains("--shot") { ClientWindow.shown = .host }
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
        gate.clear()
        picked = nil
        levels.removeAll()
        window?.show(["stage": "loading", "notice": "", "chat": .null, "draft": "", "quote": .null, "forwarding": "",
                      "attached": [], "attachedLast": "", "folders": false, "contacts": .null, "place": .null,
                      "settings": false, "page": .null, "modal": .null, "searching": false, "search": "", "menu": .null])
        present()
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
            fail(error)
        }
        followWaiting()
        loom_host_redraw()
    }

    private func fail(_ error: Error) {
        Log.warn("\(error)")
        window?.show(["stage": "loading", "notice": .string("\(error)")])
    }

    func cover(_ locked: Bool) {
        gate.set(locked: locked)
        if locked {
            (picked, levels) = (nil, [])
            unfold()
            window?.exit()
            proxies?.close()
            main?.hide()
        }
        present()
        window?.show(["locked": .bool(locked)])
        guard !locked else { return }
        guard session == nil else { return followWaiting() }
        do {
            try open()
            start()
        } catch {
            fail(error)
        }
    }

    func leave() {
        guard let session else { return restart() }
        let _ = (session.logoutAll() |> timeout(5, queue: .mainQueue(), alternate: .single(())) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] in self?.restart() })
    }

    private func restart() {
        if !options.rest.contains("--shot") {
            ClientInstance.release()
            let next = Process()
            next.executableURL = Bundle.main.executableURL
            next.arguments = Array(CommandLine.arguments.dropFirst())
            try? next.run()
        }
        exit(0)
    }

    func visit(_ link: String) { follow(ClientRoute(link)) }

    private func followWaiting() {
        let routes = waiting
        waiting = []
        routes.forEach(follow)
    }

    private func follow(_ route: ClientRoute) {
        switch route {
        case _ where gate.isLocked: waiting.append(route)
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
            guard let done = gate.next() else { return true }
            present()
            done(arguments.first?.asString ?? "")
        case "lock": lock.lock()
        case "menuPick": pick(arguments.first?.asInt ?? -1)
        case "menuClosed": pick(nil)
        case "escapeUnused": escaped = false
        default: return !gate.isLocked && (proxies?.handle(name) == true || main?.handle(name, arguments) == true)
        }
        return true
    }

    func ask(_ dialog: ClientDialog, by owner: ClientGate<ClientDialog>.Owner = .account, _ done: @escaping (String) -> Void) {
        gate.ask(dialog, by: owner, done)
        present()
    }

    private func present() {
        guard let dialog = gate.question else {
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
        guard !items.isEmpty, !gate.isLocked else { return }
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
