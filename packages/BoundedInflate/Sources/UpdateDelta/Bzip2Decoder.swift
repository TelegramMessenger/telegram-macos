import TelegramRust

public struct Bzip2Decoder {
    public enum Failure: Error {
        case damaged
        case truncated
    }

    private final class Handle {
        let id: UInt64
        init(_ id: UInt64) { self.id = id }
        deinit { _ = loom_bridge_free(id) }
    }

    private let handle: Handle
    public private(set) var isAtEnd = false

    public init(_ bytes: [UInt8], in range: Range<Int>) throws {
        guard range.lowerBound >= 0, range.upperBound <= bytes.count else { throw Failure.damaged }
        guard range.count >= 4 else { throw Failure.truncated }
        let slice = Array(bytes[range])
        guard let id = telegram_update_delta_bzip2_open(0, slice, slice.count).object else {
            throw Failure.damaged
        }
        handle = Handle(id)
    }

    public mutating func read(into output: inout [UInt8], at start: Int, count: Int) throws {
        guard start >= 0, count >= 0, count <= output.count - start else { throw Failure.damaged }
        guard count > 0 else { return }
        var req: [UInt8] = [0]
        var v = UInt32(count).littleEndian
        for _ in 0 ..< 4 { req.append(UInt8(truncatingIfNeeded: v)); v >>= 8 }
        guard let out = telegram_update_delta_bzip2_step(handle.id, req, req.count).bytes, let status = out.first else {
            throw Failure.damaged
        }
        guard status == 0, out.count == 1 + count else {
            throw status == 2 ? Failure.truncated : Failure.damaged
        }
        output.replaceSubrange(start ..< start + count, with: out.dropFirst())
    }

    public mutating func finish() throws {
        let req: [UInt8] = [1]
        guard let out = telegram_update_delta_bzip2_step(handle.id, req, req.count).bytes, let status = out.first else {
            throw Failure.damaged
        }
        guard status == 0 else {
            throw status == 2 ? Failure.truncated : Failure.damaged
        }
        isAtEnd = true
    }
}
