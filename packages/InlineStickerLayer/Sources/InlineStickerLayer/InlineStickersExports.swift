@_exported import InlineStickers
import TelegramContext
import TelegramUtils

public typealias InlineStickersContext = EmojiFrames.Files

extension AccountContextProtocol {
    var inlinePacksContext: EmojiFrames.Files { EmojiFrames.files(for: engine) }
}
