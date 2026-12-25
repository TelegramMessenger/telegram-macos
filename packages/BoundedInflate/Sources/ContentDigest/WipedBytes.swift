public final class WipedBytes {
    public private(set) var bytes: [UInt8]

    public init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    public convenience init(hashOf secret: WipedBytes) {
        var digest = SHA256Digest()
        digest.update(secret.bytes)
        self.init(digest.finalizeAndWipe())
    }

    deinit {
        bytes.overwrite(with: 0)
    }
}

extension Array {
    @inline(never)
    mutating func overwrite(with element: Element) {
        for index in indices {
            self[index] = element
        }
    }
}
