import ApiCredentials
import XCTest

final class AppDataTests: XCTestCase {
    private func fields(_ digest: String?) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: ApiEnvironment.appData(certificateDigest: digest))
    }

    func testAppDataCarriesTheBundleAndTheCertificateDigest() throws {
        XCTAssertEqual(try fields("0a1b"), ["bundleId": ApiEnvironment.bundleId, "data": "0a1b"])
    }

    func testAnUnsignedAppSendsAnEmptyDigest() throws {
        XCTAssertEqual(try fields(nil), ["bundleId": ApiEnvironment.bundleId, "data": ""])
    }
}
