import ContentDigest
import Foundation
@testable import WalletBackupEnvelopes
import XCTest

final class WalletBackupEnvelopesTests: XCTestCase {
    private static let recordedSeed = "a9db8e6c03297521c487a1c016684494f5e0f1bb9dfb1d233f05a9ab2e623b9a"
    private static let recorded = [
        "6b0fc70c18a077a63382596bd03531e8ee7c0b46ee37c63abfcbe4f8daf6febcde3c7ab615bbaf95eda4931ddbcaf477a8c8543536701d053ca765e33a32337fe7bb32fa26f71268"
            + "86e722cc05b0229ac0dc669255f247418995c3b0a8ad05718529b94fc1085ae7df02a91f33dd857e9551be65711524ec99a3192570d34aeaa0694faa9c544fb3e63b05be0c799fa7"
            + "0155d7a79939a8a0654a1e3627b73fd9acdfa5b218f108f1190158345acb124c9abba100542349bcdfc18146b1aca7beed34ad095a7ab8b1428e673b1e8eabd977b505427681a357"
            + "f2e896ea00c5f44e2034f8043e4af7f3881c60415096a857efe49058a553e43fe84825151740056ffa06370f8dfc678dd57b9e34a8e4b1f9e201a41410d885b57ffbe64e1640e748",
        "80759e58b93f3b625362aa56dc67ad8e273f03d406ac728c006ae314631b08463f42617036305f37b396b484f9fb70b1186578dd15b97afa77e582d01ecf9e9b5faef15fb4d23bf9"
            + "17719d261bbdbc9a1b2ce5974d7229ad79f015c9f0cf217d97e9c4ee0468c2b886fef62ded553cb7594224c29d87f2891a2ef63cb557571737255fec3e14a8b5cae67f2d7bc74ed2"
            + "60137e3f3c9e9ba7341194b4b779015f6b6afee9055330ae3420d5483080982834ab394b19bf7ae5a93d4a689dd64cd623f79c75de680dcea02b26e37ae993a6d969f1eea2274c08"
            + "94b71cf738306fc1bf874b807787d3eba60e4a6854d41d8ce0b57dd25e1c9c0308a73d9e88e9b2c07b6459bcc0868fed2e214c97f490d246affd6bcba684bfbf3dce7c5b9f289089",
        "ea949b650314370178deb6d7e4439c9b2c4b8fe855114df43e76d109f0485804d481640a65deef0d38198519a2adeed0a9c45808acdf4c08ca2199543726cb23057e51e6327efa73"
            + "11ebb274ce4439b52b67b6078e02020cfffb76966e167a1169e613881d477a6fcbc7f644c56d6c1bd7337af615b24ff632f818296be7a8a6e0330b80264fd1abd3ea524621d810fa"
            + "9a91204208740ab3d38045ee8ec0d6545856a84c56c603d080668710fd611f5b5d254404bbb76d26789a2cd88abb1832380e254e90ce89a82ede7f642c02c2905fa537fc5ad0ed77"
            + "5c022f64c16eaabbe1927db64eb0334e18f5e98de6120f0dfce19f70e3689a8375424f5ec0e9d174ef5eb682dacfc7b0cb0e7cb41e849dc704f82837c9536c60c9c3398ee643da3b",
    ]
    private static let recordedText = padded("synthetic test text for a wallet backup, not a phrase")

    private let keyPair = WalletBackupCryptoKeyPair.generateKeyPair()!
    private let secret = padded("another synthetic text")

    func testReadsEnvelopesRecordedFromTheLibrary() throws {
        let key = try XCTUnwrap(Ed25519.SigningKey(rawRepresentation: data(Self.recordedSeed)))
        let keyPair = WalletBackupCryptoKeyPair(key: key), envelopes = Self.recorded.map(data)
        XCTAssertEqual(SHA256Digest.hexadecimal([UInt8](keyPair.publicKey)), "138824f7c4c1187682abf585fb3daa291ec36622f19ab7985b208b029e43d5c7")
        XCTAssertEqual(keyPair.decryptAndCombineBackupEnvelopes(envelopes), Self.recordedText)
        XCTAssertEqual(keyPair.decryptAndCombineBackupEnvelopes(wrapped(envelopes)), Self.recordedText)
        XCTAssertEqual(keyPair.decryptAndCombineBackupEnvelopes(wrapped(envelopes).reversed()), Self.recordedText)
    }

    func testKeysAndSecretsAreNotPrinted() throws {
        XCTAssertEqual("\(keyPair)", "WalletBackupEnvelopes.WalletBackupCryptoKeyPair")
        XCTAssertThrowsError(try keyPair.decryptAndCombineEnvelopes([])) { XCTAssertEqual("\($0)", "invalidInput") }
    }

