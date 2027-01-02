@testable import ContentDigest
import XCTest

final class P256KeyAgreementTests: XCTestCase {
    func testBothSidesGetOneSecretAndOtherLengthsAreRefused() {
        let key = P256KeyAgreement.ephemeral(), peer = P256KeyAgreement.ephemeral()
        XCTAssertEqual(key.sharedSecret(x: peer.x, y: peer.y)?.bytes, peer.sharedSecret(x: key.x, y: key.y)?.bytes)
        XCTAssertNil(key.sharedSecret(x: Array(peer.x.dropLast()), y: peer.y))
        XCTAssertNil(key.sharedSecret(x: peer.x + [0], y: peer.y))
        XCTAssertNil(key.sharedSecret(x: [], y: []))
        XCTAssertNil(key.sharedSecret(x: peer.y, y: peer.x))
        for scalar in [[], [1], [UInt8](repeating: 0, count: 32), [UInt8](repeating: 1, count: 33)] {
            XCTAssertNil(P256KeyAgreement(scalar: scalar), "\(scalar.count) bytes")
        }
    }

    func testMakesANewKeyEachTime() {
        XCTAssertEqual(Set((0 ..< 20).map { _ in P256KeyAgreement.ephemeral().x }).count, 20)
    }
}
