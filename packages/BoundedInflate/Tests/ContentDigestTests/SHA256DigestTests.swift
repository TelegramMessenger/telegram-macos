import ContentDigest
import Foundation
import XCTest

final class SHA256DigestTests: XCTestCase {
    private static let patternDigests: [(count: Int, digest: String)] = [
        (0, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
        (1, "ca358758f6d27e6cf45272937977a748fd88391db679ceda7dc7bf1f005ee879"),
        (55, "8aa994584139d128848eeebc4e815639ba5ab6e6e39574195a63ac4f14f7c43b"),
        (56, "ad574708f75c044c9b85de64cb568ee7711ff4f36448c6242f053ba8f6cc2b63"),
        (57, "5b46e502092be01b1100193e089fdda95638c12e19a1d24f308eb2c3d3ae849d"),
        (63, "280ed3e8ff1df845b2e7dfe6ac6cee817bef20e783cc65abc41b818b4d2fe076"),
        (64, "c6ab9724ade5b6a7a1edfffb12f3aa9181351355af8fd08c919952ad211339dd"),
        (65, "788367c73c7ddf4c53f65e68cc0d943e6227ab55b0e78ba63ace822b1c6301c0"),
        (119, "3d610547d68216dedf7435a4fb6260353911f6b3fd3f18805ddb8be285d726fe"),
        (120, "1f80156a804cb7862ad113e8200e9d74499723e7c7854d5f48776d3148e09656"),
        (127, "192409cd280e14b743642ad1343fbd3e82d9305de72c078117745a679210cc3d"),
        (128, "cc548ca2dec1f6fe4f58b2e27aa9c7521607df1130d140b55a4dad0665302356"),
        (129, "81e89a7b2911aaa7795f9e3d4910cb47d6cd2b00d83b8399481527261a1a7519"),
        (1000, "5097e7d587352f5097062ae679f37bda5802d9f875aba14c8cb4d1a188ada179"),
        (65535, "91d0a03af0efeeb5568bbdcf2bd7fe1c9d932c4d22db3643c7586c1bd1afbeb1"),
        (65536, "ef4636928161808e87035fa51983821677527ccd9661991c5d0126a778b2268a"),
        (65537, "74f3260f4a9adaf7271c910ba2d111dbae7a176afb487e1b7f655897eadf1093"),
        (200000, "8f9d1bf454d63cd9fc6edbe8f3f2331cc1f9b195c7ec90533717bf243ae966c7"),
    ]

    private func pattern(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: $0 * 31 + 7) }
    }

    private func hex(_ text: String) -> String {
        SHA256Digest.hexadecimal(SHA256Digest.hash(Array(text.utf8)))
    }

    func testPublishedVectors() {
        XCTAssertEqual(hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(hex(String(repeating: "a", count: 1_000_000)),
                       "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }

    func testWipingFinalizeReturnsTheDigestAndStartsOver() {
        let bytes = pattern(100)
        var digest = SHA256Digest()
        digest.update(bytes)
        let copy = digest
        XCTAssertEqual(digest.finalizeAndWipe(), SHA256Digest.hash(bytes))
        XCTAssertEqual(copy.finalize(), SHA256Digest.hash(bytes))
        digest.update(bytes)
        digest.wipe()
        XCTAssertEqual(digest.finalize(), SHA256Digest.hash([]))
    }

    func testLengthsAroundBlockAndChunkBoundaries() {
        for (count, digest) in Self.patternDigests {
            let bytes = pattern(count)
            XCTAssertEqual(SHA256Digest.hexadecimal(SHA256Digest.hash(bytes)), digest, "\(count) bytes")
            XCTAssertEqual(SHA256Digest.hexadecimal(SHA256Digest.hash(Data(bytes))), digest, "\(count) bytes of data")
        }
    }

    func testDataSliceKeepsItsOwnIndices() {
        let bytes = pattern(1000)
        let slice = (Data([1, 2, 3]) + Data(bytes)).dropFirst(3)
        XCTAssertEqual(SHA256Digest.hash(slice), SHA256Digest.hash(bytes))
    }

    func testUpdatesInUnevenPiecesMatchOneUpdate() {
        let bytes = pattern(1000)
        for step in [1, 3, 63, 64, 65, 200] {
            var digest = SHA256Digest()
            for start in stride(from: 0, to: bytes.count, by: step) {
                digest.update(Array(bytes[start..<min(start + step, bytes.count)]))
            }
            XCTAssertEqual(digest.finalize(), SHA256Digest.hash(bytes), "step \(step)")
        }
    }

    func testFinalizeLeavesTheDigestReadyForMoreInput() {
        var digest = SHA256Digest()
        digest.update(Array("ab".utf8))
        let prefix = digest.finalize()
        XCTAssertEqual(prefix, digest.finalize())
        digest.update(Array("c".utf8))
        XCTAssertEqual(digest.finalize(), SHA256Digest.hash(Array("abc".utf8)))
    }

    func testStretchingMatchesPublishedPBKDF2Vectors() {
        let key = Array("password".utf8) + [UInt8](repeating: 0, count: 56)
        var inner = SHA256Digest(), outer = SHA256Digest()
        inner.update(key.map { $0 ^ 0x36 })
        outer.update(key.map { $0 ^ 0x5c })
        var message = inner, tag = outer
        message.update(Array("salt".utf8) + [0, 0, 0, 1])
        tag.update(message.finalize())
        for (iterations, expected) in [
            (1, "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"),
            (2, "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43"),
            (4096, "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a"),
        ] {
            let key = SHA256Digest.stretch(tag.finalize(), inner: inner, outer: outer, rounds: iterations - 1)
            XCTAssertEqual(SHA256Digest.hexadecimal(key), expected, "\(iterations) iterations")
        }
    }
}
