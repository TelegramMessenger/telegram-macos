import Foundation
import LoomCore

package final class StickerViewport {
    package enum TabPlacement: Equatable {
        case measured(offset: Double, animated: Bool)
        case anchor(offset: Double)
    }

    private let runtime: LoomRuntime?
    private var applying = 0
    private lazy var choosing = value("planScrollActivity", [], "scrollActivityMask")?.asInt ?? 0

    package init(document: Document?) {
        runtime = document.map { LoomRuntime(document: $0, trust: .app) }
    }

    package func contentChanges(settle: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        applying += 1
        settle { [weak self] in self?.applying -= 1 }
    }

    package func reportsChoosing(visible: Bool) -> Bool {
        choosing & (1 << ((visible ? 2 : 0) + (applying == 0 ? 0 : 1))) != 0
    }

    package func tabPlacement(measured: Double?) -> TabPlacement? {
        guard case let .record(plan)? = value("resolveTabPlacement", [measured.map(Value.double) ?? .null], "tabPlacement"),
              let offset = plan["offset"]?.asDouble else { return nil }
        switch plan["kind"]?.asString {
        case "measured": return .measured(offset: offset, animated: plan["animated"] == .bool(true))
        case "anchor": return .anchor(offset: offset)
        default: return nil
        }
    }

    package func analyticsScreen(mode: String) -> String? {
        value("planAnalytics", [.string(mode)], "analyticsScreen")?.asString
    }

    private func value(_ event: String, _ arguments: [Value], _ name: String) -> Value? {
        guard let runtime, runtime.handle(event, arguments) else { return nil }
        return runtime.value(of: name)
    }
}
