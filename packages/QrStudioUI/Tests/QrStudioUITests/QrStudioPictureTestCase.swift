import XCTest
#if DRAWS_PICTURES && canImport(LoomRenderer)
import LoomDesktop
import LoomRenderer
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
