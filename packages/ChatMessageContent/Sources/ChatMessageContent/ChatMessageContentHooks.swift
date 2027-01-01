import Foundation
import ChatCore
import LoomUI
import TelegramContext
import TelegramCore

public protocol ChatMediaHostView: AnyObject {
    var view: any LoomPageView { get }
    func update(with media: EngineMedia, size: CGSize, context: any AccountContextProtocol, parent: EngineMessage?, parameters: ChatMediaLayoutParameters?,
                spoiler: Bool, payAmount: Int64?, squareCorners: Bool, isFile: Bool)
    func clear()
}

public struct ChatMessageContentHooks {
    public static var makeMediaView: (CGRect) -> (any ChatMediaHostView)? = { _ in nil }
    public static var clearChatTextSelection: () -> Void = {}
}
