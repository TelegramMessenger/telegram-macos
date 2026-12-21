import Foundation
import LoomCore

public enum LoomStoreCodec {
    public static let maxDepth = 16
    public static let maxNodes = 100_000
    public static let maxString = 1 << 20
    static let blobMagic = Data("LST1".utf8)

    private enum Tag: UInt8 {
        case null = 0
        case no = 1
        case yes = 2
        case int = 3
        case double = 4
        case string = 5
        case list = 6
        case record = 7
    }

    public static func encode(_ value: Value, limit: Int = Int.max) -> Data? {
        try? encodeChecked(value, limit: limit).get()
    }

    public static func encodeChecked(_ value: Value, limit: Int) -> Result<Data, LoomStoreError> {
        var writer = Writer(limit: limit)
        guard writer.value(value, depth: 0) else { return .failure(writer.error) }
        return .success(writer.out)
    }

    public static func decode(_ data: Data) -> Value? {
        var reader = Reader(data)
        guard let value = reader.value(depth: 0), reader.atEnd else { return nil }
        return value
    }

    static func encodeBlob(_ entries: [(String, Data)], capacity: Int = 0) -> Data {
        var writer = Writer(limit: Int.max)
        if capacity > 0 { writer.out.reserveCapacity(capacity) }
        writer.out.append(blobMagic)
        writer.varint(UInt64(entries.count))
        for (key, value) in entries {
            writer.string(key)
            writer.out.append(value)
        }
        return writer.out
    }

