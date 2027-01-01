import Foundation
@_exported import LoomSignalBridge
#if os(macOS) && !LOOM_PORTABLE
import PlatformMac
#endif
import PlatformServices

public extension LoomScreenController {
    func presentNotice(_ element: String, for window: PlatformWindow) -> (() -> Void)? {
        LoomAlertsBackend.present(self, element: element, for: window)
    }
}
