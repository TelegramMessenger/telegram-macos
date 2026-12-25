import ClientNative
import Foundation

struct PasscodeHash: Codable, Equatable {
    static let standard = PasscodeHash(kind: "argon2id", memory: 65_536, passes: 8, lanes: 1)

    let kind: String
    let memory: UInt32
    let passes: UInt32
    let lanes: UInt32

    var isAllowed: Bool {
        return self.kind == Self.standard.kind && (8 ... 262_144).contains(self.memory) && (1 ... 64).contains(self.passes) && (1 ... 16).contains(self.lanes) && self.memory >= 8 * self.lanes
    }

    func key(password: Data, salt: Data) throws -> Data {
        guard self.isAllowed, salt.count == 16 else {
            throw PasscodeError.corrupted
        }
        var bytes = [UInt8](password)
        var result = [UInt8](repeating: 0, count: 32)
        defer {
            pc_wipe(&bytes, bytes.count)
            pc_wipe(&result, result.count)
        }
        guard pc_argon2id(bytes, bytes.count, [UInt8](salt), salt.count, self.memory, self.passes, self.lanes, &result, result.count) else {
            throw PasscodeError.unavailable
        }
        return Data(result)
    }
}
