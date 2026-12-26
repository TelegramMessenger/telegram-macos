import Foundation
import LoomCore
import ChatCore
import LoomUI
import Postbox
import SwiftSignalKit
import PlatformServices
import TelegramContext
import TelegramCore

public protocol ChatSearchInputContextHelper: AnyObject {
    func present(result: ChatPresentationInputQueryResult?, in document: ChatHeaderDocumentView, anchor: String, selectIndex: Int?, animated: Bool)
    func updateLayout(in document: ChatHeaderDocumentView)
    func dismiss()
}

public struct ChatHeaderPanelsHooks {
    public static var bindTransfers: (any AccountContextProtocol, @escaping (String) -> MediaResource?, @escaping (String, Bool) -> Void) -> (key: String, close: () -> Void) = { _, _, _ in ("", {}) }
    public static var chatMenuItems: (Message, ChatInteraction) -> Signal<[ContextMenuItem], NoError> = { _, _ in .single([]) }
    public static var makeSearchInputContextHelper: (ChatInteraction) -> (any ChatSearchInputContextHelper)? = { _ in nil }
}
