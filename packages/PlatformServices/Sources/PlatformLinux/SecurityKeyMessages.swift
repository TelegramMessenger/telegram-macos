import ContentDigest

enum SecurityKeyCommand: UInt8 {
    case makeCredential = 1, getAssertion = 2, getInfo = 4, clientPIN = 6, getNextAssertion = 8, selection = 11
}

struct SecurityKeyInfo {
    let versions: Set<String>
    let extensions: Set<String>
    let options: [String: Bool]
    let pinProtocol: UInt64
    let minimumPIN: Int

    init?(_ answer: CBORValue) {
        versions = Set((answer[1]?.values ?? []).compactMap(\.string))
        extensions = Set((answer[2]?.values ?? []).compactMap(\.string))
        guard case let .map(entries)? = answer[4] else { return nil }
        options = Dictionary(uniqueKeysWithValues: entries.compactMap { key, value in key.string.map { ($0, value.isTrue) } })
        pinProtocol = (answer[6]?.values ?? []).compactMap(\.number).first { $0 == 1 || $0 == 2 } ?? 1
        minimumPIN = Int(min(max(answer[13]?.number ?? 4, 4), 63))
        guard versions.contains(where: { $0.hasPrefix("FIDO_2_") }), options["rk"] == true else { return nil }
    }
}

struct SecurityKeyAuthenticatorData {
    let bytes: [UInt8]

    init?(_ value: CBORValue?, relyingParty: String) {
        guard let bytes = value?.data, bytes.count >= 37, bytes.starts(with: SHA256Digest.hash([UInt8](relyingParty.utf8))), bytes[32] & 1 != 0 else { return nil }
        self.bytes = bytes
    }

    var newCredentialID: [UInt8]? {
        guard bytes[32] & 0x40 != 0, bytes.count > 55 else { return nil }
        let end = 55 + Int(bytes[53]) << 8 + Int(bytes[54]), hasExtensions = bytes[32] & 0x80 != 0
        guard (56 ... 55 + 1023).contains(end), bytes.count > end, let key = CBORValue(encoded: [hasExtensions ? 0x82 : 0x81] + bytes[end...])?.values.first,
              key[1] == 2, key[3] == -7, key[-1] == 1, key[-2]?.data?.count == 32, key[-3]?.data?.count == 32 else { return nil }
        return Array(bytes[55 ..< end])
    }
}

struct SecurityKeySignature {
    let bytes: [UInt8]

    init?(_ value: CBORValue?) {
        guard let bytes = value?.data, bytes.count > 2, bytes[0] == 0x30, Int(bytes[1]) == bytes.count - 2 else { return nil }
        var rest = bytes[2...]
        for _ in 0 ..< 2 {
            guard rest.popFirst() == 2, let count = rest.popFirst(), count <= rest.count else { return nil }
            let number = rest.prefix(Int(count)), digits = number.drop { $0 == 0 }
            guard let first = digits.first, digits.count <= 32, number.count == digits.count + (first < 0x80 ? 0 : 1) else { return nil }
            rest = rest.dropFirst(Int(count))
        }
        guard rest.isEmpty else { return nil }
        self.bytes = bytes
    }
}

struct SecurityKeyCipher {
    let version: UInt64
    let platformKey: CBORValue
    private let secret: WipedBytes

    init?(version: UInt64, keyAgreement: CBORValue?, own: P256KeyAgreement = .ephemeral()) {
        guard let key = keyAgreement, key[1] == 2, key[-1] == 1, let x = key[-2]?.data, let y = key[-3]?.data, let shared = own.sharedSecret(x: x, y: y) else { return nil }
        self.version = version
        platformKey = [1: 2, 3: -25, -1: 1, -2: .bytes(own.x), -3: .bytes(own.y)]
        if version == 2 {
            let extracted = WipedBytes(SHA256MAC(key: [UInt8](repeating: 0, count: 32)).authenticate(shared.bytes))
            secret = WipedBytes(SHA256MAC(key: extracted.bytes).authenticate([UInt8]("CTAP2 AES key".utf8) + [1]))
        } else {
            secret = WipedBytes(hashOf: shared)
        }
    }

    func encrypt(_ bytes: [UInt8]) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        let vector: [UInt8] = (0 ..< AES256.blockLength).map { _ in version == 2 ? generator.next() : 0 }
        return (version == 2 ? vector : []) + AES256BlockChain(key: secret.bytes).encrypt(bytes, vector: vector)
    }

    func token(_ value: CBORValue?) -> SecurityKeyToken? {
        guard let bytes = value?.data else { return nil }
        let vectorLength = version == 2 ? AES256.blockLength : 0
        guard [16, 32].contains(bytes.count - vectorLength) else { return nil }
        let vector = version == 2 ? Array(bytes.prefix(vectorLength)) : [UInt8](repeating: 0, count: AES256.blockLength)
        return SecurityKeyToken(version: version, secret: WipedBytes(AES256BlockChain(key: secret.bytes).decrypt(Array(bytes.dropFirst(vectorLength)), vector: vector)))
    }
}

struct SecurityKeyToken {
    let version: UInt64
    let secret: WipedBytes

    func authenticate(_ message: [UInt8]) -> [UInt8] {
        Array(SHA256MAC(key: secret.bytes).authenticate(message).prefix(version == 2 ? 32 : 16))
    }
}
