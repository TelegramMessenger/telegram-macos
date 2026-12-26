import DocumentRecords
import Foundation

public enum DocumentWireError: Error { case invalid }

public struct DocumentWireReader {
    public let data: Data
    public private(set) var offset: Int

    public init(data: Data, offset: Int = 8) {
        self.data = data
        self.offset = offset
    }

    public static func decode<T>(_ data: Data, magic: Data, limit: Int, _ read: (inout Self) throws -> T?) -> T? {
        guard data.count <= limit, data.starts(with: magic) else { return nil }
        var reader = Self(data: data, offset: magic.count)
        do {
            guard let value = try read(&reader), reader.offset == data.count else { return nil }
            return value
        } catch { return nil }
    }

    public mutating func integer() throws -> Int {
        Int(try word(4))
    }

    public mutating func number() throws -> Double {
        Double(bitPattern: try word(8))
    }

    private mutating func word(_ width: Int) throws -> UInt64 {
        guard offset >= 0, data.count - offset >= width else { throw DocumentWireError.invalid }
        let start = offset
        offset += width
        var value: UInt64 = 0
        if #available(macOS 26.0, iOS 26.0, *) {
            let bytes = data.span
            for index in (start ..< start + width).reversed() {
                value = value << 8 | UInt64(bytes[index])
            }
        } else {
            let first = data.startIndex + start
            for index in (first ..< first + width).reversed() {
                value = value << 8 | UInt64(data[index])
            }
        }
        return value
    }

    public mutating func content(limit: Int) throws -> Data {
        let count = try integer()
        guard count <= limit, count <= data.count - offset else { throw DocumentWireError.invalid }
        let start = data.startIndex + offset
        offset += count
        return data[start ..< start + count]
    }

    public mutating func string(limit: Int) throws -> String {
        let bytes = try content(limit: limit)
        let value = String(decoding: bytes, as: UTF8.self)
        guard Data(value.utf8) == bytes else { throw DocumentWireError.invalid }
        return value
    }

    public mutating func color() throws -> [Double] {
        try [number(), number(), number(), number()]
    }

    public mutating func bool() throws -> Bool {
        let value = try integer()
        guard value <= 1 else { throw DocumentWireError.invalid }
        return value == 1
    }

    public mutating func size() throws -> CGSize { try CGSize(width: number(), height: number()) }

    public mutating func optionalString(limit: Int) throws -> String? { try bool() ? try string(limit: limit) : nil }

    public mutating func optionalContent<T>(limit: Int, decode: (Data) -> T?) throws -> T? {
        let bytes = try content(limit: limit)
        if bytes.isEmpty { return nil }
        guard let value = decode(bytes) else { throw DocumentWireError.invalid }
        return value
    }

    public mutating func preview(limit: Int) throws -> DocumentImagePreview {
        let width = try integer(), height = try integer(), size = try size(), bytes = try content(limit: limit)
        return DocumentImagePreview(data: bytes, width: width, height: height, size: size)
    }
}

public struct DocumentWireWriter {
    public var data: Data

    public init(data: Data) { self.data = data }

    public init(magic: Data, capacity: Int = 0) {
        var data = Data(capacity: max(magic.count, capacity))
        data.append(magic)
        self.data = data
    }

    public mutating func integer(_ value: Int) {
        data.append(contentsOf: [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
                                 UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }

    public mutating func number(_ value: Double) {
        integer(Int(value.bitPattern & 0xffffffff))
        integer(Int(value.bitPattern >> 32))
    }

    public mutating func content(_ value: Data) {
        integer(value.count)
        data.append(value)
    }

    public mutating func string(_ value: String) {
        integer(value.utf8.count)
        data.append(contentsOf: value.utf8)
    }

    public mutating func bool(_ value: Bool) { integer(value ? 1 : 0) }
    public mutating func size(_ value: CGSize) { number(Double(value.width)); number(Double(value.height)) }
    public mutating func optionalString(_ value: String?) { bool(value != nil); if let value { string(value) } }

    public mutating func optionalContent<T>(_ value: T?, encode: (T) -> Data?) -> Bool {
        guard let value else { content(Data()); return true }
        guard let encoded = encode(value) else { return false }
        content(encoded)
        return true
    }

    public mutating func preview(_ value: DocumentImagePreview) {
        integer(value.width); integer(value.height); size(value.size); content(value.data)
    }

    public func finish(limit: Int) -> Data? { data.count <= limit ? data : nil }
}
