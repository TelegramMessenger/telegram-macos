@testable import ContentDigest
import XCTest

final class SHA512DigestTests: XCTestCase {
    private static let patternDigests: [(count: Int, digest: String)] = [
        (0, "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e"),
        (111, "da780d8338a8a920ceb6892cb4ecbb0cc0c66956269aadd5dd0f48790a00857bd975890f3b2955a317738cc7a770820c29f922ffbc22020f1909d594cc987d1b"),
        (112, "053182f7fa4e59f8636e415a77ed4fdc650f0a43834c9d35adf899599c3ab9c4153f02ff50bd01888060cd36a6fa12d9db242fc35164c80135613514186d5843"),
        (127, "a7a75593826fd37d4e60f6101eabb9f8ab1cf4d5319ebc805266d5da8deb5097de1a235fc5d9d3d73c50ac100ffc75089fb454674ab61232091bd19cbdc67396"),
        (128, "df007a08f3aaae47e0c92ef840ecd43645ae6098c819f2a4a66174ef1cd49e5c6dfccf0616895e570b7564af641de5863dff9f89c752913d30cf0ecf678e1635"),
        (129, "a10ea769b79831bca33e9efb29fc501ded6e9c88885d079acb76eecaa8ac58d68bdc7e00103053e1519352c0d064c87accc3d553a6039decc2c4f1e7667eef79"),
        (239, "38980139aa28f1ccec548e21fd73d927488c4aa749a4b304fe0c5f7797fb80a03bc0557584ef42f47e0d3ff4eee0011084ac8421cf08dd2cea6a132bcd075c90"),
        (240, "eb5690f4b1753298de6626f031576ca2b93cec042d597a7a1f9e47534af610f409acb608d88fdaeade8b36fd09a6cd81f2ff8ec10962e79cd791eebc26d569f5"),
        (65537, "2ed1307f04cbd29318ef78c12a1a29b23cbd1e6785b92ece5f8d9dd9fd83260d2ec46a88e053880daaf79c58eab109f3a27cd8c6684c3c60a4115a73dd1c90c7"),
    ]

    private func hex(_ bytes: [UInt8]) -> String {
        SHA256Digest.hexadecimal(SHA512Digest.hash(bytes))
    }

    func testPublishedVectors() {
        XCTAssertEqual(hex(Array("abc".utf8)), "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f")
        XCTAssertEqual(hex([UInt8](repeating: 0x61, count: 1_000_000)), "e718483d0ce769644e2e42c7bc15b4638e1f98b13b2044285632a803afa973ebde0ff244877ea60a4cb0432ce577c31beb009c5c2c49aa2e4eadb217ad8cc09b")
    }

    func testLengthsAroundBlockBoundaries() {
        for (count, digest) in Self.patternDigests {
            XCTAssertEqual(hex((0..<count).map { UInt8(truncatingIfNeeded: $0 * 31 + 7) }), digest, "\(count) bytes")
        }
    }

    func testPiecesOfEverySizeGiveTheSameDigest() {
        let message = (0 ..< 1000).map { UInt8(truncatingIfNeeded: $0 &* 7) }
        for length in [0, 1, 111, 112, 127, 128, 129, 1000] {
            let whole = SHA512Digest.hash(Array(message.prefix(length)))
            for piece in [1, 63, 127, 128, 129, 500] {
                var stream = SHA512Digest.Stream()
                for start in stride(from: 0, to: length, by: piece) { stream.update(Array(message[start ..< min(start + piece, length)])) }
                XCTAssertEqual(stream.finalize(), whole, "\(length) by \(piece)")
                XCTAssertEqual(stream.finalize(), whole)
            }
        }
    }
}
