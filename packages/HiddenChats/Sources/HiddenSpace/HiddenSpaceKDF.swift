import HiddenSpaceArgon2

public struct HiddenSpaceKDFParameters: Equatable {
    public let memoryKiB: UInt32
    public let iterations: UInt32
    public let lanes: UInt32

    public init(memoryKiB: UInt32, iterations: UInt32, lanes: UInt32) {
        self.memoryKiB = memoryKiB
        self.iterations = iterations
        self.lanes = lanes
    }

    public static let standard = HiddenSpaceKDFParameters(memoryKiB: 64 * 1024, iterations: 3, lanes: 1)
}

enum HiddenSpaceKDF {
    static func argon2id(password: [UInt8], salt: [UInt8], secret: [UInt8] = [], associatedData: [UInt8] = [], parameters: HiddenSpaceKDFParameters, length: Int) throws -> SecretBytes {
        guard let output = Argon2id.hash(password: password, salt: salt, secret: secret, associatedData: associatedData, memoryKiB: parameters.memoryKiB,
                                         iterations: parameters.iterations, lanes: parameters.lanes, length: UInt32(length)) else {
            throw HiddenSpaceError.kdfFailed
        }
        return SecretBytes(taking: output)
    }
}
