#if DEBUG
import Foundation
import InputDataUI
import LoomCore
@_spi(LoomTools) import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

final class StartPages {
    private static let step = 0.05, calmSteps = 12, waitingSteps = 40, mostSteps = 120

    private struct Shown {
        let id: String
        let screen: LoomPresentable
        var summary: [String: AnyHashable] = [:]
        var steps = 0, calm = 0
    }

    private var waiting: [(id: String, state: [String: Value], peer: PeerId?)]
    private var shown: Shown?
    private var isReady = false, isLoading = false
    private var timer: Foundation.Timer?
    private unowned let start: TelegramStart

    init(_ list: URL, start: TelegramStart) throws {
        self.start = start
        waiting = try String(contentsOf: list, encoding: .utf8).split(separator: "\n").compactMap { line in
            guard case let .record(page)? = LoomJSON.decodeUTF8(Data(line.utf8), maxBytes: 1 << 16, maxNodes: 4096), let id = page["id"]?.asString else { return nil }
            var state: [String: Value] = [:]
            if case let .record(fields)? = page["state"] { for (name, value) in fields { state[name] = value } }
            return (id, state, page["peer"].flatMap(PeerId.init(loomArgument:)))
        }
        AppActions.missing = { [unowned start] in start.warn("page-action \($0)") }
        let unset = LoomAppDataAccountHooks.unset
        LoomAppDataAccountHooks.unset = { [unowned start] in
            start.warn("page-action \($0)")
            unset($0, $1)
        }
        timer = Foundation.Timer.scheduledTimer(withTimeInterval: Self.step, repeats: true) { [unowned self] _ in advance() }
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
        page.steps += 1
        page.summary = summary
        shown = page
        guard page.calm >= Self.calmSteps || page.steps == Self.mostSteps else { return }
        let functions = functions(of: page.screen)
        guard functions["silent"]?.isEmpty == true || page.calm == Self.waitingSteps || page.steps == Self.mostSteps else { return }
        report("page-shown", (functions as [String: Any]).merging(summary) { $1 })
        shown = nil
        start.close()
        start.warn("page-closed \(page.id)")
    }

    private func openNext(in context: StartContext) {
        guard !waiting.isEmpty else {
            timer?.invalidate()
            start.warn("page-end")
            exit(0)
        }
        let next = waiting.removeFirst()
        guard let peer = next.peer else { return open(next.id, next.state, [:]) }
        isLoading = true
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peer)) |> deliverOnMainQueue).start(next: { [weak self] in
            self?.isLoading = false
            self?.open(next.id, next.state, $0.map { ["peer": $0._asPeer()] } ?? [:])
        })
    }

    private func open(_ id: String, _ state: [String: Value], _ native: [String: Any]) {
        start.warn("page-opens \(id)")
        guard let screen = start.show(id, state: state, native: native) else { return start.warn("page-refused \(id)") }
        shown = Shown(id: id, screen: screen)
    }

    private func report(_ name: String, _ fields: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys) else { return }
        start.warn(name + " " + String(decoding: data, as: UTF8.self))
    }

    private static func documents(in screen: LoomPresentable) -> [LoomView] {
        func inside(_ view: LoomHostView) -> [LoomView] { ((view as? LoomView).map { [$0] } ?? []) + view.subviews.flatMap(inside) }
        return ((screen as? LoomScreenModal)?.screen ?? screen as? LoomScreenHost).map { inside($0.view) } ?? []
    }

    private static func summary(of screen: LoomPresentable) -> [String: AnyHashable] {
        var kinds: [String: Int] = [:], texts: [String] = []
        for row in documents(in: screen).flatMap({ $0.inspectionRows() }) where row["visible"] as? Bool == true {
            kinds[row["kind"] as? String ?? "", default: 0] += 1
            if let text = row["text"] as? String, !text.isEmpty { texts.append(String(text.prefix(60))) }
        }
        return ["kinds": kinds, "texts": Array(texts.prefix(12)), "count": texts.count]
    }

    private func functions(of screen: LoomPresentable) -> [String: [String]] {
        var missing: Set<String> = [], answered: Set<String> = [], silent: Set<String> = []
        for view in Self.documents(in: screen) {
            let libraries = view.context.libraries, unimplemented = Set(libraries.unimplemented), document = view.runtime.document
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
