import XCTest
@testable import PlatformMac

final class MacCodeSignatureTests: XCTestCase {
    func testASignedAppHasAStableDigest() throws {
        let app = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let digest = try XCTUnwrap(MacCodeSignature.certificateDigest(of: app))
        XCTAssertEqual(digest.count, 40)
        XCTAssertTrue(digest.allSatisfy { "0123456789abcdef".contains($0) })
        XCTAssertEqual(MacCodeSignature.certificateDigest(of: app), digest)
    }

    func testTheDigestIsTheSHA1ThatCodeRequirementsUse() {
        XCTAssertEqual(MacCodeSignature.certificateDigest(Data("abc".utf8)), "a9993e364706816aba3e25717850c26c9cd0d89d")
    }

    func testAMissingBundleHasNoDigest() {
        XCTAssertNil(MacCodeSignature.certificateDigest(of: URL(fileURLWithPath: "/nonexistent.app")))
    }
}
