import ChatUI
import PeerModerationUI
import TelegramContext

func installChatPanelsUIHooks() {
    AppActions.register(.chatPanelsMeUrlHost) { context, _ in
        return (context as! AccountContext).meUrlHost
    }
    ChatPanelsHooks.install(ChatPanelsHooks(stringForGroupPermission: { right, channel in
        return stringForGroupPermission(right: right, channel: channel)
    }, groupPermissionDependencies: { right in
        return groupPermissionDependencies(right)
    }))
}
