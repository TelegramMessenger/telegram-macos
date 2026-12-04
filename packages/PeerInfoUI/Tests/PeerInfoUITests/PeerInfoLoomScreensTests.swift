import XCTest
import InputDataUI
import LoomCore
@testable import PeerInfoUI

final class PeerInfoLoomScreensTests: XCTestCase {
    private let screenIds = [
        "peer.editbotusername",
        "peerinfo.agentprovider",
        "peerinfo.secretkey",
        "peerinfo.similarbots",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesPeerInfoScreensWithBundledDocuments() throws {
        PeerInfoLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }
}
