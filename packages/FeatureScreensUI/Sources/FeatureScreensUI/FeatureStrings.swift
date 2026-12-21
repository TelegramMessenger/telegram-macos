import InputDataUI
import Localization
import LoomCore

final class FeatureStrings: LoomEnvironment {
    private let plan: LoomValuePlan
    init(_ id: String) { plan = LoomScreenSource.bundledPlan(id: id, bundle: .module, input: "event") }
    func callAsFunction(_ event: Value) -> String { plan.evaluate(event, environment: self).text }
    func localized(_ key: String) -> String { translate(key: key, []) }
    func formatted(_ key: String, _ args: [Value]) -> String? {
        translate(key: key, args.map { value -> CVarArg in
            if case let .int(count) = value { return count }
            return value.text
        })
    }
}
