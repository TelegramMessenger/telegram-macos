import Foundation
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
    static func argon2id(password: UnsafeRawBufferPointer, salt: UnsafeRawBufferPointer, secret: UnsafeRawBufferPointer = UnsafeRawBufferPointer(start: nil, count: 0), associatedData: UnsafeRawBufferPointer = UnsafeRawBufferPointer(start: nil, count: 0), parameters: HiddenSpaceKDFParameters, length: Int) throws -> SecretBytes {
        let output = SecretBytes(count: length)
        let result: Int32 = output.withUnsafeMutableBytes { destination in
            var context = argon2_context()
            context.out = destination.baseAddress?.assumingMemoryBound(to: UInt8.self)
            context.outlen = UInt32(length)
            context.pwd = UnsafeMutablePointer(mutating: password.baseAddress?.assumingMemoryBound(to: UInt8.self))
            context.pwdlen = UInt32(password.count)
            context.salt = UnsafeMutablePointer(mutating: salt.baseAddress?.assumingMemoryBound(to: UInt8.self))
            context.saltlen = UInt32(salt.count)
            context.secret = UnsafeMutablePointer(mutating: secret.baseAddress?.assumingMemoryBound(to: UInt8.self))
            context.secretlen = UInt32(secret.count)
            context.ad = UnsafeMutablePointer(mutating: associatedData.baseAddress?.assumingMemoryBound(to: UInt8.self))
            context.adlen = UInt32(associatedData.count)
            context.t_cost = parameters.iterations
            context.m_cost = parameters.memoryKiB
            context.lanes = parameters.lanes
            context.threads = 1
            context.version = UInt32(ARGON2_VERSION_13.rawValue)
            context.allocate_cbk = nil
            context.free_cbk = nil
            context.flags = 0
            return argon2_ctx(&context, Argon2_id)
        }
        guard result == ARGON2_OK.rawValue else {
            throw HiddenSpaceError.kdfFailed(result)
        }
        return output
    }
}
