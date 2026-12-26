#if !os(macOS)
import LoomUI
import ThemeTestSupport
#endif
import XCTest

class BlankInkTestCase: XCTestCase {
    #if !os(macOS)
    override func setUp() {
        LoomPictureBackends.current = BlankInkBackend()
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif
}
