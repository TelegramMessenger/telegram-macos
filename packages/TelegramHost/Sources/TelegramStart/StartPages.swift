#if DEBUG
import Foundation
import InputDataUI
import LoomCore
import LoomRenderer
@_spi(LoomTools) import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

extension TelegramStart {
    fileprivate static var press: ((CGPoint, Bool) -> Void)?

    public func inspectSample(in root: URL, send: @escaping (String, String, Float, Float) -> Void) {
        let step = root.appendingPathComponent("step"), result = root.appendingPathComponent("result")
        _ = Foundation.Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self, let data = try? Data(contentsOf: step),
                  case let .list(fields)? = LoomJSON.decodeUTF8(data, maxBytes: 4096, maxNodes: 8), fields.count == 4 else { return }
            try? FileManager.default.removeItem(at: step)
            let command = fields[0].text, value = fields[1].text
            var reply = Data()
            if command == "tree" || command == "shot" {
                let views = StartPages.inside(RenderWindows.current.stage?.window.root ?? window.root).filter { !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty }
                if command == "tree" {
                    reply = (try? JSONSerialization.data(withJSONObject: ["loom": views.map { view -> [String: Any] in
                        let p = view.convert(CGPoint.zero, to: nil)
                        return ["origin": [Double(p.x), Double(p.y)], "dark": view.theme.isDark, "elements": view.inspectionRows()]
                    }])) ?? Data()
                } else if let index = Int(value), views.indices.contains(index) { reply = views[index].snapshotPNG(scale: 1) ?? Data() }
            } else { send(command, value, fields[2].asFiniteFloat ?? 0, fields[3].asFiniteFloat ?? 0) }
            try? reply.write(to: result, options: .atomic)
        }
    }

    public static func prepareClicks(_ report: @escaping (String) -> Void, press: @escaping (CGPoint, Bool) -> Void) {
        let services = ClickServices(base: Platform.headless().workspace)
        services.report = { report("page-effect " + $0) }
        let panels = HeadlessFilePanels()
        panels.onOpen = { services.report("open file panel") }
        panels.onSave = { services.report("save file panel") }
        Platform.install(Platform.headless(workspace: services, filePanels: panels, input: WindowInput.start()))
        self.press = press
    }
}

private final class ClickServices: DesktopWorkspace {
    var report: (String) -> Void = { _ in }
    override func openURI(_ uri: String) -> Bool { report("external link"); return true }
    override func openLocalFile(_ url: URL) -> Bool { report("file"); return true }
    override func openFile(_ path: String) -> Bool { report("file"); return true }
    override func activateFileViewerSelecting(_ urls: [URL]) { report("file viewer") }
}

final class StartPages {
    private static let step = 0.05, calmSteps = 12, waitingSteps = 40, mostSteps = 120

    private struct Shown {
        let id: String
        let screen: LoomPresentable
        var path: [String]?
        var before: (values: [Value], pending: Int, route: [ObjectIdentifier: String], focus: ObjectIdentifier?, target: Control)?
        var summary: [String: AnyHashable] = [:]
        var steps = 0, calm = 0
    }

    private var waiting: [(id: String, state: [String: Value], peer: EnginePeer.Id?, path: [String]?)]
    private var shown: Shown?
    private var isReady = false, isLoading = false
    private unowned let start: StartApp

    init(_ list: String, start: StartApp) {
        self.start = start
        waiting = list.split(separator: "\n").reversed().compactMap { line in
            guard case let .record(page)? = LoomJSON.decodeUTF8(Data(line.utf8), maxBytes: 1 << 16, maxNodes: 4096), let id = page["id"]?.asString else { return nil }
            var state: [String: Value] = [:]
            if case let .record(fields)? = page["state"] { for (name, value) in fields { state[name] = value } }
            return (id, state, page["peer"].flatMap(EnginePeer.Id.init(loomArgument:)), page["click"]?.asList?.compactMap(\.asString))
        }
        if TelegramStart.press != nil {
            let libraries = start.libraries.context().libraries
            for name in libraries.unimplemented where libraries.functions(named: name).count == 1 {
                if libraries.function(name, kind: .action) != nil {
                    libraries.implementAction(name) { [unowned start] _, _ in start.warn("page-action \(name)") }
                } else if libraries.function(name, kind: .async) != nil {
                    libraries.implementAsync(name) { [unowned start] _, call in
                        start.warn("page-action \(name)")
                        call.fail(.string("unimplemented"))
                    }
                }
            }
        }
        AppActions.missing = { [unowned start] in start.warn("page-action \($0)") }
        LoomAppDataAccountHooks.unset = { [unowned start, unset = LoomAppDataAccountHooks.unset] in
            start.warn("page-action \($0)")
            unset($0, $1)
        }
        _ = Foundation.Timer.scheduledTimer(withTimeInterval: Self.step, repeats: true) { [unowned self] _ in advance() }
    }

