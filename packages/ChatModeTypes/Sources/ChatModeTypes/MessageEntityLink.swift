import Postbox
import TelegramContext
import TelegramCore

public extension AppAction where Input == ([MessageTextEntity], String, Int, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Output == Any? {
    static var messageEntityLink: Self { .init("chat.messageEntityLink") }
}
