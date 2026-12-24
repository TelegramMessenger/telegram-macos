import CLoomHost
import ClientSession
import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientApp {
    static let version = "12.0"

    let strings: Environment
    let events: ClientEvents
    private(set) lazy var settingsSearch: ClientSettingsSearch? = {
        do {
            let id = ClientSettingsSearch.document, prelude = try Prelude.cached(settings(id).prelude)
            return ClientSettingsSearch(try Screen.compile(ClientScreens.file(id, in: folder), prelude: prelude), libraries: prelude.libraries)
        } catch {
            Log.warn("\(error)")
            return nil
        }
    }()
    let session: ClientSession
    let presence: ClientPresence
    let appearance: ClientAppearance
    var sample: Bool { options.sample }
    var sounds: URL { folder.deletingLastPathComponent().appendingPathComponent("assets/sounds") }
    var isWalking: Bool { options.walk > 0 }
    private let options: ClientOptions
    private let folder: URL
    private(set) var window: Screen?
    private(set) var screens: [String: Screen] = [:]
    private var hosts: [ObjectIdentifier: (screen: Screen, owner: AnyObject)] = [:]
    private var auth: ClientAuth?
    private var wanted: String?
    private(set) var main: ClientMain?
    private var walk: ClientWalk?
    private(set) var proxies: ClientProxies?
    private(set) lazy var sheet = ClientSheet(self)
    var art: ((String, Canvas, CGRect) -> Bool)?
    private var dialogs: [(ClientDialog, (String) -> Void)] = []
    private var levels: [[Value]] = []
    private var picked: ((Value) -> Void)?
    private var escaped = false
    private var toasting: ClientTimer?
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
        session = try ClientSession(root: options.root, testing: !options.production, version: Self.version, device: "Portable client", online: !options.sample,
                                    present: options.sample ? nil : self.presence.changes, secrets: options.sample ? nil : ClientServices.secrets)
        appearance = ClientAppearance(manager: session.manager, assets: assets, root: URL(fileURLWithPath: options.root), forced: try Self.isDark(options.rest))
        followTheme()
        appearance.changed = { [weak self] in self?.main?.history?.restyle() }
        let window = try screen("client.window", libraries: { _ in })
        window.embedded = { [weak self] in $0.hasPrefix("screen:") ? self?.screens[String($0.dropFirst(7))].map { self?.hosts[ObjectIdentifier($0)]?.screen ?? $0 } : nil }
        window.emitted = { [weak self] name, arguments in self?.handle(name, arguments) ?? false }
        window.draw { [weak self] in self?.art?($0, $1, $2) ?? false }
        window.settled = { [weak self] in
            self?.placeFocus()
            return false
        }
        self.window = window
        Desktop.back = { [weak self] in self?.escape() ?? false }
        Desktop.taken = { [weak self] name, modifiers in
            if self?.main?.suggests(name) == true { return true }
            switch name {
            case "f": return self?.window?.send("find") ?? false
            case "enter": return self?.main?.seekNext(older: modifiers & 1 == 0) ?? false
            default: return self?.scroll(name) ?? false
            }
        }
    }

    private static func isDark(_ arguments: [String]) throws -> Bool? {
        arguments.contains("--theme") ? try Options(["client.window.loom"] + arguments).resolvedTheme(mockTheme: nil) == "Night" : nil
    }

    private func followTheme() {
        theme = ClientTheme(explicit: nil, application: Platform.current.application) { [weak self] _ in self?.appearance.refresh() }
    }

    func followSystem() {
        followTheme()
        if !options.rest.contains("--shot") { presence.follow() }
        appearance.refresh()
    }

    private func placeFocus() {
        guard let window, !window.value("leaving").isTruthy else { return }
        if let wanted, window.focus(on: wanted) || focus(nested: wanted) {
            self.wanted = nil
        } else if !isEditing {
            let chat = window.value("chat") != .null, found = window.pressedAt.x < screens["search"]?.size.width ?? 0
            if window.value("searching").isTruthy && (found || !chat) { _ = window.focus(on: "search") } else if !focus(nested: ClientChatSearch.field) { _ = window.focus(on: "draft") }
        }
    }

    private func focus(nested name: String) -> Bool {
        guard let screen = screens[name], screen.parent != nil else { return false }
        return screen.focus(on: name)
    }

    private var isEditing: Bool { window?.editing == true || screens.values.contains(where: \.editing) }

    func paste(_ board: PlatformPasteboardReading) {
        guard let window, isEditing else { return }
        let chat = window.focusedField == ClientComposer.field ? main : nil
        if let chat, let paths = board.filePaths { return chat.attach(files: paths.map { URL(fileURLWithPath: $0) }) }
        if let chat, let picture = board.pictureWithoutText { return chat.attach(picture: picture) }
        if let text = board.string(forType: .string), !text.isEmpty { window.type(text) }
    }

    private func scroll(_ name: String) -> Bool {
        if window?.value("dialog") == .null, main?.calls.key(name) == true { return true }
        guard ["pageup", "pagedown"].contains(name), let window, let history = screens["history"], !screens.values.contains(where: \.editing) else { return false }
        guard !window.value("finding").isTruthy, ["page", "menu", "dialog", "sheet", "modal"].allSatisfy({ window.value($0) == .null }) else { return false }
        history.key(name, modifiers: 0)
        return true
    }

    private func escape() -> Bool {
        if let settings = screens["settings"], let window, ["menu", "dialog", "sheet", "modal"].allSatisfy({ window.value($0) == .null }),
           settings.editing || (settings.value("searching").isTruthy && window.value("page") == .null) {
            settings.show(["query": "", "searching": false])
            settings.key("escape", modifiers: 0)
            return true
        }
        if main?.suggests("escape") == true { return true }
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

    #if os(Linux) || os(Windows)
    func hosted(_ id: String, state: [String: Value], backend: any LoomAppDataBackend, libraries: @escaping (LoomLibraries) -> Void) throws -> Screen {
        let host = try ClientHost(id, settings(id), state: state, strings: strings, library: ClientLibraries(self, backend: { _ in backend }, extend: libraries))
        hosts[ObjectIdentifier(host.page)] = (host.screen, host)
        return host.page
    }
    #endif

    func start() {
        state.set((session.state.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0) }))
        session.start()
        options.links.forEach(visit)
    }

    func run() throws -> Bool {
        guard let window else { return false }
        defer { main?.draftStore.finish(); main?.shutdown() }
        _ = NotificationCenter.default.addObserver(forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: nil) { [weak self] _ in self?.main?.draftStore.finish() }
        if !options.rest.contains("--shot") { presence.follow() }
        var settings = try settings("client.window")
        settings.steps = settings.steps.flatMap(Self.redrawing)
        return try Desktop.run(window, settings)
    }

    static func redrawing(_ step: Options.Step) -> [Options.Step] {
        guard case let .wait(seconds) = step, seconds > 0.25 else { return [step] }
        let count = (seconds / 0.25).rounded(.up)
        return Array(repeating: .wait(seconds / count), count: Int(count))
    }

    private func reset() {
        adopting.set(nil)
        sheet.close()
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
        toasting = nil
        window?.show(["stage": "loading", "notice": "", "chat": .null, "draft": "", "quote": .null, "forwarding": "", "sharing": "",
                      "attached": [], "attachedLast": "", "folders": false, "sidebar": false, "contacts": .null, "place": .null,
                      "settings": false, "page": .null, "modal": .null, "searching": false, "search": "", "dialog": .null, "menu": .null, "reactions": [], "keyboard": .null, "call": .null, "toast": "", "selecting": false])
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
        case .web, .unsupported, .rejected: break
        case .chat, .share, .invite, .folder, .call, .proxy:
            sheet.close()
            main?.stopFollowing()
        }
        switch route {
        case let .web(url): if !Platform.current.workspace.open(url) { loom_host_open_url(url.absoluteString) }
        case _ where proxies == nil: waiting.append(route)
        case let .proxy(server): proxies?.offer(server)
        case let .chat(target, message, action) where main != nil: main?.follow(target, message: message, action: action)
        case let .share(text) where main != nil: main?.share(text)
        case let .invite(hash) where main != nil: main?.join(hash)
        case let .folder(slug) where main != nil: main?.addFolder(slug)
        case let .call(slug) where main != nil: main?.calls.offer(slug)
        case .chat, .invite, .share, .folder, .call: waiting.append(route)
        case .unsupported: refuse()
        case .rejected: ask(ClientDialog(text: strings.localized("InAppLinks.InvalidWalletLink"), single: true)) { _ in }
        }
    }

    func refuse() { ask(ClientDialog(title: strings.localized("Chat.Message.OpenLink"), text: strings.localized("MediaCell.Unsupported"), single: true)) { _ in } }

    func place(_ screen: Screen?, _ name: String) {
        if let old = screens[name] { hosts[ObjectIdentifier(old)] = nil }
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
        case "reactionPick":
            let done = picked
            pick(nil)
            done?(["react", arguments.first ?? .null])
        case "escapeUnused": escaped = false
        case "searchClosed":
            _ = main?.handle(name, arguments)
            placeFocus()
        default: return sheet.handle(name, arguments) || proxies?.handle(name) == true || main?.handle(name, arguments) == true
        }
        return true
    }

    func toast(_ text: String) {
        window?.show(["toast": .string(text)])
        toasting = ClientTimer(3, repeats: false) { [weak self] in
            self?.toasting = nil
            self?.window?.show(["toast": ""])
            loom_host_redraw()
        }
        loom_host_redraw()
    }

    func ask(_ dialog: ClientDialog, _ done: @escaping (String) -> Void) {
        dialogs.append((dialog, done))
        if dialogs.count == 1 { present() }
    }

    private func present() {
        guard let dialog = dialogs.first?.0 else {
            place(nil, "dialog")
            return show(["dialog": .null])
        }
        let second = !dialog.third.isEmpty ? dialog.third : dialog.single ? "" : dialog.cancel.isEmpty ? strings.localized("Alert.Cancel") : dialog.cancel
        let ok = dialog.ok.isEmpty ? strings.localized("Alert.OK") : dialog.ok
        let options: [Value] = dialog.option.isEmpty ? [] : [["text": .string(dialog.option), "spans": [["text": .string(dialog.option)]], "selected": .bool(dialog.checked)]]
        let data: Value = ["ready": true, "revision": 1, "alignment": 1, "backgroundColor": "modalContainer", "options": .list(options), "headerKey": "", "footerKey": "", "footer1Key": "", "dark": .bool(Screen.theme == "Night"),
                           "title": dialog.title.isEmpty ? .null : .string(dialog.title), "info": .string(dialog.text), "destructive": .bool(dialog.destructive),
                           "ok": .string(ok), "confirm": second.isEmpty ? .null : ["text": .string(second), "isThird": .bool(!dialog.third.isEmpty)]]
        guard let alert = try? screen("alerts.modal", state: ["data": data], libraries: { [weak self] in
            $0.implementAction("ui.done") { arguments, _ in
                let result = arguments.first?.fields, action = result?["action"]?.asString ?? "cancel", isChecked = result?["selected"]?.asList?.first?.isTruthy == true
                _ = self?.handle("answered", [.string(action != "confirm" ? action : isChecked ? "option" : "ok")])
            }
        }) else { return }
        _ = alert.send("appear")
        let width = alert.value("modalWidth").asDouble ?? 280
        alert.show(["width": .double(width)])
        alert.frame(CGSize(width: width, height: 1000), scale: 1, time: 0)
        place(alert, "dialog")
        show(["dialog": ["title": .string(dialog.title), "text": .string(dialog.text), "option": .string(dialog.option), "ok": .string(ok), "width": .double(width), "height": .double(Double(alert.root.contentSize.height))]])
    }

    func choose(_ items: [Value], reactions: [Value] = [], _ done: @escaping (Value) -> Void) {
        guard !items.isEmpty || !reactions.isEmpty else { return }
        picked = done
        levels = [items]
        let point = window?.pressedAt ?? .zero
        offer(reactions)
        window?.show(["reactions": .list(reactions), "menuAt": ["x": .double(Double(point.x)), "y": .double(Double(point.y))]])
        unfold()
    }

    private func offer(_ reactions: [Value]) { place(reactionBar(reactions) { [weak self] in _ = self?.handle("reactionPick", [.string($0)]) }, "reactions") }

    func reactionBar(_ reactions: [Value], _ pick: @escaping (String) -> Void) -> Screen? {
        let keys = reactions.compactMap { $0.fields?["key"]?.asString }
        let bar = keys.isEmpty ? nil : try? screen("chat.reactions.bar", background: "#00000000", state: ["items": .list(reactions), "size": [260, 60], "glass": true, "lite": true, "bubble": false, "frostColor": "vibrant", "dark": .bool(Screen.theme == "Night")], libraries: { _ in })
        bar?.emitted = { [weak self] name, arguments in
            if name == "add", let key = arguments.first?.asString, keys.contains(key) { pick(key) } else if name == "expand" { self?.main?.pages.unavailable() }
            return true
        }
        bar?.draw { [weak self, weak bar] name, canvas, rect in
            let key = String(name.dropFirst(15)), glyph = ReactionRules.reaction(key).map(ReactionRules.glyph) ?? ""
            return name.hasPrefix("reactions:item:") && self?.main?.media.draw("chat-reaction-emoji:" + (glyph.isEmpty ? key.replacingOccurrences(of: "custom:", with: "") : glyph), canvas, rect.insetBy(dx: 5, dy: 4), on: bar) == true
        }
        return bar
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
        place(nil, "reactions")
        window?.show(["reactions": []])
        unfold()
        if let index, let item { done?(item.fields?["id"] ?? .int(index - lead)) }
    }
}
