import Postbox
import TelegramCore
import TelegramContext

public struct MediaGridItem {
    public let message: Message
    public let context: any AccountContextProtocol

    public init(message: Message, context: any AccountContextProtocol) {
        self.message = message
        self.context = context
    }

    private var hasMediaSpoiler: Bool {
        return self.message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute })
    }

    public var isSecret: Bool {
        return self.hasMediaSpoiler || self.message.containsSecretMedia
    }

    public var isSpoiler: Bool {
        return self.hasMediaSpoiler || self.message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings)
    }

    public var isSensitive: Bool {
        return self.message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) && !context.contentConfig.sensitiveContentEnabled
    }

    public var imageMedia: ImageMediaReference? {
        if let media = self.message.media.first as? TelegramMediaImage {
            return .message(message: MessageReference(message), media: media)
        }
        return nil
    }

    public var fileMedia: FileMediaReference? {
        if let media = self.message.media.first as? TelegramMediaFile {
            return .message(message: MessageReference(message), media: media)
        }
        return nil
    }

    public func makeImageReference(_ image: TelegramMediaImage) -> ImageMediaReference {
        return .message(message: MessageReference(message), media: image)
    }
}
