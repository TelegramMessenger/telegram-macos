import Foundation

public enum DocumentWireError: Error { case invalid }

public struct DocumentWireReader {
    public let data: Data
    public private(set) var offset: Int

    public init(data: Data, offset: Int = 8) {
        self.data = data
        self.offset = offset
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
        guard value.utf8.elementsEqual(bytes) else { throw DocumentWireError.invalid }
        return value
    }

    public mutating func color() throws -> [Double] {
        try [number(), number(), number(), number()]
    }
}

public struct DocumentWireWriter {
    public var data: Data

    public init(data: Data) { self.data = data }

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
}
