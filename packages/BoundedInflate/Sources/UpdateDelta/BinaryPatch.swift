import TelegramRust

public struct BinaryPatch {
    public struct Damaged: Error {
        public init() {}
    }

    private static let chunkSize = 1 << 20

    public let newSize: Int
    private let patch: [UInt8]
    private let maximumSize: Int

    public init(_ patch: [UInt8], maximumSize: Int) throws {
        guard maximumSize >= 0 else { throw Damaged() }
        var input: [UInt8] = []
        input.reserveCapacity(8 + patch.count)
        Self.appendUInt64(UInt64(maximumSize), to: &input)
        input.append(contentsOf: patch)
        guard let out = telegram_update_delta_patch(0, input, input.count).bytes, out.count == 8 else {
            throw Damaged()
        }
        var value: UInt64 = 0
        for i in (0 ..< 8).reversed() { value = (value << 8) | UInt64(out[i]) }
        newSize = Int(value)
        self.patch = patch
        self.maximumSize = maximumSize
    }

    public mutating func apply(to old: [UInt8], write: ([UInt8], Int) throws -> Void) throws {
        var input: [UInt8] = []
        input.reserveCapacity(12 + patch.count + old.count)
        Self.appendUInt64(UInt64(maximumSize), to: &input)
        var plen = UInt32(patch.count).littleEndian
        for _ in 0 ..< 4 { input.append(UInt8(truncatingIfNeeded: plen)); plen >>= 8 }
        input.append(contentsOf: patch)
        input.append(contentsOf: old)
        guard let out = telegram_update_delta_patch(1, input, input.count).bytes else {
            throw Damaged()
        }
        if out.isEmpty { return }
        if out.count <= Self.chunkSize {
            try write(out, out.count)
            return
        }
        var offset = 0
        while offset < out.count {
            let end = min(out.count, offset + Self.chunkSize)
            let chunk = Array(out[offset ..< end])
            try write(chunk, chunk.count)
            offset = end
        }
    }

    private static func appendUInt64(_ value: UInt64, to out: inout [UInt8]) {
        var v = value.littleEndian
        for _ in 0 ..< 8 { out.append(UInt8(truncatingIfNeeded: v)); v >>= 8 }
    }
}
