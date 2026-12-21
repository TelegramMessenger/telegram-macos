import TelegramContext

public protocol ReactionsContextProviding: AnyObject {
    var reactions: Reactions { get }
}

public extension AccountContextProtocol {
    var reactions: Reactions {
        guard let provider = self as? ReactionsContextProviding else {
            preconditionFailure("AccountContextProtocol does not conform to ReactionsContextProviding")
        }
        return provider.reactions
    }
}
