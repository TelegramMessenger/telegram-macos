import ChatModeTypes
import TelegramCore
import TelegramMedia

public enum ChatMessageTimecode {
    private static let playableWebpageDuration: Double = 10 * 60 * 60

    private static func isPlayableWebpage(_ media: EngineRawMedia?) -> Bool {
        guard let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content else { return false }
        return ExternalVideo.isPlayable(content)
    }

    public static func mediaDuration(for message: EngineMessage) -> Double? {
        let source = message._asMessage()
        var media = source.anyMedia
        if isPlayableWebpage(media) { return playableWebpageDuration }
        if let reply = source.replyAttribute {
            media = source.associatedMessages[reply.messageId]?.anyMedia
            if isPlayableWebpage(media) { return playableWebpageDuration }
        }
        guard let file = media as? TelegramMediaFile, file.isVideo, !file.isAnimated, let duration = file.duration else { return nil }
        return Double(duration)
    }
}
