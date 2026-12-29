import TelegramRust

public struct BinaryPatch {
    public struct Damaged: Error {
        public init() {}
    }

    private let size: Int
    private let patch: Handle

    public init(_ patch: [UInt8], maximumSize: Int) throws {
        guard maximumSize >= 0 else { throw Damaged() }
        let answer = telegram_update_delta_patch_open(UInt64(maximumSize), patch, patch.count)
        self.patch = try Handle(answer)
        size = answer.length
    }

    public func apply(to old: [UInt8], write: ([UInt8], Int) throws -> Void) throws {
        let parts = try Handle(telegram_update_delta_patch_start(patch.id, old, old.count))
        var left = size
        while left > 0 {
            guard let part = telegram_update_delta_patch_part(parts.id, [], 0).bytes else { throw Damaged() }
            try write(part, part.count)
            left -= part.count
        }
    }

    private final class Handle {
        let id: UInt64

        init(_ answer: TelegramRustAnswer) throws {
            guard let id = answer.object else { throw Damaged() }
            self.id = id
        }

        deinit { _ = loom_bridge_free(id) }
    }
}
