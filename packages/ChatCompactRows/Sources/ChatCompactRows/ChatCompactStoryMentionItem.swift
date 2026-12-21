import InlineStickerLayer
import LoomUI
import Cocoa
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import Postbox
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import LoomAppKit; import Colors; import FoundationUtils

public final class ChatCompactStoryMentionItem: ChatCompactServiceCardItem {
    public static let mediaSide: CGFloat = 74
    public static let ringSide: CGFloat = 80
    public static let textWidth: CGFloat = 140
    public static let openRegion = "open"

    public let story: TelegramMediaStory
    public let storyItem: Stories.StoredItem
    public let peer: PeerReference
    public let author: Peer
    public let isLoading: Bool
    public let info: TelegramTextLayout
    public let ring: Ring?

    public enum Ring: Equatable {
        case unseen
        case seen
    }

    public static func ring(for item: Stories.StoredItem, readMaxId: Int32?, isIncoming: Bool, isLoading: Bool, now: Int32) -> Ring? {
        guard !isLoading, item.expirationTimestamp > now, let readMaxId else { return nil }
        return readMaxId < item.id && isIncoming ? .unseen : .seen
    }

    public static func isLoading(_ message: Message, story: TelegramMediaStory, context: any AccountContextProtocol) -> Bool {
        message.associatedStories[story.storyId] == nil && context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: message.id)
    }

    public static func makeMention(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                            channelCommentButton: Bool? = nil) -> ChatCompactStoryMentionItem? {
        guard case let .MessageEntry(message, _, _, renderType, _, _, _) = entry, message.media.count == 1,
              let story = message.media.first as? TelegramMediaStory, story.isMention,
              ChatCompactRowHelpers.admitsServiceCard(message),
              !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let context = interaction.interactionContext
        let loading = isLoading(message, story: story, context: context)
        if message.isExpiredStory && !loading { return nil }
        let stored: Stories.StoredItem
        if let found = message.associatedStories[story.storyId]?.get(Stories.StoredItem.self) {
            stored = found
        } else if loading {
            stored = .placeholder(Stories.Placeholder(id: story.storyId.id, timestamp: message.timestamp, expirationTimestamp: Int32.max, isCloseFriends: false, isLiveItem: false))
        } else {
            return nil
        }
        guard let author = message.author, let peer = PeerReference(author) else { return nil }
        let isIncoming = message.isIncoming(context.account, renderType == .bubble)
        let text = ChatCompactServiceTexts.storyMention(message, isIncoming: isIncoming, isLoading: loading)
        let info = TelegramTextLayout(LoomCoreTextBackend.Label(text, font: .normal(presentation.fontSize), color: presentation.chatServiceItemTextColor), width: textWidth, alignment: .center)
        let ring = ring(for: stored, readMaxId: entry.additionalData.storyReadMaxId, isIncoming: isIncoming, isLoading: loading, now: context.timestamp)
        return ChatCompactStoryMentionItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, story: story, storyItem: stored,
                                           peer: peer, author: author, isLoading: loading, info: info, ring: ring, channelCommentButton: channelCommentButton)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
                 story: TelegramMediaStory, storyItem: Stories.StoredItem, peer: PeerReference, author: Peer, isLoading: Bool, info: TelegramTextLayout, ring: Ring?,
                 channelCommentButton: Bool?) {
        self.story = story
        self.storyItem = storyItem
        self.peer = peer
        self.author = author
        self.isLoading = isLoading
        self.info = info
        self.ring = ring
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, header: nil, channelCommentButton: channelCommentButton)
    }

    public override var cardHeight: CGFloat { 10 + Self.ringSide + 10 + info.size.height + 10 }

    public override var accessibilityLabel: String? { isLoading ? L.messages.replyLoadingLoading : info.value.string }

    public func open() -> Bool {
        guard !isLoading, let message else { return false }
        chatInteraction.openStory(message.id, story.storyId)
        return true
    }

    private func mediaSource() -> String? {
        guard case let .item(item) = storyItem else { return nil }
        let account = context.account
        if item.isForwardingDisabled {
            return ChatLoomDrawnRichImages.avatar(author, token: "story_\(author.id.toInt64())_\(story.storyId.id)", font: .avatar(.title))
        }
        guard let media = item.media else { return nil }
        let side = Self.mediaSide
        let corners = LoomImageOptions(radius: side / 2)
        let id = item.id
        let peer = self.peer
        if let image = media as? TelegramMediaImage {
            let size = image.representations.last?.dimensions.size ?? NSMakeSize(side, side)
            let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: NSMakeSize(side, side))
            let token = "storyMention:\(story.storyId.peerId.toInt64())_\(id):\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
            let reference = ImageMediaReference.story(peer: peer, id: id, media: image)
            return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
                chatMessagePhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false)
            }, arguments: arguments))
        }
        if let file = media as? TelegramMediaFile {
            let size = file.dimensions?.size ?? NSMakeSize(side, side)
            let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: NSMakeSize(side, side))
            let token = "storyMention:\(story.storyId.peerId.toInt64())_\(id):\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
            let reference = FileMediaReference.story(peer: peer, id: id, media: file)
            return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }, arguments: arguments))
        }
        return nil
    }

    public override func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0 else { return nil }
        var card = ChatLoomDrawnCard(kind: .story, families: .serviceCards)
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        let frame = cardFrame(rowWidth: width)
        guard ChatLoomDrawnRecord.validRect(frame) else { return nil }
        card.open(ChatLoomDrawnCard.Kind.story.rawValue, frame: frame, radius: 20, clips: true, appears: false)
        ChatLoomDrawnCard.cardBackground(blur: shouldBlurService, presentation: presentation, size: frame.size, into: &card)
        let side = Self.mediaSide
        let media = CGRect(x: floor((frame.width - side) / 2), y: 10 + (Self.ringSide - side) / 2, width: side, height: side)
        if let ring {
            let bounds = CGRect(x: floor((frame.width - Self.ringSide) / 2), y: 10, width: Self.ringSide, height: Self.ringSide)
            let seen = presentation.colors.isDark ? presentation.colors.grayText.withAlphaComponent(0.5) : NSColor(rgb: 0xD8D8E1)
            card.add(.storyRing(bounds, seen: ring == .seen ? seen : nil))
        }
        if isLoading {
            card.add(.shimmer(media, background: presentation.colors.grayForeground, radius: side / 2))
        } else if let source = mediaSource() {
            card.add(.imageSource(source, media))
        }
        guard let textSize = ChatLoomDrawnRecord.measured(info) else { return nil }
        let textOrigin = CGPoint(x: floor((frame.width - Self.textWidth) / 2), y: 10 + Self.ringSide + 10)
        guard ChatLoomDrawnRecord.validRect(CGRect(origin: textOrigin, size: textSize)) else { return nil }
        card.add(.text(info, textOrigin))
        if !isLoading {
            let area = CGRect(origin: .zero, size: frame.size)
            card.add(.tap(area, Self.openRegion))
            card.region(Self.openRegion, area)
        }
        return card
    }
}
