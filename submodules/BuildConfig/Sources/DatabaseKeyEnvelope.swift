#if canImport(CommonCrypto)
import CommonCrypto
#endif
import ContentDigest
import Foundation

struct DatabaseKeyEnvelope {
    static let keyLength = 32
    static let plainLength = 48
    static let rotatingPlainLength = 96
    static let defaultRounds: UInt32 = 600_000

    private static let maximumRounds: UInt32 = 3_000_000
    private static let passcodeMagic = [UInt8]("TGKEY002".utf8)
    private static let deviceBoundMagic = [UInt8]("TGKEY003".utf8)
    private static let passcodeLength = 141
    private static let deviceBoundLengths = [145, 193]
    private static let macLength = 32
    private static let blockLength = 16
    private static let checkLength = 4
    private static let flagsOffset = 12

    struct Flags: OptionSet {
        let rawValue: UInt8
        static let protected = Flags(rawValue: 1)
        static let rotationRequested = Flags(rawValue: 2)
    }

    let bytes: [UInt8]
    let isDeviceBound: Bool
    let flags: Flags
    let rounds: UInt32

    init?(_ bytes: [UInt8]?) {
        guard let bytes, bytes.count >= Self.passcodeLength else { return nil }
        let flags = Flags(rawValue: bytes[Self.flagsOffset])
        let rounds = bytes[8 ..< 12].reduce(0) { $0 << 8 | UInt32($1) }
        if bytes.count == Self.passcodeLength, bytes.starts(with: Self.passcodeMagic), flags.isSubset(of: .protected) {
            isDeviceBound = false
        } else if Self.deviceBoundLengths.contains(bytes.count), bytes.starts(with: Self.deviceBoundMagic), flags.isSubset(of: [.protected, .rotationRequested]),
                  flags.contains(.protected) ? Self.accepts(rounds) : rounds == 0 {
            isDeviceBound = true
        } else {
            return nil
        }
        self.bytes = bytes
        self.flags = flags
        self.rounds = rounds
    }

    var isProtected: Bool { flags.contains(.protected) }
    var isRotationRequested: Bool { flags.contains(.rotationRequested) }
    var salt: [UInt8] { Array(bytes[headerLength - 32 ..< headerLength - 16]) }
    var deviceKeyCheck: [UInt8]? { isDeviceBound ? Array(bytes[13 ..< 13 + Self.checkLength]) : nil }

    private var headerLength: Int { isDeviceBound ? 49 : 45 }

    func matches(deviceKey: [UInt8]) -> Bool {
        deviceKeyCheck == Self.check(deviceKey: deviceKey)
    }

    func passcodeKey(_ passcode: String) -> [UInt8]? {
        guard isProtected || !isDeviceBound else { return nil }
        return Self.derivedKey(passcode, salt: salt, rounds: rounds)
    }

    func open(_ key: [UInt8]?) -> [UInt8]? {
        guard let key, key.count == Self.keyLength else { return nil }
        let end = bytes.count - Self.macLength
        let expected = Self.mac(Array(bytes[..<end]), key: key)
        var difference: UInt8 = 0
        for index in expected.indices {
            difference |= expected[index] ^ bytes[end + index]
        }
        guard difference == 0 else { return nil }
        let vector = Array(bytes[headerLength - Self.blockLength ..< headerLength])
        guard var plain = Self.cipher(key).decryptChain(Array(bytes[headerLength ..< end]), vector: vector),
              plain.suffix(Self.blockLength).allSatisfy({ $0 == UInt8(Self.blockLength) }) else { return nil }
        plain.removeLast(Self.blockLength)
        return plain
    }

    static func seal(_ plain: [UInt8], protected: Bool, salt: [UInt8], key: [UInt8]) -> DatabaseKeyEnvelope? {
        guard plain.count == plainLength else { return nil }
        let head = passcodeMagic + bigEndian(defaultRounds) + [protected ? Flags.protected.rawValue : 0] + salt
        return seal(plain, head: head, key: key)
    }

    static func sealDeviceBound(_ plain: [UInt8], flags: Flags, rounds: UInt32, deviceKeyCheck: [UInt8], salt: [UInt8], key: [UInt8]) -> DatabaseKeyEnvelope? {
        guard plain.count == plainLength || plain.count == rotatingPlainLength, deviceKeyCheck.count == checkLength, salt.count == 16, key.count == keyLength else { return nil }
        let head = deviceBoundMagic + bigEndian(rounds) + [flags.rawValue] + deviceKeyCheck + salt
        guard let envelope = seal(plain, head: head, key: key), envelope.isDeviceBound else { return nil }
        return envelope
    }

