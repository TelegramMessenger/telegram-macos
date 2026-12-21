import LoomCore

public enum LoomValueEncoder {
    public static func encode<T: Encodable>(_ value: T) throws -> Value {
        let node = Node(codingPath: [])
        try node.encode(value)
        return node.value
    }

    private final class Node: Encoder, SingleValueEncodingContainer {
        let codingPath: [any CodingKey]
        var userInfo: [CodingUserInfoKey: Any] { [:] }
        var fields: [String: Node]?
        var elements: [Node]?
        private var scalar: Value?

        init(codingPath: [any CodingKey]) { self.codingPath = codingPath }

        var value: Value {
            if let fields { return .record(fields.mapValues(\.value)) }
            if let elements { return .list(elements.map(\.value)) }
            return scalar ?? .record([:])
        }

        func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
            if fields == nil { fields = [:] }
            return KeyedEncodingContainer(Keyed<Key>(node: self))
        }

        func unkeyedContainer() -> any UnkeyedEncodingContainer {
            if elements == nil { elements = [] }
            return Unkeyed(node: self)
        }

        func singleValueContainer() -> any SingleValueEncodingContainer { self }

        func encodeNil() { scalar = .null }

        func child(for key: (any CodingKey)? = nil) -> Node { child(for: key) { _ in } }

        @discardableResult
        func child(for key: (any CodingKey)? = nil, encode: (Node) throws -> Void) rethrows -> Node {
            let child = Node(codingPath: codingPath + [key ?? PathKey(intValue: elements?.count ?? 0)])
            try encode(child)
            if let key { fields?[key.stringValue] = child }
            else { elements?.append(child) }
            return child
        }

        func encode<T: Encodable>(_ value: T) throws {
            switch value {
            case let flag as Bool: scalar = .bool(flag)
            case let string as String: scalar = .string(string)
            case let double as Double: scalar = .double(double)
            case let float as Float: scalar = .double(Double(float))
            case let integer as any BinaryInteger:
                guard let exact = Int(exactly: integer) else {
                    throw EncodingError.invalidValue(value, .init(codingPath: codingPath, debugDescription: "Integer is outside Loom's Int range"))
                }
                scalar = .int(exact)
            default:
                try value.encode(to: self)
            }
        }
    }

    private struct Keyed<Key: CodingKey>: KeyedEncodingContainerProtocol {
        let node: Node
        var codingPath: [any CodingKey] { node.codingPath }

        func encodeNil(forKey key: Key) { node.child(for: key).encodeNil() }

        func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
            try node.child(for: key) { try $0.encode(value) }
        }

        func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
            node.child(for: key).container(keyedBy: type)
        }

        func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer { node.child(for: key).unkeyedContainer() }

        func superEncoder() -> any Encoder { node.child(for: PathKey(stringValue: "super")) }
        func superEncoder(forKey key: Key) -> any Encoder { node.child(for: key) }
    }

    private struct Unkeyed: UnkeyedEncodingContainer {
        let node: Node
        var codingPath: [any CodingKey] { node.codingPath }
        var count: Int { node.elements?.count ?? 0 }

        func encodeNil() { node.child().encodeNil() }

        func encode<T: Encodable>(_ value: T) throws {
            try node.child { try $0.encode(value) }
        }

        func nestedContainer<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
            node.child().container(keyedBy: type)
        }

        func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { node.child().unkeyedContainer() }
        func superEncoder() -> any Encoder { node.child() }
    }

    private struct PathKey: CodingKey {
        let stringValue: String
        let intValue: Int?

        init(stringValue: String) {
            self.stringValue = stringValue
            intValue = nil
        }

        init(intValue: Int) {
            stringValue = "Index \(intValue)"
            self.intValue = intValue
        }
    }
}
