import Cocoa; import PlatformServices
import LoomAppKit

final class AIFloatingOverlayWindow: Window {
    var closeRequest: (() -> Void)?
    var passesAccessibility: ((NSPoint) -> Bool)?
    var scrollRoute: ((PlatformInputEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, scrollRoute?(event) == true {
            return
        }
        super.sendEvent(event)
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard passesAccessibility?(point) == true else {
            return super.accessibilityHitTest(point)
        }
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: windowNumber)
        guard let below = NSApp.window(withWindowNumber: number), below !== self else {
            return nil
        }
        return below.accessibilityHitTest(point)
    }

    override func close() {
        guard let closeRequest else {
            super.close()
            return
        }
        closeRequest()
    }

    override func performClose(_ sender: Any?) {
        close()
    }
}
