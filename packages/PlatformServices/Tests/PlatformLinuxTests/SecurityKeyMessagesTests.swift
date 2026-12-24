@testable import ContentDigest
@testable import PlatformLinux
import XCTest

final class SecurityKeyMessagesTests: XCTestCase {
    private func bytes(_ text: String) -> [UInt8] {
        let digits = text.compactMap(\.hexDigitValue)
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) }
    }

    func testReadsAndWritesTheExamplesOfTheCBORSpecification() {
        let examples: [(String, CBORValue)] = [
            ("00", 0), ("01", 1), ("0a", 10), ("17", 23), ("1818", 24), ("1819", 25), ("1864", 100), ("1903e8", 1000), ("1a000f4240", 1_000_000),
            ("1b000000e8d4a51000", 1_000_000_000_000), ("1bffffffffffffffff", .unsigned(.max)), ("3bffffffffffffffff", .negative(.max)), ("20", -1), ("29", -10), ("3863", -100), ("3903e7", -1000),
            ("f4", false), ("f5", true), ("f6", .null), ("40", .bytes([])), ("4401020304", .bytes([1, 2, 3, 4])), ("60", ""), ("6161", "a"), ("6449455446", "IETF"),
            ("62225c", "\"\\"), ("62c3bc", "\u{fc}"), ("63e6b0b4", "\u{6c34}"), ("64f0908591", "\u{10151}"), ("80", .list([])), ("83010203", .list([1, 2, 3])),
            ("8301820203820405", .list([1, .list([2, 3]), .list([4, 5])])),
            ("98190102030405060708090a0b0c0d0e0f101112131415161718181819", .list((1 ... 25).map { .unsigned($0) })),
            ("a0", [:]), ("a201020304", [1: 2, 3: 4]), ("a26161016162820203", ["a": 1, "b": .list([2, 3])]), ("826161a161626163", .list(["a", ["b": "c"]])),
            ("a56161614161626142616361436164614461656145", ["a": "A", "b": "B", "c": "C", "d": "D", "e": "E"]),
        ]
        for (text, value) in examples {
            XCTAssertEqual(CBORValue(encoded: bytes(text)), value, text)
            XCTAssertEqual(value.encoded, bytes(text), text)
        }
    }

    func testRefusesCBORThatIsNotCanonical() {
        for text in ["", "18", "1800", "1817", "190017", "1900ff", "1a0000ffff", "1b00000000ffffffff", "1c", "1f", "3817", "5800", "41", "4201", "62c3", "81", "8201", "9a00000001", "9bffffffffffffffff01",
                     "a1", "a101", "a2010101", "a201010102", "a202010101", "a261620161610 1", "a26161010101", "a1400 1", "a18001", "a1a001", "a1f401", "a1f601", "bb7fffffffffffffff0101", "0000", "f7", "f0", "f8ff", "f90000",
                     "fa47c35000", "fb3ff199999999999a", "c000", "d81800", "5f42010243030405ff", "9fff", "bf6161 01ff", "ff", "a262c328016162 01", "a262c3280162f02802"] {
            XCTAssertNil(CBORValue(encoded: bytes(text)), text)
        }
        XCTAssertNotNil(CBORValue(encoded: bytes("8181818100")))
        XCTAssertNil(CBORValue(encoded: bytes("818181818100")))
        XCTAssertNil(CBORValue(encoded: [UInt8](repeating: 0x81, count: 7608)))
        XCTAssertNil(CBORValue(encoded: [UInt8](repeating: 0xa1, count: 7608)))
        XCTAssertEqual(CBORValue(encoded: bytes("62c328"))?.string, "\u{fffd}(")
    }

    func testDerivesTheKeysOfBothPINProtocols() throws {
        let own = try XCTUnwrap(P256KeyAgreement(scalar: bytes("7452e599fee739d8a653f6a507343d12d382249108a651402520b72f24fe7684")))
        let peer: CBORValue = [1: 2, 3: -25, -1: 1, -2: .bytes(bytes("0501d5bc78da9252560a26cb08fcc60cbe0b6d3b8e1d1fcee514fac0af675168")), -3: .bytes(bytes("d551b3ed46f665731f95b4532939c25d91db7eb844bd96d4abd4083785f8df47"))]
        let first = try XCTUnwrap(SecurityKeyCipher(version: 1, keyAgreement: peer, own: own)), pinHash = Array(SHA256Digest.hash([UInt8]("1234".utf8)).prefix(16)), hash = SHA256Digest.hash([UInt8]("client data".utf8))
        XCTAssertEqual(first.platformKey.encoded, bytes("a5010203381820012158 2044d78d7989b97e62ea993496c9ef6e8fd58b8b00715f9a89153ddd9c4657e47f225820ec802ee7d22bd4e100f12e48537eb4e7e96ed3a47a0a3bd5f5eeab65001664f9"))
        XCTAssertEqual(first.encrypt(pinHash), bytes("afe8327ce416da8ee3d057589c2ce1a9"))
        let token = try XCTUnwrap(first.token(.bytes(bytes("7a9f98e31b77be90f9c64d12e9635040"))))
        XCTAssertEqual(token.secret.bytes, bytes("aff12c6dcfbf9df52f7a09211e8865cd"))
        XCTAssertEqual(token.authenticate(hash), bytes("c810504aef1b788809704eb250e306ac"))
        let second = try XCTUnwrap(SecurityKeyCipher(version: 2, keyAgreement: peer, own: own))
        let encrypted = bytes("000102030405060708090a0b0c0d0e0f09870d15a35707bcc287efb5be976011")
        XCTAssertEqual(second.token(.bytes(encrypted))?.secret.bytes, pinHash)
        XCTAssertEqual(second.token(.bytes(second.encrypt(pinHash)))?.secret.bytes, pinHash)
        XCTAssertNotEqual(second.encrypt(pinHash), second.encrypt(pinHash))
        let other = try XCTUnwrap(second.token(.bytes(bytes("000102030405060708090a0b0c0d0e0fcb0b6231c125b55416f2c79373b61ac1d590f9bfddf1078fe0e9a3271623d3bf"))))
        XCTAssertEqual(other.secret.bytes, Array(32 ..< 64))
        XCTAssertEqual(other.authenticate(hash), bytes("073413728f7801a8ce784753dc646aa4c1cbae3284c2fa3fa21db998a53a8955"))
        for count in [0, 8, 15, 17, 24, 48, 64] {
            XCTAssertNil(first.token(.bytes([UInt8](repeating: 1, count: count))))
            XCTAssertNil(second.token(.bytes([UInt8](repeating: 1, count: count == 48 ? 47 : count))))
        }
    }

    func testRefusesAKeyAgreementKeyThatIsNotOnTheCurve() {
        let good = P256KeyAgreement.ephemeral()
        func cipher(_ changes: (inout [CBORValue: CBORValue]) -> Void) -> SecurityKeyCipher? {
            var key: [CBORValue: CBORValue] = [1: 2, 3: -25, -1: 1, -2: .bytes(good.x), -3: .bytes(good.y)]
            changes(&key)
            return SecurityKeyCipher(version: 2, keyAgreement: .map(key))
        }
        XCTAssertNotNil(cipher { _ in })
        XCTAssertNil(cipher { $0[-3] = .bytes(good.x) })
        XCTAssertNil(cipher { $0[-2] = .bytes([0] + good.x) })
        XCTAssertNil(cipher { $0[-2] = nil })
        XCTAssertNil(cipher { $0[-1] = 2 })
        XCTAssertNil(cipher { $0[1] = 1 })
        XCTAssertNil(SecurityKeyCipher(version: 2, keyAgreement: nil))
    }

    func testReadsWhatAKeyCanDo() throws {
        let info = try XCTUnwrap(SecurityKeyInfo([1: .list(["U2F_V2", "FIDO_2_1"]), 2: .list(["credProtect"]), 4: ["rk": true, "clientPin": false], 6: .list([3, 2, 1]), 13: 6]))
        XCTAssertEqual(info.versions, ["U2F_V2", "FIDO_2_1"])
        XCTAssertEqual(info.options, ["rk": true, "clientPin": false])
        XCTAssertEqual(info.pinProtocol, 2)
        XCTAssertEqual(info.minimumPIN, 6)
        let plain = try XCTUnwrap(SecurityKeyInfo([1: .list(["FIDO_2_0"]), 4: ["rk": true], 13: .unsigned(.max)]))
        XCTAssertEqual(plain.pinProtocol, 1)
        XCTAssertEqual(plain.minimumPIN, 63)
        XCTAssertNil(SecurityKeyInfo([1: .list(["U2F_V2"]), 4: ["rk": true]]))
        XCTAssertNil(SecurityKeyInfo([1: .list(["FIDO_2_0"]), 4: ["rk": false]]))
        XCTAssertNil(SecurityKeyInfo([1: .list(["FIDO_2_0"])]))
        XCTAssertNil(SecurityKeyInfo(0))
    }

    func testChecksAuthenticatorData() {
        let head = SHA256Digest.hash([UInt8]("telegram.org".utf8))
        func data(_ bytes: [UInt8]) -> SecurityKeyAuthenticatorData? { SecurityKeyAuthenticatorData(.bytes(bytes), relyingParty: "telegram.org") }
        XCTAssertNotNil(data(head + [1, 0, 0, 0, 0]))
        XCTAssertNil(data(head + [1, 0, 0, 0]))
        XCTAssertNil(data(head + [4, 0, 0, 0, 0]))
        XCTAssertNil(data([0] + head + [1, 0, 0, 0, 0]))
        XCTAssertNil(SecurityKeyAuthenticatorData(nil, relyingParty: "telegram.org"))
    }

    func testReadsTheNewCredentialOfARegistration() {
        let coordinate = CBORValue.bytes([UInt8](repeating: 5, count: 32)), protection: CBORValue = ["credProtect": 2]
        let publicKey: [CBORValue: CBORValue] = [1: 2, 3: -7, -1: 1, -2: coordinate, -3: coordinate]
        func identifier(flags: UInt8 = 0x41, length: [UInt8] = [0, 2], id: [UInt8] = [7, 8], key: CBORValue? = nil, rest: [UInt8] = []) -> [UInt8]? {
            var data = SHA256Digest.hash([UInt8]("telegram.org".utf8))
            data += [flags, 0, 0, 0, 0]
            data += [UInt8](repeating: 9, count: 16)
            data += length + id
            data += (key ?? .map(publicKey)).encoded
            return SecurityKeyAuthenticatorData(.bytes(data + rest), relyingParty: "telegram.org")?.newCredentialID
        }
        let long = [UInt8](repeating: 7, count: 1023)
        XCTAssertEqual(identifier(), [7, 8])
        XCTAssertEqual(identifier(length: [3, 255], id: long), long)
        XCTAssertNil(identifier(length: [4, 0], id: long + [7]))
        XCTAssertEqual(identifier(flags: 0xc1, rest: protection.encoded), [7, 8])
        XCTAssertNil(identifier(flags: 0xc1))
        XCTAssertNil(identifier(rest: protection.encoded))
        XCTAssertNil(identifier(flags: 1))
        for length: [UInt8] in [[0, 0], [0, 1], [0, 3], [1, 2], [255, 255]] { XCTAssertNil(identifier(length: length)) }
        XCTAssertNil(identifier(key: 1))
        for (field, value) in [(1, 3), (3, -8), (-1, 2), (-2, nil), (-3, .bytes([5])), (-3, nil)] as [(CBORValue, CBORValue?)] {
            var damaged = publicKey
            damaged[field] = value
            XCTAssertNil(identifier(key: .map(damaged)))
        }
    }

    func testAcceptsOnlyDERSignatures() {
        func isAccepted(_ text: String) -> Bool { SecurityKeySignature(.bytes(bytes(text))) != nil }
        let large = String(repeating: "ff", count: 32)
        for text in ["3006020101020101", "3006020101 02017f", "30070201010202 0080", "3046022100\(large)022100\(large)"] { XCTAssertTrue(isAccepted(text), text) }
        for text in ["", "30", "3000", "3003020101", "3006020101 020100", "3006020101 020180", "300702010102020001", "3006020101030101", "3106020101020101", "3005020101020101", "3007020101020101", "300602010102010100", "300702010102010100",
                     "3006020001020101", "300602ff01020101", "3047022200\(large)ff022100\(large)", "3046022101\(large)022100\(large)", "3080020101020101", "308106020101020101", large + large] {
            XCTAssertFalse(isAccepted(text), text)
        }
        XCTAssertNil(SecurityKeySignature(nil))
        XCTAssertNil(SecurityKeySignature("0"))
    }

    func testAnswersAndTokensDontDescribeTheirSecrets() {
        let secret = WipedBytes([241, 242]), dialog = SecurityKeyReply.accepted(secret), token = SecurityKeyToken(version: 2, secret: secret)
        for value in [dialog, token, SecurityKeyFailure.status(0x31)] as [Any] {
            var text = "\(value) \(String(reflecting: value)) "
            dump(value, to: &text)
            XCTAssertFalse(text.contains("241"), text)
        }
    }
}