    func testOnlyTheHoldersReadTheSecret() throws {
        let others = [Ed25519.SigningKey(), Ed25519.SigningKey()].map(WalletBackupCryptoKeyPair.init)
        let envelopes = try encrypted()
        XCTAssertEqual(envelopes.map(\.count), [288, 288, 288])
        XCTAssertEqual(Set(envelopes.map { $0.prefix(32) }).count, 3)
        XCTAssertEqual(try keyPair.decryptAndCombineEnvelopes(envelopes), secret)
        XCTAssertNotEqual(envelopes, try encrypted())
        assertRefused(envelopes, .decryption, by: others[0])
        let mixed = try WalletBackupCrypto.encryptSecret(secret, holderPublicKeys: [keyPair.publicKey, others[0].publicKey, others[1].publicKey])
        assertRefused(mixed, .decryption)
    }

    func testEveryShareIsNeeded() throws {
        let first = try encrypted(), second = try encrypted()
        XCTAssertNotEqual(try keyPair.decryptAndCombineEnvelopes([first[0], first[1], second[2]]), secret)
        XCTAssertNotEqual(try keyPair.decryptAndCombineEnvelopes([first[0], first[0], first[1]]), secret)
        for count in [0, 1, 2] { assertRefused(Array(first.prefix(count)), .invalidInput) }
        assertRefused(first + [second[0]], .invalidInput)
    }

    func testEveryChangedBitOfAMessageIsRefused() {
        let cipher = MessageCipher(sharedSecret: [UInt8](0..<32)), message = [UInt8](0..<44)
        let sealed = cipher.encrypt(message)
        XCTAssertEqual(sealed.count, 80)
        XCTAssertEqual(cipher.decrypt(sealed), message)
        for bit in 0..<sealed.count * 8 {
            var changed = sealed
            changed[bit / 8] ^= 1 << UInt8(bit % 8)
            XCTAssertNil(cipher.decrypt(changed), "bit \(bit)")
        }
        for count in 0..<sealed.count { XCTAssertNil(cipher.decrypt(Array(sealed.prefix(count))), "\(count) bytes") }
    }

    func testMessagesOfEveryLengthAreFilledToWholeBlocks() {
        let cipher = MessageCipher(sharedSecret: [])
        for count in 0..<33 {
            let message = [UInt8](repeating: 7, count: count), sealed = cipher.encrypt(message)
            XCTAssertEqual(sealed.count, 16 + (count + 31) / 16 * 16)
            XCTAssertEqual(cipher.decrypt(sealed), message)
        }
    }

    func testPrefixLengthsOutsideTheMessageAreRefused() {
        let shared = [UInt8](0..<32)
        let secret = HMACSHA512.authenticate(shared, key: [UInt8]("tde2e_shared_secret".utf8))
        let keys = HMACSHA512.authenticate([UInt8]("tde2e_encrypt_data".utf8), key: Array(secret[..<32]))
        let lengths: [(first: UInt8, message: Int?)] = [(0, nil), (15, nil), (16, 16), (31, 1), (32, 0), (33, nil), (255, nil)]
        for (first, message) in lengths {
            let padded = [first] + [UInt8](repeating: 7, count: 31)
            let identifier = Array(SHA256MAC(key: Array(keys[32...])).authenticate(padded + [0, 0, 0, 0]).prefix(16))
            let chain = HMACSHA512.authenticate(identifier, key: Array(keys[..<32]))
            let sealed = AES256BlockChain(key: Array(chain[..<32])).encrypt(padded, vector: Array(chain[32..<48]))
            XCTAssertEqual(MessageCipher(sharedSecret: shared).decrypt(identifier + sealed), message.map { [UInt8](repeating: 7, count: $0) }, "\(first)")
        }
    }

    func testChangedEnvelopesAreRefused() throws {
        let envelopes = try encrypted()
        for place in [0, 15, 30, 32, 47, 48, 287] {
            var changed = envelopes
            changed[place % 3][place] ^= 4
            assertRefused(changed, .decryption)
        }
        for count in [0, 31, 32, 33, 47, 287] {
            assertRefused([envelopes[0], envelopes[1].prefix(count), envelopes[2]], .invalidInput)
        }
        assertRefused([envelopes[0], envelopes[1].prefix(272), envelopes[2]], .decryption)
        assertRefused([envelopes[0], Data(repeating: 0, count: 32) + envelopes[1].dropFirst(32), envelopes[2]], .keyAgreement)
    }

    func testWrappersFormOneSet() throws {
        let envelopes = try encrypted(), whole = wrapped(envelopes)
        for order in [[0, 1, 2], [2, 0, 1], [1, 2, 0]] {
            XCTAssertEqual(try keyPair.decryptAndCombineEnvelopes(order.map { whole[$0] }), secret)
        }
        let others = [
            wrapped(envelopes[2], index: 1), wrapped(envelopes[2], index: 3), wrapped(envelopes[2], index: .max),
            wrapped(envelopes[2], index: 2, count: 2), wrapped(envelopes[2], index: 2, count: 4),
            wrapped(envelopes[2], index: 2, set: 8), envelopes[2],
        ]
        for other in others { assertRefused([whole[0], whole[1], other], .invalidInput) }
    }

