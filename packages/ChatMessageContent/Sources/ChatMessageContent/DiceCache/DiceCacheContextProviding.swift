@_exported import EmojiAnimations
import TelegramContext

public protocol DiceCacheContextProviding: AnyObject {
    var diceCache: DiceCache { get }
}

public extension AccountContextProtocol {
    var diceCache: DiceCache {
        guard let provider = self as? DiceCacheContextProviding else {
            preconditionFailure("AccountContextProtocol does not conform to DiceCacheContextProviding")
        }
        return provider.diceCache
    }
}
