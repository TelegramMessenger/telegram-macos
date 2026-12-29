import TelegramCore
import TelegramContext
import ChatModeTypes

extension ChatInteraction: MessagePermissionSource {
    public var permissionMode: ChatMode {
        return self.mode
    }
    public var permissionCachedData: EngineCachedPeerData? {
        return self.presentation.cachedData
    }
    public var permissionContext: any AccountContextProtocol {
        return self.context
    }
}
