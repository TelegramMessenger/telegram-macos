import Foundation
import LoomCore
import LoomPlugins
import LoomStore
@_spi(LoomTools) import LoomUI
import LoomTools

final class StudioSandbox {
    let root: URL
    let registry: LoomPluginRegistry
    let runtime: LoomPluginRuntime
    let backend: StudioFixtureBackend
    let package: LoomPluginPackage
    private let store = LoomStore(backend: LoomStoreMemoryBackend())

    init(package: LoomPluginPackage, grants: Set<String>? = nil, overrides: [String: Value] = [:]) throws {
        self.package = package
        root = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-studio-sandbox-" + UUID().uuidString, isDirectory: true)
        let store = self.store
        registry = try LoomPluginRegistry(root: root, store: { store })
        let plan = try registry.prepare(package)
        try registry.install(plan, consent: grants.map { $0.intersection(plan.added) } ?? plan.added)
        let backend = StudioFixtureBackend(overrides: overrides)
        self.backend = backend
        runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true }, allowsNetwork: false)
        runtime.requestPermission = { _, _, completion in completion(false) }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    static func context(for entry: LoomPluginManifest.Entry, peer: String? = nil, payload: String = "") -> LoomPluginContext {
        let chat = LoomPluginPeer(peer ?? StudioFixtureBackend.workChat) ?? LoomPluginPeer(namespace: 2, id: 42)
        let message = LoomPluginMessage(peer: chat, namespace: 0, id: 7)
        switch entry.point {
        case .messageMenu: return .messageMenu(message)
        case .message: return .message
        case .chatMenu: return .chatMenu(chat)
        case .chatHeader: return .chatHeader(chat)
        case .chatInputAccessory: return .chatInputAccessory(peer: chat, prefix: "")
        case .sidePanel: return .sidePanel(chat)
        case .floatingPanel: return .floatingPanel(chat)
        case .settings: return .settings
        case .tab: return .tab
        case .chatListMenu: return .chatListMenu
        case .emptyChat: return .emptyChat
        case .chatListBadge: return .chatListBadge(chat)
        case .link: return .link(route: entry.trigger ?? "", payload: payload)
        case .command: return .command(name: entry.trigger ?? "", arguments: payload, peer: chat)
        case .widget: return .widget(nil, size: entry.size ?? .medium)
        case .page: return .page(chat)
        case .modal: return .modal(chat)
        case .overlay: return .overlay(entry.overlayTarget ?? .window, peer: chat, payload: .record(["title": .string("Winter Song"), "artist": .string("Lena"), "playing": .bool(true)]))
        case .newMessage, .messageEdit, .messageDelete, .reaction, .readState, .typing, .chatListChange, .call, .storyPosted:
            return .event(entry.point, StudioFixtureBackend.event(entry.point.eventKind!, chat: chat.id, message: message.id))
        case .timer: return .timer
        }
    }

    static func contextValue(for entry: LoomPluginManifest.Entry, grants: Set<String>) -> [String: Any] {
        StudioJSON.any(context(for: entry).value(grants.contains)) as? [String: Any] ?? [:]
    }

    func entry(_ id: String?) throws -> LoomPluginManifest.Entry {
        let extensions = package.manifest.extensions
        if let id {
            guard let found = extensions.first(where: { $0.id == id }) else {
                throw StudioError("no extension \(id); entries: \(extensions.map(\.id).joined(separator: ", "))")
            }
            return found
        }
        guard let first = extensions.first(where: { !$0.point.background }) ?? extensions.first else { throw StudioError("the manifest has no extensions") }
        return first
    }

    func notice() -> String? {
        registry.record(package.manifest.id)?.notice
    }

    func pump(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    struct Rendering {
        let view: any LoomPageView
        let session: LoomPluginSession
        let entry: LoomPluginManifest.Entry
        var notes: [String]
    }

    func render(entryID: String?, dark: Bool, size: CGSize, payload: String = "", actions: [[String: Any]] = []) throws -> Rendering {
        let entry = try self.entry(entryID)
        guard !entry.point.background else { throw StudioError("\(entry.id) runs in the background and has no view; use addon_test to run it") }
        let context = Self.context(for: entry, payload: payload)
        guard let item = runtime.contributions(context).first(where: { $0.entryID == entry.id }) else {
            throw StudioError(notice() ?? "the extension is disabled")
        }
        let session = try runtime.open(item, context: context, gesture: runtime.userGesture(plugin: item.pluginID))
        let made = LoomPlatformView.withSoftwareSnapshot { session.makeView(theme: dark ? .dark : .light, frame: CGRect(origin: .zero, size: size), preview: true) }
        guard let view = made else {
            pump(0.02)
            throw StudioError.budget(notice() ?? "the extension stopped while opening")
        }
        let notes = Self.applyActions(actions, to: view, allowsInput: true)
        pump(0.01)
        view.updateNow()
        if !session.active { throw StudioError.budget(notice() ?? "the extension stopped") }
        return Rendering(view: view, session: session, entry: entry, notes: notes)
    }

    static func applyActions(_ actions: [[String: Any]], to view: any LoomPageView, allowsInput: Bool) -> [String] {
        var notes: [String] = []
        for action in actions {
            if let target = action["tap"] as? String {
                guard let element = view.findTappable(target) ?? element(view, target) else { notes.append("nothing tappable matches \"\(target)\""); continue }
                view.tap(element)
            } else if let values = action["set"] as? [String: Any] {
                for (key, value) in values { view.set(key, StudioJSON.value(value)) }
            } else if allowsInput, let typing = action["type"] as? [Any], typing.count == 2, let id = typing[0] as? String, let text = typing[1] as? String {
                guard let element = element(view, id) ?? view.findTappable(id), view.automationType(text, into: element) else { notes.append("cannot type into \"\(id)\""); continue }
            } else if allowsInput, let dy = (action["scroll"] as? NSNumber)?.doubleValue, let scroll = view.elements(where: { $0.kind.isScroll }, limit: 1).first {
                view.scroll(scroll, by: CGFloat(dy))
            } else if allowsInput, let handler = action["handle"] as? String {
                view.dispatch(handler, ((action["args"] as? [Any]) ?? []).map { StudioJSON.value($0) })
            }
            view.updateNow()
        }
        return notes
    }

    static func element(_ view: any LoomPageView, _ id: String) -> Element? {
        view.elements(where: { $0.style.id == id }, limit: 1).first
    }

    func runBackground(entryID: String, payload: String = "") -> [String: Any] {
        guard let entry = try? self.entry(entryID) else { return ["entry": entryID, "ok": false, "error": "unknown entry"] }
        let context = Self.context(for: entry, payload: payload)
        guard let item = runtime.contributions(context).first(where: { $0.entryID == entry.id }) else {
            return ["entry": entry.id, "ok": false, "error": notice() ?? "disabled"]
        }
        do {
            let session = try runtime.open(item, context: context, gesture: runtime.userGesture(plugin: item.pluginID))
            var finished = false
            let started = Date()
            session.run { finished = true }
            while !finished, Date().timeIntervalSince(started) < 4 { pump(0.02) }
            pump(0.02)
            if let notice = notice() { return ["entry": entry.id, "ok": false, "error": notice, "kind": "budget"] }
            let calls = backend.calls.map { $0.source }
            return ["entry": entry.id, "ok": finished, "ms": Int(Date().timeIntervalSince(started) * 1000), "reads": calls, "journal": registry.journal(package.manifest.id).suffix(10).map { "\($0.operation) \($0.allowed ? "allowed" : "denied")" }]
        } catch {
            return ["entry": entry.id, "ok": false, "error": String(describing: (error as? LocalizedError)?.errorDescription ?? "\(error)")]
        }
    }

    func smoke() -> [[String: Any]] {
        var results: [[String: Any]] = []
        for entry in package.manifest.extensions where entry.point != .message {
            if entry.point.background {
                results.append(runBackground(entryID: entry.id))
                continue
            }
            do {
                let rendering = try render(entryID: entry.id, dark: false, size: CGSize(width: 360, height: 480))
                let elements = rendering.view.elementCount
                rendering.session.cancel()
                results.append(["entry": entry.id, "point": entry.point.rawValue, "ok": true, "elements": elements])
            } catch let error as StudioError {
                results.append(["entry": entry.id, "point": entry.point.rawValue, "ok": false, "error": error.description, "kind": error.kind])
            } catch {
                results.append(["entry": entry.id, "point": entry.point.rawValue, "ok": false, "error": (error as? LocalizedError)?.errorDescription ?? "\(error)"])
            }
            if let notice = notice() {
                results[results.count - 1]["ok"] = false
                results[results.count - 1]["error"] = notice
                results[results.count - 1]["kind"] = "budget"
                break
            }
        }
        return results
    }
}

