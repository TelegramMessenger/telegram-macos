import Foundation
import XCTest
@testable import PlatformServices

final class PlatformUntrustedDefaultsTests: XCTestCase {
    func testAPlatformWithoutCodeSigningTrustsNothing() {
        let signing = Platform.headless().codeSigning, url = URL(fileURLWithPath: "/")
        XCTAssertNil(signing.runningIdentity)
        XCTAssertNil(signing.identity(ofBundleAt: url))
        let identity = PlatformCodeIdentity(identifier: "app", team: "TEAM", certificate: Data([1]))
        XCTAssertNil(signing.service(IsolatedHelper(name: "helper", operations: []), inBundleAt: url, signedAs: identity))
        for algorithm in [PlatformSignatureAlgorithm.rsaSHA256, .ecdsaSHA256] {
            XCTAssertFalse(signing.verify(Data([1]), of: Data([2]), algorithm: algorithm, certificate: Data([3])))
        }
    }
}
