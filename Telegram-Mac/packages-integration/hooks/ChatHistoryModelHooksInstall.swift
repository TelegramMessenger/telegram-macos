import ChatHistoryModel
import ChatUI
import FeatureScreensUI

func installChatHistoryModelHooks() {
    ChatHistoryModelHooks.installChat(showAboutCocoonModal: { showAboutCocoonModal(context: $0) }, getChatInterfaceTempState: { ($0 as? AccountContext)?.getChatInterfaceTempState($1, threadId: $2) })
}