enum StudioCapture {
    static func describe(_ view: any LoomPageView, directory: URL, name: String, events: [[String: Any]] = []) throws -> [String: Any] {
        let png = LoomPlatformView.withSoftwareSnapshot { view.snapshotPNG(scale: 2) }
        guard let png else { throw StudioError("capture failed") }
        let url = directory.appendingPathComponent(name + "-" + String(UUID().uuidString.prefix(8)) + ".png")
        try DraftStore.writeAtomically(png, to: url)
        return [
            "png": url.path, "width": Int(view.bounds.width), "height": Int(view.bounds.height), "bytes": png.count,
            "tree": view.agentTree(limit: 300), "state": state(view), "perf": perf(view), "texts": texts(view), "events": events
        ]
    }

    static func texts(_ view: any LoomPageView) -> [String] {
        view.agentTree(limit: 400).compactMap { $0["text"] as? String }
    }

    static func state(_ view: any LoomPageView) -> [String: Any] {
        let redactor = view.redactor()
        var out: [String: Any] = [:]
        for slot in view.runtime.document.state.prefix(64) {
            let value = view.value(of: slot.name).map { redactor.slot(slot.name, $0) } ?? .null
            out[slot.name] = StudioJSON.any(trimmed(value, depth: 0))
        }
        return out
    }

    static func trimmed(_ value: Value, depth: Int) -> Value {
        switch value {
        case let .list(items): return depth > 3 ? .string("[\(items.count) items]") : .list(items.prefix(20).map { trimmed($0, depth: depth + 1) })
        case let .record(fields): return depth > 3 ? .string("{…}") : .record(LoomRecord(Dictionary(uniqueKeysWithValues: fields.map { ($0.key, trimmed($0.value, depth: depth + 1)) })))
        case let .string(text): return .string(String(text.prefix(300)))
        default: return value
        }
    }

    static func perf(_ view: any LoomPageView) -> [String: Any] {
        let metrics = view.metrics
        return ["elements": view.elementCount, "layers": metrics.liveLayers, "flushMs": round(metrics.lastFlush * 100) / 100,
                "layoutMs": round(metrics.lastLayout * 100) / 100, "renderMs": round(metrics.lastRender * 100) / 100]
    }
}
