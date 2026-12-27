import TelegramRust

public struct BinaryPatch {
    public struct Damaged: Error {
        public init() {}
    }

    private static let chunkSize = 1 << 20

    public let newSize: Int
    private let handle: DeltaHandle

    public init(_ patch: [UInt8], maximumSize: Int) throws {
        let answer = telegram_update_delta_patch(UInt64(maximumSize), patch, patch.count)
        guard let handle = DeltaHandle(answer) else { throw Damaged() }
        (newSize, self.handle) = (answer.length, handle)
    }

    public mutating func apply(to old: [UInt8], write: ([UInt8], Int) throws -> Void) throws {
        var chunk = [UInt8](repeating: 0, count: min(newSize, Self.chunkSize)), left = newSize
        while left > 0 {
            let count = min(left, chunk.count)
            guard telegram_update_delta_patch_read(handle.id, old, old.count, &chunk, count) == TELEGRAM_RUST_DONE else { throw Damaged() }
            try write(chunk, count)
            left -= count
        }
    }
}

final class DeltaHandle {
    let id: UInt64

    init?(_ answer: TelegramRustAnswer) {
        guard let id = answer.object else { return nil }
        self.id = id
    }

    deinit { _ = loom_bridge_free(id) }
}
