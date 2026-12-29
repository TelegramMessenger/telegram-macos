import ChatCore
import LoomCore
import TelegramContext
import TelegramCore
import TelegramTheme

public protocol ChatServiceCardRow: AnyObject {
    var presentation: TelegramPresentationTheme { get }
    var context: any AccountContextProtocol { get }
    var cardMessage: EngineMessage? { get }
    var chatInteraction: ChatInteraction { get }
    var servicePill: Value { get }
    var chatHistory: ChatHistoryViewport? { get }
    var index: Int { get }
}