    private func advance() {
        guard let context = start.context, !isLoading else { return }
        guard isReady else {
            isReady = true
            return report("page-ready", ["actions": AppActions.names, "unavailable": start.libraries.unavailableNames])
        }
        guard var page = shown else { return openNext(in: context) }
        let summary = Self.summary(of: page.screen)
        page.calm = summary == page.summary ? page.calm + 1 : 0
        (page.steps, page.summary) = (page.steps + 1, summary)
        shown = page
        if let path = page.path {
            guard page.calm >= (page.before == nil ? 7 : 10) || page.steps >= Self.mostSteps else { return }
            let menu = LoomMenuPresenter.isShown, documents = Self.documents(in: page.screen)
            let pending = documents.reduce(0) { $0 + $1.runtime.pendingAwaitCount }
            if !path.isEmpty {
                guard page.before == nil || menu else { return reportAndClose(page, ["answer": "menu unavailable"]) }
                guard let target = controls(page.screen, menu: menu).first(where: { $0.name == path[0] }) else { return reportAndClose(page, ["answer": "unavailable"]) }
                page.before = (snapshot(documents), pending, route(), start.window.firstResponder.map(ObjectIdentifier.init), target)
                if let screen = (page.screen as? LoomScreenModal)?.screen ?? page.screen as? LoomScreenController {
                    screen.onEvent = screen.onEvent ?? { [weak start] name, _ in start?.warn("page-effect asks its caller: " + name) }
                    screen.onResult = screen.onResult ?? { [weak start] value in
                        start?.warn("page-effect asks its caller: " + (value.asList?.first?.asString ?? value.asString ?? "result"))
                    }
                }
                (page.path, page.calm, page.steps) = (Array(path.dropFirst()), 0, 0)
                shown = page
                start.warn("page-press")
                TelegramStart.press?(target.point, target.secondary)
                return
            }
            guard let before = page.before else {
                return reportAndClose(page, ["answer": "no controls", "controls": controls(page.screen, menu: false).map(\.name)])
            }
            if let error = documents.compactMap(\.runtime.lastActionError).first { return reportAndClose(page, ["answer": "error " + error]) }
            let opened = route().filter { before.route[$0.key] == nil }.values.sorted()
            if !opened.isEmpty { return reportAndClose(page, ["answer": "opened " + opened.joined(separator: ", ")]) }
            if menu {
                let items = controls(page.screen, menu: true).map(\.name)
                return reportAndClose(page, ["answer": "menu " + items.prefix(3).joined(separator: ", "), "controls": items])
            }
            let after = snapshot(documents)
            if before.values == after {
                if page.steps < 20 { return }
                if pending > before.pending { return reportAndClose(page, ["answer": "awaiting reply"]) }
                if before.target.focused { return reportAndClose(page, ["answer": "already focused"]) }
                if !before.target.selected, let focus = start.window.firstResponder, !(focus is any LoomPageView), before.focus != ObjectIdentifier(focus) {
                    return reportAndClose(page, ["answer": "focus changed"])
                }
            }
            return reportAndClose(page, ["answer": after.isEmpty ? "closed" : before.values != after ? "changed" : before.target.selected ? "already selected" : "nothing"])
        }
        guard page.calm >= Self.calmSteps || page.steps == Self.mostSteps else { return }
        let functions = functions(of: page.screen)
        guard functions["silent"]?.isEmpty == true || page.calm == Self.waitingSteps || page.steps == Self.mostSteps else { return }
        reportAndClose(page, (functions as [String: Any]).merging(summary) { $1 })
    }

    private func reportAndClose(_ page: Shown, _ result: [String: Any]) {
        report("page-shown", result)
        shown = nil
        start.close()
        start.warn("page-closed \(page.id)")
    }

