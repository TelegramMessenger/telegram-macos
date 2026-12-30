import Foundation
@_exported import LoomSignalBridge
import LoomUI
#if os(macOS) && !LOOM_PORTABLE
import PlatformMac
#endif
import PlatformServices

public extension LoomScreenController {
    func presentNotice(size: CGSize, for window: PlatformWindow) -> (() -> Void)? {
        LoomAlertsBackend.presentNotice(self, size: size, for: window)
    }
}