    public static func decodeBlob(_ data: Data, limits: LoomStoreLimits) -> [String: (Value, Data)]? {
        guard data.count >= blobMagic.count, data.prefix(blobMagic.count) == blobMagic else { return nil }
        var reader = Reader(data.suffix(from: data.startIndex + blobMagic.count))
        guard let count = reader.varint(), count <= UInt64(limits.maxKeys) else { return nil }
        var out: [String: (Value, Data)] = [:]
        var previous: String?
        for _ in 0..<Int(count) {
            guard let key = reader.string(), LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes) else { return nil }
            if let previous, !(previous < key) { return nil }
            previous = key
            let start = reader.offset
            reader.nodes = 0
            guard let value = reader.value(depth: 0) else { return nil }
            out[key] = (value, reader.data[start..<reader.offset])
        }
        guard reader.atEnd else { return nil }
        return out
    }

    struct Writer {
        var out = Data()
        private var needsNormalization = false
        var error: LoomStoreError { out.count > limit ? .quota : .value }
        var nodes = 0
        let limit: Int

        init(limit: Int) { self.limit = limit }

        func canonicalValue(_ value: Value) -> Value? {
            guard needsNormalization else { return value }
            if case let .spans(spans) = value { return .string(spans.string) }
            return LoomStoreCodec.decode(out)
        }

        mutating func varint(_ v: UInt64) {
            var v = v
            while v >= 0x80 {
                out.append(UInt8(v & 0x7f) | 0x80)
                v >>= 7
            }
            out.append(UInt8(v))
        }

        mutating func beginList(_ count: Int, depth: Int) -> Bool {
            nodes += 1
            guard nodes <= LoomStoreCodec.maxNodes, depth <= LoomStoreCodec.maxDepth else { return false }
            listHeader(count)
            return out.count <= limit
        }

        private mutating func listHeader(_ count: Int) {
            out.append(Tag.list.rawValue)
            varint(UInt64(count))
        }

        mutating func string(_ s: String) {
            let bytes = s.utf8
            varint(UInt64(bytes.count))
            out.append(contentsOf: bytes)
        }

        private mutating func field(_ key: String, _ item: Value, depth: Int) -> Bool {
            guard key.utf8.count <= LoomStoreCodec.maxString else { return false }
            string(key)
            return value(item, depth: depth + 1)
        }

        mutating func value(_ v: Value, depth: Int) -> Bool {
            nodes += 1
            guard nodes <= LoomStoreCodec.maxNodes, depth <= LoomStoreCodec.maxDepth, out.count <= limit else { return false }
            switch v {
            case .null:
                out.append(Tag.null.rawValue)
            case let .bool(b):
                out.append(b ? Tag.yes.rawValue : Tag.no.rawValue)
            case let .int(i):
                out.append(Tag.int.rawValue)
                let n = Int64(i)
                varint(UInt64(bitPattern: (n << 1) ^ (n >> 63)))
            case let .double(d):
                guard d.isFinite else { return false }
                out.append(Tag.double.rawValue)
                var bits = d.bitPattern.littleEndian
                out.append(Data(bytes: &bits, count: 8))
            case let .string(s):
                guard s.utf8.count <= LoomStoreCodec.maxString else { return false }
                out.append(Tag.string.rawValue)
                string(s)
            case let .spans(s):
                needsNormalization = true
                return value(.string(s.string), depth: depth)
            case let .list(l):
                if l.capacity > max(8, l.count * 2) { needsNormalization = true }
                listHeader(l.count)
                for e in l where !value(e, depth: depth + 1) { return false }
            case let .record(r):
                out.append(Tag.record.rawValue)
                let keys = r.keys
                let values = r.values
                if values.capacity > max(8, values.count * 2) { needsNormalization = true }
                varint(UInt64(keys.count))
                if keys.indices.dropFirst().contains(where: { !(keys[$0 - 1] < keys[$0]) }) {
                    needsNormalization = true
                    let order = keys.indices.sorted { keys[$0] < keys[$1] }
                    for i in order where !field(keys[i], values[i], depth: depth) { return false }
                } else {
                    for i in keys.indices where !field(keys[i], values[i], depth: depth) { return false }
                }
            }
            return out.count <= limit
        }
    }

    struct Reader {
        let data: Data
        var offset: Int
        var nodes = 0

        init(_ data: Data) {
            self.data = data
            self.offset = data.startIndex
        }

        var atEnd: Bool { offset == data.endIndex }

        mutating func byte() -> UInt8? {
            guard offset < data.endIndex else { return nil }
            defer { offset += 1 }
            return data[offset]
        }

        mutating func varint() -> UInt64? {
            var result: UInt64 = 0
            for shift in stride(from: 0, to: 70, by: 7) {
                guard let b = byte() else { return nil }
                if shift == 63, b > 1 { return nil }
                result |= UInt64(b & 0x7f) << UInt64(shift)
                if b & 0x80 == 0 { return result }
            }
            return nil
        }

        mutating func string() -> String? {
            guard let n = varint(), n <= UInt64(LoomStoreCodec.maxString), n <= UInt64(data.endIndex - offset) else { return nil }
            let end = offset + Int(n)
            let bytes = data[offset..<end]
            offset = end
            guard let text = String(data: bytes, encoding: .utf8) else { return nil }
            if text.utf8.count == bytes.count { return text }
            return String(decoding: bytes, as: UTF8.self)
        }

        mutating func value(depth: Int) -> Value? {
            nodes += 1
            guard nodes <= LoomStoreCodec.maxNodes, depth <= LoomStoreCodec.maxDepth, let raw = byte(), let tag = Tag(rawValue: raw) else { return nil }
            switch tag {
            case .null: return .null
            case .no: return .bool(false)
            case .yes: return .bool(true)
            case .int:
                guard let z = varint() else { return nil }
                let n = Int64(bitPattern: (z >> 1) ^ (0 &- (z & 1)))
                guard let i = Int(exactly: n) else { return nil }
                return .int(i)
            case .double:
                guard data.endIndex - offset >= 8 else { return nil }
                var bits: UInt64 = 0
                for i in 0..<8 { bits |= UInt64(data[offset + i]) << UInt64(i * 8) }
                offset += 8
                let d = Double(bitPattern: bits)
                return d.isFinite ? .double(d) : nil
            case .string:
                return string().map { .string($0) }
            case .list:
                guard let n = varint(), n <= UInt64(data.endIndex - offset) else { return nil }
                var list: [Value] = []
                list.reserveCapacity(Int(n))
                for _ in 0..<Int(n) {
                    guard let e = value(depth: depth + 1) else { return nil }
                    list.append(e)
                }
                return .list(list)
            case .record:
                guard let n = varint(), n <= UInt64(data.endIndex - offset) else { return nil }
                var keys: [String] = []
                var values: [Value] = []
                for _ in 0..<Int(n) {
                    guard let k = string() else { return nil }
                    if let last = keys.last, !(last < k) { return nil }
                    guard let e = value(depth: depth + 1) else { return nil }
                    keys.append(k)
                    values.append(e)
                }
                return .record(LoomRecord(shape: LoomShape.of(sorted: keys), values: values))
            }
        }
    }
}
