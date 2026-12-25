import ContentDigest
#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import XCTest

final class Ed25519Tests: XCTestCase {
    private struct Vector {
        let name: String
        let key: String
        let commitment: String
        let response: String
        let message: String
    }

    private static let identity = "01" + String(repeating: "00", count: 31)
    private static let zero = String(repeating: "00", count: 32)
    private static let key = "834eb5791c40793948899007b493f32acf489d68374aa1f636910140560ac808"
    private static let commitment = "8eb032a68a956fa292bac387795b827946445def3d2c93c3e1b4669a404467d5"
    private static let response = "de803b4f716f0088ad26f917a8f154a20ab60f55e106549bd19265f06682ea0e"
    private static let smallKeyResponse = "f8d3511661a7a28447af620bf13b790a4a52dfb69fdd0b3c559917cca1b0970e"
    private static let mixedKey = "1f6ca7ca5db7cc82f0cea46572ac8d14db70b3da0dccda64fffc861704577b69"
    private static let mixedCommitment = "b8751ecf3df3e9c869a6c4161cfe10492588b7327d9b44988a1ff889a3ea8ba7"

    private static let published = [
        Vector(name: "RFC 8032 test 1", key: "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
               commitment: "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155",
               response: "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b", message: ""),
        Vector(name: "RFC 8032 test 2", key: "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
               commitment: "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da",
               response: "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00", message: "72"),
        Vector(name: "RFC 8032 test 3", key: "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
               commitment: "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac",
               response: "18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a", message: "af82"),
        Vector(name: "RFC 8032 test SHA(abc)", key: "ec172b93ad5e563bf4932c70e1245034c35467ef2efd4d64ebf819683467e2bf",
               commitment: "dc2a4459e7369633a52b1bf277839a00201009a3efbf3ecb69bea2186c26b589",
               response: "09351fc9ac90b3ecfdfbc7c66431e0303dca179c138ac17ad9bef1177331a704",
               message: "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"),
    ]

    private static let accepted = [
        Vector(name: "ordinary key", key: key, commitment: commitment, response: response, message: edge(0)),
        Vector(name: "identity key and commitment, zero response", key: identity, commitment: identity, response: zero, message: edge(0)),
        Vector(name: "key of order 8", key: "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a",
               commitment: mixedCommitment, response: smallKeyResponse, message: edge(1)),
        Vector(name: "key of order 2", key: "ec" + String(repeating: "ff", count: 30) + "7f",
               commitment: "5f4fcd59756a905d6d453c7886a47d86b9bba210c2d36c3c1e4b9965bfbb982a", response: smallKeyResponse, message: edge(3)),
        Vector(name: "mixed order key with a challenge that is 0 mod 8 only after reduction", key: mixedKey, commitment: commitment,
               response: "f7e024e3e16cc5f81f58a2f9915e427029776a1bfa623df3289c8d653930f40d", message: edge(5)),
        Vector(name: "mixed order key and commitment that cancel out", key: mixedKey, commitment: mixedCommitment,
               response: "6c3892a263e4f469368e2d0eb45c433245500e08853fcc24438f828d89e83904", message: edge(3)),
    ]

    private static let refused = [
        Vector(name: "response plus the group order", key: key, commitment: commitment,
               response: "cb5431ac8bd212e083c3f0ba86eb33b70ab60f55e106549bd19265f06682ea1e", message: edge(0)),
        Vector(name: "response plus seven group orders", key: key, commitment: commitment,
               response: "594cf4d9292581f08970be8cbec66d340bb60f55e106549bd19265f06682ea7e", message: edge(0)),
        Vector(name: "response equal to the group order", key: identity, commitment: identity,
               response: "edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010", message: edge(0)),
        Vector(name: "identity key with the sign bit", key: "01" + String(repeating: "00", count: 30) + "80",
               commitment: commitment, response: smallKeyResponse, message: edge(1)),
        Vector(name: "key of order 2 with the sign bit", key: "ec" + String(repeating: "ff", count: 31),
               commitment: "5f4fcd59756a905d6d453c7886a47d86b9bba210c2d36c3c1e4b9965bfbb982a", response: smallKeyResponse, message: edge(2)),
        Vector(name: "key with y equal to the field prime", key: "ed" + String(repeating: "ff", count: 30) + "7f",
               commitment: "6f79e84089e2240dd2564b1afd5a51161f608fc0ba5039b13dd31d571f9ed237", response: smallKeyResponse, message: edge(2)),
        Vector(name: "key with y one above the field prime", key: "ee" + String(repeating: "ff", count: 30) + "7f",
               commitment: commitment, response: smallKeyResponse, message: edge(1)),
        Vector(name: "commitment with y one above the field prime", key: identity,
               commitment: "ee" + String(repeating: "ff", count: 30) + "7f", response: zero, message: edge(1)),
        Vector(name: "identity commitment with the sign bit", key: identity,
               commitment: "01" + String(repeating: "00", count: 30) + "80", response: zero, message: edge(1)),
        Vector(name: "commitment of order 8 that only a cofactored check accepts", key: identity,
               commitment: "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a", response: zero, message: edge(1)),
        Vector(name: "mixed order key with a challenge that is 0 mod 8 only before reduction", key: mixedKey, commitment: commitment,
               response: "db95dec3fda514c9d42d5fb67d0dc311162e9e2635ba04313ddcccac34cc1003", message: edge(2)),
        Vector(name: "mixed order commitment", key: key, commitment: mixedCommitment,
               response: "988ef1d758da6356ee0dab6ec5be3c9986f201e73f841c1e4538d4360dcf1902", message: edge(3)),
        Vector(name: "key outside the curve", key: "02" + String(repeating: "00", count: 31),
               commitment: commitment, response: response, message: edge(0)),
        Vector(name: "commitment outside the curve", key: key,
               commitment: "02" + String(repeating: "00", count: 31), response: response, message: edge(0)),
    ]

