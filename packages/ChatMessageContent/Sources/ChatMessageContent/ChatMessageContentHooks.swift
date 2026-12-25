import Foundation
import ChatCore
import LoomUI
import Postbox
import TelegramContext

public protocol ChatMediaHostView: AnyObject {
    var view: LoomView { get }
    func update(with media: Media, size: CGSize, context: any AccountContextProtocol, parent: Message?, parameters: ChatMediaLayoutParameters?,
                spoiler: Bool, payAmount: Int64?, squareCorners: Bool, isFile: Bool)
    func clear()
}

public struct ChatMessageContentHooks {
    public static var makeMediaView: (CGRect) -> (any ChatMediaHostView)? = { _ in nil }
    public static var clearChatTextSelection: () -> Void = {}
}
