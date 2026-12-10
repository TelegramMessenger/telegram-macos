import Postbox
import TelegramCore

public func sharedMediaGalleryType(for message: Message, fallback: PeerMediaGalleryAppearType, preparedMessages: @autoclosure () -> [Message]) -> PeerMediaGalleryAppearType {
    if message.richText != nil {
        return .messages(preparedMessages())
    }
    return fallback
}
