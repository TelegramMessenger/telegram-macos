import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramMedia
import TelegramTheme
import LoomAppKit
import ChatModeTypes

public final class ChatCompactPhotoUpdateItem: ChatCompactPillCardItem {
    public static let openRegion = "open"
    public static let photoCornerRadius: CGFloat = 10

    public let image: TelegramMediaImage

    public static func makePhotoUpdate(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                                channelCommentButton: Bool? = nil) -> ChatCompactPhotoUpdateItem? {
        guard case let .MessageEntry(message, _, _, _, _, _, _) = entry, message.media.count == 1,
              let media = message.media.first as? TelegramMediaAction, case let .photoUpdated(image?) = media.action,
              ChatCompactRowHelpers.admitsServiceCard(message),
              !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let text = ChatTextComposer()
        guard ChatCompactRowsHooks.shared.makeServiceContent(message, media, interaction, interaction.interactionContext,
                                      entry, presentation, text) != nil, text.length > 0 else { return nil }
        ChatCompactRowsHooks.shared.applyBoldMarkup(text)
        return ChatCompactPhotoUpdateItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, image: image,
                                          pillText: text.spans(color: presentation.chatServiceItemTextColor), channelCommentButton: channelCommentButton)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
                 image: TelegramMediaImage, pillText: ChatTextSpans, channelCommentButton: Bool?) {
        self.image = image
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, pillText: pillText, channelCommentButton: channelCommentButton)
    }

    public override var cardWidth: CGFloat { ChatServicePayloads.photoSize.width }
    public override var cardHeight: CGFloat { ChatServicePayloads.photoSize.height }
    public override var accessibilityLabel: String? { pill?.label.value.string }

    public func open() -> Bool {
        guard let message else { return false }
        let interaction = chatInteraction
        ChatCompactRowsHooks.shared.showChatGallery(context, message, nil, nil, .alone, interaction.mode, interaction.chatLocation, nil,
                        interaction.presentation.cachedData, interaction.captureAnalyticsContext())
        return true
    }

    private func pictureName() -> String? {
        guard let message, let representation = image.representationForDisplayAtSize(PixelDimensions(640, 640)) else { return nil }
        let size = ChatServicePayloads.photoSize
        let arguments = TransformImageArguments(corners: LoomImageOptions(radius: Self.photoCornerRadius), imageSize: representation.dimensions.size, boundingSize: size)
        let account = context.account
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
        return ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)photoupdate:\(image.imageId.id):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                          .transform(signal: { scale in
                                              chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: true)
                                          }, arguments: arguments))
    }

    public override func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0, message != nil else { return nil }
        var card = ChatLoomDrawnCard(kind: .photoUpdate, families: .serviceCards)
        guard let frame = openCard(&card, kind: .photoUpdate, width: width, radius: Self.photoCornerRadius, background: false) else { return nil }
        let picture = CGRect(origin: .zero, size: frame.size)
        if let name = pictureName() {
            card.add(.imageSource(name, picture))
        } else {
            card.add(.shimmer(picture, background: presentation.colors.grayForeground, radius: Self.photoCornerRadius))
        }
        card.add(.tap(picture, Self.openRegion))
        card.region(Self.openRegion, picture)
        return card
    }
}
