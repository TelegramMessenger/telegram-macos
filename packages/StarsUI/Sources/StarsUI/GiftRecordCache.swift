import Foundation
import LoomCore

final class GiftRecordCache {
    struct Environment {
        let theme: AnyObject
        let language: AnyObject
        let liquidGlass: Bool

        func same(_ other: Environment) -> Bool {
            theme === other.theme && language === other.language && liquidGlass == other.liquidGlass
        }
    }

    private struct Entry {
        let input: Any
        let environment: Environment
        let value: Value
    }

    private var entries: [String: Entry] = [:]

    var count: Int { entries.count }

    func value<Input: Equatable>(_ key: String, input: Input, environment: Environment, build: () -> Value) -> Value {
        if let entry = entries[key], entry.environment.same(environment), let old = entry.input as? Input, old == input {
            return entry.value
        }
        let value = build()
        entries[key] = Entry(input: input, environment: environment, value: value)
        return value
    }

    func keep(_ keys: Set<String>) {
        let stale = entries.keys.filter { !keys.contains($0) }
        for key in stale { entries.removeValue(forKey: key) }
    }

    func removeAll() {
        entries.removeAll()
    }
}
