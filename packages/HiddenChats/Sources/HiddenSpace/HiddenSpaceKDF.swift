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
        let output = SecretBytes(count: length)
        let result: Int32 = output.withMutableBytes { destination in
            hidden_space_argon2id(
                &destination,
                UInt32(length),
                password,
                UInt32(password.count),
                salt,
                UInt32(salt.count),
                secret,
                UInt32(secret.count),
                associatedData,
                UInt32(associatedData.count),
                parameters.iterations,
                parameters.memoryKiB,
                parameters.lanes
            )
        }
        guard result == ARGON2_OK.rawValue else {
            throw HiddenSpaceError.kdfFailed(result)
        }
        return output
    }
}
