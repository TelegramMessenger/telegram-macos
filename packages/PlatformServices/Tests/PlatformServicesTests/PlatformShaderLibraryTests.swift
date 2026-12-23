import Foundation
import PlatformServices
import XCTest

final class PlatformShaderLibraryTests: XCTestCase {
    func testHeadlessProviderReportsNoBundledShaderFunctions() {
        let platform: PlatformServicing = Platform.headless()
        XCTAssertFalse(platform.shaderLibraryContains("walletCardTexture", in: .main))
        XCTAssertFalse(platform.shaderLibraryContains("", in: .main))
    }
}
