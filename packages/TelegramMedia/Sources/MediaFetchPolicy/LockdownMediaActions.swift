import TelegramMediaImages
import LockdownDialogs
import LockdownMode
import TelegramCore
import PlatformServices

public func confirmLockdownMediaReveal(_ message: EngineRawMessage, for window: PlatformWindow, scope: LockdownMode.Scope = .extended) {
    guard LockdownContentPolicy.restricts(message) else { return }
    confirmLockdownCategory(for: window, category: .media, scope: scope, title: L.lockdown.confirmShowMediaTitle, information: L.lockdown.confirmShowMediaInfo, action: L.lockdown.confirmShowMedia, blockedInformation: L.lockdown.blockedNonContactMedia) { confirmed in
        if confirmed {
            LockdownContentPolicy.reveal(message.id)
        }
    }
}
