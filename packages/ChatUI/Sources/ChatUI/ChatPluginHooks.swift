import AppKit
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public enum ChatPluginHooks {
    public typealias InputAccessory = (view: NSView, updatePrefix: (String) -> Void, isActive: () -> Bool, close: () -> Void)

    public static var messageMenu: ((any AccountContextProtocol, MessageId) -> [ContextMenuItem])?
    public static var chatMenu: ((any AccountContextProtocol, PeerId) -> [ContextMenuItem])?
    public static var header: ((any AccountContextProtocol, PeerId, Peer?) -> NSView?)?
    public static var hasSidePanel: ((any AccountContextProtocol, PeerId) -> Bool)?
    public static var toggleSidePanel: ((any AccountContextProtocol, PeerId, NSView) -> Void)?
    public static var inputAccessory: ((any AccountContextProtocol, PeerId, String) -> InputAccessory?)?
    public static var command: ((any AccountContextProtocol, PeerId, String) -> Bool)?
}
