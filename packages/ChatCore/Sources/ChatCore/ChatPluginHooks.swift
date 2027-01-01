import InputDataUI
import LoomUI
import TelegramCore
import TelegramContext

public enum ChatPluginHooks {
    public typealias InputAccessory = (slot: LoomViewSlot, updatePrefix: (String) -> Void, isActive: () -> Bool, close: () -> Void)

    public static var messageMenu: ((any AccountContextProtocol, EngineMessage.Id) -> [ContextMenuItem])?
    public static var chatMenu: ((any AccountContextProtocol, EnginePeer.Id) -> [ContextMenuItem])?
    public static var header: ((any AccountContextProtocol, EnginePeer.Id, EngineRawPeer?) -> LoomViewSlot?)?
    public static var hasSidePanel: ((any AccountContextProtocol, EnginePeer.Id) -> Bool)?
    public static var toggleSidePanel: ((any AccountContextProtocol, EnginePeer.Id, any LoomPageView, String) -> Void)?
    public static var inputAccessory: ((any AccountContextProtocol, EnginePeer.Id, String) -> InputAccessory?)?
    public static var command: ((any AccountContextProtocol, EnginePeer.Id, String) -> Bool)?
}