    private func openNext(in context: StartContext) {
        guard let next = waiting.popLast() else {
            start.warn("page-end")
            exit(0)
        }
        guard let peer = next.peer else { return open(next.id, next.state, next.path, [:]) }
        isLoading = true
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peer)) |> deliverOnMainQueue).start(next: { [weak self] in
            self?.isLoading = false
            self?.open(next.id, next.state, next.path, $0.map { ["peer": $0] } ?? [:])
        })
    }

    private func open(_ id: String, _ state: [String: Value], _ path: [String]?, _ native: [String: Any]) {
        start.warn("page-opens \(id)")
        guard let screen = start.show(id, state: state, native: native) else { return start.warn("page-refused \(id)") }
        shown = Shown(id: id, screen: screen, path: TelegramStart.press == nil ? nil : path)
    }

    private func report(_ name: String, _ fields: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys) else { return }
        start.warn(name + " " + String(decoding: data, as: UTF8.self))
    }

    private func route() -> [ObjectIdentifier: String] {
        var result: [ObjectIdentifier: String] = [:]
        if let page = start.currentPage {
            result[ObjectIdentifier(page)] = (page as? LoomScreenController)?.screenId ?? String(describing: type(of: page))
        }
        for modal in LoomModals.controllers(in: start.window) {
            result[ObjectIdentifier(modal)] = (modal as? LoomScreenModal)?.screen.screenId ?? String(describing: type(of: modal))
        }
        return result
    }

    private struct Control {
        let name: String
        let point: CGPoint
        let secondary, selected, focused: Bool
    }

    private func hasMenu(_ action: Int32?, in document: Document) -> Bool {
        guard let action else { return false }
        func emitsMenu(_ ops: [ActionOp]) -> Bool {
            guard ops.count == 1, let op = ops.first else { return false }
            switch op {
            case .emit("menu", _): return true
            case let .ifElse(_, yes, no): return no.isEmpty && emitsMenu(yes)
            default: return false
            }
        }
        return !emitsMenu(document.actions[Int(action)].ops) || document.handlers.contains { $0.name == "menu" }
    }

    private func controls(_ screen: LoomPresentable, menu: Bool) -> [Control] {
        var seen: [String: Int] = [:], result: [Control] = []
        let views = menu ? Self.inside(start.window.root).filter { view in
            sequence(first: view as LoomHostView, next: { $0.superview }).contains { $0 is LoomMenuPanel }
        } : Self.documents(in: screen)
        for case let view as LoomView in views {
            let rows = view.inspectionRows()
            for (index, row) in rows.enumerated() where row["visible"] as? Bool == true && row["disabled"] as? Bool != true {
                guard let frame = row["frame"] as? [Int], let path = row["path"] as? String else { continue }
                let local = CGPoint(x: CGFloat(frame[0]) + CGFloat(frame[2]) / 2, y: CGFloat(frame[1]) + CGFloat(frame[3]) / 2)
                let point = view.convert(local, to: nil)
                guard start.window.root.hitTest(point) === view, let element = view.element(atPath: path), !element.style.disabled, view.automationVisible(element) else { continue }
                let primary = (element.style.onTap != nil || element.kind == .button || element.kind == .toggle) && view.interactiveElement(at: local) === element
                let secondary = hasMenu(element.style.onMenu, in: view.pageDocument) && view.deepestElement(at: local, where: { $0.style.onMenu != nil }) === element
                guard primary || secondary else { continue }
                let children = rows.dropFirst(index + 1).prefix { ($0["path"] as? String)?.hasPrefix(path + ".") == true }
                let title = children.lazy.filter { $0["visible"] as? Bool == true }.compactMap { $0["text"] as? String }.first
                let label = [row["id"] as? String, row["text"] as? String, row["label"] as? String, title, row["role"] as? String, row["kind"] as? String].compactMap { $0 }.first { !$0.isEmpty } ?? "control"
                seen[label, default: 0] += 1
                let name = label + (seen[label] == 1 ? "" : " #\(seen[label]!)")
                if primary { result.append(Control(name: name, point: point, secondary: false, selected: row["selected"] as? Bool == true,
                                                   focused: element.kind == .textField && row["focused"] as? Bool == true)) }
                if secondary { result.append(Control(name: name + " (secondary)", point: point, secondary: true, selected: false, focused: false)) }
            }
        }
        return result
    }

    private func snapshot(_ views: [any LoomPageView]) -> [Value] {
        views.filter { $0.window != nil }.flatMap { view -> [Value] in
            view.inspectionRows().filter { $0["visible"] as? Bool == true }.map { row -> Value in
                Value.string(["kind", "id", "text", "value", "selected", "focused", "disabled"].map { String(describing: row[$0]) }.joined(separator: "|"))
            } + view.runtime.document.state.map { view.runtime.value(of: $0.name) ?? .null }
        }
    }

    fileprivate static func inside(_ view: LoomHostView) -> [any LoomPageView] {
        ((view as? any LoomPageView).map { [$0] } ?? []) + view.subviews.flatMap(inside)
    }

    private static func documents(in screen: LoomPresentable) -> [any LoomPageView] {
        ((screen as? LoomScreenModal)?.screen ?? screen as? LoomScreenHost).map { inside($0.view) } ?? []
    }

    private static func summary(of screen: LoomPresentable) -> [String: AnyHashable] {
        var kinds: [String: Int] = [:], texts: [String] = []
        for row in documents(in: screen).flatMap({ $0.inspectionRows() }) where row["visible"] as? Bool == true {
            kinds[row["kind"] as? String ?? "", default: 0] += 1
            if let text = row["text"] as? String, !text.isEmpty { texts.append(text) }
        }
        return ["kinds": kinds, "texts": texts, "count": texts.count, "profileController": ((screen as? LoomScreenController)?.hostObject("peerinfo.root") as AnyObject?) != nil]
    }

    private func functions(of screen: LoomPresentable) -> [String: [String]] {
        var missing: Set<String> = [], answered: Set<String> = [], silent: Set<String> = []
        for view in Self.documents(in: screen) {
            let libraries = view.runtime.libraries ?? .standard, unimplemented = Set(libraries.unimplemented), document = view.runtime.document
            missing.formUnion(document.functions.filter { !$0.hasPrefix("store.") && (libraries.functions(named: $0).isEmpty || unimplemented.contains($0)) })
            for source in document.sources {
                let slot = document.state[Int(source.slot)], name = document.functions[Int(source.function)]
                if view.runtime.value(of: slot.name) == slot.initial { silent.insert(name) } else { answered.insert(name) }
            }
        }
        return ["missing": missing.sorted(), "answered": answered.sorted(), "silent": silent.sorted()]
    }
}
#endif
