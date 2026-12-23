import ApiCredentials
import XCTest

final class AppDataTests: XCTestCase {
    private func fields(_ digest: String?) throws -> [String: String] { try JSONDecoder().decode([String: String].self, from: ApiEnvironment.appData(certificateDigest: digest)) }
    func testAppDataCarriesTheBundleAndTheCertificateDigest() throws { XCTAssertEqual(try fields("0a1b"), ["bundleId": ApiEnvironment.bundleId, "data": "0a1b"]) }
    func testAnUnsignedAppSendsAnEmptyDigest() throws { XCTAssertEqual(try fields(nil), ["bundleId": ApiEnvironment.bundleId, "data": ""]) }
    func testPortableContainerUsesApplicationSupport() throws {
        #if canImport(Darwin)
        throw XCTSkip("macOS uses the application group container")
        #else
        let base = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        XCTAssertEqual(ApiEnvironment.legacyContainerURL, base.appendingPathComponent(ApiEnvironment.group, isDirectory: true))
        #endif
    }
}
