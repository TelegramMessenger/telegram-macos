import Foundation
import XCTest
@testable import PlatformServices
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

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

    func testAPlatformWithoutABlockCipherOffersNone() {
        XCTAssertNil(Platform.headless().blockCipher)
    }

    func testAPlatformWithoutASessionOffersNone() {
        XCTAssertNil(Platform.headless().network.session(.ephemeral, handlers: PlatformSessionHandlers()))
    }

    func testSessionHandlersRefuseByDefault() throws {
        let handlers = PlatformSessionHandlers(), url = try XCTUnwrap(URL(string: "https://example.com"))
        XCTAssertNil(handlers.redirect(URLRequest(url: url)))
        XCTAssertFalse(handlers.respond(URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)))
        XCTAssertFalse(handlers.receive(Data()))
    }

    func testAPlatformWithoutNativeImagesConvertsNone() {
        let platform = Platform.headless()
        XCTAssertNil(platform.pngData(NSObject()))
        XCTAssertNil(platform.image(NSObject()))
        XCTAssertNil(platform.nativeImage(.empty, as: NSObject.self))
    }
}
