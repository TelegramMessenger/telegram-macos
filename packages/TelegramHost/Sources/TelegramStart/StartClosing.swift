import Foundation
import LoomSignalBridge
import LoomUI
import PlatformServices
import TelegramUtils

public final class StartClosing {
    let apply: () -> Void
    private let observer: NSObjectProtocol

    public init(_ window: PortableWindow, staysInTray: @escaping (Bool) -> Void, hide: @escaping () -> Void = { Platform.current.application.hide() }) {
        apply = { staysInTray(PlatformCloseAction.current == .tray) }
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [apply] _ in apply() }
        apply()
        guard window.closeInterceptor == nil else { return }
        var resuming = false
        window.closeInterceptor = { [weak window] in
            if resuming { return false }
            let action = PlatformCloseAction.current
            guard action != .minimize else { hide(); return true }
            var leaves = false, isAsking = false
            AppQuit.asking {
                guard isAsking else { leaves = true; return }
                if action == .quit { return Platform.current.application.terminate() }
                resuming = true; window?.closeOrHide(); resuming = false
            }
            isAsking = true
            return !leaves
        }
    }
    deinit { NotificationCenter.default.removeObserver(observer) }
}
