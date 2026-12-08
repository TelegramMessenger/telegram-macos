import Foundation
import LoomCore

private func inputValue(_ object: Any) throws -> Value {
    switch object {
    case let number as NSNumber:
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
        let type = String(cString: number.objCType)
        if type == "d" || type == "f" { return .double(number.doubleValue) }
        guard let integer = Int(number.stringValue) else { throw EquivalenceError("Integer outside the Loom range") }
        return .int(integer)
    case let text as String: return .string(text)
    case let items as [Any]: return .list(try items.map(inputValue))
    case let fields as [String: Any]: return .record(try fields.mapValues(inputValue))
    case is NSNull: return .null
    default: throw EquivalenceError("Unsupported fixture value")
    }
}

func examples(for screen: String, fixture: URL?) throws -> [ScreenExample] {
    if let fixture {
        let data = try Data(contentsOf: fixture)
        guard let objects = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw EquivalenceError("Expected an array of examples")
        }
        return try objects.map { object in
            guard let name = object["name"] as? String, !name.isEmpty else { throw EquivalenceError("Expected an example name") }
            guard Set(object.keys).isSubset(of: ["name", "state", "functions", "events", "namedTapRoles", "observedSlots"]) else {
                throw EquivalenceError("Unknown example field in " + name)
            }
            func values(_ key: String) throws -> [String: Value] {
                guard let field = object[key] else { return [:] }
                guard let values = field as? [String: Any] else { throw EquivalenceError("Expected an object for " + key) }
                return try values.mapValues(inputValue)
            }
            let events = try values("events").mapValues { value in
                guard let args = value.asList else { throw EquivalenceError("Event arguments must be an array") }
                return args
            }
            func names(_ key: String) throws -> Set<String> {
                guard let field = object[key] else { return [] }
                guard let list = field as? [String] else { throw EquivalenceError("Expected names for " + key) }
                return Set(list)
            }
            return ScreenExample(name: name, state: try values("state"), functions: try values("functions"), events: events,
                                 namedTapRoles: try names("namedTapRoles"), observedSlots: try names("observedSlots"))
        }
    }
    guard let factory = modelExamples[screen] else {
        throw EquivalenceError("Supply --fixtures <directory> with \(screen).json or register a model fixture")
    }
    return factory()
}
