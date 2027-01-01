import XCTest
#if DRAWS_PICTURES && canImport(LoomRenderer)
import LoomDesktop
import LoomRenderer
import LoomUI
#endif

class QrStudioPictureTestCase: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        #if DRAWS_PICTURES
        let previousSurface = LoomView.makeSurface
        addTeardownBlock { LoomView.makeSurface = previousSurface }
        DesktopStage.install()
        #elseif SKIPS_PICTURES
        throw XCTSkip("Nothing draws Loom documents in this process")
        #endif
    }
}
