import Foundation

enum ScreenExamplesWire {
    static func put(_ value: Int, _ bytes: inout [UInt8]) {
        let v = UInt32(bitPattern: Int32(clamping: value))
        bytes += [UInt8(v & 255), UInt8((v >> 8) & 255), UInt8((v >> 16) & 255), UInt8(v >> 24)]
    }

    static func put(_ text: String, _ bytes: inout [UInt8]) {
        put(text.utf8.count, &bytes)
        bytes += text.utf8
    }

    struct Reader {
        let bytes: [UInt8]
        var offset = 0

        mutating func i32() -> Int? {
            guard offset + 4 <= bytes.count else { return nil }
            let v = UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
            offset += 4
            return Int(Int32(bitPattern: v))
        }

        mutating func string() -> String? {
            guard let count = i32(), count >= 0, offset + count <= bytes.count else { return nil }
            defer { offset += count }
            return String(decoding: bytes[offset ..< offset + count], as: UTF8.self)
        }

        mutating func strings() -> [String]? {
            guard let count = i32(), count >= 0 else { return nil }
            return (0 ..< count).reduce(into: []) { out, _ in if let item = string() { out.append(item) } }
        }
    }
}
