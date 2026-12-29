import TelegramCore
import TelegramMedia

public enum ChatMessageTimecode {
    private static let playableWebpageDuration: Double = 10 * 60 * 60

    private static func primaryMedia(of message: EngineMessage) -> EngineMedia? {
        guard let first = message.engineMedia.first else { return nil }
        switch first {
        case let .invoice(invoice):
            if case let .full(media)? = invoice.extendedMedia { return EngineMedia(media) }
        case let .story(story):
            if case let .item(item)? = message.associatedStories[story.storyId]?.get(Stories.StoredItem.self) {
                return item.media.map(EngineMedia.init)
            }
        default:
            break
        }
        return first
    }

    private static func isPlayableWebpage(_ media: EngineMedia?) -> Bool {
        guard case let .webpage(webpage)? = media, case let .Loaded(content) = webpage.content else { return false }
        return ExternalVideo.isPlayable(content)
    }

    private static func directMediaDuration(for message: EngineMessage) -> Double? {
        let media = primaryMedia(of: message)
        if case let .file(file)? = media, file.isVideo, !file.isAnimated, let duration = file.duration {
            return Double(duration)
        }
        return isPlayableWebpage(media) ? playableWebpageDuration : nil
    }

    public static func mediaDuration(for message: EngineMessage) -> Double? {
        if isPlayableWebpage(primaryMedia(of: message)) { return playableWebpageDuration }
        let reply = message.attributes.compactMap { $0 as? ReplyMessageAttribute }.first
        let target = reply.map { message.associatedMessages[$0.messageId].map(EngineMessage.init) } ?? message
        return target.flatMap(directMediaDuration(for:))
    }
}