    func testWrappersHaveExactLengths() throws {
        let envelopes = try encrypted(), whole = wrapped(envelopes)
        for count in 0..<whole[0].count { assertRefused([whole[0].prefix(count), whole[1], whole[2]], .invalidInput) }
        assertRefused([whole[0] + [0, 0, 0, 0], whole[1], whole[2]], .invalidInput)
        let header = Data(whole[0].prefix(16))
        let framings: [[UInt8]] = [
            [0, 0, 0, 0], [255] + [UInt8](repeating: 0, count: 47), [254], [254, 48, 0], [254, 48, 0, 0] + [UInt8](repeating: 0, count: 48),
            [254, 255, 255, 255] + [UInt8](repeating: 0, count: 300), [48] + [UInt8](repeating: 0, count: 47),
            [48] + [UInt8](repeating: 0, count: 48) + [0, 0, 1], [48] + [UInt8](repeating: 0, count: 48) + [0, 0],
        ]
        for framing in framings { assertRefused([header + framing, whole[1], whole[2]], .invalidInput) }
        assertRefused([header + [48] + [UInt8](repeating: 0, count: 48) + [0, 0, 0], whole[1], whole[2]], .keyAgreement)
    }

    func testPayloadsNeedTheirPrefixAndLength() throws {
        let prefix: [UInt8] = [0x08, 0xdd, 0x90, 0x8b, 0xd7], shares = [[UInt8]](repeating: [UInt8](repeating: 0x5a, count: 220), count: 2)
        let interim = try shares.map(seal) + [seal(prefix + [UInt8](secret))]
        XCTAssertEqual(try keyPair.decryptAndCombineEnvelopes(interim), secret)
        for index in prefix.indices {
            var wrong = prefix
            wrong[index] ^= 1
            assertRefused(try shares.map(seal) + [seal(wrong + [UInt8](secret))], .invalidPayload)
        }
        for count in [0, 5, 215, 219, 221, 236] {
            assertRefused(try shares.map(seal) + [seal([UInt8](repeating: 0, count: count))], .invalidPayload)
        }
    }

    func testOnlyWholeInputIsEncrypted() {
        let holder = keyPair.publicKey, holders = [holder, holder, holder]
        for count in [0, 214, 216] { XCTAssertNil(WalletBackupCrypto.encryptSecretForBackup(Data(count: count), holderPublicKeys: holders)) }
        for count in [0, 2, 4] { XCTAssertNil(WalletBackupCrypto.encryptSecretForBackup(secret, holderPublicKeys: Array(repeating: holder, count: count))) }
        for other in [Data(), holder.dropLast(), holder + [0], Data(count: 32)] {
            XCTAssertNil(WalletBackupCrypto.encryptSecretForBackup(secret, holderPublicKeys: [holder, holder, other]))
        }
        XCTAssertEqual(WalletBackupCrypto.encryptSecretForBackup(secret, holderPublicKeys: holders)?.count, 3)
    }

    private func encrypted() throws -> [Data] {
        try WalletBackupCrypto.encryptSecret(secret, holderPublicKeys: [keyPair.publicKey, keyPair.publicKey, keyPair.publicKey])
    }

    private func seal(_ payload: [UInt8]) throws -> Data {
        try XCTUnwrap(WalletBackupEnvelope.seal(payload, for: keyPair.publicKey))
    }

    private func assertRefused(_ envelopes: [Data], _ reason: WalletBackupCryptoError, by other: WalletBackupCryptoKeyPair? = nil,
                               line: UInt = #line) {
        XCTAssertThrowsError(try (other ?? keyPair).decryptAndCombineEnvelopes(envelopes), line: line) {
            XCTAssertEqual($0 as? WalletBackupCryptoError, reason, line: line)
        }
    }

    private func wrapped(_ envelopes: [Data]) -> [Data] {
        envelopes.enumerated().map { wrapped($1, index: UInt32($0)) }
    }

    private func wrapped(_ envelope: Data, index: UInt32, count: UInt32 = 3, set: UInt32 = 7) -> Data {
        let words = [0x1ea87158, index, count, set, UInt32(envelope.count) << 8 | 254]
        return Data(words.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } }) + envelope
    }

    private static func padded(_ text: String) -> Data {
        Data(text.utf8) + Data(repeating: 0x20, count: 215 - text.utf8.count)
    }

    private func data(_ hexadecimal: String) -> Data {
        let digits = hexadecimal.compactMap(\.hexDigitValue)
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) })
    }
}
