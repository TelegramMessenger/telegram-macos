import LocalAnimations
import TelegramMedia

extension LocalAnimatedSticker {
    public var parameters: ChatAnimatedStickerMediaLayoutParameters {
        ChatAnimatedStickerMediaLayoutParameters(playPolicy: playPolicy, media: file)
    }
}
