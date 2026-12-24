import LoomCore

package final class GiftRecordCache {
    package struct Environment {
        let theme: AnyObject
        let language: AnyObject
        let liquidGlass: Bool

        package init(theme: AnyObject, language: AnyObject, liquidGlass: Bool) {
            self.theme = theme
            self.language = language
            self.liquidGlass = liquidGlass
        }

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

    package init() {}

    package func value<Input: Equatable>(_ key: String, input: Input, environment: Environment, build: () -> Value) -> Value {
        if let entry = entries[key], entry.environment.same(environment), let old = entry.input as? Input, old == input {
            return entry.value
        }
        let value = build()
        entries[key] = Entry(input: input, environment: environment, value: value)
        return value
    }

    package func keep(_ keys: Set<String>) {
        let stale = entries.keys.filter { !keys.contains($0) }
        for key in stale { entries.removeValue(forKey: key) }
    }

    package func removeAll() {
        entries.removeAll()
    }
}
