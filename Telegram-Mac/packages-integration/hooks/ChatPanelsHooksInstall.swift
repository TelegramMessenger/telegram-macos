import ChatUI
import PeerModerationUI
import TelegramContext

func installChatPanelsUIHooks() {
    AppActions.register(.chatPanelsMeUrlHost) { context, _ in
        return (context as! AccountContext).meUrlHost
    }
    ChatPanelsHooks.install(ChatPanelsHooks(groupPermissionTitleKey: groupPermissionTitleKey, groupPermissionDependencies: groupPermissionDependencies))
}
