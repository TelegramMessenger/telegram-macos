import TelegramCore
import TelegramContext
import ChatModeTypes

public protocol MessagePermissionSource: AnyObject {
    var permissionMode: ChatMode { get }
    var permissionCachedData: EngineCachedPeerData? { get }
    var permissionContext: any AccountContextProtocol { get }
}
