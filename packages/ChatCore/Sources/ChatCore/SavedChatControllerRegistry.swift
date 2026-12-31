import Foundation
import TelegramCore
import TelegramContext
import InputDataUI

public final class SavedChatControllerRegistry {
    public static let shared = SavedChatControllerRegistry()
    private struct Box { weak var value: LoomScreenController? }
    private var controllers: [Box] = []

    public func add(_ controller: LoomScreenController) {
        controllers = controllers.filter { $0.value != nil && $0.value !== controller } + [Box(value: controller)]
    }

    public func remove(accountId: AccountRecordId, peerId: EnginePeer.Id, threadId: Int64) {
        let matches = controllers.compactMap(\.value).filter { controller in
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
