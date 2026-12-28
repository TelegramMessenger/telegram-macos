import HiddenSpaceArgon2
import TelegramRust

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
        guard length > 0,
              UInt32(exactly: length) != nil,
              let passwordCount = UInt32(exactly: password.count),
              let saltCount = UInt32(exactly: salt.count),
              let secretCount = UInt32(exactly: secret.count),
              let dataCount = UInt32(exactly: associatedData.count) else {
            throw HiddenSpaceError.kdfFailed
        }
        var input: [UInt8] = []
        input.reserveCapacity(28 + password.count + salt.count + secret.count + associatedData.count)
        for value in [parameters.memoryKiB, parameters.iterations, parameters.lanes, passwordCount, saltCount, secretCount, dataCount] {
            for shift in stride(from: UInt32(0), to: 32, by: 8) {
                input.append(UInt8(truncatingIfNeeded: value >> shift))
            }
        }
        input += password
        input += salt
        input += secret
        input += associatedData
        defer { wipeMemory(&input) }
        let output = SecretBytes(count: length)
        let state = output.withMutableBytes { bytes in
            telegram_password_key_argon2id(0, input, input.count, &bytes, bytes.count)
        }
        guard state == TELEGRAM_RUST_DONE else {
            throw HiddenSpaceError.kdfFailed
        }
        return output
    }
}
