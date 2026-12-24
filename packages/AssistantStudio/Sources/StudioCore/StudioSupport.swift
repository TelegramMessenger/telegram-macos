import Foundation
import LoomCore

public struct StudioError: LocalizedError, CustomStringConvertible {
    public let description: String
    public let kind: String
    public var errorDescription: String? { description }

    public init(_ description: String, kind: String = "invalid") {
        self.description = description
        self.kind = kind
    }

    package static func budget(_ description: String) -> StudioError { StudioError(description, kind: "budget") }
    package static func denied(_ description: String) -> StudioError { StudioError(description, kind: "denied") }
    package static func unavailable(_ description: String) -> StudioError { StudioError(description, kind: "unavailable") }
}

package enum StudioJSON {
    package static func value(_ any: Any?) -> Value {
        switch any {
        case nil, is NSNull: return .null
        case let n as NSNumber where String(cString: n.objCType) == "c": return .bool(n.boolValue)
        case let n as NSNumber:
            let d = n.doubleValue
            return d == d.rounded() && abs(d) < 1e15 ? .int(n.intValue) : .double(d)
        case let s as String: return .string(s)
        case let a as [Any]: return .list(a.map { value($0) })
        case let r as [String: Any]: return .record(LoomRecord(r.mapValues { value($0) }))
        default: return .null
        }
    }

    package static func any(_ value: Value) -> Any {
        switch value {
        case .null: return NSNull()
        case let .bool(b): return b
        case let .int(i): return i
        case let .double(d): return d.isFinite ? d : 0
        case let .string(s): return s
        case let .list(l): return l.map { any($0) }
        case let .record(r): return Dictionary(uniqueKeysWithValues: r.map { ($0.key, any($0.value)) })
        case let .spans(s): return any(s.asValueList())
        }
    }

    package static func object(_ data: Data) -> [String: Any]? {
        LoomJSON.decodeUTF8(data, maxBytes: 8 << 20, maxNodes: 100_000).flatMap { any($0) as? [String: Any] }
    }

    package static func data(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }
}

extension Dictionary where Key == String, Value == Any {
    package func string(_ key: String) -> String? {
        guard let text = self[key] as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    package func required(_ key: String) throws -> String {
        guard let value = string(key) else { throw StudioError("pass \(key)") }
        return value
    }

    package func number(_ key: String) -> Double? {
        (self[key] as? NSNumber).map(\.doubleValue)
    }

    package func flag(_ key: String) -> Bool? {
        if let value = self[key] as? Bool { return value }
        if let value = self[key] as? NSNumber { return value.boolValue }
        if let value = self[key] as? String { return ["true", "yes", "1", "on"].contains(value.lowercased()) }
        return nil
    }
}
