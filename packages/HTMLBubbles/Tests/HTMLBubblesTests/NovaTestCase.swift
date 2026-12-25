import Cocoa
import WidgetSandbox
import WidgetSandboxNova

class NovaTestCase: WidgetTestCase {
    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
        InProcessRendering.install()
        _ = NSApplication.shared
    }
}
