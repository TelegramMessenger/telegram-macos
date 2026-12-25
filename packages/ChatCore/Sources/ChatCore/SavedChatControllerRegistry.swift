import Foundation
import Postbox
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore

public final class SavedChatControllerRegistry {
    public static let shared = SavedChatControllerRegistry()
    private var controllers = LoomWeakSet<LoomScreenController>()

    public func add(_ controller: LoomScreenController) {
        controllers.insert(controller)
    }

    public func remove(accountId: AccountRecordId, peerId: PeerId, threadId: Int64) {
        let matches = controllers.live.filter { controller in
            guard let controller = controller.pageSession as? ChatInterfaceController else { return false }
            let interaction = controller.chatInteraction
            return interaction.interactionContext.account.id == accountId
                && interaction.mode.isSavedMessagesThread
                && interaction.chatLocation.peerId == peerId
                && interaction.chatLocation.threadId == threadId
        }
        for controller in matches {
            guard let navigation = controller.navigationController else { continue }
            if navigation.empty === controller {
                navigation.window?.performClose(nil)
            } else {
                navigation.removeImmediately(controller)
            }
        }
    }
}
