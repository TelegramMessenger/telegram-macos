import Foundation
import LoomApp

package final class StickerViewport {
    package enum TabPlacement: Equatable {
        case measured(offset: Double, animated: Bool)
        case anchor(offset: Double)
    }

    private let run: (String, Value...) -> LoomRecord
    private var applying = 0
    private lazy var choosing = run("planScrollActivity")["value"]?.asInt ?? 0

    package init(run: @escaping (String, Value...) -> LoomRecord) {
        self.run = run
    }

    package func contentChanges(settle: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        applying += 1
        settle { [weak self] in self?.applying -= 1 }
    }

    package func reportsChoosing(visible: Bool) -> Bool {
        choosing & (1 << ((visible ? 2 : 0) + (applying == 0 ? 0 : 1))) != 0
    }

    package func tabPlacement(measured: Double?) -> TabPlacement? {
        let plan = run("resolveTabPlacement", measured.map(Value.double) ?? .null)
        guard let offset = plan["offset"]?.asDouble else { return nil }
        switch plan["kind"]?.asString {
        case "measured": return .measured(offset: offset, animated: plan["animated"] == .bool(true))
        case "anchor": return .anchor(offset: offset)
        default: return nil
        }
    }

    package func analyticsScreen(mode: String) -> String? {
        run("planAnalytics", .string(mode))["value"]?.asString
    }
}
