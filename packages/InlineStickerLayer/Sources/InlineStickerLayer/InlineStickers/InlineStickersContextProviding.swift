import TelegramContext

public protocol InlineStickersContextProviding: AnyObject {
    var inlinePacksContext: InlineStickersContext { get }
}

public extension AccountContextProtocol {
    var inlinePacksContext: InlineStickersContext {
        guard let provider = self as? InlineStickersContextProviding else {
            preconditionFailure("AccountContextProtocol does not conform to InlineStickersContextProviding")
        }
        return provider.inlinePacksContext
    }
}
