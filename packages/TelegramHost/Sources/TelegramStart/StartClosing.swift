import Foundation
import LoomSignalBridge
import LoomUI
import PlatformServices
import TelegramUtils

public final class StartClosing {
    private let window: PortableWindow
    private let staysInTray: (Bool) -> Void
    private let hide: () -> Void
    private var observer: NSObjectProtocol?

    public init(_ window: PortableWindow, staysInTray: @escaping (Bool) -> Void, hide: @escaping () -> Void = { Platform.current.application.hide() }) {
        (self.window, self.staysInTray, self.hide) = (window, staysInTray, hide)
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.apply() }
        apply()
    }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    func apply() {
        let action = PlatformCloseAction.current
        staysInTray(action == .tray)
        guard window.closeInterceptor == nil else { return }
        window.closeInterceptor = { [hide] in
            guard PlatformCloseAction.current != .minimize else { hide(); return true }
            var leaves = false, isAsking = false
            AppQuit.asking { isAsking ? Platform.current.application.terminate() : (leaves = true) }
            isAsking = true
            return !leaves
        }
    }
}
