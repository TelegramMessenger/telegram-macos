import Foundation

public final class SecretBytes {
    public let count: Int
    private let storage: UnsafeMutableRawPointer
    private let capacity: Int

    public init(count: Int) {
        precondition(count >= 0)
        self.count = count
        self.capacity = Swift.max(count, 1)
        self.storage = UnsafeMutableRawPointer.allocate(byteCount: self.capacity, alignment: 16)
        self.storage.initializeMemory(as: UInt8.self, repeating: 0, count: self.capacity)
    }

    public convenience init(copying bytes: UnsafeRawBufferPointer) {
        self.init(count: bytes.count)
        if let base = bytes.baseAddress, bytes.count > 0 {
            self.storage.copyMemory(from: base, byteCount: bytes.count)
        }
    }

    public convenience init(copying data: Data) {
        self.init(count: data.count)
        data.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress, bytes.count > 0 {
                self.storage.copyMemory(from: base, byteCount: bytes.count)
            }
        }
    }

    deinit {
        SecretBytes.wipe(UnsafeMutableRawBufferPointer(start: self.storage, count: self.capacity))
        self.storage.deallocate()
    }

    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        return try body(UnsafeRawBufferPointer(start: self.storage, count: self.count))
    }

    func withUnsafeMutableBytes<R>(_ body: (UnsafeMutableRawBufferPointer) throws -> R) rethrows -> R {
        return try body(UnsafeMutableRawBufferPointer(start: self.storage, count: self.count))
    }

    public func copyData() -> Data {
        return Data(bytes: self.storage, count: self.count)
    }

    func slice(_ range: Range<Int>) -> SecretBytes {
        precondition(range.lowerBound >= 0 && range.upperBound <= self.count)
        return SecretBytes(copying: UnsafeRawBufferPointer(start: self.storage + range.lowerBound, count: range.count))
    }

    func isEqual(to other: SecretBytes) -> Bool {
        return self.withUnsafeBytes { lhs in
            other.withUnsafeBytes { rhs in
                HiddenSpaceCrypto.constantTimeEqual(lhs, rhs)
            }
        }
    }

    static func wipe(_ buffer: UnsafeMutableRawBufferPointer) {
        guard let base = buffer.baseAddress, buffer.count > 0 else {
            return
        }
        _ = memset_s(base, buffer.count, 0, buffer.count)
    }
}
