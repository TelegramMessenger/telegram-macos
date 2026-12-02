import Cocoa
import ChatHistoryModel
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

final class ChatCompactPhotoUpdateItem: ChatCompactPillCardItem {
    static let openRegion = "open"
    static let photoCornerRadius: CGFloat = 10

    let image: TelegramMediaImage

    static func makePhotoUpdate(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                                channelCommentButton: Bool? = nil) -> ChatCompactPhotoUpdateItem? {
        guard case let .MessageEntry(message, _, _, renderType, _, _, _) = entry, message.media.count == 1,
              let media = message.media.first as? TelegramMediaAction, case let .photoUpdated(image?) = media.action,
              renderType == .bubble || renderType == .list,
              message.forwardInfo == nil, message.adAttribute == nil, message.htmlBubbleState == nil,
              !message.flags.contains(.Unsent), !message.flags.contains(.Failed),
              message.activeEphemeralReplacementMessage == nil, message.scheduleRepeatPeriod == nil,
              !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let text = NSMutableAttributedString()
        guard ChatServiceContent.make(message: message, media: media, interaction: interaction, context: interaction.interactionContext,
                                      entry: entry, theme: presentation, text: text) != nil, text.length > 0 else { return nil }
        ChatServiceContent.applyBoldMarkup(to: text)
        return ChatCompactPhotoUpdateItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, image: image,
                                          pillText: NSAttributedString(attributedString: text), channelCommentButton: channelCommentButton)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
                 image: TelegramMediaImage, pillText: NSAttributedString, channelCommentButton: Bool?) {
        self.image = image
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, pillText: pillText, channelCommentButton: channelCommentButton)
    }

    override var cardWidth: CGFloat { ChatServicePayloads.photoSize.width }
    override var cardHeight: CGFloat { ChatServicePayloads.photoSize.height }
    override var accessibilityLabel: String? { pill?.attributedString.string }

    func open() -> Bool {
        guard let message else { return false }
        let interaction = chatInteraction
        showChatGallery(context: context, message: message, nil, nil, type: .alone, chatMode: interaction.mode, chatLocation: interaction.chatLocation,
                        cachedPeerData: interaction.presentation.cachedData, analyticsContext: interaction.captureAnalyticsContext())
        return true
    }

    private func pictureName() -> String? {
        guard let message, let representation = image.representationForDisplayAtSize(PixelDimensions(640, 640)) else { return nil }
        let size = ChatServicePayloads.photoSize
        let arguments = TransformImageArguments(corners: ImageCorners(radius: Self.photoCornerRadius), imageSize: representation.dimensions.size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
        let account = context.account
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
        return ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)photoupdate:\(image.imageId.id):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                          .transform(signal: { scale in
                                              chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: true)
                                          }, arguments: arguments))
    }

    override func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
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