    private static func edge(_ number: Int) -> String {
        SHA256Digest.hexadecimal(Array("edge \(number)".utf8))
    }

    private func data(_ hexadecimal: String) -> Data {
        let digits = Array(hexadecimal)
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! })
    }

    private func isValid(_ vector: Vector) -> Bool {
        Ed25519.isValidSignature(data(vector.commitment + vector.response), for: data(vector.message), publicKey: data(vector.key))
    }

    func testPublishedVectors() {
        for vector in Self.published {
            XCTAssertTrue(isValid(vector), vector.name)
        }
    }

    func testEdgeCases() {
        for vector in Self.accepted {
            XCTAssertTrue(isValid(vector), vector.name)
        }
        for vector in Self.refused {
            XCTAssertFalse(isValid(vector), vector.name)
        }
    }

    func testChangedAndMalformedInputs() {
        let vector = Self.published[2]
        let key = data(vector.key), message = data(vector.message), signature = data(vector.commitment + vector.response)
        for index in signature.indices {
            var changed = signature
            changed[index] ^= 1 << (index % 8)
            XCTAssertFalse(Ed25519.isValidSignature(changed, for: message, publicKey: key), "signature byte \(index)")
        }
        for index in key.indices {
            var changed = key
            changed[index] ^= 1 << (index % 8)
            XCTAssertFalse(Ed25519.isValidSignature(signature, for: message, publicKey: changed), "key byte \(index)")
        }
        XCTAssertFalse(Ed25519.isValidSignature(signature, for: message + [0], publicKey: key))
        for malformed in [Data(), signature.prefix(63), signature + [0], signature + signature] {
            XCTAssertFalse(Ed25519.isValidSignature(malformed, for: message, publicKey: key), "signature of \(malformed.count) bytes")
        }
        for malformed in [Data(), key.prefix(31), key + [0], key + key] {
            XCTAssertFalse(Ed25519.isValidSignature(signature, for: message, publicKey: malformed), "key of \(malformed.count) bytes")
        }
    }

    func testAMessageReadInPieces() throws {
        let key = Ed25519.SigningKey(), message = Data((0 ..< 5000).map { UInt8(truncatingIfNeeded: $0 &* 13) }), signature = key.signature(for: message)
        var verifier = try XCTUnwrap(Ed25519.Verifier(signature: signature, publicKey: key.publicKey))
        for start in stride(from: 0, to: 4900, by: 100) { verifier.update([UInt8](message[start ..< start + 100])) }
        XCTAssertFalse(verifier.isValid)
        verifier.update([UInt8](message[4900...]))
        XCTAssertTrue(verifier.isValid)
        verifier.update([0])
        XCTAssertFalse(verifier.isValid)
        XCTAssertNil(Ed25519.Verifier(signature: signature.dropLast(), publicKey: key.publicKey))
    }

    func testDataSlicesKeepTheirOwnIndices() {
        let vector = Self.published[2]
        let parts = [vector.commitment + vector.response, vector.message, vector.key].map { (Data([1, 2, 3]) + data($0)).dropFirst(3) }
        XCTAssertTrue(Ed25519.isValidSignature(parts[0], for: parts[1], publicKey: parts[2]))
    }

    func testSigningReproducesThePublishedSignatures() throws {
        let seeds = ["9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60",
                     "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb",
                     "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7",
                     "833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42"]
        for (seed, vector) in zip(seeds, Self.published) {
            let key = try XCTUnwrap(Ed25519.SigningKey(rawRepresentation: data(seed)), vector.name)
            XCTAssertEqual(key.publicKey, data(vector.key), vector.name)
            XCTAssertEqual(key.signature(for: data(vector.message)), data(vector.commitment + vector.response), vector.name)
        }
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
