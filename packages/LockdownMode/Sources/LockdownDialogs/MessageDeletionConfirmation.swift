import InputDataUI
import LockdownMode
import LoomApp
import PlatformServices
import TelegramCore

public func confirmMessageDeletion(_ question: Value, scope: LockdownMode.Scope, for window: PlatformWindow, type: @escaping (_ everyone: Bool) -> InteractiveMessagesDeletionType,
                                   delete: @escaping (InteractiveMessagesDeletionType) -> Void) {
    LoomAppUI.askToDelete(question, for: window) { everyone, notice in
        let type = type(everyone)
        confirmLockdownDestructiveAction(for: window, scope: scope, title: notice["title"]?.text ?? "", information: notice[type == .forEveryone ? "forEveryone" : "forMe"]?.text ?? "", action: L.confirm.delete) { confirmed in
            if confirmed { delete(type) }
        }
    }
}
