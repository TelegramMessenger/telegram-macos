import AlertsUI
import LockdownMode
import Postbox
import TGUIKit

public func confirmLockdownMediaReveal(_ message: Message, for window: Window, scope: LockdownMode.Scope = .extended) {
    guard LockdownContentPolicy.restricts(message) else { return }
    confirmLockdownCategory(for: window, category: .media, scope: scope, title: "Show Media?", information: "This media was sent by someone outside your contacts.", action: "Show Media", blockedInformation: "Media from people outside your contacts is blocked by your Lockdown Mode settings.") { confirmed in //TODOLANG
        if confirmed {
            LockdownContentPolicy.reveal(message.id)
        }
    }
}
