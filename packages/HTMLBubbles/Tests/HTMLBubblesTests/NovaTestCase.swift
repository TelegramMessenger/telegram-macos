import XCTest
import WidgetSandbox
import WidgetSandboxNova

class NovaTestCase: XCTestCase {
    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
        InProcessRendering.install()
    }
}
