import GalleryUI
import Postbox
import TelegramCore

public func sharedMediaGalleryType(for message: Message, fallback: GalleryAppearType, preparedMessages: @autoclosure () -> [Message]) -> GalleryAppearType {
    if message.richText != nil {
        return .messages(preparedMessages())
    }
    return fallback
}
