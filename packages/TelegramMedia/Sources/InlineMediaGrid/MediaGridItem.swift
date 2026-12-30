import TelegramCore
import TelegramContext

public struct MediaGridItem {
    public let message: EngineRawMessage
    public let context: any AccountContextProtocol

    public init(message: EngineRawMessage, context: any AccountContextProtocol) {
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
        return context.coversMedia(of: message)
    }

    public var isSensitive: Bool {
        return context.isSensitive(message)
    }

    public var imageMedia: ImageMediaReference? {
        return (message.media.first as? TelegramMediaImage).map(makeImageReference)
    }

    public var fileMedia: FileMediaReference? {
        return (message.media.first as? TelegramMediaFile).map { .message(message: MessageReference(message), media: $0) }
    }

    public func makeImageReference(_ image: TelegramMediaImage) -> ImageMediaReference {
        return .message(message: MessageReference(message), media: image)
    }
}
