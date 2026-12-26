#if !os(macOS)
import LoomUI
#endif
import XCTest

class ThemeInkTestCase: XCTestCase {
    #if !os(macOS)
    class var ink: ThemeInkBackend { ThemeInkBackend() }

    override func setUp() {
        LoomPictureBackends.current = Self.ink
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif
}
