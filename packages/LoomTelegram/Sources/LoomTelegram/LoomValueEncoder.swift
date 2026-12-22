import LoomCore

extension Value: @retroactive Encodable {
    public func encode(to encoder: any Encoder) throws {
        guard let node = encoder as? LoomValueEncoder.Node else { throw EncodingError.invalidValue(self, .init(codingPath: encoder.codingPath, debugDescription: "Needs LoomValueEncoder")) }
        node.scalar = self
    }
}

public enum LoomValueEncoder {
    public static func encode<T: Encodable>(_ value: T) throws -> Value {
        try Node(parent: nil, key: nil).converted(value, key: nil)
    }

    fileprivate final class Node: Encoder, SingleValueEncodingContainer {
        private let parent: Node?
        private let key: (any CodingKey)?
        private var pending: [(index: Int, node: Node)] = []
        var fields: [(String, Value)]?, elements: [Value]?, scalar: Value?
        var userInfo: [CodingUserInfoKey: Any] { [:] }
        var codingPath: [any CodingKey] { (parent?.codingPath ?? []) + (key.map { [$0] } ?? []) }

        init(parent: Node?, key: (any CodingKey)?) {
            (self.parent, self.key) = (parent, key)
        }

        var value: Value {
            for (index, node) in pending {
                if fields != nil { fields?[index].1 = node.value } else { elements?[index] = node.value }
            }
            if let fields { return .record(LoomRecord(pairs: fields)) }
            if let elements { return .list(elements) }
            return scalar ?? .record([:])
        }

        func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
            if fields == nil { fields = [] }
            fields?.reserveCapacity(16)
            return KeyedEncodingContainer(Keyed<Key>(node: self))
        }

        func unkeyedContainer() -> any UnkeyedEncodingContainer {
            if elements == nil { elements = [] }
            return Unkeyed(node: self)
        }

        func singleValueContainer() -> any SingleValueEncodingContainer { self }
        func encodeNil() { scalar = .null }
        func encode<T: Encodable>(_ value: T) throws { scalar = try converted(value, key: nil) }

        func child(for key: (any CodingKey)? = nil) -> Node {
            let node = Node(parent: self, key: key ?? PathKey(intValue: elements?.count ?? 0))
            pending.append((fields?.count ?? elements?.count ?? 0, node))
            append(.null, for: key?.stringValue)
            return node
        }

        func append(_ value: Value, for key: String?) {
            if let key { fields?.append((key, value)) } else { elements?.append(value) }
        }

        func converted<T: Encodable>(_ value: T, key: (any CodingKey)?) throws -> Value {
            switch value {
            case let value as Value: return value
            case let string as String: return .string(string)
            case let double as Double: return .double(double)
            case let flag as Bool: return .bool(flag)
            case let float as Float: return .double(Double(float))
            case let integer as any BinaryInteger:
                guard let exact = Int(exactly: integer) else {
                    throw EncodingError.invalidValue(value, .init(codingPath: codingPath + (key.map { [$0] } ?? []), debugDescription: "Integer is outside Loom's Int range"))
                }
                return .int(exact)
            default:
                let node = Node(parent: self, key: key)
                try value.encode(to: node)
                return node.value
            }
        }
    }

    private struct Keyed<Key: CodingKey>: KeyedEncodingContainerProtocol {
        let node: Node
        var codingPath: [any CodingKey] { node.codingPath }

        func encodeNil(forKey key: Key) { node.append(.null, for: key.stringValue) }
        func encode(_ value: Double, forKey key: Key) { node.append(.double(value), for: key.stringValue) }
        func encode(_ value: String, forKey key: Key) { node.append(.string(value), for: key.stringValue) }
        func encode(_ value: Bool, forKey key: Key) { node.append(.bool(value), for: key.stringValue) }
        func encode(_ value: Int, forKey key: Key) { node.append(.int(value), for: key.stringValue) }
        func encode<T: Encodable>(_ value: T, forKey key: Key) throws { node.append(try node.converted(value, key: key), for: key.stringValue) }

        func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> { node.child(for: key).container(keyedBy: type) }
        func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer { node.child(for: key).unkeyedContainer() }
        func superEncoder() -> any Encoder { node.child(for: PathKey(stringValue: "super")) }
        func superEncoder(forKey key: Key) -> any Encoder { node.child(for: key) }
    }

    private struct Unkeyed: UnkeyedEncodingContainer {
        let node: Node
        var codingPath: [any CodingKey] { node.codingPath }
        var count: Int { node.elements?.count ?? 0 }

        func encodeNil() { node.append(.null, for: nil) }
        func encode<T: Encodable>(_ value: T) throws { node.append(try node.converted(value, key: PathKey(intValue: count)), for: nil) }

        func nestedContainer<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> { node.child().container(keyedBy: type) }
        func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { node.child().unkeyedContainer() }
        func superEncoder() -> any Encoder { node.child() }
    }

    private struct PathKey: CodingKey {
        let stringValue: String
        let intValue: Int?

        init(stringValue: String) { (self.stringValue, intValue) = (stringValue, nil) }
        init(intValue: Int) { (stringValue, self.intValue) = ("Index \(intValue)", intValue) }
    }
}
