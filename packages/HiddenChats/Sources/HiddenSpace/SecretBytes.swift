import Foundation
import HiddenSpaceArgon2

final class SecretBytes {
    let count: Int
    private var storage: [UInt8]

    init(count: Int) {
        precondition(count >= 0)
        self.count = count
        self.storage = [UInt8](repeating: 0, count: count)
    }

    init(taking bytes: [UInt8]) {
        self.count = bytes.count
        self.storage = bytes
    }

    convenience init<Bytes: Collection>(copyingBytes bytes: Bytes) where Bytes.Element == UInt8 {
        self.init(count: bytes.count)
        self.withMutableBytes { storage in
            storage.replaceSubrange(0 ..< storage.count, with: bytes)
        }
    }

    deinit {
        SecretBytes.wipe(&self.storage)
    }

    func withBytes<R>(_ body: ([UInt8]) throws -> R) rethrows -> R {
        return try body(self.storage)
    }

    func withMutableBytes<R>(_ body: (inout [UInt8]) throws -> R) rethrows -> R {
        let result = try body(&self.storage)
        precondition(self.storage.count == self.count)
        return result
    }

    func copyData() -> Data {
        return Data(self.storage)
    }

    func isEqual(to other: SecretBytes) -> Bool {
        return HiddenSpaceCrypto.constantTimeEqual(self.storage, other.storage)
    }

    static func wipe(_ bytes: inout [UInt8]) {
        let count = bytes.count
        guard count > 0 else {
            return
        }
        hidden_space_wipe(&bytes, count)
    }
}
