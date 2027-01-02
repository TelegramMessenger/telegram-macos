import ContentDigest
#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import XCTest

final class Ed25519Tests: XCTestCase {
    private func data(_ hexadecimal: String) -> Data {
        let digits = Array(hexadecimal)
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! })
    }

    func testDataSlicesKeepTheirOwnIndices() {
        let parts = [
            "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a",
            "af82",
            "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
        ].map { (Data([1, 2, 3]) + data($0)).dropFirst(3) }
        XCTAssertTrue(Ed25519.isValidSignature(parts[0], for: parts[1], publicKey: parts[2]))
    }

    func testMalformedLengthsAreRefused() {
        let key = Ed25519.SigningKey(), message = Data("plugin".utf8), signature = key.signature(for: message)
        for malformed in [Data(), signature.prefix(63), signature + [0], signature + signature] {
            XCTAssertFalse(Ed25519.isValidSignature(malformed, for: message, publicKey: key.publicKey), "signature of \(malformed.count) bytes")
        }
        for malformed in [Data(), key.publicKey.prefix(31), key.publicKey + [0], key.publicKey + key.publicKey] {
            XCTAssertFalse(Ed25519.isValidSignature(signature, for: message, publicKey: malformed), "key of \(malformed.count) bytes")
        }
    }

    func testAMessageReadInPieces() throws {
        let key = Ed25519.SigningKey(), message = Data((0 ..< 5000).map { UInt8(truncatingIfNeeded: $0 &* 13) }), signature = key.signature(for: message)
        let verifier = try XCTUnwrap(Ed25519.Verifier(signature: signature, publicKey: key.publicKey))
        for start in stride(from: 0, to: 4900, by: 100) { verifier.update([UInt8](message[start ..< start + 100])) }
        XCTAssertFalse(verifier.isValid)
        verifier.update([UInt8](message[4900...]))
        XCTAssertTrue(verifier.isValid)
        verifier.update([0])
        XCTAssertFalse(verifier.isValid)
        XCTAssertNil(Ed25519.Verifier(signature: signature.dropLast(), publicKey: key.publicKey))
    }

    func testCreatedKeysDifferAndSurviveTheirRawForm() throws {
        let first = Ed25519.SigningKey(), second = Ed25519.SigningKey()
        XCTAssertNotEqual(first.rawRepresentation, second.rawRepresentation)
        XCTAssertEqual(first.rawRepresentation.count, Ed25519.SigningKey.byteCount)
        let message = Data("plugin".utf8), signature = first.signature(for: message)
        let restored = try XCTUnwrap(Ed25519.SigningKey(rawRepresentation: first.rawRepresentation))
        XCTAssertEqual(restored.publicKey, first.publicKey)
        XCTAssertEqual(restored.signature(for: message), signature)
        XCTAssertTrue(Ed25519.isValidSignature(signature, for: message, publicKey: first.publicKey))
        XCTAssertFalse(Ed25519.isValidSignature(signature, for: message, publicKey: second.publicKey))
    }

    func testSigningKeyRefusesOtherLengthsAndReadsSlices() throws {
        let raw = Data(1...32)
        for malformed in [Data(), raw.prefix(31), raw + [0], raw + raw] {
            XCTAssertNil(Ed25519.SigningKey(rawRepresentation: malformed), "\(malformed.count) bytes")
        }
        let message = Data("slice".utf8)
        let slice = try XCTUnwrap(Ed25519.SigningKey(rawRepresentation: (Data([9, 9]) + raw).dropFirst(2)))
        XCTAssertEqual(slice.rawRepresentation, raw)
        XCTAssertEqual(slice.signature(for: (Data([7]) + message).dropFirst()), Ed25519.SigningKey(rawRepresentation: raw)?.signature(for: message))
    }

    #if canImport(CryptoKit)
    func testKeysAndSignaturesAreInterchangeableWithCryptoKit() throws {
        guard #available(macOS 10.15, *) else { throw XCTSkip("CryptoKit needs macOS 10.15") }
        for length in 0..<200 {
            let ours = Ed25519.SigningKey(), message = Data((0..<length).map { _ in UInt8.random(in: 0...255) })
            let theirs = try Curve25519.Signing.PrivateKey(rawRepresentation: ours.rawRepresentation)
            XCTAssertEqual(theirs.publicKey.rawRepresentation, ours.publicKey)
            XCTAssertTrue(theirs.publicKey.isValidSignature(ours.signature(for: message), for: message))
            XCTAssertTrue(Ed25519.isValidSignature(try theirs.signature(for: message), for: message, publicKey: ours.publicKey))
        }
    }

    func testRandomSignaturesMatchCryptoKit() throws {
        guard #available(macOS 10.15, *) else { throw XCTSkip("CryptoKit needs macOS 10.15") }
        for round in 0..<200 {
            let signer = Curve25519.Signing.PrivateKey()
            var message = Data((0..<round).map { _ in UInt8.random(in: 0...255) })
            var signature = try signer.signature(for: message), key = signer.publicKey.rawRepresentation
            switch round % 4 {
            case 1: signature[Int.random(in: 0..<64)] ^= 1 << Int.random(in: 0..<8)
            case 2: key[Int.random(in: 0..<32)] ^= 1 << Int.random(in: 0..<8)
            case 3: message[Int.random(in: 0..<round)] ^= 1 << Int.random(in: 0..<8)
            default: break
            }
            let expected = try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(signature, for: message)
            XCTAssertEqual(Ed25519.isValidSignature(signature, for: message, publicKey: key), expected, "round \(round)")
            XCTAssertEqual(expected, round % 4 == 0, "round \(round)")
        }
    }
    #endif
}
