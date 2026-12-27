import TelegramRust

public struct Bzip2Decoder {
    public enum Failure: Error {
        case damaged
    }

    private let handle: DeltaHandle

    public init(_ bytes: [UInt8], in range: Range<Int>) throws {
        guard let handle = DeltaHandle(telegram_update_delta_bzip2_open(UInt64(range.lowerBound), bytes, range.upperBound)) else { throw Failure.damaged }
        self.handle = handle
    }

    public mutating func read(into output: inout [UInt8], at start: Int, count: Int) throws {
        guard start >= 0, count >= 0, count <= output.count - start else { throw Failure.damaged }
        var part = [UInt8](repeating: 0, count: count)
        guard telegram_update_delta_bzip2_read(handle.id, [], 0, &part, count) == TELEGRAM_RUST_DONE else { throw Failure.damaged }
        output.replaceSubrange(start ..< start + count, with: part)
    }

    public mutating func finish() throws {
        var none: [UInt8] = []
        guard telegram_update_delta_bzip2_finish(handle.id, [], 0, &none, 0) == TELEGRAM_RUST_DONE else { throw Failure.damaged }
    }
}
