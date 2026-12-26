import InputDataUI
import LoomCore

struct FeatureStrings {
    private let plan: LoomValuePlan
    init(_ id: String) { plan = LoomScreenSource.bundledPlan(id: id, bundle: .module, input: "event") }
    func callAsFunction(_ event: Value) -> String { plan.evaluate(event, environment: LoomStrings.shared).text }
}
