import ChatCore
import LoomCore
import Postbox
import TelegramContext
import TelegramTheme

public protocol ChatServiceCardRow: AnyObject {
    var presentation: TelegramPresentationTheme { get }
    var context: any AccountContextProtocol { get }
    var message: Message? { get }
    var chatInteraction: ChatInteraction { get }
    var servicePill: Value { get }
    var chatHistory: ChatHistoryViewport? { get }
    var index: Int { get }
}
