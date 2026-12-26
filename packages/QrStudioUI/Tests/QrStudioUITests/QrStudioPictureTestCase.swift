import XCTest
#if DRAWS_PICTURES
@testable import LoomDesktop
#endif

class QrStudioPictureTestCase: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        #if DRAWS_PICTURES
        DesktopStage.install()
        #elseif SKIPS_PICTURES
        throw XCTSkip("Nothing draws Loom documents in this process")
        #endif
    }
}
