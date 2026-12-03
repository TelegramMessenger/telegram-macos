import AppKit
import XCTest
@testable import PeerMediaUI

final class PeerMediaColorHexTests: XCTestCase {
    func testPeerMediaPhotosHexFormatting() {
        XCTAssertEqual(PeerMediaPhotosLoomLibrary.hex(NSColor(srgbRed: 1, green: 0, blue: 0.5, alpha: 0.8)), "#ff0080cc")
        XCTAssertEqual(PeerMediaPhotosLoomLibrary.hex(NSColor(srgbRed: -0.2, green: 1.5, blue: 0, alpha: 1)), "#00ff00ff")
        XCTAssertEqual(PeerMediaPhotosLoomLibrary.hex(.white), "#ffffffff")
        XCTAssertEqual(PeerMediaPhotosLoomLibrary.hex(.black), "#000000ff")
        XCTAssertEqual(PeerMediaPhotosLoomLibrary.hex(.clear), "#00000000")
    }
}
