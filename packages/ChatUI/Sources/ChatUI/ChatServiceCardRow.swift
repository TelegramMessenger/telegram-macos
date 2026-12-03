import Cocoa
import ChatHistoryModel
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme

protocol ChatServiceCardRow: AnyObject {
    var presentation: TelegramPresentationTheme { get }
    var context: any AccountContextProtocol { get }
    var message: Message? { get }
    var chatInteraction: ChatInteraction { get }
    var shouldBlurService: Bool { get }
    var serviceBackgroundColor: NSColor { get }
    var chatHistory: ChatHistoryViewport? { get }
    var index: Int { get }
}