    private static func seal(_ plain: [UInt8], head: [UInt8], key: [UInt8]) -> DatabaseKeyEnvelope? {
        let vector = DatabaseKeyCrypto.random(blockLength)
        let padded = plain + [UInt8](repeating: UInt8(blockLength), count: blockLength)
        guard let ciphertext = cipher(key).encryptChain(padded, vector: vector) else { return nil }
        let body = head + vector + ciphertext
        guard let envelope = DatabaseKeyEnvelope(body + mac(body, key: key)), envelope.open(key) == plain else { return nil }
        return envelope
    }

    static func derivedKey(_ passcode: String, salt: [UInt8], rounds: UInt32) -> [UInt8]? {
        guard accepts(rounds), salt.count == 16 else { return nil }
        return DatabaseKeyCrypto.derivedKey(passcode, salt: salt, rounds: rounds)
    }

    static func deviceBoundKey(_ deviceKey: [UInt8], passcodeKey: [UInt8]?) -> [UInt8]? {
        guard deviceKey.count == keyLength, passcodeKey == nil || passcodeKey?.count == keyLength else { return nil }
        return HMACDigest.authenticate([UInt8]("telegram.database.kek.v3".utf8) + (passcodeKey ?? []), key: deviceKey)
    }

    static func check(deviceKey: [UInt8]) -> [UInt8] {
        Array(DatabaseKeyCrypto.authenticate("telegram.database.device-key-check.v3", key: deviceKey).prefix(checkLength))
    }

    private static func accepts(_ rounds: UInt32) -> Bool {
        rounds >= defaultRounds && rounds <= maximumRounds
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }
    }

    private static func cipher(_ key: [UInt8]) -> AES256 {
        AES256(key: DatabaseKeyCrypto.authenticate("telegram.database.encryption.v2", key: key))
    }

    private static func mac(_ body: [UInt8], key: [UInt8]) -> [UInt8] {
        HMACDigest.authenticate(body, key: DatabaseKeyCrypto.authenticate("telegram.database.authentication.v2", key: key))
    }
}

enum DatabaseKeyCrypto {
    static let legacyLength = 64
    private(set) static var derivations: UInt = 0

    static func derivedKey(_ passcode: String, salt: [UInt8], rounds: UInt32) -> [UInt8] {
        derivations += 1
        let password = [UInt8](passcode.utf8)
        #if canImport(CommonCrypto)
        var derived = [UInt8](repeating: 0, count: DatabaseKeyEnvelope.keyLength)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password.map(Int8.init(bitPattern:)), password.count, salt, salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &derived, derived.count)
        precondition(status == Int32(kCCSuccess))
        return derived
        #else
        return HMACDigest.derivedKey(password: password, salt: salt, iterations: Int(rounds))
        #endif
    }

    static func authenticate(_ label: String, key: [UInt8]) -> [UInt8] {
        HMACDigest.authenticate([UInt8](label.utf8), key: key)
    }

    static func random(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }

    static func identifier(_ bytes: [UInt8]) -> String {
        SHA256Digest.hexadecimal(SHA256Digest.hash(bytes))
    }

    static func legacyDigest(_ passcode: String) -> [UInt8] {
        SHA512Digest.hash([UInt8](passcode.utf8))
    }

    static func openLegacy(_ bytes: [UInt8]?, digest: [UInt8]?) -> [UInt8]? {
        guard let bytes, let digest, bytes.count == legacyLength, digest.count == 64,
              let plain = AES256(key: Array(digest[0 ..< 32])).decryptChain(bytes, vector: Array(digest[48 ..< 64])),
              plain[52...].reduce(0, |) == 0 else { return nil }
        let payload = Array(plain[..<48])
        let stored = plain[48 ..< 52].reversed().reduce(0) { $0 << 8 | UInt32($1) }
        return checksum(payload) == stored ? payload : nil
    }

    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        precondition(bytes.count % 4 == 0)
        func rotated(_ value: UInt32, _ count: UInt32) -> UInt32 { value << count | value >> (32 - count) }
        var hash = UInt32(bitPattern: -137_723_950)
        for start in stride(from: 0, to: bytes.count, by: 4) {
            let word = bytes[start ..< start + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) }
            hash ^= rotated(word &* 0xcc9e_2d51, 15) &* 0x1b87_3593
            hash = rotated(hash, 13) &* 5 &+ 0xe654_6b64
        }
        hash ^= UInt32(bytes.count)
        hash = (hash ^ hash >> 16) &* 0x85eb_ca6b
        hash = (hash ^ hash >> 13) &* 0xc2b2_ae35
        return hash ^ hash >> 16
    }
}
