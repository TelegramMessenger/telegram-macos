import Foundation
import LoomCore
@_exported import LoomSignalBridge
import LoomUI
#if os(macOS)
import PlatformMac
#endif
import PlatformServices
import TelegramContext

public extension LoomScreenController {
    func presentNotice(size: CGSize, for window: PlatformWindow) -> (() -> Void)? {
        loadViewIfNeeded(CGRect(origin: .zero, size: size))
        view.autoresizingMask = []
        return Hosts.current.notice(self, size: size, key: screenId, closable: true, fades: false, in: window, disappeared: nil)
    }
}
