import Foundation
import PlatformMac
import XCTest

final class MacShaderLibraryTests: XCTestCase {
    func testMissingShaderFunctionIsUnavailable() {
        XCTAssertFalse(MacPlatform().shaderLibraryContains("missing-" + UUID().uuidString, in: .main))
    }
}
