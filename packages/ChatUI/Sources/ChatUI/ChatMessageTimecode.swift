import Foundation
import ExternalVideoUtils
import MessageUtils
import Postbox
import TelegramCore
import TelegramMediaUtils

enum ChatMessageTimecode {
    private static let playableWebpageDuration: Double = 10 * 60 * 60

    private static func isPlayableWebpage(_ media: Media?) -> Bool {
        guard let webpage = media as? TelegramMediaWebpage,
              case let .Loaded(content) = webpage.content else {
            return false
        }
        return ExternalVideoLoader.isPlayable(content)
    }

    private static func directMediaDuration(for message: Message) -> Double? {
        if let file = message.anyMedia as? TelegramMediaFile, file.isVideo, !file.isAnimated, let duration = file.duration {
            return Double(duration)
        }
        if isPlayableWebpage(message.anyMedia) {
            return playableWebpageDuration
        }
        return nil
    }

    static func mediaDuration(for message: Message) -> Double? {
        if isPlayableWebpage(message.anyMedia) {
            return playableWebpageDuration
        }
        let target: Message?
        if let reply = message.replyAttribute {
            target = message.associatedMessages[reply.messageId]
        } else {
            target = message
        }
        return target.flatMap(directMediaDuration(for:))
    }
}
