import Foundation
import LoomSignalBridge
import LoomUI
import PlatformServices

public final class StartClosing {
    private let window: PortableWindow
    private let staysInTray: (Bool) -> Void
    private let hide: () -> Void
    private var observer: NSObjectProtocol?, intercepts = false

    public init(_ window: PortableWindow, staysInTray: @escaping (Bool) -> Void, hide: @escaping () -> Void = { Platform.current.application.hide() }) {
        (self.window, self.staysInTray, self.hide) = (window, staysInTray, hide)
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main) { [weak self] _ in self?.apply() }
        apply()
    }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    func apply() {
        let action = PlatformCloseAction.current
        staysInTray(action == .tray)
        // Other screens put their own interceptor on this window: only the one set here is taken off.
        if action != .minimize {
            if intercepts { (window.closeInterceptor, intercepts) = (nil, false) }
        } else if window.closeInterceptor == nil {
            (window.closeInterceptor, intercepts) = ({ [hide] in hide(); return true }, true)
        }
    }
}
